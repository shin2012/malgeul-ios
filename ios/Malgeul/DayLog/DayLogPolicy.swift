import Foundation

// 하루 기록의 판단 규칙 (UI·오디오와 분리된 순수 로직 — 리눅스에서도 시험: DayLogTests/run.sh)
// 회의 녹음과 데이터를 공유하지 않는다.

// MARK: - 녹음 시간 (요일별 여러 구간)

struct DayWindow: Codable, Equatable, Hashable {
    /// 0시부터 분 (0...1440). end <= start 면 다음 날로 넘어가는 구간(예: 22:00~02:00)
    var start: Int
    var end: Int

    static func hm(_ h1: Int, _ m1: Int, _ h2: Int, _ m2: Int) -> DayWindow { .init(start: h1 * 60 + m1, end: h2 * 60 + m2) }
    var label: String { "\(Self.fmt(start))~\(Self.fmt(end))" }
    static func fmt(_ m: Int) -> String { String(format: "%02d:%02d", (m / 60) % 24 + (m == 1440 ? 24 : 0), m % 60) }
}

struct DaySchedule: Codable, Equatable {
    /// 요일(Calendar 기준 1=일 … 7=토) → 구간
    var days: [Int: [DayWindow]]

    /// 기본: 평일 08:00~20:00, 주말 끔
    static let standard = DaySchedule(days: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, [DayWindow.hm(8, 0, 20, 0)]) }))

    /// 지금 녹음 시간인가
    func isActive(at date: Date, calendar: Calendar = .current) -> Bool { currentEnd(at: date, calendar: calendar) != nil }

    /// 지금 구간이 끝나는 시각 (구간 밖이면 nil)
    func currentEnd(at date: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: date)
        // 오늘 시작한 구간, 어제 시작해 자정을 넘긴 구간 모두 확인
        for dayOffset in [0, -1] {
            guard let base = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let wd = calendar.component(.weekday, from: base)
            for w in days[wd] ?? [] {
                let s = base.addingTimeInterval(TimeInterval(w.start * 60))
                let len = w.end > w.start ? w.end - w.start : w.end + 1440 - w.start
                let e = s.addingTimeInterval(TimeInterval(len * 60))
                if date >= s && date < e { return e }
            }
        }
        return nil
    }

    /// 다음 구간 시작 시각 (8일 안에 없으면 nil)
    func nextStart(after date: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: date)
        var best: Date?
        for dayOffset in 0...7 {
            guard let base = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let wd = calendar.component(.weekday, from: base)
            for w in days[wd] ?? [] {
                let s = base.addingTimeInterval(TimeInterval(w.start * 60))
                if s > date, best == nil || s < best! { best = s }
            }
            if best != nil { return best }
        }
        return best
    }

    var isEmpty: Bool { days.values.allSatisfy(\.isEmpty) }
}

// MARK: - 무거운 작업 조건

enum ProcessingCondition: String, Codable, CaseIterable, Identifiable {
    case chargingOnly, chargingOrBattery, always
    var id: String { rawValue }
    var label: String {
        switch self {
        case .chargingOnly: "충전 중일 때만"
        case .chargingOrBattery: "충전 중 또는 배터리 충분할 때"
        case .always: "항상"
        }
    }
}

struct GateInputs: Equatable {
    var charging: Bool
    var battery: Double        // 0...1, 모르면 -1
    var lowPower: Bool
    var hot: Bool              // thermalState serious 이상
}

enum GateDecision: Equatable {
    case allowed
    case blocked(String)
    var allowed: Bool { self == .allowed }
}

struct GateSettings: Codable, Equatable {
    var condition: ProcessingCondition = .chargingOnly
    var minBattery: Double = 0.4
    var stopWhenHot = true
    var stopOnLowPower = true

    func decide(_ i: GateInputs) -> GateDecision {
        if stopWhenHot && i.hot { return .blocked("기기가 뜨거워 쉬는 중이에요") }
        if stopOnLowPower && i.lowPower && !i.charging { return .blocked("저전력 모드라 쉬는 중이에요") }
        switch condition {
        case .always: return .allowed
        case .chargingOnly: return i.charging ? .allowed : .blocked("충전기를 꽂으면 시작해요")
        case .chargingOrBattery:
            if i.charging { return .allowed }
            if i.battery >= minBattery { return .allowed }
            return .blocked("배터리가 \(Int(minBattery * 100))% 아래라 충전기를 꽂으면 시작해요")
        }
    }
}

// MARK: - 자동 쉬기 (센서)

enum PauseReason: String, Codable, CaseIterable {
    case manual, sleep, driving, quiet, call, meeting, schedule
    var label: String {
        switch self {
        case .manual: "직접 쉼"
        case .sleep: "잠"
        case .driving: "운전"
        case .quiet: "조용함"
        case .call: "통화"
        case .meeting: "회의 녹음 중"
        case .schedule: "녹음 시간 아님"
        }
    }
}

struct SensorSettings: Codable, Equatable {
    var sleep = true
    var sleepWindow = DayWindow.hm(0, 0, 7, 0)
    var sleepStillMinutes = 30
    var driving = true
    var drivingQuietSeconds = 60
    var media = true
    var quiet = true
    var quietMinutes = 20
}

