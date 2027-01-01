#if os(iOS)
import Foundation
import UserNotifications
import EventKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 하루 기록 요약 — 애플 기기 안 모델(Foundation Models)만 쓴다. 애플 서버 모델(PCC)·말글 서버·외부 API 없음.
/// 기기 모델은 한 번에 4,096토큰(입력+출력)까지라 긴 대화는 나눠 정리한 뒤 정리끼리 다시 합친다.
enum DaySummarizer {
    enum Status: Equatable {
        case ready
        case unavailable(String)
        var reason: String? { if case .unavailable(let r) = self { return r }; return nil }
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return DayModel.status }
        #endif
        return .unavailable("요약은 iOS 26 이상과 애플 인텔리전스가 켜진 기기에서 만들어요. 지금은 대본과 타임라인만 보여 줘요.")
    }

    /// 대화 하나 정리
    static func summarize(_ c: DayConversation, day: Date) async throws -> DayConvDraft {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return try await DayModel.draft(lines: c.lines, day: day, depth: 0) }
        #endif
        throw DaySummaryError.unavailable
    }

    /// 하루 전체 개요 (2~3문장)
    static func overview(_ convs: [DayConvSummary], day: Date) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return try await DayModel.overview(lines: DaySummaryLogic.digestLines(convs), day: day, depth: 0) }
        #endif
        throw DaySummaryError.unavailable
    }
}

enum DaySummaryError: LocalizedError {
    case unavailable
    /// 안전 필터 등으로 이 대화는 요약하지 않음 (다시 시도해도 같은 결과)
    case skipped(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "기기 안 모델을 쓸 수 없어요"
        case .skipped(let s): return s
        }
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct DayConvOut {
    @Guide(description: "대화 주제. 12자 이내의 짧은 명사구. 예: 예산 조정, 점심 메뉴, 주말 계획")
    var topic: String
    @Guide(description: "대화 내용 요약. 한 항목에 한 문장, 핵심만.", .maximumCount(3))
    var summary: [String]
    @Guide(description: "대화에서 실제로 정한 것. 정한 게 없으면 빈 목록.", .maximumCount(5))
    var decisions: [String]
    @Guide(description: "누군가 하기로 한 일. 대본에 나온 것만. 없으면 빈 목록.", .maximumCount(5))
    var todos: [DayTodoOut]
    @Guide(description: "날짜나 시각이 정해진 약속·일정. 없으면 빈 목록.", .maximumCount(3))
    var appointments: [DayApptOut]
    @Guide(description: "기억해 둘 만한 한 문장을 대본에서 그대로 옮김. 없으면 빈 문자열.")
    var quote: String
}

@available(iOS 26.0, *)
@Generable
struct DayTodoOut {
    @Guide(description: "할 일. 누가 무엇을 하는지 짧게. 예: 김OO 예산표 정리")
    var text: String
    @Guide(description: "기한. yyyy-MM-dd 형식. 기한을 모르면 빈 문자열.")
    var due: String
}

@available(iOS 26.0, *)
@Generable
struct DayApptOut {
    @Guide(description: "약속 이름. 예: 예산 회의, 저녁 약속")
    var title: String
    @Guide(description: "yyyy-MM-dd HH:mm 형식. 시각을 모르면 yyyy-MM-dd, 날짜도 모르면 빈 문자열.")
    var when: String
    @Guide(description: "장소. 없으면 빈 문자열.")
    var place: String
}

@available(iOS 26.0, *)
@Generable
struct DayOverviewOut {
    @Guide(description: "하루 전체를 2~3문장으로. 누구와 무엇을 했는지 중심.")
    var overview: String
}

@available(iOS 26.0, *)
enum DayModel {
    static let instructions = """
    너는 사용자의 하루 녹음 대본을 정리하는 비서다. 대본은 자동 받아쓰기라 틀린 글자가 있을 수 있다.
    대본에 실제로 나온 내용만 쓰고 추측하거나 지어내지 마라. '나'는 이 기록의 주인이다.
    한국어로 짧고 분명하게 쓴다. 한자는 절대 쓰지 마라.
    날짜는 대본 날짜를 기준으로 계산한다. 예: 대본 날짜가 월요일이면 '목요일'은 그 주 목요일.
    """

