#![allow(unsafe_op_in_unsafe_fn)]
#![allow(dangerous_implicit_autorefs)]

use std::cell::UnsafeCell;
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::Path;
use std::ptr::{self, null_mut};
use std::sync::Arc;
use aural_core::{AudioClip, BandLayout, EqSession, LiveEngine, SharedParams};

pub const AURAL_LAYOUT_TEN: u32 = 0;
pub const AURAL_LAYOUT_FIFTEEN: u32 = 1;
pub const AURAL_LAYOUT_TWENTY: u32 = 2;

fn layout_from(v: u32) -> BandLayout {
    match v {
        AURAL_LAYOUT_FIFTEEN => BandLayout::Fifteen,
        AURAL_LAYOUT_TWENTY => BandLayout::Twenty,
        _ => BandLayout::Ten,
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct AuralClipInfo {
    pub sample_rate: u32,
    pub channels: u32,
    pub frames: u64,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct AuralPeak {
    pub min: f32,
    pub max: f32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct AuralLevels {
    pub in_l: f32,
    pub in_r: f32,
    pub out_l: f32,
    pub out_r: f32,
}

#[repr(C)]
pub struct AuralAudioBuffer {
    pub channels: u32,
    pub byte_size: u32,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct AuralAudioBufferList {
    pub count: u32,
    pub buffers: [AuralAudioBuffer; 1],
}

pub struct AuralClip(AudioClip);
pub struct AuralSession(EqSession);

pub struct AuralEngine {
    audio: UnsafeCell<LiveEngine>,
    params: Arc<SharedParams>,
    input_offset: usize,
}

unsafe impl Send for AuralEngine {}
unsafe impl Sync for AuralEngine {}

unsafe fn cstr(p: *const c_char) -> Option<String> {
    if p.is_null() { None } else { CStr::from_ptr(p).to_str().ok().map(str::to_owned) }
}

unsafe fn set_error(out: *mut *mut c_char, msg: impl ToString) {
    if !out.is_null() {
        let clean = msg.to_string().replace('\0', " ");
        *out = CString::new(clean).unwrap_or_default().into_raw();
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(CString::from_raw(s));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_load(path: *const c_char, error: *mut *mut c_char) -> *mut AuralClip {
    let Some(path) = cstr(path) else {
        set_error(error, "invalid path");
        return null_mut();
    };
    match AudioClip::load_wav(Path::new(&path)) {
        Ok(clip) => Box::into_raw(Box::new(AuralClip(clip))),
        Err(e) => {
            set_error(error, format!("{e:#}"));
            null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_free(clip: *mut AuralClip) {
    if !clip.is_null() {
        drop(Box::from_raw(clip));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_info(clip: *const AuralClip) -> AuralClipInfo {
    let c = &(*clip).0;
    AuralClipInfo { sample_rate: c.sample_rate, channels: c.channels as u32, frames: c.frames() as u64 }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_peak_db(clip: *const AuralClip) -> f32 {
    (*clip).0.peak_db()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_peaks(clip: *const AuralClip, buckets: u32, out: *mut AuralPeak) {
    if clip.is_null() || out.is_null() {
        return;
    }
    for (i, p) in (*clip).0.peaks(buckets as usize).into_iter().enumerate() {
        *out.add(i) = AuralPeak { min: p.min, max: p.max };
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_clip_save(clip: *const AuralClip, path: *const c_char, error: *mut *mut c_char) -> bool {
    let Some(path) = cstr(path) else {
        set_error(error, "invalid path");
        return false;
    };
    match (*clip).0.save_wav(Path::new(&path)) {
        Ok(()) => true,
        Err(e) => {
            set_error(error, format!("{e:#}"));
            false
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_new(layout: u32) -> *mut AuralSession {
    Box::into_raw(Box::new(AuralSession(EqSession::new(layout_from(layout)))))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_clone(s: *const AuralSession) -> *mut AuralSession {
    Box::into_raw(Box::new(AuralSession((*s).0.clone())))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_free(s: *mut AuralSession) {
    if !s.is_null() {
        drop(Box::from_raw(s));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_set_layout(s: *mut AuralSession, layout: u32) {
    (*s).0.set_layout(layout_from(layout));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_band_count(s: *const AuralSession) -> u32 {
    (*s).0.gains_db.len() as u32
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_band_freq(s: *const AuralSession, band: u32) -> f32 {
    (*s).0.freqs.get(band as usize).copied().unwrap_or(0.0)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_gain(s: *const AuralSession, band: u32) -> f32 {
    (*s).0.gains_db.get(band as usize).copied().unwrap_or(0.0)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_set_gain(s: *mut AuralSession, band: u32, db: f32) {
    (*s).0.set_gain(band as usize, db);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_set_preamp(s: *mut AuralSession, db: f32) {
    (*s).0.set_preamp(db);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_set_bypass(s: *mut AuralSession, bypass: bool) {
    (*s).0.bypass = bypass;
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_reset(s: *mut AuralSession) {
    (*s).0.reset();
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_response(
    s: *const AuralSession,
    sample_rate: f64,
    freqs: *const f32,
    out: *mut f32,
    count: u32,
) {
    let freqs = std::slice::from_raw_parts(freqs, count as usize);
    let resp = (*s).0.response_db(sample_rate, freqs);
    ptr::copy_nonoverlapping(resp.as_ptr(), out, resp.len());
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_session_render(s: *const AuralSession, clip: *const AuralClip) -> *mut AuralClip {
    Box::into_raw(Box::new(AuralClip((*s).0.render(&(*clip).0))))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_new(
    session: *const AuralSession,
    sample_rate: f64,
    input_stream_offset: u32,
) -> *mut AuralEngine {
    let s = &(*session).0;
    let params = SharedParams::new(s);
    let audio = LiveEngine::new(s.layout, sample_rate, params.clone());
    Box::into_raw(Box::new(AuralEngine {
        audio: UnsafeCell::new(audio),
        params,
        input_offset: input_stream_offset as usize,
    }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_free(e: *mut AuralEngine) {
    if !e.is_null() {
        drop(Box::from_raw(e));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_set_gain(e: *const AuralEngine, band: u32, db: f32) {
    (*e).params.set_gain(band as usize, db);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_set_preamp(e: *const AuralEngine, db: f32) {
    (*e).params.set_preamp(db);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_set_bypass(e: *const AuralEngine, bypass: bool) {
    (*e).params.set_bypass(bypass);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_levels(e: *const AuralEngine, out: *mut AuralLevels) {
    let p = (*e).params.take_peaks();
    *out = AuralLevels { in_l: p[0], in_r: p[1], out_l: p[2], out_r: p[3] };
}

struct Side {
    list: *mut AuralAudioBufferList,
    skip: usize,
    interleaved: bool,
    buffers: usize,
    channels: usize,
    frames: usize,
}

impl Side {
    unsafe fn new(list: *mut AuralAudioBufferList, skip: usize) -> Self {
        let mut side = Side { list, skip, interleaved: true, buffers: 0, channels: 0, frames: 0 };
        if list.is_null() || ((*list).count as usize) <= skip {
            return side;
        }
        side.buffers = (*list).count as usize - skip;
        let first = &*side.buf(0);
        let ch = (first.channels as usize).max(1);
        side.interleaved = ch > 1 || side.buffers == 1;
        side.channels = if side.interleaved { ch } else { side.buffers };
        side.frames = first.byte_size as usize / (4 * ch);
        side
    }

    unsafe fn buf(&self, i: usize) -> *const AuralAudioBuffer {
        ptr::addr_of!((*self.list).buffers).cast::<AuralAudioBuffer>().add(self.skip + i)
    }

    unsafe fn read_stereo(&self, offset: usize, n: usize, dst: &mut [f32]) {
        let dst = &mut dst[..n * 2];
        let avail = self.frames.saturating_sub(offset).min(n);
        if self.buffers == 0 || avail == 0 || (*self.buf(0)).data.is_null() {
            dst.fill(0.0);
            return;
        }
        if self.interleaved {
            let ch = self.channels;
            let base = ((*self.buf(0)).data as *const f32).add(offset * ch);
            for i in 0..avail {
                let l = *base.add(i * ch);
                let r = if ch > 1 { *base.add(i * ch + 1) } else { l };
                dst[i * 2] = l;
                dst[i * 2 + 1] = r;
            }
        } else {
            let l = ((*self.buf(0)).data as *const f32).add(offset);
            let r = if self.buffers > 1 { ((*self.buf(1)).data as *const f32).add(offset) } else { l };
            for i in 0..avail {
                dst[i * 2] = *l.add(i);
                dst[i * 2 + 1] = *r.add(i);
            }
        }
        dst[avail * 2..].fill(0.0);
    }

    unsafe fn write_stereo(&self, offset: usize, n: usize, src: &[f32]) {
        if self.buffers == 0 {
            return;
        }
        let n = self.frames.saturating_sub(offset).min(n);
        if self.interleaved {
            let data = (*self.buf(0)).data as *mut f32;
            if data.is_null() {
                return;
            }
            let ch = self.channels;
            let base = data.add(offset * ch);
            for i in 0..n {
                *base.add(i * ch) = src[i * 2];
                if ch > 1 {
                    *base.add(i * ch + 1) = src[i * 2 + 1];
                }
                for c in 2..ch {
                    *base.add(i * ch + c) = 0.0;
                }
            }
        } else {
            for c in 0..self.buffers {
                let data = (*self.buf(c)).data as *mut f32;
                if data.is_null() {
                    continue;
                }
                let p = data.add(offset);
                for i in 0..n {
                    *p.add(i) = match c {
                        0 => src[i * 2],
                        1 => src[i * 2 + 1],
                        _ => 0.0,
                    };
                }
            }
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn aural_engine_process(
    engine: *const AuralEngine,
    input: *const AuralAudioBufferList,
    output: *mut AuralAudioBufferList,
) {
    let engine = &*engine;
    let audio = &mut *engine.audio.get();
    let inp = Side::new(input as *mut _, engine.input_offset);
    let out = Side::new(output, 0);
    let mut done = 0;
    while done < out.frames {
        let n = (out.frames - done).min(LiveEngine::MAX_FRAMES);
        inp.read_stereo(done, n, audio.scratch());
        audio.process_scratch(n);
        out.write_stereo(done, n, audio.scratch());
        done += n;
    }
}
