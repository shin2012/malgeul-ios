#if os(iOS)
import Foundation
import AVFoundation
import CryptoKit
import TinyASR

/// tinyasr 모델 파일 — Application Support/TinyASR/ (백업 제외). 허깅페이스 고정 커밋에서 처음 한 번만 내려받음(내 데이터 전송 없음)
enum DayASRModels {
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var d = base.appending(path: "TinyASR/\(DayASRLogic.hfRevision.prefix(12))", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? d.setResourceValues(v)
        return d
    }

    static func url(_ f: DayASRModelFile) -> URL { dir.appending(path: f.name) }
    static var ready: Bool { DayASRLogic.files.allSatisfy { FileManager.default.fileExists(atPath: url($0).path) } }

    enum Failure: LocalizedError {
        case download(String), corrupt(String)
        var errorDescription: String? {
            switch self {
            case .download(let s): return "음성 인식 모델을 내려받지 못했어요(\(s)). 인터넷 연결을 확인해 주세요."
            case .corrupt(let s): return "내려받은 음성 인식 모델이 손상됐어요(\(s)). 다시 시도해 주세요."
            }
        }
    }

    /// 없는 파일만 내려받아 풂. progress 0~1
    static func ensure(progress: @escaping @Sendable (Double) -> Void) async throws {
        let need = DayASRLogic.files.filter { !FileManager.default.fileExists(atPath: url($0).path) }
        guard !need.isEmpty else { return }
        let total = Double(need.reduce(0) { $0 + $1.approxBytes })
        var done = 0.0
        // 예전 버전 폴더 정리
        let parent = dir.deletingLastPathComponent()
        for f in (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [] where f != dir.lastPathComponent {
            try? FileManager.default.removeItem(at: parent.appending(path: f))
        }
        for f in need {
            try Task.checkCancellation()
            guard let src = URL(string: f.url) else { continue }
            let (tmp, resp) = try await URLSession.shared.download(from: src)
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw Failure.download("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
            }
            let gz = try Data(contentsOf: tmp)
            let hex = SHA256.hash(data: gz).map { String(format: "%02x", $0) }.joined()
            guard hex == f.sha256 else { throw Failure.corrupt(f.name) }
            let bytes = [UInt8](gz)
            guard let r = DayASRLogic.gzipPayload(bytes) else { throw Failure.corrupt(f.name) }
            // NSData .zlib = 날것 DEFLATE (gzip 머리말을 뗀 본문)
            let raw = try (Data(bytes[r]) as NSData).decompressed(using: .zlib) as Data
            if let n = DayASRLogic.gzipSize(bytes), n != raw.count { throw Failure.corrupt(f.name) }
            let part = url(f).appendingPathExtension("part")
            try raw.write(to: part, options: .atomic)
            try? FileManager.default.removeItem(at: url(f))
            try FileManager.default.moveItem(at: part, to: url(f))
            done += Double(f.approxBytes)
            progress(done / total)
        }
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: dir)
    }
}

/// tinyasr 받아쓰기 (하루 기록 전용). 모델은 한 번 읽어 두고 대기열이 빌 때 놓음
actor DayASR {
    static let shared = DayASR()
    private var model: TinyASRModel?

    private func loaded() throws -> TinyASRModel {
        if let model { return model }
        do {
            let m = try TinyASRModel(asr: DayASRModels.url(DayASRLogic.asr), vad: DayASRModels.url(DayASRLogic.vad),
                                     para: DayASRModels.url(DayASRLogic.para), threads: Self.performanceCores)
            model = m
            return m
        } catch {
            // 파일이 깨졌으면 지우고 다음에 다시 내려받음
            DayASRModels.removeAll()
            throw error
        }
    }

    func unload() { model = nil }

    /// 조각 파일 → 시각이 붙은 단어. onProgress 0~1
    func transcribe(url: URL, duration: Double, context: String,
                    onProgress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord] {
        let m = try loaded()
        let reader = try PCMReader(url: url)
        let task = Task.detached(priority: .userInitiated) { () throws -> [TinyWord] in
            try m.transcribe(lang: DayASRLogic.lang, context: context, next: { reader.next() },
                             progress: { pos in if duration > 0 { onProgress(min(1, pos / duration)) } },
                             isCancelled: { Task.isCancelled })
        }
        let words = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        if let e = reader.error { throw DeviceEngineError.unreadable(e) }
        onProgress(1)
        return DayASRLogic.timedWords(words.map { (text: $0.text, start: $0.start, end: $0.end, join: $0.join ?? false) })
    }

    /// 성능 코어 수 (tinyasr 권장)
    static var performanceCores: Int {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) == 0, n > 0 { return Int(n) }
        return 2
    }
}

