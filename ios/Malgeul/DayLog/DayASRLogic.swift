import Foundation

// 하루 기록 받아쓰기 엔진 고르기·tinyasr 결과 변환 — 순수 로직(리눅스 시험 가능)

enum DayASREngine: String, Codable, CaseIterable, Identifiable {
    /// tinyasr (dkaraush/tinyasr, Apache-2.0) — 한국어 모델 약 38MB를 처음 한 번 내려받음
    case tinyasr
    /// 애플 SpeechAnalyzer (iOS 26)
    case apple
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tinyasr: return "tinyasr (기본)"
        case .apple: return "애플 음성인식"
        }
    }
}

/// 내려받을 tinyasr 모델 파일 (허깅페이스 커밋 고정 + 해시 확인)
struct DayASRModelFile: Equatable {
    var name: String          // 풀어 둔 파일 이름
    var url: String           // .gz
    var sha256: String        // .gz의 SHA-256
    var approxBytes: Int
}

enum DayASRLogic {
    static let lang = "ko"
    static let libraryVersion: UInt32 = 10
    static let hfRevision = "688bb321efd4609a4ff1378647faba0a6ce4e48e"
    static func hf(_ f: String) -> String { "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(hfRevision)/models/\(f)" }

    static let asr = DayASRModelFile(name: "ko.tzf", url: hf("ko.tzf.gz"),
                                     sha256: "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0", approxBytes: 37_771_646)
    static let vad = DayASRModelFile(name: "silero_vad.onnx", url: hf("silero_vad.onnx.gz"),
                                     sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", approxBytes: 1_936_861)
    static let para = DayASRModelFile(name: "tinypar.tpar", url: hf("tinypar.tpar.gz"),
                                      sha256: "cc84c450dd4e4fd84932e09f1e4154cced22ce2026a2e949d26ceeca072a4d50", approxBytes: 714_826)
    static var files: [DayASRModelFile] { [asr, vad, para] }
    static var engineName: String { "tinyasr-ko-\(hfRevision.prefix(7))" }

    /// gzip 파일에서 DEFLATE 본문 위치 (머리말·끝 8바이트 제외). 형식이 아니면 nil
    static func gzipPayload(_ d: [UInt8]) -> Range<Int>? {
        guard d.count >= 18, d[0] == 0x1f, d[1] == 0x8b, d[2] == 8 else { return nil }
        let flg = d[3]
        var i = 10
        if flg & 0x04 != 0 {                       // FEXTRA
            guard i + 2 <= d.count else { return nil }
            i += 2 + Int(d[i]) + Int(d[i + 1]) << 8
        }
        if flg & 0x08 != 0 { while i < d.count && d[i] != 0 { i += 1 }; i += 1 }   // FNAME
        if flg & 0x10 != 0 { while i < d.count && d[i] != 0 { i += 1 }; i += 1 }   // FCOMMENT
        if flg & 0x02 != 0 { i += 2 }              // FHCRC
        guard i < d.count - 8 else { return nil }
        return i..<(d.count - 8)
    }

    /// gzip 끝의 원래 크기 (4GB 미만)
    static func gzipSize(_ d: [UInt8]) -> Int? {
        guard d.count >= 18 else { return nil }
        let n = d.count
        return Int(d[n - 4]) | Int(d[n - 3]) << 8 | Int(d[n - 2]) << 16 | Int(d[n - 1]) << 24
    }

    /// tinyasr 단어 → 정렬기에 넣을 조각. 띄어 쓸 단어는 앞에 공백을 붙이고(join이면 붙여 씀), 문단 나눔("\n")은 뺌
    static func timedWords(_ words: [(text: String, start: Double, end: Double, join: Bool)]) -> [TimedWord] {
        var out: [TimedWord] = []
        for w in words {
            if w.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let t = (w.join && !out.isEmpty) ? w.text : " " + w.text
            out.append(TimedWord(text: t, start: w.start, end: max(w.end, w.start)))
        }
        return out
    }

    /// 인식 보정용 낱말: 이름 붙인 사람들 ('나' 제외, 중복 제거)
    static func context(names: [String]) -> String {
        var seen = Set<String>(), out: [String] = []
        for n in names {
            let t = n.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "나" || !seen.insert(t).inserted { continue }
            out.append(t)
        }
        return out.joined(separator: ", ")
    }
}
