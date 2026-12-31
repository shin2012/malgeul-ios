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

    var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }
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
    private static var indexFile: URL { root.appending(path: "index.json") }
    private static var settingsFile: URL { root.appending(path: "settings.json") }

    private struct Index: Codable { var chunks: [DayChunk]; var events: [DayEvent] }

    private init() {
        settings = (try? Data(contentsOf: Self.settingsFile)).flatMap { try? JSONDecoder().decode(DayLogSettings.self, from: $0) } ?? DayLogSettings()
        load()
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
            guard fm.fileExists(atPath: u.path) else { return nil }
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
        chunks.remove(at: i)
        save()
    }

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
    var totalBytes: Int64 { chunks.reduce(0) { $0 + $1.bytes } }

    // MARK: 보관

    func applyRetention(now: Date = .now) {
        let items = chunks.filter { $0.endedAt != nil }.map {
            RetentionItem(id: $0.id, processedAt: $0.processedAt, bytes: $0.bytes, highlighted: $0.highlighted, startedAt: $0.startedAt)
        }
        let plan = RetentionPolicy.plan(items, settings: settings.retention, now: now)
        for id in plan.delete { remove(id) }
        overCapWarning = plan.overCapUnprocessed
    }

    /// 하루 기록 전체 삭제 (이 기능의 데이터만 — 회의 녹음은 건드리지 않음). 설정은 유지.
    func deleteAll(except activeID: String?) {
        for c in chunks where c.id != activeID { try? FileManager.default.removeItem(at: url(for: c)) }
        chunks.removeAll { $0.id != activeID }
        events.removeAll()
        save()
    }
}
