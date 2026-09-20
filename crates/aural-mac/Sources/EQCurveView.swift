import SwiftUI

struct EQCurveView: View {
	@Environment(AppModel.self) private var model
	@State private var active: Int?

	private let gainLimit: Float = 12     // what a band can actually be set to
	private let displayRange: Float = 18  // axis headroom: overlapping bands add up
	private let pad = EdgeInsets(top: 20, leading: 40, bottom: 26, trailing: 14)

	var body: some View {
		GeometryReader { geo in
			let plot = CGRect(x: pad.leading, y: pad.top,
							  width: geo.size.width - pad.leading - pad.trailing,
							  height: geo.size.height - pad.top - pad.bottom)
			let curve = model.curve // read here so SwiftUI tracks it
			let centers = model.freqs
			ZStack(alignment: .topLeading) {
				Canvas { ctx, _ in
					drawGrid(&ctx, plot, centers: centers)
					drawCurve(&ctx, plot, curve)
				}
				.opacity(model.bypass ? 0.45 : 1)
				ForEach(centers.indices, id: \.self) { i in node(i, count: centers.count, plot) }
			}
			.coordinateSpace(name: "eq")
		}
		.frame(minHeight: 230)
	}

	// Bands are spaced evenly by index, whatever their actual frequencies are.
	private func bandX(_ i: Int, of n: Int, _ plot: CGRect) -> CGFloat {
		plot.minX + plot.width * (CGFloat(i) + 0.5) / CGFloat(n)
	}

	private func y(_ db: Float, _ plot: CGRect) -> CGFloat {
		plot.midY - CGFloat(db / displayRange) * plot.height / 2
	}

	private func drawGrid(_ ctx: inout GraphicsContext, _ plot: CGRect, centers: [Float]) {
		let n = centers.count
		// Skip every other label if the bands get too tight for the text.
		let labelStep = plot.width / CGFloat(max(n, 1)) < 38 ? 2 : 1

		for (i, f) in centers.enumerated() {
			let px = bandX(i, of: n, plot)
			var line = Path()
			line.move(to: CGPoint(x: px, y: plot.minY))
			line.addLine(to: CGPoint(x: px, y: plot.maxY))
			ctx.stroke(line, with: .color(.white.opacity(0.05)), lineWidth: 1)
			if i % labelStep == 0 {
				ctx.draw(Text(Self.label(f)).font(.system(size: 10, design: .rounded)).foregroundStyle(Theme.text2),
						 at: CGPoint(x: px, y: plot.maxY + 13))
			}
		}

		for db in stride(from: -18, through: 18, by: 6) {
			let py = y(Float(db), plot)
			var line = Path()
			line.move(to: CGPoint(x: plot.minX, y: py))
			line.addLine(to: CGPoint(x: plot.maxX, y: py))
			let opacity = db == 0 ? 0.2 : (abs(db) == 12 ? 0.09 : 0.05)
			ctx.stroke(line, with: .color(.white.opacity(opacity)), lineWidth: 1)
			ctx.draw(Text(db > 0 ? "+\(db)" : "\(db)").font(.system(size: 10, design: .rounded)).foregroundStyle(Theme.text2),
					 at: CGPoint(x: plot.minX - 20, y: py))
		}
	}

	private func drawCurve(_ ctx: inout GraphicsContext, _ plot: CGRect, _ curve: [Float]) {
		guard curve.count > 1 else { return }
		ctx.clip(to: Path(plot)) // nothing may escape the graph area

		var line = Path()
		for (j, db) in curve.enumerated() {
			let p = CGPoint(x: plot.minX + plot.width * CGFloat(j) / CGFloat(curve.count - 1),
							y: y(min(max(db, -displayRange), displayRange), plot))
			if j == 0 { line.move(to: p) } else { line.addLine(to: p) }
		}

		var area = line
		area.addLine(to: CGPoint(x: plot.maxX, y: plot.midY))
		area.addLine(to: CGPoint(x: plot.minX, y: plot.midY))
		area.closeSubpath()
		ctx.fill(area, with: .linearGradient(Gradient(colors: [Theme.violet.opacity(0.32), Theme.violet.opacity(0.04)]),
											 startPoint: CGPoint(x: 0, y: plot.minY),
											 endPoint: CGPoint(x: 0, y: plot.maxY)))

		let stroke = GraphicsContext.Shading.linearGradient(Theme.gradient,
															startPoint: CGPoint(x: plot.minX, y: 0),
															endPoint: CGPoint(x: plot.maxX, y: 0))
		ctx.drawLayer { layer in
			layer.addFilter(.blur(radius: 8))
			layer.stroke(line, with: stroke, lineWidth: 5)
		}
		ctx.stroke(line, with: stroke, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
	}

	private func node(_ i: Int, count: Int, _ plot: CGRect) -> some View {
		let gain = model.gains[i]
		let isActive = active == i
		return ZStack {
			Circle().fill(Theme.bg).frame(width: 14, height: 14)
			Circle().strokeBorder(Theme.aurora, lineWidth: 2).frame(width: 14, height: 14)
			if isActive {
				Text("\(Self.label(model.freqs[i])) Hz  \(String(format: "%+.1f", gain)) dB")
					.font(.system(size: 11, weight: .semibold, design: .rounded))
					.padding(.horizontal, 8).padding(.vertical, 4)
					.background(.ultraThinMaterial, in: Capsule())
					.fixedSize().offset(y: -26).allowsHitTesting(false)
			}
		}
		.scaleEffect(isActive ? 1.3 : 1)
		.shadow(color: Theme.teal.opacity(isActive ? 0.8 : 0.3), radius: isActive ? 10 : 4)
		.opacity(model.bypass ? 0.45 : 1)
		.contentShape(Circle().inset(by: -10))
		.position(x: bandX(i, of: count, plot), y: y(gain, plot))
		.gesture(
			DragGesture(minimumDistance: 0, coordinateSpace: .named("eq"))
				.onChanged { v in
					active = i
					let db = Float((plot.midY - v.location.y) / (plot.height / 2)) * displayRange
					model.setGain(i, min(max(db, -gainLimit), gainLimit))
				}
				.onEnded { _ in active = nil }
		)
		.onTapGesture(count: 2) { model.setGain(i, 0) }
		.animation(.spring(response: 0.25, dampingFraction: 0.75), value: isActive)
	}

	static func label(_ f: Float) -> String {
		if f >= 1000 {
			let k = f / 1000
			return abs(k - k.rounded()) < 0.05 ? "\(Int(k.rounded()))k" : String(format: "%.1fk", k)
		}
		return "\(Int(f.rounded()))"
	}
}