#if DEBUG
extension DayASR {
    /// CI 점검(-screen asrtest): Documents/asrtest.m4a → 모델 내려받기 + 받아쓰기 → Documents/asrtest.txt
    @MainActor static func selfTest() {
        Task.detached {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let out = docs.appending(path: "asrtest.txt")
            var log = ""
            func note(_ s: String) { log += s + "\n"; try? log.write(to: out, atomically: true, encoding: .utf8) }
            let t0 = Date()
            do {
                note("version \(TinyASRModel.version)")
                try await DayASRModels.ensure { _ in }
                note("models ok \(Int(Date().timeIntervalSince(t0)))s")
                let url = docs.appending(path: "asrtest.m4a")
                if let r = try? PCMReader(url: url) {
                    var n = 0, peak: Float = 0
                    while let c = r.next() { n += c.count; peak = max(peak, c.map { abs($0) }.max() ?? 0) }
                    note("pcm \(n) samples (\(n / 16000)s) peak \(peak) err \(r.error ?? "-")")
                }
                let words = try await DayASR.shared.transcribe(url: url, duration: AudioTools.duration(url) ?? 10, context: "김민수") { _ in }
                note("words \(words.count) \(Int(Date().timeIntervalSince(t0)))s")
                note("TEXT " + Aligner.align(words: words, turns: []).map(\.text).joined(separator: " / "))
            } catch { note("ERROR \(error.localizedDescription)") }
            note("done")
        }
    }
}
#endif

/// 오디오 파일 → 16kHz 모노 float 조각 (10초씩)
final class PCMReader: @unchecked Sendable {
    private let file: AVAudioFile
    private let conv: AVAudioConverter
    private let outFmt: AVAudioFormat
    private var ended = false
    private(set) var error: String?

    init(url: URL) throws {
        do { file = try AVAudioFile(forReading: url) } catch { throw DeviceEngineError.unreadable(error.localizedDescription) }
        guard let o = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let c = AVAudioConverter(from: file.processingFormat, to: o) else { throw DeviceEngineError.unreadable("형식 변환 불가") }
        outFmt = o
        conv = c
    }

    func next() -> [Float]? {
        guard !ended else { return nil }
        let cap: AVAudioFrameCount = 16_000 * 10
        guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { ended = true; return nil }
        let inFmt = file.processingFormat
        let inCap = AVAudioFrameCount(Double(cap) * inFmt.sampleRate / 16_000) + 1024
        var err: NSError?
        let status = conv.convert(to: out, error: &err) { [self] _, st in
            guard let buf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: inCap) else { st.pointee = .endOfStream; return nil }
            do { try file.read(into: buf, frameCount: inCap) } catch { st.pointee = .endOfStream; return nil }
            if buf.frameLength == 0 { st.pointee = .endOfStream; return nil }
            st.pointee = .haveData
            return buf
        }
        if let err { error = err.localizedDescription; ended = true }
        if status == .endOfStream || status == .error { ended = true }
        let n = Int(out.frameLength)
        guard n > 0, let p = out.floatChannelData?[0] else { return ended ? nil : [] }
        return Array(UnsafeBufferPointer(start: p, count: n))
    }
}
#endif
