import CAural
import Foundation

typealias Peak = AuralPeak

struct AuralError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func takeError(_ raw: UnsafeMutablePointer<CChar>?) -> AuralError {
    guard let raw else { return AuralError(message: "Unknown error") }
    defer { aural_string_free(raw) }
    return AuralError(message: String(cString: raw))
}

/// Raw values match AURAL_LAYOUT_* in the C header.
enum Layout: UInt32, CaseIterable, Identifiable {
    case ten = 0, fifteen = 1, twenty = 2
    var id: UInt32 { rawValue }
    var title: String {
        switch self {
        case .ten: "10 bands"
        case .fifteen: "15 bands"
        case .twenty: "20 bands"
        }
    }
}

/// Immutable decoded audio owned by Rust.
final class Clip: @unchecked Sendable {
    fileprivate let raw: OpaquePointer
    let sampleRate: Int
    let channels: Int
    let frames: Int
    var duration: Double { Double(frames) / Double(sampleRate) }
    var peakDB: Float { aural_clip_peak_db(raw) }

    fileprivate init(raw: OpaquePointer) {
        self.raw = raw
        let info = aural_clip_info(raw)
        sampleRate = Int(info.sample_rate)
        channels = Int(info.channels)
        frames = Int(info.frames)
    }
    deinit { aural_clip_free(raw) }

    static func load(url: URL) throws -> Clip {
        var err: UnsafeMutablePointer<CChar>? = nil
        guard let raw = aural_clip_load(url.path, &err) else { throw takeError(err) }
        return Clip(raw: raw)
    }

    func save(to url: URL) throws {
        var err: UnsafeMutablePointer<CChar>? = nil
        guard aural_clip_save(raw, url.path, &err) else { throw takeError(err) }
    }

    func peaks(buckets: Int) -> [Peak] {
        var out = [Peak](repeating: Peak(min: 0, max: 0), count: buckets)
        aural_clip_peaks(raw, UInt32(buckets), &out)
        return out
    }
}

/// EQ settings owned by Rust. Not thread-safe: use `snapshot()` before handing to a background task.
final class Session: @unchecked Sendable {
    fileprivate let raw: OpaquePointer

    init(layout: Layout) { raw = aural_session_new(layout.rawValue) }
    private init(raw: OpaquePointer) { self.raw = raw }
    deinit { aural_session_free(raw) }

    func snapshot() -> Session { Session(raw: aural_session_clone(raw)) }

    var bandCount: Int { Int(aural_session_band_count(raw)) }
    func frequency(_ band: Int) -> Float { aural_session_band_freq(raw, UInt32(band)) }
    func gain(_ band: Int) -> Float { aural_session_gain(raw, UInt32(band)) }
    func setGain(_ band: Int, _ db: Float) { aural_session_set_gain(raw, UInt32(band), db) }
    func setPreamp(_ db: Float) { aural_session_set_preamp(raw, db) }
    func setBypass(_ on: Bool) { aural_session_set_bypass(raw, on) }
    func setLayout(_ layout: Layout) { aural_session_set_layout(raw, layout.rawValue) }
    func reset() { aural_session_reset(raw) }

    func response(sampleRate: Double, freqs: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: freqs.count)
        aural_session_response(raw, sampleRate, freqs, &out, UInt32(freqs.count))
        return out
    }

    func render(_ clip: Clip) -> Clip { Clip(raw: aural_session_render(raw, clip.raw)) }
}

/// Real-time engine driven from the Core Audio IOProc.
final class LiveEngine {
    let raw: OpaquePointer

    init(session: Session, sampleRate: Double, inputOffset: Int) {
        raw = aural_engine_new(session.raw, sampleRate, UInt32(inputOffset))
    }
    deinit { aural_engine_free(raw) }

    func setGain(_ band: Int, _ db: Float) { aural_engine_set_gain(raw, UInt32(band), db) }
    func setPreamp(_ db: Float) { aural_engine_set_preamp(raw, db) }
    func setBypass(_ on: Bool) { aural_engine_set_bypass(raw, on) }

    func levels() -> AuralLevels {
        var l = AuralLevels()
        aural_engine_levels(raw, &l)
        return l
    }
}
