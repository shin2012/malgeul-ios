import Foundation
import CTinyASR

/// tinyasr 단어 (시각은 초). join이면 앞 단어에 띄어쓰기 없이 붙임. 문단 나눔은 text가 "\n"/"\n\n".
public struct TinyWord: Decodable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var join: Bool?
}

public enum TinyASRError: LocalizedError {
    case load(String)
    case start(String)
    public var errorDescription: String? {
        switch self {
        case .load(let s): return "음성 인식 모델을 읽지 못했어요: \(s)"
        case .start(let s): return "음성 인식을 시작하지 못했어요: \(s)"
        }
    }
}

/// 불러온 모델 (약 120MB 메모리). 여러 번 받아쓰기에 재사용, 한 번에 한 파일씩.
public final class TinyASRModel: @unchecked Sendable {
    private let m: OpaquePointer

    public static var version: UInt32 { tinyasr_version() }

    public init(asr: URL, vad: URL, para: URL?, threads: Int) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let p = tinyasr_load_file(asr.path, vad.path, &err, err.count) else {
            throw TinyASRError.load(String(cString: err))
        }
        m = p
        if let para { _ = tinyasr_set_para_file(m, para.path, &err, err.count) }
        tinyasr_set_threads(m, UInt32(max(1, threads)))
    }

    deinit { tinyasr_free(m) }

    public var languages: [String] {
        (0..<tinyasr_lang_count(m)).compactMap { tinyasr_lang(m, $0).map { String(cString: $0) } }
    }

    /// 녹음 파일 받아쓰기. next()가 16kHz 모노 float 조각을 주다가 nil이면 끝.
    /// context: 이름 등 자주 나오는 낱말(인식 보정). 취소는 isCancelled로 확인.
    public func transcribe(lang: String, context: String?, beam: UInt32 = 0,
                           next: () -> [Float]?, progress: (Double) -> Void,
                           isCancelled: () -> Bool) throws -> [TinyWord] {
        var err = [CChar](repeating: 0, count: 512)
        guard let f = tinyasr_file_new(m, lang, beam, &err, err.count) else { throw TinyASRError.start(String(cString: err)) }
        defer { tinyasr_file_free(f) }
        if let context, !context.isEmpty { tinyasr_file_set_context(f, context, nil, nil, 0) }
        var words: [TinyWord] = []
        let dec = JSONDecoder()
        func drain() {
            while let s = tinyasr_file_next(f) {
                if let d = String(cString: s).data(using: .utf8), let w = try? dec.decode([TinyWord].self, from: d) { words += w }
            }
        }
        while let pcm = next() {
            if isCancelled() { throw CancellationError() }
            pcm.withUnsafeBufferPointer { tinyasr_file_push(f, $0.baseAddress, $0.count) }
            drain()
            let pos = Double(tinyasr_file_position(f))
            if pos >= 0 { progress(pos) }
        }
        if isCancelled() { throw CancellationError() }
        tinyasr_file_finish(f)
        drain()
        return words
    }
}
