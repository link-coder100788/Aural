import AppKit
import CAural
import Observation
import UniformTypeIdentifiers

enum Source: String, CaseIterable, Identifiable {
	case file = "File"
	case system = "System Audio"
	var id: String { rawValue }
}

/// Rolling input/output envelopes for the live scope, plus decaying meter values.
struct LevelHistory {
	static let capacity = 160
	var input = [Float](repeating: 0, count: Self.capacity)
	var output = [Float](repeating: 0, count: Self.capacity)
	var inL: Float = 0, inR: Float = 0, outL: Float = 0, outR: Float = 0

	mutating func push(_ l: AuralLevels) {
		input.removeFirst(); input.append(max(l.in_l, l.in_r))
		output.removeFirst(); output.append(max(l.out_l, l.out_r))
		inL = max(l.in_l, inL * 0.85); inR = max(l.in_r, inR * 0.85)
		outL = max(l.out_l, outL * 0.85); outR = max(l.out_r, outR * 0.85)
	}
}

@MainActor @Observable
final class AppModel {
	/// 20 Hz…20 kHz, log-spaced; the EQ curve is sampled here.
	private(set) var curveFreqs: [Float] = []

	var source: Source = .file

	private(set) var layout: Layout = .ten
	private(set) var freqs: [Float] = []
	private(set) var gains: [Float] = []
	private(set) var curve: [Float] = []
	private(set) var preamp: Float = 0
	private(set) var bypass = false

	private(set) var clip: Clip?
	private(set) var fileName = ""
	private(set) var originalPeaks: [Peak] = []
	private(set) var processedPeaks: [Peak] = []

	private(set) var isLive = false
	private(set) var outputs: [AudioDevices.Output] = []
	private(set) var outputUID: String?
	private(set) var levels = LevelHistory()
	private(set) var liveHint: String?
	private(set) var isPaused = false

	private(set) var status = "Drop a WAV file, or switch to System Audio."
	private(set) var busy = false

	var outputName: String { outputs.first { $0.uid == outputUID }?.name ?? "System Default" }

	@ObservationIgnored private let session = Session(layout: .ten)
	@ObservationIgnored private let tap = SystemAudioTap()
	@ObservationIgnored private var engine: LiveEngine?
	@ObservationIgnored private var meterTimer: Timer?
	@ObservationIgnored private var rerender: Task<Void, Never>?
	@ObservationIgnored private var silentTicks = 0

	init() {
		refreshBands()
		refreshCurve()
		outputs = AudioDevices.outputs() // also connects us to the HAL before the tap is created
	}

	// MARK: EQ

	func setGain(_ band: Int, _ db: Float) {
		guard gains.indices.contains(band) else { return }
		session.setGain(band, db)
		let g = session.gain(band) // Rust clamps and snaps
		gains[band] = g
		engine?.setGain(band, g)
		refreshCurve(); scheduleRerender()
	}

	func setPreamp(_ db: Float) {
		preamp = min(max(db, -24), 12)
		session.setPreamp(preamp); engine?.setPreamp(preamp)
		scheduleRerender()
	}

	func setBypass(_ on: Bool) {
		bypass = on
		session.setBypass(on); engine?.setBypass(on)
		refreshCurve(); scheduleRerender()
	}

	func setLayout(_ new: Layout) {
		guard new != layout else { return }
		session.setLayout(new)
		layout = new
		refreshBands(); refreshCurve(); scheduleRerender()
		if isLive { stopLive(); startLive() } // band count changed, so the engine is rebuilt
	}

	func resetEQ() {
		session.reset()
		preamp = 0
		engine?.setPreamp(0)
		for i in gains.indices { engine?.setGain(i, 0) }
		refreshBands(); refreshCurve(); scheduleRerender()
	}

	private func refreshBands() {
	   freqs = (0..<session.bandCount).map { session.frequency($0) }
	   gains = (0..<session.bandCount).map { session.gain($0) }
	   curveFreqs = Self.curveSamples(for: freqs, count: 240)
   }
	
	private static func curveSamples(for centers: [Float], count: Int) -> [Float] {
		let n = centers.count
		guard n > 1 else { return [centers.first ?? 1000] }
		let logs = centers.map { log2($0) }
		return (0..<count).map { j in
			let pos = Float(j) / Float(count - 1) * Float(n) - 0.5 // fractional band index
			let k = min(max(Int(pos.rounded(.down)), 0), n - 2)
			let lf = logs[k] + (pos - Float(k)) * (logs[k + 1] - logs[k])
			return min(max(exp2(lf), 10), 23_000)
		}
	}

