#if os(iOS)
import Foundation
import AVFoundation
import UIKit
import UserNotifications

/// 하루 종일 기록기. 회의 녹음(Recorder)과 별개 — 파일·목록·설정을 공유하지 않는다.
///
/// - 30분마다 새 파일(조각). 앱이 죽어도 잃는 건 마지막 조각까지.
/// - 쉬기(센서·직접)는 마이크를 끄지 않고 임시 파일에만 쓰다가 버린다. iOS는 백그라운드에서 꺼진 마이크를 다시 켤 수 없어서,
///   이렇게 해야 상황이 바뀌면 저절로 다시 기록할 수 있다.
/// - 조용함·운전으로 쉬는 중에는 임시 파일을 1분마다 바꿔 두고, 말소리가 들리면 그 1분짜리를 조각으로 살려 앞부분이 잘리지 않게 한다.
/// - 회의 녹음을 시작하면 자동으로 쉬고(그 구간은 하루 기록에 남지 않음), 끝나면 이어서 기록한다.
@MainActor
final class DayRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = DayRecorder()

    enum Phase: Equatable {
        case off                    // 꺼짐
        case waiting                // 켜져 있지만 녹음 시간이 아님 (마이크 꺼짐)
        case recording
        case resting(PauseReason)   // 마이크는 켜 둔 채 저장 안 함
        case failed(String)

        var isLive: Bool {
            switch self {
            case .recording, .resting: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .off
    @Published private(set) var level: Float = 0
    @Published private(set) var mediaPlaying = false
    @Published private(set) var manualUntil: Date?
    @Published var permissionDenied = false

    private let store = DayLogStore.shared
    private let sensors = DaySensors.shared
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var chunkID: String?            // nil = 임시(버릴) 파일
    private var chunkStart = Date()
    private var speechTicks = 0
    private var detector = SpeechDetector()
    private var lastSpeech = Date()
    private var timer: Timer?
    private var ticks = 0
    private var forced = false              // 녹음 시간 밖에서 직접 시작
    private var yielded = false             // 회의 녹음에 마이크를 넘김
    private var interrupted = false
    private var lastWatchdog = Date.distantPast

    private static let watchdogID = "daylog.watchdog"
    private static let reminderID = "daylog.start"

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(onInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    /// 회의 녹음기가 세션을 끄지 말아야 하는지
    var holdsSession: Bool { phase.isLive || yielded }
    var settings: DayLogSettings { store.settings }

    // MARK: 켜기·끄기

    /// 사용자가 켬 (앱 화면에서). 녹음 시간이 아니면 대기, '지금 기록'이면 바로 시작.
    func turnOn(now startNow: Bool = false) async {
        await DayNotifications.requestPermission()
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { permissionDenied = true; return }
        permissionDenied = false
        store.settings.enabled = true
        if startNow { forced = !inSchedule(.now) }
        await reconcile(foreground: true)
    }

    /// 완전히 끔
    func turnOff() {
        store.settings.enabled = false
        forced = false
        manualUntil = nil
        endSession(log: true)
        phase = .off
        DayNotifications.cancel([Self.reminderID, Self.watchdogID])
    }

    /// 앱이 앞으로 왔을 때·알림을 눌렀을 때: 켜져 있고 녹음 시간이면 시작
    func reconcile(foreground: Bool) async {
        sensors.startPower()
        guard store.settings.enabled else { phase = .off; return }
        if phase.isLive || yielded { return }
        if inSchedule(.now) || forced {
            if foreground { beginSession() } else { phase = .waiting }
        } else if store.settings.offSchedule == .standby && foreground {
            beginSession(resting: .schedule)
        } else {
            enterWaiting()
        }
    }

    private func inSchedule(_ t: Date) -> Bool {
        store.settings.schedule.isEmpty ? true : store.settings.schedule.isActive(at: t)
    }

    // MARK: 쉬기·중요 표시

    func pause(minutes: Int?) {
        // nil = 다음 녹음 시간까지
        if let minutes { manualUntil = .now + TimeInterval(minutes * 60) }
        else { manualUntil = store.settings.schedule.currentEnd(at: .now) ?? .now + 3600 }
        evaluate()
    }

    func resumeNow() {
        manualUntil = nil
        lastSpeech = .now            // 자동 쉬기도 바로 다시 판단하지 않게
        evaluate(force: .record)
    }

    func markHighlight() { store.highlight(at: .now) }

    // MARK: 회의 녹음과 마이크 나누기

    func meetingWillStart() {
        guard phase.isLive else { return }
        yielded = true
        closeFile(keep: chunkID != nil)
        stopTimer()
        DayNotifications.cancel([Self.watchdogID])
        sensors.stopActivity()
        phase = .resting(.meeting)
        store.log(.pause, reason: .meeting)
    }

    func meetingDidEnd() {
        guard yielded else { return }
        yielded = false
        guard store.settings.enabled else { phase = .off; return }
        store.log(.resume, reason: .meeting)
        beginSession()
    }

    // MARK: 세션

    private func beginSession(resting: PauseReason? = nil) {
        let session = AVAudioSession.sharedInstance()
        do {
            // 다른 앱 소리를 끊지 않음. 블루투스 입력(통화 음질) 대신 폰 마이크, 이어폰 출력은 고음질 유지.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            fail("오디오를 준비하지 못했어요: \(error.localizedDescription)")
            return
        }
        lastSpeech = .now
        detector = SpeechDetector()
        sensors.startActivity()
        if let resting {
            guard openFile(discard: true) else { return }
            phase = .resting(resting)
        } else {
            guard openFile(discard: false) else { return }
            phase = .recording
        }
        store.log(.start)
        DayNotifications.cancel([Self.reminderID])
        startTimer()
        pushWatchdog(force: true)
    }

    private func endSession(log: Bool) {
        closeFile(keep: chunkID != nil)
        stopTimer()
        sensors.stopActivity()
        interrupted = false
        if log && (phase.isLive) { store.log(.stop) }
        DayNotifications.cancel([Self.watchdogID])
        if !yielded && !Recorder.shared.isActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func enterWaiting() {
        if phase.isLive { endSession(log: true) }
        phase = .waiting
        scheduleReminder()
    }

    // MARK: 파일

    @discardableResult
    private func openFile(discard: Bool) -> Bool {
        let now = Date.now
        let name: String
        if discard {
            name = ".discard-\(UUID().uuidString.prefix(8)).m4a"
        } else {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            name = "\(f.string(from: now)).m4a"
        }
        let url = DayLogStore.audioDir.appending(path: name)
        let s: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: store.settings.bitrate,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: s)
            r.delegate = self
            r.isMeteringEnabled = true
            guard r.prepareToRecord(), r.record() else { throw NSError(domain: "DayLog", code: 1, userInfo: [NSLocalizedDescriptionKey: "녹음을 시작할 수 없어요"]) }
            recorder = r
            fileURL = url
            chunkStart = now
            speechTicks = 0
            if discard { chunkID = nil } else {
                chunkID = name
                store.begin(DayChunk(id: name, startedAt: now))
            }
            return true
        } catch {
            fail("녹음 파일을 만들지 못했어요: \(error.localizedDescription)")
            return false
        }
    }

    /// 지금 파일을 닫음. keep=false 면 지움(임시 파일).
    private func closeFile(keep: Bool) {
        guard let r = recorder else { return }
        r.delegate = nil
        r.stop()
        recorder = nil
        if let id = chunkID {
            store.finish(id: id, endedAt: .now, speechSeconds: Double(speechTicks) / 10)
            if !keep { store.remove(id) }
        } else if let u = fileURL {
            try? FileManager.default.removeItem(at: u)
        }
        chunkID = nil
        fileURL = nil
    }

    /// 쉬는 중 1분짜리 임시 파일을 조각으로 살림 (말소리가 들려 다시 기록할 때 앞부분 보존)
    private func promoteDiscard() -> Bool {
        guard chunkID == nil, let r = recorder, let u = fileURL else { return false }
        let start = chunkStart
        r.delegate = nil
        r.stop()
        recorder = nil
        fileURL = nil
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let name = "\(f.string(from: start)).m4a"
        let dest = DayLogStore.audioDir.appending(path: name)
        do { try FileManager.default.moveItem(at: u, to: dest) } catch { try? FileManager.default.removeItem(at: u); return false }
        store.begin(DayChunk(id: name, startedAt: start))
        store.finish(id: name, endedAt: .now, speechSeconds: Double(speechTicks) / 10)
        return true
    }

    // MARK: 시계 (0.1초)

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() { timer?.invalidate(); timer = nil; level = 0 }

    private func tick() {
        guard !yielded else { return }
        ticks += 1
        if ticks % 10 == 0 { pushWatchdog() }
        guard let r = recorder else { return }
        if !interrupted {
            r.updateMeters()
            let db = r.averagePower(forChannel: 0)
            level = max(0, min(1, (db + 55) / 55))
            if detector.feed(db) {
                lastSpeech = .now
                speechTicks += 1
            }
        }
        guard ticks % 10 == 0 else { return }
        // 1초마다
        if !interrupted && !r.isRecording {
            // 예기치 않게 멈춤 → 새 파일로 다시 시도
            store.log(.interrupted, note: "녹음이 멈춰 다시 시작")
            closeFile(keep: true)
            if !openFile(discard: phase != .recording) { return }
        }
        sensors.pollOtherAudio()
        if sensors.otherAudio != mediaPlaying && store.settings.sensors.media {
            mediaPlaying = sensors.otherAudio
            store.log(mediaPlaying ? .mediaOn : .mediaOff)
        }
        if ticks % 300 == 0, let id = chunkID { store.updateSpeech(id: id, speechSeconds: Double(speechTicks) / 10) }
        evaluate()
        rotateIfNeeded()
    }

    private func rotateIfNeeded() {
        guard recorder != nil, !interrupted else { return }
        let age = Date.now.timeIntervalSince(chunkStart)
        switch phase {
        case .recording where age >= TimeInterval(store.settings.chunkMinutes * 60):
            closeFile(keep: true)
            openFile(discard: false)
        case .resting where age >= 60:
            closeFile(keep: false)
            openFile(discard: true)
        default: break
        }
    }

    // MARK: 판단

    private func evaluate(force: SensorVerdict? = nil) {
        guard phase.isLive, !yielded else { return }
        let now = Date.now
        // 녹음 시간
        if !inSchedule(now) && !forced {
            if store.settings.offSchedule == .stop { enterWaiting(); return }
            transition(to: .pause(.schedule))
            return
        }
        // 시간 밖에서 직접 시작한 기록은 다음 녹음 시간이 오면 일반 규칙으로 넘어감
        if forced && inSchedule(now) { forced = false }
        if let until = manualUntil {
            if now < until { transition(to: .pause(.manual)); return }
            manualUntil = nil
        }
        if interrupted { transition(to: .pause(.call)); return }
        let snap = SensorSnapshot(now: now, charging: sensors.charging, stillSince: sensors.stillSince,
                                  automotive: sensors.automotive, lastSpeech: lastSpeech,
                                  inCall: sensors.inCall, meetingRecording: Recorder.shared.isActive)
        transition(to: force ?? SensorPolicy.evaluate(snap, settings: store.settings.sensors))
    }

    private func transition(to v: SensorVerdict) {
        switch (phase, v) {
        case (.recording, .record): return
        case (.resting(let a), .pause(let b)) where a == b: return
        case (.resting, .pause(let b)):
            phase = .resting(b)
            store.log(.pause, reason: b)
        case (.recording, .pause(let b)):
            closeFile(keep: true)
            openFile(discard: true)
            phase = .resting(b)
            store.log(.pause, reason: b)
        case (.resting(let a), .record):
            // 말소리로 깨어남(조용함·운전) → 쉬던 1분을 살림
            if a == .quiet || a == .driving { _ = promoteDiscard() } else { closeFile(keep: false) }
            if recorder != nil { closeFile(keep: false) }
            guard openFile(discard: false) else { return }
            phase = .recording
            store.log(.resume, reason: a)
        default: break
        }
    }

    // MARK: 실패·끼어들기

    private func fail(_ message: String) {
        endSession(log: false)
        phase = .failed(message)
        store.log(.failed, note: message)
        DayNotifications.post(id: "daylog.failed", title: "하루 기록이 멈췄어요", body: "\(message) 눌러서 다시 시작해 주세요.")
    }

    @objc private nonisolated func onInterruption(_ n: Notification) {
        guard let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        Task { @MainActor in
            guard self.phase.isLive, !self.yielded, !Recorder.shared.isActive else { return }
            switch type {
            case .began:
                // 시스템이 녹음기를 잠시 멈춤 — 파일은 그대로 두고 끝나면 이어서 씀
                guard !self.interrupted else { return }
                self.interrupted = true
                self.phase = .resting(.call)
                self.store.log(.pause, reason: .call)
            case .ended:
                guard self.interrupted else { return }
                self.interrupted = false
                self.lastSpeech = .now
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    if self.chunkID == nil || self.recorder == nil {
                        // 쉬던 임시 파일이었으면 새 조각으로
                        self.closeFile(keep: false)
                        guard self.openFile(discard: false) else { return }
                    } else if self.recorder?.record() != true {
                        throw NSError(domain: "DayLog", code: 2)
                    }
                } catch {
                    self.fail("통화 뒤 다시 시작하지 못했어요.")
                    return
                }
                self.phase = .recording
                self.store.log(.resume, reason: .call)
            @unknown default: break
            }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ source: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            guard self.recorder === source else { return }
            self.store.log(.interrupted, note: error?.localizedDescription)
        }
    }

    /// 앱이 꺼지는 중: 지금 조각 마무리
    func appWillTerminate() {
        guard phase.isLive else { return }
        closeFile(keep: chunkID != nil)
        store.log(.stop, note: "앱 종료")
    }

    // MARK: 알림

    /// 앱이 강제로 꺼지면 울리는 알림: 살아 있는 동안 1분마다 3분 뒤로 미룬다.
    private func pushWatchdog(force: Bool = false) {
        guard force || Date.now.timeIntervalSince(lastWatchdog) >= 60 else { return }
        lastWatchdog = .now
        DayNotifications.post(id: Self.watchdogID, title: "하루 기록이 꺼졌어요",
                              body: "앱이 종료돼 기록이 멈췄어요. 눌러서 다시 시작해 주세요.", after: 180)
    }

    private func scheduleReminder() {
        DayNotifications.cancel([Self.watchdogID])
        guard store.settings.startReminder, let next = store.settings.schedule.nextStart(after: .now) else { return }
        DayNotifications.post(id: Self.reminderID, title: "하루 기록 시간이에요",
                              body: "눌러서 하루 기록을 시작해요.", at: next)
    }
}

/// 하루 기록 알림 (기기 안 로컬 알림 — 서버 없음)
enum DayNotifications {
    static func requestPermission() async {
        let c = UNUserNotificationCenter.current()
        if await c.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await c.requestAuthorization(options: [.alert, .sound])
        }
    }

    static func post(id: String, title: String, body: String, after: TimeInterval? = nil, at: Date? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["route": "daylog"]
        var trigger: UNNotificationTrigger?
        if let after { trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, after), repeats: false) }
        if let at {
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in }
    }

    static func cancel(_ ids: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}
#endif
