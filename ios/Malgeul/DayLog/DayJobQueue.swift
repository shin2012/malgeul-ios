#if os(iOS)
import Foundation
import AVFoundation
import AppIntents

/// 무거운 작업(받아쓰기) 대기열. 회의 노트의 기기 처리(OnDeviceJobCenter)와 섞지 않는다.
/// 처리 조건(기본: 충전 중)일 때 오래된 조각부터 폰 안에서 받아쓰고, 조건이 깨지면 바로 멈춘다.
/// 서버로는 아무것도 보내지 않는다 (애플 음성 모델·화자 구분 모델 파일을 처음 한 번 내려받는 것만 네트워크 사용).
@MainActor
final class DayJobQueue: ObservableObject {
    static let shared = DayJobQueue()

    @Published private(set) var gate: GateDecision = .blocked("확인 중…")
    /// 지금 받아쓰는 조각
    @Published private(set) var runningID: String?
    @Published private(set) var progress: Double = 0
    @Published private(set) var stage: String?
    @Published private(set) var lastError: String?
    /// '지금 바로 처리' — 조건과 상관없이 대기 조각을 모두 처리
    @Published private(set) var manual = false

    private let store = DayLogStore.shared
    private let sensors = DaySensors.shared
    private var timer: Timer?
    private var task: Task<Void, Never>?
    /// 같은 조각이 계속 실패하면 잠시 건너뜀
    private var failures: [String: Int] = [:]

    func start() {
        sensors.startPower()
        refresh()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        sensors.refreshPower()
        gate = effectiveGate
        store.applyRetention()
        if task != nil, !manual, !gate.allowed { stop(reason: nil) }
        kick()
    }

    /// 처리 조건 + 기기·앱 상태
    private var effectiveGate: GateDecision {
        if #unavailable(iOS 26.0) { return .blocked("폰 받아쓰기는 iOS 26 이상에서 돼요") }
        if Recorder.shared.isActive { return .blocked("회의 녹음 중이라 쉬어요") }
        if OnDeviceJobCenter.shared.isBusy { return .blocked("회의 노트 기기 처리가 끝나면 시작해요") }
        return store.settings.gate.decide(sensors.gateInputs)
    }

    var pendingSeconds: TimeInterval { store.pending.reduce(0) { $0 + $1.duration } }

    func runNow() {
        lastError = nil
        manual = true
        failures = [:]
        kick()
    }

    func stopNow() { stop(reason: nil) }

    private func stop(reason: String?) {
        task?.cancel()
        task = nil
        runningID = nil
        stage = nil
        progress = 0
        manual = false
        if let reason { lastError = reason }
    }

    private func kick() {
        guard task == nil else { return }
        guard manual || gate.allowed else { return }
        if #unavailable(iOS 26.0) { manual = false; return }
        if Recorder.shared.isActive { manual = false; return }
        guard let next = store.pending.first(where: { (failures[$0.id] ?? 0) < 2 }) else { manual = false; return }
        runningID = next.id
        progress = 0
        stage = "준비"
        task = Task { [weak self] in
            await self?.process(next)
        }
    }

    private func process(_ c: DayChunk) async {
        defer {
            task = nil
            runningID = nil
            stage = nil
            kick()
        }
        // 말소리가 거의 없는 조각은 받아쓰지 않음 (배터리 절약)
        if c.speechSeconds < DayTranscriptLogic.minSpeechSeconds {
            store.saveTranscript(DayTranscript(chunkID: c.id, engine: "skip", lines: [], createdAt: .now, skipped: "말소리 없음"))
            store.markProcessed(c.id)
            return
        }
        guard #available(iOS 26.0, *) else { return }
        do {
            let t = try await Self.transcribe(c, store: store) { [weak self] p, m in
                Task { @MainActor in self?.progress = p; self?.stage = m }
            }
            try Task.checkCancellation()
            store.saveTranscript(t)
            store.markProcessed(c.id)
            failures[c.id] = nil
        } catch is CancellationError {
            // 조건이 깨져 멈춤 — 다음 조건 때 이 조각부터 다시
        } catch DeviceEngineError.cancelled {
        } catch {
            if Task.isCancelled { return }
            failures[c.id, default: 0] += 1
            lastError = "\(DayLogView.time(c.startedAt)) 조각: \(error.localizedDescription)"
        }
    }