    static var status: DaySummarizer.Status {
        let m = SystemLanguageModel.default
        switch m.availability {
        case .available:
            let ko = m.supportedLanguages.contains { $0.languageCode?.identifier == "ko" }
            return ko ? .ready : .unavailable("기기 안 모델이 아직 한국어를 지원하지 않아요. 대본과 타임라인만 보여 줘요.")
        case .unavailable(let r):
            switch r {
            case .deviceNotEligible: return .unavailable("이 기기는 애플 인텔리전스를 지원하지 않아 요약 없이 대본만 보여 줘요.")
            case .appleIntelligenceNotEnabled: return .unavailable("설정 > Apple Intelligence 및 Siri에서 켜면 요약을 만들어요.")
            case .modelNotReady: return .unavailable("애플 인텔리전스 모델을 내려받는 중이에요. 준비되면 요약을 만들어요.")
            @unknown default: return .unavailable("지금은 기기 안 모델을 쓸 수 없어요.")
            }
        }
    }

    private static let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 700)

    private static func session() -> LanguageModelSession {
        LanguageModelSession(model: .default, instructions: instructions)
    }

    /// 대화 정리 — 길면 나눠 정리 후 합침. 한도를 넘었다는 오류가 나면 반으로 나눠 다시
    static func draft(lines: [String], day: Date, depth: Int) async throws -> DayConvDraft {
        try Task.checkCancellation()
        let pieces = DaySummaryLogic.pack(lines)
        if pieces.count <= 1 {
            do { return try await run(lines, day: day, notes: false) }
            catch let e as LanguageModelSession.GenerationError {
                guard case .exceededContextWindowSize = e, lines.count > 1, depth < 4 else { throw map(e) }
                let half = lines.count / 2
                let a = try await draft(lines: Array(lines[..<half]), day: day, depth: depth + 1)
                let b = try await draft(lines: Array(lines[half...]), day: day, depth: depth + 1)
                return try await merge([a, b], day: day, depth: depth + 1)
            }
        }
        var parts: [DayConvDraft] = []
        for p in pieces { parts.append(try await draft(lines: p, day: day, depth: depth + 1)) }
        return try await merge(parts, day: day, depth: depth + 1)
    }

    /// 부분 정리들을 하나로 (메모가 또 길면 묶음별로 합친 뒤 다시 합침)
    private static func merge(_ parts: [DayConvDraft], day: Date, depth: Int) async throws -> DayConvDraft {
        if parts.count == 1 { return parts[0] }
        let notes = DaySummaryLogic.noteLines(parts)
        let groups = DaySummaryLogic.pack(notes)
        if groups.count <= 1 || depth > 6 {
            do { return try await run(Array(groups.first ?? notes), day: day, notes: true) }
            catch let e as LanguageModelSession.GenerationError { throw map(e) }
        }
        // 부분 정리를 절반씩 합침
        let half = parts.count / 2
        let a = try await merge(Array(parts[..<half]), day: day, depth: depth + 1)
        let b = try await merge(Array(parts[half...]), day: day, depth: depth + 1)
        return try await merge([a, b], day: day, depth: depth + 1)
    }

    private static func run(_ lines: [String], day: Date, notes: Bool) async throws -> DayConvDraft {
        try Task.checkCancellation()
        let head = notes
            ? "아래는 한 대화를 여러 부분으로 나눠 정리한 메모다. 하나의 정리로 합쳐라. 같은 내용은 한 번만 쓴다."
            : "아래 대화를 정리해라."
        let prompt = "대본 날짜: \(DaySummaryLogic.dayContext(day))\n\(head)\n\n" + lines.joined(separator: "\n")
        let r = try await session().respond(to: prompt, generating: DayConvOut.self, options: options)
        let o = r.content
        return DayConvDraft(topic: o.topic, summary: o.summary, decisions: o.decisions,
                            todos: o.todos.map { (text: $0.text, due: $0.due) },
                            appointments: o.appointments.map { (title: $0.title, when: $0.when, place: $0.place) },
                            quote: o.quote)
    }

    static func overview(lines: [String], day: Date, depth: Int) async throws -> String {
        try Task.checkCancellation()
        guard !lines.isEmpty else { return "" }
        let groups = DaySummaryLogic.pack(lines)
        if groups.count > 1 && depth < 4 {
            // 대화가 많으면 묶음별 개요 → 개요들의 개요
            var parts: [String] = []
            for g in groups { parts.append(try await overview(lines: g, day: day, depth: depth + 1)) }
            return try await overview(lines: parts.map { "- \($0)" }, day: day, depth: depth + 1)
        }
        let prompt = "대본 날짜: \(DaySummaryLogic.dayContext(day))\n아래는 그날 대화별 요약이다. 하루 전체를 2~3문장으로 정리해라.\n\n"
            + (groups.first ?? lines).joined(separator: "\n")
        do {
            let r = try await session().respond(to: prompt, generating: DayOverviewOut.self, options: options)
            return DaySummaryLogic.clean(r.content.overview)
        } catch let e as LanguageModelSession.GenerationError { throw map(e) }
    }

