#if os(iOS)
import Foundation
import AVFoundation
import AppIntents

/// 무거운 작업(받아쓰기·요약) 대기열 상태. 2단계에서 받아쓰기를 여기에 연결한다.
/// 지금은 조건 판단·대기 표시·보관 정리만 한다 (처리 전 조각은 지우지 않음).
@MainActor
final class DayJobQueue: ObservableObject {
    static let shared = DayJobQueue()

    @Published private(set) var gate: GateDecision = .blocked("확인 중…")

    private let store = DayLogStore.shared
    private let sensors = DaySensors.shared
    private var timer: Timer?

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
        gate = store.settings.gate.decide(sensors.gateInputs)
        store.applyRetention()
    }

    var pendingSeconds: TimeInterval { store.pending.reduce(0) { $0 + $1.duration } }
}

/// 소리 듣기 (하루 기록 전용 — 회의 재생기와 분리)
@MainActor
final class DayPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = DayPlayer()
    @Published private(set) var playingID: String?
    private var player: AVAudioPlayer?

    func toggle(_ c: DayChunk) {
        if playingID == c.id { stop(); return }
        stop()
        do {
            if !DayRecorder.shared.holdsSession && !Recorder.shared.isActive {
                try AVAudioSession.sharedInstance().setCategory(.playback)
                try AVAudioSession.sharedInstance().setActive(true)
            }
            let p = try AVAudioPlayer(contentsOf: DayLogStore.shared.url(for: c))
            p.delegate = self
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