    @available(iOS 26.0, *)
    private static func transcribe(_ c: DayChunk, store: DayLogStore,
                                   onProgress: @escaping @Sendable (Double, String) -> Void) async throws -> DayTranscript {
        let url = store.url(for: c)
        let duration = AudioTools.duration(url) ?? c.duration

        // 화자 구분 (모델이 없거나 실패하면 한 사람으로)
        onProgress(0.02, "화자 구분 준비")
        var turns: [SpeakerTurn] = []
        var rawEmb: [String: [Float]] = [:]
        do {
            try await DiarizerEngine.shared.prepare()
            try Task.checkCancellation()
            let dia = try await DiarizerEngine.shared.diarize(url: url) { p in onProgress(0.05 + 0.25 * p, "화자 구분") }
            turns = dia.turns
            rawEmb = dia.embeddings
        } catch is CancellationError { throw CancellationError() }
        catch { turns = [] }
        try Task.checkCancellation()

        onProgress(0.3, "한국어 음성 모델 확인")
        try await SpeechEngine.installAssets()
        try Task.checkCancellation()
        let words = try await SpeechEngine.transcribe(url: url, duration: duration) { p in onProgress(0.32 + 0.65 * p, "받아쓰기") }
        try Task.checkCancellation()

        let relabeled = Aligner.relabel(turns)
        let segs = Aligner.align(words: words, turns: turns)
        var lines = segs.map { DayLine(speaker: $0.speaker, text: $0.text, start: Double($0.startMs) / 1000, end: Double($0.endMs) / 1000) }

        // 영상·음악 소리 구간은 뺌
        let media = store.events.filter { $0.kind == .mediaOn || $0.kind == .mediaOff }.map { (at: $0.at, on: $0.kind == .mediaOn) }
        let end = c.endedAt ?? c.startedAt.addingTimeInterval(duration)
        let ranges = DayTranscriptLogic.mediaRanges(marks: media, chunkStart: c.startedAt, chunkEnd: end)
        let dm = DayTranscriptLogic.dropMedia(lines, media: ranges)
        lines = dm.kept

        var emb: [String: [Float]] = [:]
        let used = Set(lines.map(\.speaker))
        for (raw, e) in rawEmb { if let l = relabeled.map[raw], used.contains(l) { emb[l] = e } }

        var t = DayTranscript(chunkID: c.id, engine: "\(SpeechEngine.engineName)+\(DiarizerEngine.engineName)",
                              lines: lines, embeddings: emb, createdAt: .now,
                              skipped: lines.isEmpty ? (dm.dropped > 0 ? "영상·음악 소리만 있음" : "알아들은 말 없음") : nil,
                              mediaDropped: dm.dropped)
        t = DayTranscriptLogic.refreshEstimates(t, people: store.people)
        onProgress(1, "완료")
        return t
    }
}

/// 소리 듣기 (하루 기록 전용 — 회의 재생기와 분리)
@MainActor
final class DayPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = DayPlayer()
    @Published private(set) var playingID: String?
    private var player: AVAudioPlayer?

    func toggle(_ c: DayChunk) {
        if playingID == c.id { stop(); return }
        play(c, at: 0)
    }

    /// 조각의 at초부터 재생 (대본 줄을 누를 때)
    func play(_ c: DayChunk, at offset: Double) {
        guard c.hasAudio else { return }
        stop()
        do {
            if !DayRecorder.shared.holdsSession && !Recorder.shared.isActive {
                try AVAudioSession.sharedInstance().setCategory(.playback)
                try AVAudioSession.sharedInstance().setActive(true)
            }
            let p = try AVAudioPlayer(contentsOf: DayLogStore.shared.url(for: c))
            p.delegate = self
            p.currentTime = max(0, min(offset, p.duration - 0.5))
            p.play()
            player = p
            playingID = c.id
        } catch { stop() }
    }

    func stop() { player?.stop(); player = nil; playingID = nil }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

// MARK: - 단축어·액션 버튼 (앱을 열지 않음)

struct DayHighlightIntent: AppIntent {
    static let title: LocalizedStringResource = "하루 기록 중요 표시"
    static let description = IntentDescription("방금 들은 내용을 중요로 표시해요 (앞 3분·뒤 2분, 더 오래 보관).")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard DayRecorder.shared.phase.isLive else { return .result(dialog: "하루 기록이 켜져 있지 않아요.") }
        DayRecorder.shared.markHighlight()
        return .result(dialog: "중요로 표시했어요.")
    }
}

struct DayPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "하루 기록 잠시 쉬기"
    static let description = IntentDescription("하루 기록을 정해진 시간 동안 쉬어요. 시간이 지나면 저절로 다시 기록해요.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "분", default: 15, inclusiveRange: (1, 240))
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard DayRecorder.shared.phase.isLive else { return .result(dialog: "하루 기록이 켜져 있지 않아요.") }
        DayRecorder.shared.pause(minutes: minutes)
        return .result(dialog: "\(minutes)분 쉬어요.")
    }
}

struct DayResumeIntent: AppIntent {
    static let title: LocalizedStringResource = "하루 기록 다시 기록"
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard DayRecorder.shared.phase.isLive else { return .result(dialog: "하루 기록이 켜져 있지 않아요.") }
        DayRecorder.shared.resumeNow()
        return .result(dialog: "다시 기록해요.")
    }
}
#endif
