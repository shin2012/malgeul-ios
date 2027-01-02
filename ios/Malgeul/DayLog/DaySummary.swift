import Foundation

// 하루 기록 요약 — 순수 로직(Foundation만 사용, 서버 리눅스에서도 시험)
// 대화 나누기·긴 대화 쪼개기·요약 모으기·알림 시각 계산. 모델 호출은 DaySummarizer.swift(아이폰 전용).
// 저장 위치: DayLog/summary/<yyyy-MM-dd>.json

/// 요약·알림 설정
struct DaySummarySettings: Codable, Equatable {
    var enabled = true
    /// 요약 만들기 시작 시각 (0시부터 분) — 이 시각이 지나면 그날 요약을 만듦. 지난 날은 언제든
    var buildMinute = 22 * 60
    /// 알림 시각 (0시부터 분)
    var notifyMinute = 7 * 60
    var notify = true
    /// 만들어지면 바로 알림 (끄면 알림 시각에)
    var immediate = false
    /// 잠금 화면 알림에 요약 첫 줄 보이기
    var preview = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DaySummarySettings.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        buildMinute = try c.decodeIfPresent(Int.self, forKey: .buildMinute) ?? d.buildMinute
        notifyMinute = try c.decodeIfPresent(Int.self, forKey: .notifyMinute) ?? d.notifyMinute
        notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? d.notify
        immediate = try c.decodeIfPresent(Bool.self, forKey: .immediate) ?? d.immediate
        preview = try c.decodeIfPresent(Bool.self, forKey: .preview) ?? d.preview
    }

    private static let defaults = DaySummarySettings()
}

/// 대본 한 줄의 위치 (원문 링크)
struct DayLineRef: Codable, Equatable, Hashable {
    var chunkID: String
    var line: Int
}

/// 말이 5분 이상 끊기지 않고 이어진 묶음 = 대화 하나 (조각을 넘어갈 수 있음)
struct DayConversation: Equatable, Identifiable {
    var id: String
    var start: Date
    var end: Date
    var refs: [DayLineRef]
    /// 화면·프롬프트용 이름 (등장 순서, '나' 포함)
    var speakers: [String]
    /// "HH:mm 이름: 말" 줄
    var lines: [String]
    var signature: String
}

struct DayTodo: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    /// 모델이 준 기한 글자 (yyyy-MM-dd 또는 빈 글자)
    var due: String = ""
    var convID: String = ""
    /// 미리 알림에 추가한 시각
    var addedAt: Date?
}

struct DayAppointment: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    /// 모델이 준 시각 글자 (yyyy-MM-dd HH:mm 또는 빈 글자)
    var when: String = ""
    var place: String = ""
    var convID: String = ""
    /// 캘린더에 추가한 시각
    var addedAt: Date?
}

/// 모델이 한 번 만든 정리 (조각 정리·최종 정리 공통)
struct DayConvDraft: Equatable {
    var topic: String
    var summary: [String]
    var decisions: [String] = []
    var todos: [(text: String, due: String)] = []
    var appointments: [(title: String, when: String, place: String)] = []
    var quote: String = ""

    static func == (a: DayConvDraft, b: DayConvDraft) -> Bool {
        a.topic == b.topic && a.summary == b.summary && a.decisions == b.decisions && a.quote == b.quote
            && a.todos.map(\.text) == b.todos.map(\.text) && a.todos.map(\.due) == b.todos.map(\.due)
            && a.appointments.map(\.title) == b.appointments.map(\.title) && a.appointments.map(\.when) == b.appointments.map(\.when)
            && a.appointments.map(\.place) == b.appointments.map(\.place)
    }
}

/// 대화 하나의 요약
struct DayConvSummary: Codable, Equatable, Identifiable {
    var id: String
    var signature: String
    var start: Date
    var end: Date
    var speakers: [String]
    var firstRef: DayLineRef?
    var topic: String = ""
    var summary: [String] = []
    var decisions: [String] = []
    var todos: [DayTodo] = []
    var appointments: [DayAppointment] = []
    /// 기억할 만한 말 (원문 그대로)
    var quote: String = ""
    /// 요약하지 못한 이유 (안전 필터 등). 같은 대본이면 다시 시도하지 않음
    var failed: String?
    var createdAt: Date
}