    /// 모델 오류 → 사용자 문구. 같은 대본이면 다시 해도 안 되는 것은 skipped
    private static func map(_ e: LanguageModelSession.GenerationError) -> Error {
        switch e {
        case .guardrailViolation: return DaySummaryError.skipped("애플 안전 필터 때문에 이 대화는 요약하지 않았어요")
        case .unsupportedLanguageOrLocale: return DaySummaryError.skipped("모델이 이 대화의 언어를 지원하지 않아요")
        case .exceededContextWindowSize: return DaySummaryError.skipped("대화가 너무 길어 요약하지 못했어요")
        case .decodingFailure: return DaySummaryError.skipped("요약 형식을 만들지 못했어요")
        default: return e
        }
    }
}
#endif

// MARK: - 하루 요약 알림 (기기 안 로컬 알림)

@MainActor
enum DaySummaryNotifier {
    static let id = "daylog-summary"

    /// 요약 상태가 바뀌거나 앱이 깨어날 때마다 호출 — 다음 알림을 다시 맞춤
    static func sync(now: Date = .now) {
        let store = DayLogStore.shared
        let s = store.settings.summary
        let actions = DaySummaryLogic.notifyPlan(now: now, settings: s) { k in
            let sum = store.summaryDay(k)
            let hasData = DaySummaryLogic.date(fromKey: k).map { store.hasSpeech(on: $0) } ?? false
            return DayNotifyState(hasData: hasData, ready: sum?.ready ?? false,
                                  notified: (sum?.readyNotifyAt).map { $0 <= now } ?? false)
        }
        for a in actions {
            switch a {
            case .cancel:
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            case .postNow(let k):
                post(day: k, ready: true, at: nil, now: now)
                store.setReadyNotified(k, at: now)
            case .schedule(let at, let k, let ready):
                post(day: k, ready: ready, at: at, now: now)
                // '준비됨'을 예약하면 그 시각이 지나면 알린 것으로 봄. '준비 중' 예약은 표시하지 않음
                store.setReadyNotified(k, at: ready ? at : nil)
            }
        }
    }

    private static func post(day k: String, ready: Bool, at: Date?, now: Date) {
        let store = DayLogStore.shared
        let s = store.settings.summary
        let fire = at ?? now
        let cal = Calendar.current
        var label = "어제"
        if let d = DaySummaryLogic.date(fromKey: k) {
            if cal.isDate(d, inSameDayAs: fire) { label = "오늘" }
            else if let y = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: fire)), !cal.isDate(d, inSameDayAs: y) {
                label = DayLogView.dayLabel(d)
            }
        }
        let content = UNMutableNotificationContent()
        if ready {
            content.title = "\(label) 하루 요약이 준비됐어요"
            let overview = store.summaryDay(k)?.digest?.overview ?? ""
            content.body = s.preview && !overview.isEmpty ? String(overview.prefix(90)) : "눌러서 확인해요."
        } else {
            content.title = "\(label) 요약 준비 중"
            content.body = "충전기를 꽂으면 만들어요."
        }
        content.sound = .default
        content.threadIdentifier = "daylog-summary"
        content.userInfo = ["route": "daylog", "day": k]
        var trigger: UNNotificationTrigger?
        if let at {
            trigger = UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in }
    }
}

// MARK: - 미리 알림 추가 (누른 항목만)

enum DayReminders {
    enum Failure: LocalizedError {
        case denied, noList
        var errorDescription: String? {
            switch self {
            case .denied: return "미리 알림 권한이 꺼져 있어요. 설정 > 말글 > 미리 알림에서 켜 주세요."
            case .noList: return "미리 알림 목록이 없어요. 미리 알림 앱에서 목록을 만들어 주세요."
            }
        }
    }

    static func add(_ t: DayTodo, note: String) async throws {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else { throw Failure.denied }
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noList }
        let r = EKReminder(eventStore: store)
        r.title = t.text
        r.calendar = list
        r.notes = note
        if let due = DaySummaryLogic.parseWhen(t.due) {
            var comps = Calendar.current.dateComponents([.year, .month, .day], from: due.date)
            if due.hasTime { comps.hour = Calendar.current.component(.hour, from: due.date); comps.minute = Calendar.current.component(.minute, from: due.date) }
            r.dueDateComponents = comps
        }
        try store.save(r, commit: true)
    }
}
#endif
