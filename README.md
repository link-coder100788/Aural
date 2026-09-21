<p align="center">
  <img src="docs/icon.png" width="128" alt="Aural icon">
</p>

<h1 align="center">Aural</h1>

<p align="center">
  A system-wide equalizer for macOS. Native SwiftUI app, Rust audio engine.
</p>

<p align="center">
  <img src="docs/screenshot.png" width="860" alt="Aural showing the EQ curve and a live waveform">
</p>

Aural captures the audio your Mac is playing, runs it through a real-time equalizer, and plays it back to the output device you choose. It uses macOS Core Audio taps, so it works with every app and needs no virtual sound card or kernel extension. You can also open a WAV file, shape it with the same EQ, and export the result.

Aural never records or sends audio anywhere. Processing happens live in memory.

## Features

- **System-wide EQ.** Processes everything your Mac plays (except Aural itself) and sends it to any output device.
- **10, 15 or 20 band graphic EQ.** Drag nodes on a live frequency-response curve. Double-click a node to reset it. Includes a preamp and one-click bypass.
- **Waveform visualizers.** File mode shows the original waveform against the processed one. Live mode shows a scrolling input/output scope with level meters, and you can pause the view.
- **WAV mode.** Open a WAV, tune the EQ, and export a 32-bit float WAV.
- **Real-time safe engine.** The audio callback never allocates or takes a lock. Slider changes reach it through atomics.

## Install

Requires macOS 14.4 or later.

1. Download `Aural.zip` from the [latest release](https://github.com/link-coder100788/aural/releases/latest), unzip it, and drag **Aural** to Applications.
2. Aural is not notarized by Apple, so macOS blocks it the first time. Open it once, then go to **System Settings › Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to Aural. You only do this once.
   If you prefer the terminal: `xattr -dr com.apple.quarantine /Applications/Aural.app`
3. Choose **System Audio**, pick an output device, and press **Start Processing**. macOS asks for permission to capture system audio. Click **Allow**.

If you'd rather not run a binary you didn't build, [build it yourself](#build-from-source).

## Using Aural

| | |
|---|---|
| **File** | Drop a WAV on the window or press ⌘O. Adjust the EQ, then press ⌘E to export. File mode has no playback yet, so export to listen. |
| **System Audio** | Press ⌘L (or Start Processing). The original audio is muted while Aural runs, so you only hear the processed signal. Quitting or stopping restores it. |
| **Bypass** | ⌘B toggles the EQ so you can A/B against the original. |
| **Reset** | ⌘R sets every band and the preamp back to flat. |
| **Pause view** | Space freezes the live scope and meters. Audio keeps processing. |

Boosting bands raises the overall level, and Aural has no limiter yet. If you hear distortion, lower the **Preamp**. Exports report their peak level and warn if it goes over full scale.

## Build from source

You need:

- macOS 14.4+ and a recent Xcode
- Rust via [rustup](https://rustup.rs)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

```bash
git clone https://github.com/link-coder100788/Aural.git
cd aural

rustup target add aarch64-apple-darwin      # and x86_64-apple-darwin for Intel or universal builds
cargo test --workspace

cd crates/aural-mac
xcodegen
open Aural.xcodeproj
```

The Xcode project is generated, not checked in. Re-run `xcodegen` after pulling changes to `project.yml` or after adding or removing Swift files.

**Signing.** In Xcode, select the **Aural** target, open **Signing & Capabilities**, and choose your team. A free Apple ID (Personal Team) works. Change the bundle identifier to something unique to you. To make this survive regenerating the project, set `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` in `crates/aural-mac/project.yml`. Aural needs a properly signed build, or macOS won't show the system-audio permission prompt.

Press ⌘R. The first build compiles the Rust engine, so it takes a minute or two.

### Cross-platform GPUI app

`aural-app` is a smaller UI built with [GPUI](https://github.com/zed-industries/zed). It supports WAV load, EQ and export, but not system audio. If you want to avoid xcode signing, run it on other platforms, or simply eq files, the use of this is reccomended.

```bash
cargo run --release -p aural-app
```

## Project layout

```
crates/
├── aural-dsp     Biquad filters and the parametric EQ. Pure Rust, no unsafe code.
├── aural-core    WAV I/O, EQ sessions, offline rendering, waveform peaks, the real-time
│                 engine. Safe Rust (unsafe is forbidden).
├── aural-ffi     C interface to aural-core. The only crate with extern "C" items and
│                 #[repr(C)] types. Builds a static library and generates aural.h.
├── aural-mac     SwiftUI app: UI, Core Audio tap and device handling.
└── aural-app     GPUI app (experimental).
```

## How it works

```
   System audio ──► Core Audio tap ──► private aggregate device ──► IOProc
   (all processes                      (output device is the clock          │
    except Aural)                       and the destination)                ▼
                                                              aural-ffi ─► LiveEngine (Rust EQ)
                                                                                │
                                                                                ▼
                                                                          Output device
```

- The tap mutes the original audio while it's active. Aural excludes its own process from the tap, so it never captures its own output.
- The audio callback in Swift only forwards the buffers to Rust. All DSP runs in Rust with no allocation and no locks.
- The UI changes EQ parameters through atomics that the audio thread reads at the start of each block.
- If your output device also has input streams (some headsets and USB interfaces do), Aural skips those and reads only the tap's stream.

The biquad filter designs follow Robert Bristow-Johnson's [Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/).

## Known limitations

- No limiter yet, so large boosts can clip. Use the preamp.
- Changing the default output device, unplugging a device, or sleep/wake while processing isn't handled yet. Press Stop, then Start.
- Changing the number of bands while processing briefly restarts the audio engine.
- macOS provides no way for an app to check the audio-capture permission. If it is missing, the tap produces silence without an error.
- File mode has no playback yet.

## Troubleshooting

**"Aural can't be opened" or "Apple could not verify…"**
See [Install](#install), step 2.

**Live view stays silent, and Aural says "Still silent."**
Make sure audio is actually playing. Then open **System Settings › Privacy & Security › Screen & System Audio Recording**, make sure Aural is allowed, and relaunch it. If Aural isn't listed, remove it from the list, quit, and start processing again to trigger the prompt.

**Build error: `'aural.h' file not found`**
Run `cargo build --release -p aural-ffi` once, or just build again. The header is generated when the Rust library is built.

**Build error: `cargo: command not found` inside Xcode**
Install Rust with rustup. The Xcode build script looks for `~/.cargo/bin`.

## License

Choose a license and add a `LICENSE` file, for example MIT or Apache-2.0.
