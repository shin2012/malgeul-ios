import Foundation

/// 하루 기록 조각 (30분 단위 파일)
struct DayChunk: Codable, Identifiable, Equatable {
    var id: String              // 파일 이름
    var startedAt: Date
    var endedAt: Date?          // nil = 녹음 중
    var bytes: Int64 = 0
    /// 말소리가 들린 시간(초) — 녹음 중 음량으로 계산
    var speechSeconds: Double = 0
    var processedAt: Date?
    var highlighted = false
    /// 보관 기간이 지나 원본 소리를 지움 (대본은 남음)
    var audioGone: Bool?

    var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }
    var hasAudio: Bool { audioGone != true }
}

/// 타임라인 표시 (시작·멈춤·쉬기·중요 표시 등)
struct DayEvent: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case start, stop, pause, resume, mediaOn, mediaOff, highlight, interrupted, failed }
    var id = UUID()
    var at: Date
    var kind: Kind
    var reason: PauseReason?
    var note: String?
}

struct DayLogSettings: Codable, Equatable {
    var enabled = false
    var schedule = DaySchedule.standard
    var offSchedule = OffScheduleMode.stop
    var chunkMinutes = 30
    var bitrate = 32_000
    var gate = GateSettings()
    var sensors = SensorSettings()
    var retention = RetentionSettings()
    var startReminder = true
    var summary = DaySummarySettings()
    var asrEngine = DayASREngine.tinyasr

    init() {}

    /// 새 칸이 없는 예전 설정 파일도 읽음 (없는 칸은 기본값) — 못 읽으면 기록이 꺼진 기본값으로 돌아가 버림
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DayLogSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        schedule = try c.decodeIfPresent(DaySchedule.self, forKey: .schedule) ?? d.schedule
        offSchedule = try c.decodeIfPresent(OffScheduleMode.self, forKey: .offSchedule) ?? d.offSchedule
        chunkMinutes = try c.decodeIfPresent(Int.self, forKey: .chunkMinutes) ?? d.chunkMinutes
        bitrate = try c.decodeIfPresent(Int.self, forKey: .bitrate) ?? d.bitrate
        gate = try c.decodeIfPresent(GateSettings.self, forKey: .gate) ?? d.gate
        sensors = try c.decodeIfPresent(SensorSettings.self, forKey: .sensors) ?? d.sensors
        retention = try c.decodeIfPresent(RetentionSettings.self, forKey: .retention) ?? d.retention
        startReminder = try c.decodeIfPresent(Bool.self, forKey: .startReminder) ?? d.startReminder
        summary = try c.decodeIfPresent(DaySummarySettings.self, forKey: .summary) ?? d.summary
        asrEngine = (try? c.decodeIfPresent(DayASREngine.self, forKey: .asrEngine)) ?? d.asrEngine
    }
}

/// 하루 기록 저장소. 회의 녹음(RecordingStore·MeetingStore)과 완전히 분리된 폴더·파일만 쓴다.
/// 위치: Application Support/DayLog/ — 아이클라우드·기기 백업에서 제외, 파일 앱에 보이지 않음.
@MainActor
final class DayLogStore: ObservableObject {
    static let shared = DayLogStore()

    @Published private(set) var chunks: [DayChunk] = []
    @Published private(set) var events: [DayEvent] = []
    @Published var settings: DayLogSettings { didSet { if settings != oldValue { saveSettings() } } }
    @Published private(set) var overCapWarning = false
    /// 받아쓰기 결과 (조각 id → 대본). 처음 필요할 때 읽음
    @Published private(set) var transcripts: [String: DayTranscript] = [:]
    /// 이름 붙인 사람 (하루 기록 전용 — 회의 노트의 목소리 자료와 공유하지 않음)
    @Published private(set) var people: [DayPerson] = []
    /// 하루 요약 (날 열쇠 yyyy-MM-dd → 요약)
    @Published private(set) var summaries: [String: DaySummaryDay] = [:]

