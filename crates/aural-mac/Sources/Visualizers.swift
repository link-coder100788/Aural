import SwiftUI

/// Symmetric rounded bars, one per amplitude (0…1).
func barsPath(_ amps: [Float], in size: CGSize, gap: CGFloat = 2) -> Path {
    guard !amps.isEmpty else { return Path() }
    let n = CGFloat(amps.count)
    let w = max(1, (size.width - gap * (n - 1)) / n)
    var path = Path()
    for (i, a) in amps.enumerated() {
        let h = max(w, CGFloat(min(max(a, 0), 1)) * size.height)
        let rect = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: w / 2, height: w / 2))
    }
    return path
}

/// Collapses min/max peaks into `count` bars, with a gentle curve so quiet passages stay visible.
func amplitudes(_ peaks: [Peak], count: Int) -> [Float] {
    guard !peaks.isEmpty, count > 0 else { return [] }
    return (0..<count).map { i in
        let lo = i * peaks.count / count
        let hi = min(peaks.count, max(lo + 1, (i + 1) * peaks.count / count))
        var m: Float = 0
        for p in peaks[lo..<hi] { m = max(m, abs(p.min), abs(p.max)) }
        return powf(min(m, 1), 0.75)
    }
}

struct WaveformView: View {
    let original: [Peak]
    let processed: [Peak]

    var body: some View {
        Canvas { ctx, size in
            let count = max(1, Int(size.width / 5))
            // Original behind, processed in front: wherever the EQ lowers the level, the ghost of the original shows.
            ctx.fill(barsPath(amplitudes(original, count: count), in: size), with: .color(.white.opacity(0.14)))
            ctx.fill(barsPath(amplitudes(processed, count: count), in: size),
                     with: .linearGradient(Theme.gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
    }
}

struct LiveScope: View {
    let history: LevelHistory

    var body: some View {
        Canvas { ctx, size in
            let curve: (Float) -> Float = { powf(min($0, 1), 0.6) }
            ctx.fill(barsPath(history.input.map(curve), in: size, gap: 1.5), with: .color(.white.opacity(0.12)))
            ctx.fill(barsPath(history.output.map(curve), in: size, gap: 1.5),
                     with: .linearGradient(Theme.gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
    }
}

struct LevelMeter: View {
    let level: Float
    let label: String

    private var fraction: CGFloat {
        let db = 20 * log10(max(level, 1e-4))
        return CGFloat(min(max((db + 60) / 60, 0), 1))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.text2).frame(width: 12)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(Theme.aurora).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 6)
        }
    }
}
