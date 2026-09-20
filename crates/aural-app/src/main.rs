use std::cell::UnsafeCell;
use std::path::PathBuf;
use std::sync::Arc;
use aural_core::{AudioClip, BandLayout, EqSession, GAIN_RANGE_DB};
use gpui::prelude::*;
use gpui::{
    div, px, rgb, size, Bounds, Context, Div, ElementId, MouseButton, MouseDownEvent,
    MouseMoveEvent, MouseUpEvent, PathPromptOptions, SharedString, Stateful, TitlebarOptions,
    Window, WindowBounds, WindowOptions,
};
use gpui_platform::application;

const TRACK_H: f32 = 200.0;
const PX_PER_DB: f32 = TRACK_H / (2.0 * GAIN_RANGE_DB);

#[derive(Clone, Copy)]
struct Drag {
    band: usize,
    start_y: f32,
    start_gain: f32,
}

struct AuralApp {
    session: EqSession,
    clip: Option<Arc<AudioClip>>,
    source_path: Option<PathBuf>,
    status: SharedString,
    busy: bool,
    drag: Option<Drag>,
}

impl AuralApp {
    fn new() -> Self {
        Self {
            session: EqSession::new(BandLayout::Ten),
            clip: None,
            source_path: None,
            status: "Open a WAV file to get started".into(),
            busy: false,
            drag: None,
        }
    }

    fn drag_to(&mut self, y: f32, pressed: bool, cx: &mut Context<Self>) {
        if !pressed {
            self.drag = None;
            return;
        }
        let Some(Drag { band, start_y, start_gain }) = self.drag else {
            return;
        };
        self.session.set_gain(band, start_gain - (y - start_y) / PX_PER_DB);
        cx.notify();
    }