/// 하루 전체 요약
struct DayDigest: Codable, Equatable {
    var overview: String
    /// 만든 때의 대화 요약 묶음 표시 — 바뀌면 다시 만듦
    var signature: String
    var createdAt: Date
    var failed: String?
}

/// 하루치 요약 파일
struct DaySummaryDay: Codable, Equatable {
    var day: String
    var convs: [DayConvSummary] = []
    var digest: DayDigest?
    /// '요약 준비됨' 알림을 보냈거나 보내기로 예약한 시각. 지금보다 이전이면 이미 알림
    var readyNotifyAt: Date?

    var ready: Bool { digest != nil && digest?.failed == nil }

    /// 하루 전체의 할 일 (대화별 할 일을 모아 같은 글자는 하나로)
    var todos: [DayTodo] {
        var seen = Set<String>(), out: [DayTodo] = []
        for c in convs { for t in c.todos where seen.insert(DayTranscriptLogic.norm(t.text)).inserted { out.append(t) } }
        return out
    }
    var appointments: [DayAppointment] {
        var seen = Set<String>(), out: [DayAppointment] = []
        for c in convs { for a in c.appointments where seen.insert(DayTranscriptLogic.norm(a.title + a.when)).inserted { out.append(a) } }
        return out
    }
    var decisions: [(text: String, convID: String)] {
        var seen = Set<String>(), out: [(String, String)] = []
        for c in convs { for d in c.decisions where seen.insert(DayTranscriptLogic.norm(d)).inserted { out.append((d, c.id)) } }
        return out
    }
    /// 만난 사람 ('나'·이름 없는 화자 제외, 등장 순서)
    var people: [String] {
        var seen = Set<String>(), out: [String] = []
        for c in convs { for s in c.speakers where DaySummaryLogic.isNamed(s) && seen.insert(s).inserted { out.append(s) } }
        return out
    }
    var quotes: [(text: String, convID: String)] {
        convs.filter { !$0.quote.isEmpty }.prefix(3).map { ($0.quote, $0.id) }
    }
}

enum DayNotifyAction: Equatable {
    case cancel
    /// 알림 예약 — ready면 '준비됨', 아니면 '준비 중'
    case schedule(at: Date, day: String, ready: Bool)
    /// 지금 '준비됨' 알림
    case postNow(day: String)
}

struct DayNotifyState: Equatable {
    var hasData: Bool
    var ready: Bool
    var notified: Bool
}

enum DaySummaryLogic {
    /// 이만큼 말이 없으면 새 대화
    static let gap: TimeInterval = 300
    /// 모델 한 번에 넣을 대본 글자 수 (기기 모델 4,096토큰 = 입력+출력, 지시문·출력 몫을 뺀 값)
    static let maxChars = 1800
    static let me = "나"
    /// 말한 글자가 이보다 적은 대화는 모델에 넣지 않음 (짧은 말 몇 마디로 엉뚱한 요약이 나옴)
    static let minChars = 80
    static let shortTopic = "짧은 대화"

    // MARK: 날짜 열쇠

