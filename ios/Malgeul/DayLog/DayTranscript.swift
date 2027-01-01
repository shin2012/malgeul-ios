import Foundation

// 하루 기록 대본 — 순수 로직(Foundation만 사용, 서버 리눅스에서도 시험)
// 회의 노트의 대본·목소리 자료와 섞지 않는다. 저장 위치는 DayLog/text/, DayLog/people.json

/// 대본 한 줄. 시각은 조각 시작부터 센 초.
struct DayLine: Codable, Equatable {
    var speaker: String      // 'Speaker A' … (조각 안에서만 유효한 라벨)
    var text: String
    var start: Double
    var end: Double
}

/// 조각 하나의 받아쓰기 결과
struct DayTranscript: Codable, Equatable {
    var chunkID: String
    var engine: String
    var lines: [DayLine]
    /// 라벨별 목소리 임베딩 (기기 안에서만 씀)
    var embeddings: [String: [Float]] = [:]
    /// 라벨 → 이름. 사용자가 붙인 이름 + 자동 추정 이름
    var names: [String: String] = [:]
    /// 자동 추정으로 붙은 라벨 (사용자가 붙인 건 여기에 없음)
    var estimated: [String] = []
    var createdAt: Date
    /// 받아쓰기를 건너뛴 이유 (말소리 없음 등). nil이면 정상 처리
    var skipped: String?
    /// 영상·음악 소리라 뺀 줄 수
    var mediaDropped = 0

    var speakers: [String] {
        var seen: [String] = []
        for l in lines where !seen.contains(l.speaker) { seen.append(l.speaker) }
        return seen
    }

    /// 화면에 보일 이름: 사용자 이름 > 추정 이름(추정) > 'Speaker A' → '화자 A'
    func display(_ label: String) -> String {
        if let n = names[label] { return estimated.contains(label) ? "\(n)(추정)" : n }
        return label.replacingOccurrences(of: "Speaker ", with: "화자 ")
    }
}

/// 이름 붙인 사람 (하루 기록 전용 목소리 목록)
struct DayPerson: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var isMe = false
    /// 이름 붙일 때마다 쌓이는 목소리 임베딩 (최근 maxSamples개)
    var samples: [[Float]] = []
    static let maxSamples = 8

    var centroid: [Float]? { VoiceMath.centroid(samples) }

    mutating func add(_ e: [Float]) {
        guard !e.isEmpty else { return }
        samples.append(e)
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }
}

struct DaySearchHit: Equatable {
    var chunkID: String
    var line: Int
    var text: String
}

enum DayTranscriptLogic {
    /// 자동 추정 기준 — 기기 임베딩(WeSpeaker) 기준. 회의 노트의 서버 기준값과 다름
    static let strong = 0.70
    static let margin = 0.10
    /// 말소리가 이보다 적은 조각은 받아쓰지 않음 (배터리 절약)
    static let minSpeechSeconds = 3.0

    /// 영상·음악 구간(조각 기준 초)에 한가운데가 들어가는 줄은 뺌
    static func dropMedia(_ lines: [DayLine], media: [(Double, Double)]) -> (kept: [DayLine], dropped: Int) {
        guard !media.isEmpty else { return (lines, 0) }
        var kept: [DayLine] = []
        var dropped = 0
        for l in lines {
            let mid = (l.start + l.end) / 2
            if media.contains(where: { mid >= $0.0 && mid <= $0.1 }) { dropped += 1 } else { kept.append(l) }
        }
        return (kept, dropped)
    }

