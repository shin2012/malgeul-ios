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
    /// 지금 요약을 만드는 날 (yyyy-MM-dd)
    @Published private(set) var summarizingDay: String?
    /// '지금 요약' — 조건·시각과 상관없이 이 날 요약
    @Published private(set) var manualSummaryDay: String?
    @Published private(set) var summaryError: String?

    private let store = DayLogStore.shared
    private let sensors = DaySensors.shared
    private var timer: Timer?
    private var task: Task<Void, Never>?
    /// 같은 조각이 계속 실패하면 잠시 건너뜀
    private var failures: [String: Int] = [:]
    /// 같은 날 요약이 계속 실패하면 잠시 건너뜀
    private var summaryFailures: [String: Int] = [:]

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
        if task != nil, !manual, manualSummaryDay == nil, !gate.allowed { stop(reason: nil) }
        kick()
        DaySummaryNotifier.sync()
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

    /// 그날 조각을 지금 엔진으로 다시 받아씀 (다른 엔진으로 받아쓴 것만, all이면 전부). 요약도 새로 만듦
    @discardableResult
    func retranscribe(_ day: Date, all: Bool) -> Int {
        if let id = runningID, store.chunk(id).map({ Calendar.current.isDate($0.startedAt, inSameDayAs: day) }) == true { stop(reason: nil) }
        let engine = store.settings.asrEngine == .tinyasr ? "tinyasr" : "apple-speech"
        let n = store.requeue(day: day, onlyOtherEngine: all ? nil : engine)
        if n > 0 {
            failures = [:]
            lastError = nil
            manual = true
            kick()
        }
        return n
    }

    /// '지금 요약' — 그날 받아쓰기 끝난 대본으로 바로 요약 (조건·만들기 시각 무시)
    func summarizeNow(_ day: Date, rebuild: Bool = false) {
        let k = DaySummaryLogic.key(day)
        if rebuild { store.clearSummary(k) }
        summaryError = nil
        summaryFailures[k] = nil
        manualSummaryDay = k
        kick()
    }

    private func stop(reason: String?) {
        task?.cancel()
        task = nil
        runningID = nil
        summarizingDay = nil
        stage = nil
        progress = 0
        manual = false
        manualSummaryDay = nil
        if let reason { lastError = reason }
    }

    private func kick() {
        guard task == nil else { return }
        guard manual || manualSummaryDay != nil || gate.allowed else { return }
        if #unavailable(iOS 26.0) { manual = false; manualSummaryDay = nil; return }
        if Recorder.shared.isActive { manual = false; return }
        guard manual || gate.allowed, let next = store.pending.first(where: { (failures[$0.id] ?? 0) < 2 }) else {
            manual = false
            kickSummary()
            // 할 일이 없으면 음성 인식 모델(약 120MB 메모리)을 놓음
            if task == nil { Task { await DayASR.shared.unload() } }
            return
        }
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
            let t = try await Self.transcribe(c, store: store, engine: store.settings.asrEngine,
                                              context: DayASRLogic.context(names: store.people.map(\.name))) { [weak self] p, m in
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

    // MARK: 요약

    /// 요약할 날: '지금 요약'한 날 먼저, 아니면 (조건 충족 시) 만들 때가 된 최근 7일 중 받아쓰기가 다 끝난 날
    private func nextSummaryDay() -> String? {
        guard store.settings.summary.enabled, DaySummarizer.status == .ready else { manualSummaryDay = nil; return nil }
        if let m = manualSummaryDay { return m }
        guard gate.allowed else { return nil }
        let cal = Calendar.current
        let limit = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: .now))!
        for day in store.days where day >= limit {
            let k = DaySummaryLogic.key(day)
            guard (summaryFailures[k] ?? 0) < 2,
                  DaySummaryLogic.shouldBuild(day: day, now: .now, settings: store.settings.summary),
                  !store.chunks(on: day).contains(where: { $0.processedAt == nil }) else { continue }
            let w = DaySummaryLogic.work(store.conversations(on: day), existing: store.summaryDay(k))
            if !w.todo.isEmpty || w.digestStale { return k }
        }
        return nil
    }

    private func kickSummary() {
        guard task == nil, let k = nextSummaryDay(), let day = DaySummaryLogic.date(fromKey: k) else { return }
        summarizingDay = k
        progress = 0
        stage = "요약 준비"
        task = Task { [weak self] in await self?.summarize(day: day, key: k) }
    }

    private func summarize(day: Date, key k: String) async {
        defer {
            task = nil
            summarizingDay = nil
            stage = nil
            if manualSummaryDay == k { manualSummaryDay = nil }
            DaySummaryNotifier.sync()
            kick()
        }
        let convs = store.conversations(on: day)
        guard !convs.isEmpty else {
            if manualSummaryDay == k { summaryError = "\(DayLogView.dayLabel(day))은 받아쓴 대화가 없어요." }
            return
        }
        var sum = store.summaryDay(k) ?? DaySummaryDay(day: k)
        let w = DaySummaryLogic.work(convs, existing: sum)
        let previous = Dictionary(sum.convs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 없어진 대화의 요약은 버림
        let live = Set(convs.map(\.id))
        sum.convs.removeAll { !live.contains($0.id) }
        do {
            for (i, c) in w.todo.enumerated() {
                try Task.checkCancellation()
                stage = "대화 요약 \(i + 1)/\(w.todo.count)"
                progress = Double(i) / Double(w.todo.count + 1)
                var s: DayConvSummary
                if DaySummaryLogic.spokenChars(c) < DaySummaryLogic.minChars {
                    s = DaySummaryLogic.shortSummary(of: c, now: .now)
                } else { do {
                    let draft = try await DaySummarizer.summarize(c, day: day)
                    s = DaySummaryLogic.summary(of: c, draft: draft, previous: previous[c.id], now: .now)
                } catch DaySummaryError.skipped(let why) {
                    s = DayConvSummary(id: c.id, signature: c.signature, start: c.start, end: c.end, speakers: c.speakers,
                                       firstRef: c.refs.first, failed: why, createdAt: .now)
                } }
                try Task.checkCancellation()
                sum.convs.removeAll { $0.id == c.id }
                sum.convs.append(s)
                sum.convs.sort { $0.start < $1.start }
                store.saveSummaryDay(sum)
            }
            // 하루 개요
            try Task.checkCancellation()
            stage = "하루 요약"
            progress = Double(w.todo.count) / Double(w.todo.count + 1)
            let sig = DaySummaryLogic.digestSignature(convs)
            if sum.digest?.signature != sig || !w.todo.isEmpty {
                var overview = ""
                var failed: String?
                do { overview = try await DaySummarizer.overview(sum.convs, day: day) }
                catch DaySummaryError.skipped(let why) { failed = why }
                try Task.checkCancellation()
                sum.digest = DayDigest(overview: overview, signature: sig, createdAt: .now, failed: failed)
                store.saveSummaryDay(sum)
            }
            summaryFailures[k] = nil
        } catch is CancellationError {
        } catch {
            if Task.isCancelled { return }
            summaryFailures[k, default: 0] += 1
            summaryError = "\(DayLogView.dayLabel(day)) 요약: \(error.localizedDescription)"
        }
    }

    @available(iOS 26.0, *)
    private static func transcribe(_ c: DayChunk, store: DayLogStore, engine: DayASREngine, context: String,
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

        let words: [TimedWord]
        let engineName: String
        switch engine {
        case .tinyasr:
            onProgress(0.3, "음성 인식 모델 확인")
            try await DayASRModels.ensure { p in onProgress(0.3 + 0.04 * p, "음성 인식 모델 내려받기 \(Int(p * 100))%") }
            try Task.checkCancellation()
            words = try await DayASR.shared.transcribe(url: url, duration: duration, context: context) { p in onProgress(0.34 + 0.63 * p, "받아쓰기") }
            engineName = DayASRLogic.engineName
        case .apple:
            onProgress(0.3, "한국어 음성 모델 확인")
            try await SpeechEngine.installAssets()
            try Task.checkCancellation()
            words = try await SpeechEngine.transcribe(url: url, duration: duration) { p in onProgress(0.32 + 0.65 * p, "받아쓰기") }
            engineName = SpeechEngine.engineName
        }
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

        var t = DayTranscript(chunkID: c.id, engine: "\(engineName)+\(DiarizerEngine.engineName)",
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