	private func refreshCurve() {
		curve = session.response(sampleRate: 48_000, freqs: curveFreqs)
	}
	
	func togglePause() {
		guard isLive else { return }
		isPaused.toggle()
	}

	// MARK: File mode

	func openFilePanel() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.wav]
		panel.allowsMultipleSelection = false
		panel.begin { [weak self] response in
			guard response == .OK, let url = panel.url else { return }
			Task { @MainActor in
				self?.source = .file
				self?.loadFile(url)
			}
		}
	}

	func loadFile(_ url: URL) {
		guard !busy else { return }
		busy = true
		status = "Loading \(url.lastPathComponent)…"
		Task {
			do {
				let (clip, peaks) = try await Task.detached(priority: .userInitiated) { () throws -> (Clip, [Peak]) in
					let c = try Clip.load(url: url)
					return (c, c.peaks(buckets: 1200))
				}.value
				self.clip = clip
				fileName = url.lastPathComponent
				originalPeaks = peaks
				processedPeaks = peaks
				status = "Loaded \(url.lastPathComponent)"
				scheduleRerender()
			} catch {
				status = "Couldn't open file: \(error.localizedDescription)"
			}
			busy = false
		}
	}

	func export() async {
		guard let clip, !busy else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.wav]
		panel.nameFieldStringValue = (fileName as NSString).deletingPathExtension + "_eq.wav"
		guard await panel.begin() == .OK, let url = panel.url else { return }

		busy = true
		status = "Rendering…"
		let snap = session.snapshot()
		do {
			let peak = try await Task.detached(priority: .userInitiated) { () throws -> Float in
				let out = snap.render(clip)
				try out.save(to: url)
				return out.peakDB
			}.value
			let db = String(format: "%.1f", peak)
			status = peak > 0
				? "Exported \(url.lastPathComponent). Peak \(db) dBFS is over full scale, so lower the preamp."
				: "Exported \(url.lastPathComponent). Peak \(db) dBFS."
		} catch {
			status = "Export failed: \(error.localizedDescription)"
		}
		busy = false
	}

	/// Re-renders the "after" waveform shortly after the last EQ change.
	private func scheduleRerender() {
		guard let clip else { return }
		rerender?.cancel()
		let snap = session.snapshot()
		rerender = Task { [weak self] in
			try? await Task.sleep(for: .milliseconds(120))
			guard !Task.isCancelled else { return }
			let peaks = await Task.detached(priority: .userInitiated) { snap.render(clip).peaks(buckets: 1200) }.value
			guard !Task.isCancelled else { return }
			self?.processedPeaks = peaks
		}
	}

	// MARK: Live mode

	func sourceChanged() {
		if source == .file { stopLive() } else { outputs = AudioDevices.outputs() }
	}

	func selectOutput(_ uid: String?) {
		outputUID = uid
		if isLive { stopLive(); startLive() }
	}

	func toggleLive() { isLive ? stopLive() : startLive() }

	func startLive() {
		guard !isLive else { return }
		guard let device = AudioDevices.output(uid: outputUID) else {
			status = "No output device available."
			return
		}
		do {
			let rate = try tap.prepare(output: device)
			let engine = LiveEngine(session: session, sampleRate: rate, inputOffset: device.inputStreams)
			try tap.start(engine: engine)
			self.engine = engine
			isLive = true
			isPaused = false
			levels = LevelHistory()
			silentTicks = 0
			status = "Processing system audio → \(device.name)"
			meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.pollLevels() }
			}
		} catch {
			tap.stop()
			status = error.localizedDescription
		}
	}

	func stopLive() {
		meterTimer?.invalidate(); meterTimer = nil
		tap.stop() // the IOProc must be gone before the engine is released
		engine = nil
		isLive = false
		isPaused = false
		liveHint = nil
		levels = LevelHistory()
		status = "Stopped."
	}

	private func pollLevels() {
		guard let engine else { return }
		let l = engine.levels() // always drain, so peaks don't pile up while paused
		guard !isPaused else { return }
		levels.push(l)
		silentTicks = (l.in_l + l.in_r == 0) ? silentTicks + 1 : 0
		liveHint = silentTicks > 420
			? "Still silent. If something is playing, check System Settings › Privacy & Security › Screen & System Audio Recording."
			: silentTicks > 60 ? "Waiting for audio…" : nil
	}
}