    /// 타임라인의 영상·음악 켜짐/꺼짐 표시 → 조각 기준 구간. 조각 끝까지 꺼짐이 없으면 조각 끝까지.
    static func mediaRanges(marks: [(at: Date, on: Bool)], chunkStart: Date, chunkEnd: Date) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        var openAt: Date?
        // 조각 시작 전에 켜진 채로 들어온 경우
        for m in marks.sorted(by: { $0.at < $1.at }) {
            if m.at <= chunkStart { openAt = m.on ? chunkStart : nil; continue }
            if m.at >= chunkEnd { break }
            if m.on { if openAt == nil { openAt = m.at } }
            else if let o = openAt { out.append((o.timeIntervalSince(chunkStart), m.at.timeIntervalSince(chunkStart))); openAt = nil }
        }
        if let o = openAt { out.append((o.timeIntervalSince(chunkStart), chunkEnd.timeIntervalSince(chunkStart))) }
        return out.filter { $0.1 > $0.0 }
    }

    /// 라벨별 임베딩과 사람 목록 → 자동 추정 이름. 한 사람은 한 라벨에만(가장 비슷한 라벨).
    /// 조건: 1등 유사도 ≥ strong, 1등 − 2등 ≥ margin
    static func autoNames(embeddings: [String: [Float]], people: [DayPerson], exclude: Set<String> = [],
                          strong: Double = strong, margin: Double = margin) -> [String: String] {
        let cents: [(String, [Float])] = people.compactMap { p in p.centroid.map { (p.name, $0) } }
        guard !cents.isEmpty else { return [:] }
        var cand: [(label: String, name: String, sim: Double)] = []
        for (label, e) in embeddings where !exclude.contains(label) {
            let s = cents.map { ($0.0, VoiceMath.cosine(e, $0.1)) }.sorted { $0.1 > $1.1 }
            guard let top = s.first, top.1 >= strong else { continue }
            let second = s.count > 1 ? s[1].1 : 0
            guard top.1 - second >= margin else { continue }
            cand.append((label, top.0, top.1))
        }
        var out: [String: String] = [:]
        var usedNames = Set<String>()
        for c in cand.sorted(by: { $0.sim > $1.sim }) where out[c.label] == nil && !usedNames.contains(c.name) {
            out[c.label] = c.name
            usedNames.insert(c.name)
        }
        return out
    }

    /// 사람 목록이 바뀐 뒤 대본 하나의 추정 이름을 다시 계산 (사용자가 붙인 이름은 그대로)
    static func refreshEstimates(_ t: DayTranscript, people: [DayPerson]) -> DayTranscript {
        var t = t
        let manual = Set(t.names.keys).subtracting(t.estimated)
        let manualNames = Set(manual.compactMap { t.names[$0] })
        for l in t.estimated { t.names[l] = nil }
        let auto = autoNames(embeddings: t.embeddings, people: people.filter { !manualNames.contains($0.name) }, exclude: manual)
        for (l, n) in auto { t.names[l] = n }
        t.estimated = auto.keys.sorted()
        return t
    }

    /// 사용자가 라벨에 이름을 붙임 → 대본 갱신 + 사람 목록에 목소리 추가
    static func assign(_ t: DayTranscript, label: String, name: String, isMe: Bool, people: [DayPerson]) -> (DayTranscript, [DayPerson]) {
        var t = t
        var people = people
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return (t, people) }
        // 같은 대본에서 이미 그 이름이 붙은 다른 라벨은 풀어 줌
        for (l, n) in t.names where n == name && l != label { t.names[l] = nil; t.estimated.removeAll { $0 == l } }
        t.names[label] = name
        t.estimated.removeAll { $0 == label }
        var i = people.firstIndex { $0.name == name }
        if i == nil { people.append(DayPerson(name: name)); i = people.count - 1 }
        if isMe { for j in people.indices { people[j].isMe = (j == i) } }
        if let e = t.embeddings[label] { people[i!].add(e) }
        return (refreshEstimates(t, people: people), people)
    }

    /// 대본 검색 — 띄어쓰기·대소문자 무시
    static func search(_ query: String, in transcripts: [DayTranscript], limit: Int = 200) -> [DaySearchHit] {
        let q = norm(query)
        guard !q.isEmpty else { return [] }
        var hits: [DaySearchHit] = []
        for t in transcripts {
            for (i, l) in t.lines.enumerated() where norm(l.text).contains(q) {
                hits.append(DaySearchHit(chunkID: t.chunkID, line: i, text: l.text))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }

    static func norm(_ s: String) -> String {
        s.lowercased().components(separatedBy: .whitespacesAndNewlines).joined()
    }

    /// 목록에 보일 미리보기 (앞 줄 몇 개를 이어서)
    static func preview(_ t: DayTranscript, maxChars: Int = 80) -> String {
        var s = ""
        for l in t.lines {
            if !s.isEmpty { s += " " }
            s += l.text
            if s.count >= maxChars { break }
        }
        return s.count > maxChars ? String(s.prefix(maxChars)) + "…" : s
    }
}