struct SensorSnapshot: Equatable {
    var now: Date
    var charging: Bool
    /// 움직임 없음이 시작된 시각 (움직이는 중이면 nil)
    var stillSince: Date?
    var automotive: Bool
    /// 마지막으로 말소리가 들린 시각
    var lastSpeech: Date
    var inCall: Bool
    var meetingRecording: Bool
}

enum SensorVerdict: Equatable {
    case record
    case pause(PauseReason)
}

enum SensorPolicy {
    /// 우선순위: 회의 녹음 > 통화 > 잠 > 운전 > 조용함
    static func evaluate(_ s: SensorSnapshot, settings: SensorSettings, calendar: Calendar = .current) -> SensorVerdict {
        if s.meetingRecording { return .pause(.meeting) }
        if s.inCall { return .pause(.call) }
        let sinceSpeech = s.now.timeIntervalSince(s.lastSpeech)
        if settings.sleep, s.charging, let still = s.stillSince,
           s.now.timeIntervalSince(still) >= TimeInterval(settings.sleepStillMinutes * 60),
           DaySchedule(days: Dictionary(uniqueKeysWithValues: (1...7).map { ($0, [settings.sleepWindow]) }))
            .isActive(at: s.now, calendar: calendar) {
            return .pause(.sleep)
        }
        if settings.driving, s.automotive, sinceSpeech >= TimeInterval(settings.drivingQuietSeconds) {
            return .pause(.driving)
        }
        if settings.quiet, sinceSpeech >= TimeInterval(settings.quietMinutes * 60) {
            return .pause(.quiet)
        }
        return .record
    }
}

/// 음량(dB, -160~0)을 0.1초마다 받아 말소리 여부를 판단. 주변 소음 바닥을 천천히 따라가고, 바닥보다 확실히 큰 소리가 이어지면 말소리.
struct SpeechDetector {
    var floor: Float = -50
    var margin: Float = 12
    var needRun: Int = 15          // 0.1초 × 15 = 1.5초 이어지면 말소리
    private(set) var run = 0
    private(set) var speaking = false

    /// 이번 표본에서 말소리가 확인되면 true
    mutating func feed(_ db: Float) -> Bool {
        let d = max(-90, db)
        // 바닥: 조용해지면 빨리 내려가고, 커지면 아주 천천히 올라감 (말소리가 바닥을 끌어올리지 않게)
        if d < floor { floor += (d - floor) * 0.2 } else { floor += (d - floor) * 0.002 }
        if d > floor + margin && d > -55 { run += 1 } else { run = max(0, run - 2) }
        speaking = run >= needRun
        return speaking
    }
}

// MARK: - 보관

struct RetentionSettings: Codable, Equatable {
    /// 처리 후 원본 보관 일수 (0 = 처리 후 바로 삭제, nil = 계속)
    var audioDays: Int? = 3
    /// 중요 표시가 걸친 조각 보관 일수 (nil = 계속)
    var highlightDays: Int? = 30
    /// 저장 공간 상한 (바이트)
    var capBytes: Int64 = 5 * 1_073_741_824

    static let audioChoices: [Int?] = [0, 1, 3, 7, 30, nil]
    static let highlightChoices: [Int?] = [7, 30, 90, nil]
    static let capChoices: [Int64] = [1, 2, 5, 10, 20].map { Int64($0) * 1_073_741_824 }
    static func daysLabel(_ d: Int?, zero: String = "처리 후 바로 삭제") -> String {
        guard let d else { return "계속 보관" }
        return d == 0 ? zero : "\(d)일"
    }
}

struct RetentionItem: Equatable {
    var id: String
    var processedAt: Date?     // nil = 아직 처리 전 (절대 지우지 않음)
    var bytes: Int64
    var highlighted: Bool
    var startedAt: Date
}

struct RetentionResult: Equatable {
    var delete: [String]
    /// 처리 전 조각만으로 상한을 넘음
    var overCapUnprocessed: Bool
}

enum RetentionPolicy {
    static func plan(_ items: [RetentionItem], settings: RetentionSettings, now: Date) -> RetentionResult {
        var del = Set<String>()
        for it in items {
            guard let p = it.processedAt else { continue }
            let limit = it.highlighted ? settings.highlightDays : settings.audioDays
            guard let days = limit else { continue }
            if now.timeIntervalSince(p) >= TimeInterval(days) * 86_400 { del.insert(it.id) }
        }
        // 상한: 남는 것 중 처리 끝난 오래된 것부터 (중요 표시는 맨 나중)
        var total = items.filter { !del.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        if total > settings.capBytes {
            let candidates = items.filter { !del.contains($0.id) && $0.processedAt != nil }
                .sorted { ($0.highlighted ? 1 : 0, $0.startedAt) < ($1.highlighted ? 1 : 0, $1.startedAt) }
            for c in candidates where total > settings.capBytes {
                del.insert(c.id)
                total -= c.bytes
            }
        }
        return RetentionResult(delete: items.map(\.id).filter { del.contains($0) }, overCapUnprocessed: total > settings.capBytes)
    }
}

// MARK: - 일정 밖 동작

enum OffScheduleMode: String, Codable, CaseIterable, Identifiable {
    case stop, standby
    var id: String { rawValue }
    var label: String {
        switch self {
        case .stop: "완전히 끄기 (시작 시각에 알림)"
        case .standby: "쉬면서 대기 (자동으로 다시 시작, 배터리 조금 사용)"
        }
    }
}