    nonisolated static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var d = base.appending(path: "DayLog", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        // 아이클라우드 백업 제외 (매번 확인 — 복원·이전 뒤에도 유지)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? d.setResourceValues(v)
        return d
    }
    nonisolated static var audioDir: URL {
        let a = root.appending(path: "audio", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: a, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return a
    }
    nonisolated static var textDir: URL {
        let a = root.appending(path: "text", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: a, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return a
    }
    nonisolated static var summaryDir: URL {
        let a = root.appending(path: "summary", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: a, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return a
    }
    private static var peopleFile: URL { root.appending(path: "people.json") }
    private static var indexFile: URL { root.appending(path: "index.json") }
    private static var settingsFile: URL { root.appending(path: "settings.json") }

    private struct Index: Codable { var chunks: [DayChunk]; var events: [DayEvent] }

    private init() {
        settings = (try? Data(contentsOf: Self.settingsFile)).flatMap { try? JSONDecoder().decode(DayLogSettings.self, from: $0) } ?? DayLogSettings()
        people = (try? Data(contentsOf: Self.peopleFile)).flatMap { try? JSONDecoder().decode([DayPerson].self, from: $0) } ?? []
        load()
        loadTranscripts()
        loadSummaries()
    }

    func url(for c: DayChunk) -> URL { Self.audioDir.appending(path: c.id) }

    private func load() {
        let idx = (try? Data(contentsOf: Self.indexFile)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        var list = idx?.chunks ?? []
        events = idx?.events ?? []
        // 비정상 종료로 '녹음 중'으로 남은 조각 마무리, 파일이 없는 항목 정리
        let fm = FileManager.default
        list = list.compactMap { c in
            var c = c
            let u = Self.audioDir.appending(path: c.id)
            guard fm.fileExists(atPath: u.path) else {
                // 소리는 지워졌어도 대본이 있으면 남김
                guard c.processedAt != nil, fm.fileExists(atPath: Self.textURL(c.id).path) else { return nil }
                c.audioGone = true
                c.bytes = 0
                return c
            }
            if c.endedAt == nil {
                c.endedAt = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? c.startedAt
            }
            c.bytes = (try? fm.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value ?? c.bytes
            return c
        }
        // 쉬는 동안 쓰던 임시 파일(.discard-*)은 버림
        for f in (try? fm.contentsOfDirectory(atPath: Self.audioDir.path)) ?? [] where f.hasPrefix(".discard-") {
            try? fm.removeItem(at: Self.audioDir.appending(path: f))
        }
        chunks = list.sorted { $0.startedAt < $1.startedAt }
        save()
    }

    func save() {
        let idx = Index(chunks: chunks, events: Array(events.suffix(5000)))
        if let d = try? JSONEncoder().encode(idx) {
            try? d.write(to: Self.indexFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private func saveSettings() {
        if let d = try? JSONEncoder().encode(settings) {
            try? d.write(to: Self.settingsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    // MARK: 조각

    func begin(_ c: DayChunk) { chunks.append(c); save() }

    func finish(id: String, endedAt: Date, speechSeconds: Double) {
        guard let i = chunks.firstIndex(where: { $0.id == id }) else { return }
        chunks[i].endedAt = endedAt
        chunks[i].speechSeconds = speechSeconds
        chunks[i].bytes = (try? FileManager.default.attributesOfItem(atPath: url(for: chunks[i]).path)[.size] as? NSNumber)?.int64Value ?? 0
        save()
    }

    func updateSpeech(id: String, speechSeconds: Double) {
        guard let i = chunks.firstIndex(where: { $0.id == id }) else { return }
        chunks[i].speechSeconds = speechSeconds
    }

    func markProcessed(_ id: String) {
        guard let i = chunks.firstIndex(where: { $0.id == id }) else { return }
        chunks[i].processedAt = .now
        save()
    }

    func remove(_ id: String) {
        guard let i = chunks.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: url(for: chunks[i]))
        try? FileManager.default.removeItem(at: Self.textURL(id))
        transcripts[id] = nil
        chunks.remove(at: i)
        save()
    }

    /// 보관 기간이 지난 원본 소리만 지움 (대본·타임라인은 남김). 받아쓰기 전 조각은 지우지 않음
    func removeAudio(_ id: String) {
        guard let i = chunks.firstIndex(where: { $0.id == id }), chunks[i].processedAt != nil else { return }
        try? FileManager.default.removeItem(at: url(for: chunks[i]))
        if transcripts[id] == nil { chunks.remove(at: i) } else { chunks[i].audioGone = true; chunks[i].bytes = 0 }
        save()
    }

    // MARK: 대본

    nonisolated static func textURL(_ id: String) -> URL { textDir.appending(path: id + ".json") }

    private func loadTranscripts() {
        var out: [String: DayTranscript] = [:]
        let dec = JSONDecoder()
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.textDir.path)) ?? [] where f.hasSuffix(".json") {
            if let d = try? Data(contentsOf: Self.textDir.appending(path: f)), let t = try? dec.decode(DayTranscript.self, from: d) {
                out[t.chunkID] = t
            }
        }
        transcripts = out
    }

    func transcript(_ id: String) -> DayTranscript? { transcripts[id] }

    func saveTranscript(_ t: DayTranscript) {
        transcripts[t.chunkID] = t
        if let d = try? JSONEncoder().encode(t) {
            try? d.write(to: Self.textURL(t.chunkID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private func savePeople() {
        if let d = try? JSONEncoder().encode(people) {
            try? d.write(to: Self.peopleFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// 대본의 화자에 이름 붙이기 → 그 목소리를 저장하고 다른 조각의 추정 이름을 다시 계산
    func assign(chunk id: String, label: String, name: String, isMe: Bool) {
        guard let t = transcripts[id] else { return }
        let (nt, np) = DayTranscriptLogic.assign(t, label: label, name: name, isMe: isMe, people: people)
        people = np
        savePeople()
        saveTranscript(nt)
        refreshAllEstimates(except: id)
    }

    /// 이름 지우기 (그 라벨만 — 사람 목록의 목소리는 유지)
    func unassign(chunk id: String, label: String) {
        guard var t = transcripts[id] else { return }
        t.names[label] = nil
        t.estimated.removeAll { $0 == label }
        saveTranscript(DayTranscriptLogic.refreshEstimates(t, people: people))
    }

    func deletePerson(_ p: DayPerson) {
        people.removeAll { $0.id == p.id }
        savePeople()
        refreshAllEstimates(except: nil)
    }

    func setMe(_ p: DayPerson) {
        for i in people.indices { people[i].isMe = people[i].id == p.id }
        savePeople()
    }

    private func refreshAllEstimates(except: String?) {
        for (id, t) in transcripts where id != except && !t.embeddings.isEmpty {
            let r = DayTranscriptLogic.refreshEstimates(t, people: people)
            if r != t { saveTranscript(r) }
        }
    }

    func search(_ q: String) -> [DaySearchHit] {
        let order = Dictionary(uniqueKeysWithValues: chunks.map { ($0.id, $0.startedAt) })
        let list = transcripts.values.filter { order[$0.chunkID] != nil }.sorted { order[$0.chunkID]! > order[$1.chunkID]! }
        return DayTranscriptLogic.search(q, in: list)
    }

    func chunk(_ id: String) -> DayChunk? { chunks.first { $0.id == id } }

    // MARK: 요약

    private func loadSummaries() {
        var out: [String: DaySummaryDay] = [:]
        let dec = JSONDecoder()
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.summaryDir.path)) ?? [] where f.hasSuffix(".json") {
            if let d = try? Data(contentsOf: Self.summaryDir.appending(path: f)), let s = try? dec.decode(DaySummaryDay.self, from: d) {
                out[s.day] = s
            }
        }
        summaries = out
    }

    func summaryDay(_ key: String) -> DaySummaryDay? { summaries[key] }

    func saveSummaryDay(_ s: DaySummaryDay) {
        summaries[s.day] = s
        if let d = try? JSONEncoder().encode(s) {
            try? d.write(to: Self.summaryDir.appending(path: s.day + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// 요약 지우기 ('다시 만들기') — 할 일·약속의 '추가함' 표시는 잃음
    func clearSummary(_ key: String) {
        summaries[key] = nil
        try? FileManager.default.removeItem(at: Self.summaryDir.appending(path: key + ".json"))
    }

    func setReadyNotified(_ key: String, at: Date?) {
        guard var s = summaries[key] else { return }
        if s.readyNotifyAt == at { return }
        s.readyNotifyAt = at
        saveSummaryDay(s)
    }

    func markAdded(day key: String, todo id: String? = nil, appointment aid: String? = nil) {
        guard var s = summaries[key] else { return }
        for i in s.convs.indices {
            for j in s.convs[i].todos.indices where s.convs[i].todos[j].id == id { s.convs[i].todos[j].addedAt = .now }
            for j in s.convs[i].appointments.indices where s.convs[i].appointments[j].id == aid { s.convs[i].appointments[j].addedAt = .now }
        }
        saveSummaryDay(s)
    }

    /// 그날 조각을 다시 받아쓰게 대기열에 넣음 (소리가 남은 조각만). 새 대본이 나올 때까지 예전 대본은 보임
    @discardableResult
    func requeue(day: Date, onlyOtherEngine engine: String?) -> Int {
        var n = 0
        for i in chunks.indices where Calendar.current.isDate(chunks[i].startedAt, inSameDayAs: day)
            && chunks[i].hasAudio && chunks[i].processedAt != nil {
            if let engine, let t = transcripts[chunks[i].id], t.engine.hasPrefix(engine) || t.engine == "skip" { continue }
            chunks[i].processedAt = nil
            n += 1
        }
        if n > 0 { save() }
        return n
    }

    /// 그날 받아쓴 말이 있는지
    func hasSpeech(on day: Date) -> Bool {
        chunks(on: day).contains { transcripts[$0.id].map { $0.skipped == nil && !$0.lines.isEmpty } ?? false }
    }

    /// 그날의 대화 목록 (5분 넘게 말이 없으면 새 대화)
    func conversations(on day: Date) -> [DayConversation] {
        let list = chunks(on: day).filter { $0.processedAt != nil }.map { (id: $0.id, startedAt: $0.startedAt) }
        let me = Set(people.filter(\.isMe).map(\.name) + [DaySummaryLogic.me])
        return DaySummaryLogic.conversations(chunks: list, transcripts: transcripts, meNames: me)
    }

    #if DEBUG
    /// 화면 점검용 예시 (중립적인 가상 내용, 저장하지 않음)
    func seedDemo() {
        let cal = Calendar.current
        let base = cal.date(bySettingHour: 10, minute: 0, second: 0, of: .now) ?? .now
        let demo: [(String, [(String, String, Double)])] = [
            ("demo-1000.m4a", [("Speaker A", "오늘 오전에 자료 정리부터 같이 볼까요?", 12), ("Speaker B", "네, 표는 어제 거의 다 만들어 뒀어요.", 18),
                               ("Speaker A", "좋아요. 그럼 점심 전에 한 번 더 맞춰 보죠.", 25), ("Speaker B", "발표는 목요일 오후 두 시로 잡을게요.", 40)]),
            ("demo-1030.m4a", [("Speaker A", "아까 말한 자료 파일 이름 바꿔서 올려 주세요.", 60)]),
            ("demo-1100.m4a", []),
        ]
        chunks = []; transcripts = [:]
        people = [DayPerson(name: "나", isMe: true, samples: [[1, 0]])]
        for (i, d) in demo.enumerated() {
            let st = base.addingTimeInterval(Double(i) * 1800)
            chunks.append(DayChunk(id: d.0, startedAt: st, endedAt: st.addingTimeInterval(1800), bytes: 7_000_000,
                                   speechSeconds: d.1.isEmpty ? 0 : 420, processedAt: .now, highlighted: i == 0))
            let lines = d.1.map { DayLine(speaker: $0.0, text: $0.1, start: $0.2, end: $0.2 + 4) }
            transcripts[d.0] = DayTranscript(chunkID: d.0, engine: "demo", lines: lines,
                                             names: i == 0 ? ["Speaker A": "나", "Speaker B": "김OO"] : ["Speaker A": "나"],
                                             estimated: i == 0 ? ["Speaker B"] : ["Speaker A"], createdAt: .now,
                                             skipped: d.1.isEmpty ? "말소리 없음" : nil)
        }
        chunks.append(DayChunk(id: "demo-1130.m4a", startedAt: base.addingTimeInterval(5400), endedAt: base.addingTimeInterval(7200),
                               bytes: 7_000_000, speechSeconds: 300))
        let dk = DaySummaryLogic.key(base)
        let c0 = DayConvSummary(id: "demo-1000.m4a#0", signature: "demo", start: base.addingTimeInterval(12), end: base.addingTimeInterval(44),
                                speakers: ["나", "김OO"], firstRef: DayLineRef(chunkID: "demo-1000.m4a", line: 0), topic: "발표 자료 준비",
                                summary: ["오전에 자료 정리를 함께 보기로 함", "표는 어제 거의 완성됨", "점심 전에 한 번 더 맞춰 보기로 함"],
                                decisions: ["발표는 목요일 오후 두 시"],
                                todos: [DayTodo(id: "demo-t0", text: "점심 전 자료 다시 맞춰 보기", convID: "demo-1000.m4a#0")],
                                appointments: [DayAppointment(id: "demo-a0", title: "발표", when: "목요일 14:00", convID: "demo-1000.m4a#0")],
                                quote: "발표는 목요일 오후 두 시로 잡을게요.", createdAt: .now)
        let c1 = DayConvSummary(id: "demo-1030.m4a#0", signature: "demo", start: base.addingTimeInterval(1860), end: base.addingTimeInterval(1864),
                                speakers: ["나"], firstRef: DayLineRef(chunkID: "demo-1030.m4a", line: 0), topic: "파일 이름 정리",
                                summary: ["자료 파일 이름을 바꿔 올리기로 함"],
                                todos: [DayTodo(id: "demo-t1", text: "자료 파일 이름 바꿔 올리기", convID: "demo-1030.m4a#0", addedAt: .now)], createdAt: .now)
        // 화면 점검에서 '새 대화가 요약에 없음'이 뜨지 않게 실제 지문을 넣음
        let live = conversations(on: base)
        var demoConvs = [c0, c1]
        for i in demoConvs.indices { if let l = live.first(where: { $0.id == demoConvs[i].id }) { demoConvs[i].signature = l.signature } }
        summaries = [dk: DaySummaryDay(day: dk, convs: demoConvs,
                                       digest: DayDigest(overview: "오전에 김OO와 목요일 발표 자료를 맞춰 봤어요. 발표 시각을 정했고 자료 파일 정리가 남았어요.",
                                                         signature: DaySummaryLogic.digestSignature(live), createdAt: .now))]
        events = [DayEvent(at: base.addingTimeInterval(-60), kind: .start),
                  DayEvent(at: base.addingTimeInterval(4000), kind: .pause, reason: .quiet),
                  DayEvent(at: base.addingTimeInterval(4300), kind: .resume, reason: .quiet)]
    }
    #endif

    /// 중요 표시: 앞 3분 ~ 뒤 2분에 걸친 조각
    func highlight(at t: Date) {
        let from = t.addingTimeInterval(-180), to = t.addingTimeInterval(120)
        for i in chunks.indices where chunks[i].startedAt < to && (chunks[i].endedAt ?? .distantFuture) > from {
            chunks[i].highlighted = true
        }
        log(.highlight, at: t)
    }

    // MARK: 타임라인

    func log(_ kind: DayEvent.Kind, reason: PauseReason? = nil, note: String? = nil, at: Date = .now) {
        events.append(DayEvent(at: at, kind: kind, reason: reason, note: note))
        save()
    }

    func chunks(on day: Date, calendar: Calendar = .current) -> [DayChunk] {
        chunks.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
    }
    func events(on day: Date, calendar: Calendar = .current) -> [DayEvent] {
        events.filter { calendar.isDate($0.at, inSameDayAs: day) }
    }
    var days: [Date] {
        let cal = Calendar.current
        let s = Set(chunks.map { cal.startOfDay(for: $0.startedAt) } + events.map { cal.startOfDay(for: $0.at) })
        return s.sorted(by: >)
    }

    var pending: [DayChunk] { chunks.filter { $0.endedAt != nil && $0.processedAt == nil } }
    var totalBytes: Int64 { chunks.reduce(0) { $0 + ($1.hasAudio ? $1.bytes : 0) } }

    // MARK: 보관

    func applyRetention(now: Date = .now) {
        let items = chunks.filter { $0.endedAt != nil && $0.hasAudio }.map {
            RetentionItem(id: $0.id, processedAt: $0.processedAt, bytes: $0.bytes, highlighted: $0.highlighted, startedAt: $0.startedAt)
        }
        let plan = RetentionPolicy.plan(items, settings: settings.retention, now: now)
        for id in plan.delete { removeAudio(id) }
        overCapWarning = plan.overCapUnprocessed
    }

    /// 하루 기록 전체 삭제 (이 기능의 데이터만 — 회의 녹음은 건드리지 않음). 설정은 유지.
    func deleteAll(except activeID: String?) {
        for c in chunks where c.id != activeID { try? FileManager.default.removeItem(at: url(for: c)) }
        chunks.removeAll { $0.id != activeID }
        events.removeAll()
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.textDir.path)) ?? [] {
            try? FileManager.default.removeItem(at: Self.textDir.appending(path: f))
        }
        transcripts = [:]
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.summaryDir.path)) ?? [] {
            try? FileManager.default.removeItem(at: Self.summaryDir.appending(path: f))
        }
        summaries = [:]
        save()
    }
}