    fn open_file(&mut self, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let rx = cx.prompt_for_paths(PathPromptOptions {
            files: true,
            directories: false,
            multiple: false,
            prompt: Some("Open WAV".into()),
        });
        cx.spawn(async move |this, cx| {
            let Ok(Ok(Some(paths))) = rx.await else { return };
            let Some(path) = paths.into_iter().next() else { return };
            let name = file_name(&path);
            this.update(cx, |app, cx| {
                app.busy = true;
                app.status = format!("Loading {name}…").into();
                cx.notify();
            })
            .ok();
            let load_path = path.clone();
            let result = cx
                .background_executor()
                .spawn(async move { AudioClip::load_wav(&load_path) })
                .await;
            this.update(cx, |app, cx| {
                app.busy = false;
                match result {
                    Ok(clip) => {
                        app.status = format!("Loaded {name}").into();
                        app.clip = Some(Arc::new(clip));
                        app.source_path = Some(path);
                    }
                    Err(e) => app.status = format!("Couldn't open {name}: {e:#}").into(),
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    fn export_file(&mut self, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let Some(clip) = self.clip.clone() else {
            self.status = "Open a WAV file first".into();
            cx.notify();
            return;
        };
        let session = self.session.clone();
        let (dir, suggested) = match &self.source_path {
            Some(p) => {
                let stem = p.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
                (p.parent().map(PathBuf::from).unwrap_or_default(), format!("{stem}_eq.wav"))
            }
            None => (PathBuf::new(), "aural_eq.wav".to_string()),
        };
        let rx = cx.prompt_for_new_path(&dir, Some(&suggested));
        cx.spawn(async move |this, cx| {
            let Ok(Ok(Some(path))) = rx.await else { return };
            let name = file_name(&path);
            this.update(cx, |app, cx| {
                app.busy = true;
                app.status = format!("Rendering {name}…").into();
                cx.notify();
            })
            .ok();
            let result = cx
                .background_executor()
                .spawn(async move {
                    let out = session.render(&clip);
                    out.save_wav(&path)?;
                    Ok::<f32, anyhow::Error>(out.peak_db())
                })
                .await;
            this.update(cx, |app, cx| {
                app.busy = false;
                let msg: String = match result {
                    Ok(peak) if peak > 0.0 => format!(
                        "Exported {name}. Peak is {peak:+.1} dBFS, over full scale; lower the preamp"
                    ),
                    Ok(peak) => format!("Exported {name}. Peak {peak:.1} dBFS"),
                    Err(e) => format!("Export failed: {e:#}"),
                };
                app.status = msg.into();
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    fn file_header(&self) -> impl IntoElement {
        let text = match (&self.clip, &self.source_path) {
            (Some(clip), Some(path)) => format!(
                "{}  ·  {} Hz  ·  {} ch  ·  {}",
                file_name(path),
                clip.sample_rate,
                clip.channels,
                fmt_duration(clip.duration_secs())
            ),
            _ => "No file loaded".to_string(),
        };
        div().text_lg().child(text)
    }

    fn toolbar(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let layout_buttons = BandLayout::ALL.into_iter().map(|l| {
            button(("layout", l as usize), l.label(), self.session.layout == l).on_click(
                cx.listener(move |this, _, _, cx| {
                    this.session.set_layout(l);
                    cx.notify();
                }),
            )
        });
        div()
            .flex()
            .flex_row()
            .items_center()
            .gap_2()
            .child(button("open", "Open WAV…", false).on_click(cx.listener(|this, _, _, cx| this.open_file(cx))))
            .child(button("export", "Export WAV…", false).on_click(cx.listener(|this, _, _, cx| this.export_file(cx))))
            .child(button("reset", "Reset", false).on_click(cx.listener(|this, _, _, cx| {
                this.session.reset();
                cx.notify();
            })))
            .child(div().flex_1())
            .children(layout_buttons)
            .child(button("bypass", "Bypass", self.session.bypass).on_click(cx.listener(|this, _, _, cx| {
                this.session.bypass = !this.session.bypass;
                cx.notify();
            })))
            .child(div().text_sm().child(format!("Preamp {:+.0} dB", self.session.preamp_db)))
            .child(button("pre-", "−", false).on_click(cx.listener(|this, _, _, cx| {
                this.session.set_preamp(this.session.preamp_db - 1.0);
                cx.notify();
            })))
            .child(button("pre+", "+", false).on_click(cx.listener(|this, _, _, cx| {
                this.session.set_preamp(this.session.preamp_db + 1.0);
                cx.notify();
            })))
    }

    fn bands_row(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let cx = UnsafeCell::new(cx);
        let mut bands = Vec::new();
        for i in 0..self.session.gains_db.len() {
            let cx_ref: &mut Context<Self> = unsafe { &mut *cx.get() };
            bands.push(self.band_slider(i, cx_ref));
        }
        div()
            .flex()
            .flex_row()
            .justify_center()
            .gap_1()
            .children(bands)
    }

    fn band_slider(&self, i: usize, cx: &mut Context<Self>) -> impl IntoElement {
        let gain = self.session.gains_db[i];
        let thumb_top = (GAIN_RANGE_DB - gain) * PX_PER_DB - 6.0;
        let zero_top = GAIN_RANGE_DB * PX_PER_DB;
        let active = matches!(self.drag, Some(d) if d.band == i);
        div()
            .flex()
            .flex_col()
            .items_center()
            .gap_1()
            .w(px(44.))
            .child(div().text_xs().child(format!("{gain:+.1}")))
            .child(
                div()
                    .relative()
                    .w(px(32.))
                    .h(px(TRACK_H))
                    .cursor_pointer()
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |this, ev: &MouseDownEvent, _, cx| {
                            if ev.click_count >= 2 {
                                this.session.set_gain(i, 0.0);
                            } else {
                                this.drag = Some(Drag {
                                    band: i,
                                    start_y: f32::from(ev.position.y),
                                    start_gain: this.session.gains_db[i],
                                });
                            }
                            cx.notify();
                        }),
                    )
                    .child(div().absolute().left(px(15.)).top_0().w(px(2.)).h_full().bg(rgb(0x3a3f4b)))
                    .child(div().absolute().left(px(6.)).top(px(zero_top)).w(px(20.)).h(px(1.)).bg(rgb(0x6b7280)))
                    .child(
                        div()
                            .absolute()
                            .left(px(2.))
                            .top(px(thumb_top))
                            .w(px(28.))
                            .h(px(12.))
                            .rounded_sm()
                            .bg(if active { rgb(0x60a5fa) } else { rgb(0x3b82f6) }),
                    ),
            )
            .child(
                div()
                    .text_xs()
                    .text_color(rgb(0x9aa0aa))
                    .child(fmt_freq(self.session.freqs[i])),
            )
    }
}

impl Render for AuralApp {
    fn render(&mut self, _window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        div()
            .size_full()
            .flex()
            .flex_col()
            .gap_4()
            .p_4()
            .bg(rgb(0x14161c))
            .text_color(rgb(0xe6e6e6))
            .on_mouse_move(cx.listener(|this, ev: &MouseMoveEvent, _, cx| {
                let pressed = ev.pressed_button == Some(MouseButton::Left);
                this.drag_to(f32::from(ev.position.y), pressed, cx);
            }))
            .on_mouse_up(
                MouseButton::Left,
                cx.listener(|this, _: &MouseUpEvent, _, cx| {
                    this.drag = None;
                    cx.notify();
                }),
            )
            .child(self.file_header())
            .child(self.toolbar(cx))
            .child(self.bands_row(cx))
            .child(div().text_sm().text_color(rgb(0x9aa0aa)).child(self.status.clone()))
    }
}

fn button(id: impl Into<ElementId>, label: impl Into<SharedString>, active: bool) -> Stateful<Div> {
    div()
        .id(id)
        .px_3()
        .py_1()
        .rounded_md()
        .cursor_pointer()
        .bg(if active { rgb(0x3b82f6) } else { rgb(0x2a2d36) })
        .hover(|s| s.bg(rgb(0x374151)))
        .child(label.into())
}

fn file_name(path: &std::path::Path) -> String {
    path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default()
}

fn fmt_freq(f: f32) -> String {
    if f >= 1000.0 {
        let k = f / 1000.0;
        if (k - k.round()).abs() < 0.05 {
            format!("{}k", k.round() as i32)
        } else {
            format!("{k:.1}k")
        }
    } else {
        format!("{}", f.round() as i32)
    }
}

fn fmt_duration(secs: f64) -> String {
    let s = secs.round() as u64;
    format!("{}:{:02}", s / 60, s % 60)
}

fn main() {
    application().run(|cx| {
        let bounds = Bounds::centered(None, size(px(1100.), px(560.)), cx);
        cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                titlebar: Some(TitlebarOptions {
                    title: Some("Aural".into()),
                    ..Default::default()
                }),
                ..Default::default()
            },
            |_window, cx| cx.new(|_cx| AuralApp::new()),
        )
        .unwrap();
        cx.on_window_closed(|cx, _| cx.quit()).detach();
        cx.activate(true);
    });
}
