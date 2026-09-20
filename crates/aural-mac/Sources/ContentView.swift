import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var dropTargeted = false

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 18) {
                HeaderBar()
                HeroPanel()
                EQPanel()
                FooterBar()
            }
            .padding(.horizontal, 24)
            .padding(.top, 34) // clears the traffic lights
            .padding(.bottom, 20)
        }
        .frame(minWidth: 960, minHeight: 720)
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.source = .file
            model.loadFile(url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.teal, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(8).allowsHitTesting(false)
            }
        }
    }
}

struct HeaderBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.aurora)
                Text("Aural")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.aurora)
            }
            Spacer()
            Picker("Source", selection: $model.source) {
                ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 250)
            .onChange(of: model.source) { model.sourceChanged() }
            Spacer()
            Menu {
                ForEach(Layout.allCases) { l in Button(l.title) { model.setLayout(l) } }
            } label: {
                Pill(title: model.layout.title, icon: "slider.vertical.3")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Button { model.setBypass(!model.bypass) } label: {
                Pill(title: "Bypass", icon: "power", active: model.bypass)
            }
            .buttonStyle(.plain)
        }
    }
}

struct HeroPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.source {
            case .file: FileHero()
            case .system: LiveHero()
            }
        }
        .frame(maxWidth: .infinity).frame(height: 250)
        .panel()
    }
}

struct Legend: View {
    let before: String
    let after: String

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(Color.white.opacity(0.3)).frame(width: 7, height: 7)
                Text(before)
            }
            HStack(spacing: 6) {
                Circle().fill(Theme.aurora).frame(width: 7, height: 7)
                Text(after)
            }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text2)
    }
}

struct FileHero: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let clip = model.clip {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.fileName).font(.system(size: 15, weight: .semibold))
                        Text(String(format: "%.1f kHz  ·  %d ch  ·  %d:%02d",
                                    Double(clip.sampleRate) / 1000, clip.channels,
                                    Int(clip.duration) / 60, Int(clip.duration) % 60))
                            .font(.system(size: 12)).foregroundStyle(Theme.text2)
                    }
                    Spacer()
                    Legend(before: "Original", after: "Processed")
                }
                WaveformView(original: model.originalPeaks, processed: model.processedPeaks)
            }
            .padding(18)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.plus").font(.system(size: 34)).foregroundStyle(Theme.aurora)
                Text("Drop a WAV file here").font(.system(size: 15, weight: .semibold))
                Text("or press ⌘O").font(.system(size: 12)).foregroundStyle(Theme.text2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { model.openFilePanel() }
        }
    }
}

struct LiveHero: View {
	@Environment(AppModel.self) private var model

	var body: some View {
		HStack(alignment: .top, spacing: 22) {
			VStack(alignment: .leading, spacing: 12) {
				HStack(spacing: 12) {
					Text(model.isLive ? "Live" : "System Audio").font(.system(size: 15, weight: .semibold))
					Button { model.togglePause() } label: {
						Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
							.font(.system(size: 11, weight: .bold))
							.frame(width: 26, height: 26)
							.background(Color.white.opacity(model.isPaused ? 0.16 : 0.08), in: Circle())
							.overlay(Circle().strokeBorder(Theme.stroke))
					}
					.buttonStyle(.plain)
					.disabled(!model.isLive)
					.opacity(model.isLive ? 1 : 0.35)
					.help(model.isPaused ? "Resume the live view (Space)" : "Pause the live view (Space)")
					Spacer()
					Legend(before: "Input", after: "Output")
				}
				ZStack {
					LiveScope(history: model.levels)
						.opacity(model.isPaused ? 0.6 : 1)
					if !model.isLive {
						Text("Start processing to EQ everything your Mac is playing.")
							.font(.system(size: 13)).foregroundStyle(Theme.text2)
					} else if !model.isPaused, let hint = model.liveHint {
						Text(hint).font(.system(size: 12)).foregroundStyle(Theme.text2)
							.multilineTextAlignment(.center).padding(.horizontal, 24)
					}
				}
				.overlay(alignment: .topTrailing) {
					if model.isPaused { Pill(title: "Paused", icon: "pause.fill").padding(6) }
				}
			}
			VStack(alignment: .leading, spacing: 8) {
				Text("INPUT").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text2)
				LevelMeter(level: model.levels.inL, label: "L")
				LevelMeter(level: model.levels.inR, label: "R")
				Text("OUTPUT").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text2).padding(.top, 8)
				LevelMeter(level: model.levels.outL, label: "L")
				LevelMeter(level: model.levels.outR, label: "R")
				Spacer()
			}
			.frame(width: 170)
		}
		.padding(18)
	}
}

struct EQPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("EQUALIZER").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text2)
                Spacer()
                Text("Drag a node · double-click to reset").font(.system(size: 11)).foregroundStyle(Theme.text2.opacity(0.7))
            }
            EQCurveView()
        }
        .padding(18).panel().frame(maxHeight: .infinity)
    }
}

struct FooterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Text("Preamp").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                Slider(value: Binding(get: { Double(model.preamp) }, set: { model.setPreamp(Float($0.rounded())) }),
                       in: -24...12)
                    .tint(Theme.violet).frame(width: 180)
                Text("\(Int(model.preamp)) dB").font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.text2).frame(width: 48, alignment: .leading)
            }
            HStack(spacing: 8) {
                Circle().fill(model.isLive ? Theme.teal : Color.white.opacity(0.25)).frame(width: 8, height: 8)
                Text(model.status).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(2)
            }
            Spacer()
            if model.source == .file {
                Button("Open…") { model.openFilePanel() }.buttonStyle(GhostButtonStyle())
                Button("Export WAV") { Task { await model.export() } }
                    .buttonStyle(AuroraButtonStyle()).disabled(model.clip == nil || model.busy)
            } else {
                Menu {
                    Button("System Default") { model.selectOutput(nil) }
                    Divider()
                    ForEach(model.outputs) { d in Button(d.name) { model.selectOutput(d.uid) } }
                } label: {
                    Pill(title: model.outputName, icon: "hifispeaker")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Button(model.isLive ? "Stop" : "Start Processing") { model.toggleLive() }
                    .buttonStyle(AuroraButtonStyle())
            }
        }
    }
}