    static func key(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(fromKey k: String, calendar: Calendar = .current) -> Date? {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    // MARK: 대화 나누기

    /// 이름 없는 화자('화자 A' 등)가 아닌지
    static func isNamed(_ s: String) -> Bool { s != me && !s.hasPrefix("화자 ") }

    /// 조각들의 대본 → 대화 목록. 나로 지정한 사람 이름은 '나'로 바꿈.
    /// 조각이 다르면 같은 'Speaker A'라도 다른 사람일 수 있어, 여러 조각에 걸친 대화의 이름 없는 화자는 조각 시각을 붙임
    static func conversations(chunks: [(id: String, startedAt: Date)], transcripts: [String: DayTranscript],
                              meNames: Set<String>, gap: TimeInterval = gap, calendar: Calendar = .current) -> [DayConversation] {
        struct L { var ref: DayLineRef; var at: Date; var end: Date; var label: String; var name: String?; var text: String; var chunkStart: Date }
        var all: [L] = []
        for c in chunks.sorted(by: { $0.startedAt < $1.startedAt }) {
            guard let t = transcripts[c.id], t.skipped == nil else { continue }
            for (i, l) in t.lines.enumerated() {
                let text = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                all.append(L(ref: DayLineRef(chunkID: c.id, line: i), at: c.startedAt.addingTimeInterval(l.start),
                             end: c.startedAt.addingTimeInterval(max(l.end, l.start)), label: l.speaker, name: t.names[l.speaker],
                             text: text, chunkStart: c.startedAt))
            }
        }
        all.sort { $0.at < $1.at }
        var groups: [[L]] = []
        for l in all {
            if let last = groups.last?.last, l.at.timeIntervalSince(last.end) < gap { groups[groups.count - 1].append(l) }
            else { groups.append([l]) }
        }
        return groups.map { g in
            let multi = Set(g.map(\.ref.chunkID)).count > 1
            var speakers: [String] = []
            var lines: [String] = []
            for l in g {
                var name: String
                if let n = l.name { name = meNames.contains(n) ? me : n }
                else {
                    name = l.label.replacingOccurrences(of: "Speaker ", with: "화자 ")
                    if multi { name += "(\(hm(l.chunkStart, calendar)))" }
                }
                if !speakers.contains(name) { speakers.append(name) }
                lines.append("\(hm(l.at, calendar)) \(name): \(l.text)")
            }
            let first = g[0].ref
            return DayConversation(id: "\(first.chunkID)#\(first.line)", start: g[0].at, end: g.map(\.end).max() ?? g[0].end,
                                   refs: g.map(\.ref), speakers: speakers, lines: lines, signature: fnv(lines.joined(separator: "\n")))
        }
    }

    // MARK: 긴 대화 쪼개기

    /// 줄을 순서대로 maxChars 이하 묶음으로. 한 줄이 너무 길면 잘라서 나눔
    static func pack(_ lines: [String], maxChars: Int = maxChars) -> [[String]] {
        var out: [[String]] = [], cur: [String] = [], n = 0
        for var l in lines {
            while l.count > maxChars {
                if !cur.isEmpty { out.append(cur); cur = []; n = 0 }
                out.append([String(l.prefix(maxChars))])
                l = String(l.dropFirst(maxChars))
            }
            if n + l.count + 1 > maxChars, !cur.isEmpty { out.append(cur); cur = []; n = 0 }
            cur.append(l); n += l.count + 1
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// 부분 정리들 → 합치기용 메모 줄
    static func noteLines(_ drafts: [DayConvDraft]) -> [String] {
        var out: [String] = []
        for (i, d) in drafts.enumerated() {
            out.append("[부분 \(i + 1)] 주제: \(d.topic)")
            out += d.summary.map { "- \($0)" }
            out += d.decisions.map { "- 결정: \($0)" }
            out += d.todos.map { "- 할 일: \($0.text)" + ($0.due.isEmpty ? "" : " (기한 \($0.due))") }
            out += d.appointments.map { "- 약속: \($0.title)" + ($0.when.isEmpty ? "" : " (\($0.when))") + ($0.place.isEmpty ? "" : " @\($0.place)") }
            if !d.quote.isEmpty { out.append("- 기억할 말: \(d.quote)") }
        }
        return out
    }

    /// 말한 글자 수 (시각·이름 뺀 본문만)
    static func spokenChars(_ c: DayConversation) -> Int {
        c.lines.reduce(0) { n, l in n + lineBody(l).filter { !$0.isWhitespace }.count }
    }

    /// "HH:mm 이름: 말" → "말"
    static func lineBody(_ l: String) -> String {
        guard let r = l.range(of: ": ") else { return l }
        return String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    /// 너무 짧은 대화 → 모델 없이 만드는 요약 (첫 말 일부만)
    static func shortSummary(of c: DayConversation, now: Date) -> DayConvSummary {
        let first = c.lines.first.map(lineBody) ?? ""
        return DayConvSummary(id: c.id, signature: c.signature, start: c.start, end: c.end, speakers: c.speakers, firstRef: c.refs.first,
                              topic: shortTopic, summary: first.isEmpty ? [] : [first.count > 50 ? String(first.prefix(50)) + "…" : first],
                              createdAt: now)
    }

    /// 하루 요약용 줄 (대화별 제목 + 요약, 짧은 대화 제외)
    static func digestLines(_ convs: [DayConvSummary], calendar: Calendar = .current) -> [String] {
        convs.filter { $0.failed == nil && $0.topic != shortTopic }.map { c in
            "\(title(c, calendar: calendar)): " + c.summary.joined(separator: " ")
        }
    }

    // MARK: 결과 정리

    /// 한자·앞뒤 공백·글머리표 제거 (화면에 한자 금지)
    static func clean(_ s: String) -> String {
        var out = String(String.UnicodeScalarView(s.unicodeScalars.filter { !isHan($0) }))
        for e in ["()", "( )", "（）", "[]"] { out = out.replacingOccurrences(of: e, with: "") }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        while let f = out.first, "-•·*".contains(f) { out = String(out.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return out
    }

    static func isHan(_ u: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(u.value) || (0x3400...0x4DBF).contains(u.value) || (0xF900...0xFAFF).contains(u.value)
    }

    /// 모델 정리 → 저장할 요약. 이전 요약에서 '추가함' 표시는 같은 글자면 이어받음
    static func summary(of c: DayConversation, draft: DayConvDraft, previous: DayConvSummary?, now: Date) -> DayConvSummary {
        func nonEmpty(_ a: [String]) -> [String] { a.map(clean).filter { !$0.isEmpty } }
        let prevTodo = Dictionary((previous?.todos ?? []).map { (DayTranscriptLogic.norm($0.text), $0.addedAt) }, uniquingKeysWith: { a, _ in a })
        let prevAppt = Dictionary((previous?.appointments ?? []).map { (DayTranscriptLogic.norm($0.title), $0.addedAt) }, uniquingKeysWith: { a, _ in a })
        var todos: [DayTodo] = []
        for (i, t) in draft.todos.enumerated() {
            let text = clean(t.text)
            guard !text.isEmpty else { continue }
            todos.append(DayTodo(id: "\(c.id)#t\(i)", text: text, due: clean(t.due), convID: c.id,
                                 addedAt: prevTodo[DayTranscriptLogic.norm(text)] ?? nil))
        }
        var appts: [DayAppointment] = []
        for (i, a) in draft.appointments.enumerated() {
            let title = clean(a.title)
            guard !title.isEmpty else { continue }
            appts.append(DayAppointment(id: "\(c.id)#a\(i)", title: title, when: clean(a.when), place: clean(a.place), convID: c.id,
                                        addedAt: prevAppt[DayTranscriptLogic.norm(title)] ?? nil))
        }
        return DayConvSummary(id: c.id, signature: c.signature, start: c.start, end: c.end, speakers: c.speakers, firstRef: c.refs.first,
                              topic: clean(draft.topic), summary: Array(nonEmpty(draft.summary).prefix(3)),
                              decisions: Array(nonEmpty(draft.decisions).prefix(5)), todos: Array(todos.prefix(5)),
                              appointments: Array(appts.prefix(3)), quote: clean(draft.quote).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'")),
                              failed: nil, createdAt: now)
    }

    /// "14:05 · 김OO · 예산 조정" ('나'·이름 없는 화자는 빼고 최대 2명)
    static func title(_ c: DayConvSummary, calendar: Calendar = .current) -> String {
        var parts = [hm(c.start, calendar)]
        let names = c.speakers.filter(isNamed)
        if !names.isEmpty { parts.append(names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " 외 \(names.count - 2)명" : "")) }
        parts.append(c.topic.isEmpty ? (c.failed == nil ? "대화" : "요약 못 함") : c.topic)
        return parts.joined(separator: " · ")
    }

    // MARK: 할 일 판단

    /// 다시 요약해야 할 대화, 하루 요약을 다시 만들어야 하는지
    static func work(_ convs: [DayConversation], existing: DaySummaryDay?) -> (todo: [DayConversation], digestStale: Bool) {
        let have = Dictionary((existing?.convs ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let todo = convs.filter { have[$0.id]?.signature != $0.signature }
        let digestStale = !convs.isEmpty && existing?.digest?.signature != digestSignature(convs)
        return (todo, digestStale)
    }

    static func digestSignature(_ convs: [DayConversation]) -> String { fnv(convs.map(\.signature).joined(separator: "|")) }

    /// 그날 요약을 만들 때가 됐는지 — 지난 날은 언제든, 오늘은 만들기 시각 이후
    static func shouldBuild(day: Date, now: Date, settings: DaySummarySettings, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        let d = calendar.startOfDay(for: day)
        if d < today { return true }
        if d > today { return false }
        return minuteOfDay(now, calendar) >= settings.buildMinute
    }

    // MARK: 알림

    /// 알림 시각 t에 알릴 날: 알림 시각이 만들기 시각보다 늦으면 그날, 아니면 전날
    static func reportDay(notifyAt t: Date, settings: DaySummarySettings, calendar: Calendar = .current) -> Date {
        let d = calendar.startOfDay(for: t)
        return settings.notifyMinute > settings.buildMinute ? d : calendar.date(byAdding: .day, value: -1, to: d)!
    }

    static func nextNotify(after now: Date, settings: DaySummarySettings, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let t = calendar.date(byAdding: .minute, value: settings.notifyMinute, to: today)!
        return t > now ? t : calendar.date(byAdding: .day, value: 1, to: t)!
    }

    /// 지금 해야 할 알림 동작. state(날 열쇠) → 그날 기록이 있는지·요약 준비됐는지·이미 알렸는지
    static func notifyPlan(now: Date, settings: DaySummarySettings, calendar: Calendar = .current,
                           state: (String) -> DayNotifyState) -> [DayNotifyAction] {
        guard settings.enabled, settings.notify else { return [.cancel] }
        var out: [DayNotifyAction] = []
        var posted = Set<String>()
        let today = calendar.startOfDay(for: now)
        // 이미 지난 알림 시각의 날, 바로 알림이면 어제·오늘 — 준비됐는데 아직 안 알렸으면 지금
        var late: [Date] = []
        let tp = calendar.date(byAdding: .minute, value: settings.notifyMinute, to: today)!
        if tp <= now { late.append(reportDay(notifyAt: tp, settings: settings, calendar: calendar)) }
        if settings.immediate { late += [calendar.date(byAdding: .day, value: -1, to: today)!, today] }
        for d in late {
            let k = key(d, calendar: calendar)
            let s = state(k)
            if s.hasData, s.ready, !s.notified, posted.insert(k).inserted { out.append(.postNow(day: k)) }
        }
        // 다음 알림 시각
        let tn = nextNotify(after: now, settings: settings, calendar: calendar)
        let k = key(reportDay(notifyAt: tn, settings: settings, calendar: calendar), calendar: calendar)
        let s = state(k)
        if !s.hasData || s.notified || posted.contains(k) { out.append(.cancel) }
        else if s.ready && settings.immediate { out.append(.postNow(day: k)) }
        else { out.append(.schedule(at: tn, day: k, ready: s.ready)) }
        return out
    }

    /// 모델이 준 날짜 글자 → 날짜 ("yyyy-MM-dd HH:mm" / "yyyy-MM-dd" / "yyyy-MM-ddTHH:mm"), 형식이 아니면 nil
    static func parseWhen(_ s: String, calendar: Calendar = .current) -> (date: Date, hasTime: Bool)? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "T", with: " ")
        let parts = t.split(separator: " ")
        guard let dp = parts.first else { return nil }
        let ymd = dp.split(separator: "-").compactMap { Int($0) }
        guard ymd.count == 3, (1...12).contains(ymd[1]), (1...31).contains(ymd[2]), ymd[0] >= 2000 else { return nil }
        var comps = DateComponents(year: ymd[0], month: ymd[1], day: ymd[2])
        var hasTime = false
        if parts.count > 1 {
            let hm = parts[1].split(separator: ":").compactMap { Int($0) }
            if hm.count >= 2, (0...23).contains(hm[0]), (0...59).contains(hm[1]) { comps.hour = hm[0]; comps.minute = hm[1]; hasTime = true }
        }
        guard let d = calendar.date(from: comps), calendar.component(.day, from: d) == ymd[2] else { return nil }
        return (d, hasTime)
    }

    /// 모델에게 알려 줄 날짜 ("2027년 1월 4일 월요일, 2027-01-04")
    static func dayContext(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: d)
        let wd = ["일", "월", "화", "수", "목", "금", "토"][((c.weekday ?? 1) - 1) % 7]
        return "\(c.year!)년 \(c.month!)월 \(c.day!)일 \(wd)요일, \(key(d, calendar: calendar))"
    }

    // MARK: 도우미

    static func hm(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func minuteOfDay(_ d: Date, _ cal: Calendar) -> Int {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// 실행할 때마다 같은 값이 나오는 짧은 지문 (Swift hashValue는 실행마다 바뀜)
    static func fnv(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
