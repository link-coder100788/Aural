use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::{Acquire, Relaxed, Release}};
use std::sync::Arc;

use aural_dsp::ParametricEq;

use crate::session::{build_eq, BandLayout, EqSession};

pub const MAX_BANDS: usize = 32;
const MAX_FRAMES: usize = 16_384;

fn load_f32(a: &AtomicU32) -> f32 {
    f32::from_bits(a.load(Relaxed))
}

pub struct SharedParams {
    gains: [AtomicU32; MAX_BANDS],
    preamp: AtomicU32,
    bypass: AtomicBool,
    dirty: AtomicBool,
    peaks: [AtomicU32; 4],
}

impl SharedParams {
    pub fn new(session: &EqSession) -> Arc<Self> {
        let p = Arc::new(Self {
            gains: std::array::from_fn(|_| AtomicU32::new(0)),
            preamp: AtomicU32::new(0),
            bypass: AtomicBool::new(false),
            dirty: AtomicBool::new(true),
            peaks: std::array::from_fn(|_| AtomicU32::new(0)),
        });
        for (i, &g) in session.gains_db.iter().enumerate() {
            p.set_gain(i, g);
        }
        p.set_preamp(session.preamp_db);
        p.set_bypass(session.bypass);
        p
    }

    pub fn set_gain(&self, band: usize, db: f32) {
        if let Some(slot) = self.gains.get(band) {
            slot.store(db.to_bits(), Relaxed);
            self.dirty.store(true, Release);
        }
    }

    pub fn set_preamp(&self, db: f32) {
        self.preamp.store(db.to_bits(), Relaxed);
        self.dirty.store(true, Release);
    }

    pub fn set_bypass(&self, bypass: bool) {
        self.bypass.store(bypass, Relaxed);
    }

    pub fn take_peaks(&self) -> [f32; 4] {
        std::array::from_fn(|i| f32::from_bits(self.peaks[i].swap(0, Relaxed)))
    }

    fn record_peaks(&self, input: [f32; 2], output: [f32; 2]) {
        for (slot, v) in self.peaks.iter().zip(input.into_iter().chain(output)) {
            if v > load_f32(slot) {
                slot.store(v.to_bits(), Relaxed);
            }
        }
    }
}

fn stereo_peaks(buf: &[f32]) -> [f32; 2] {
    let mut p = [0.0f32; 2];
    for frame in buf.chunks_exact(2) {
        p[0] = p[0].max(frame[0].abs());
        p[1] = p[1].max(frame[1].abs());
    }
    p
}

pub struct LiveEngine {
    eq: ParametricEq,
    params: Arc<SharedParams>,
    scratch: Vec<f32>,
}

impl LiveEngine {
    pub const MAX_FRAMES: usize = MAX_FRAMES;

    pub fn new(layout: BandLayout, sample_rate: f64, params: Arc<SharedParams>) -> Self {
        Self {
            eq: build_eq(layout, sample_rate, 2),
            params,
            scratch: vec![0.0; MAX_FRAMES * 2],
        }
    }

    pub fn scratch(&mut self) -> &mut [f32] {
        &mut self.scratch
    }

    fn apply_params(&mut self) {
        if !self.params.dirty.swap(false, Acquire) {
            return;
        }
        for i in 0..self.eq.bands().len().min(MAX_BANDS) {
            self.eq.set_band_gain(i, load_f32(&self.params.gains[i]));
        }
        self.eq.set_preamp_db(load_f32(&self.params.preamp));
    }

    pub fn process_scratch(&mut self, frames: usize) {
        let frames = frames.min(MAX_FRAMES);
        self.apply_params();
        let buf = &mut self.scratch[..frames * 2];
        let before = stereo_peaks(buf);
        if !self.params.bypass.load(Relaxed) {
            self.eq.process_interleaved(buf);
        }
        self.params.record_peaks(before, stereo_peaks(buf));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fill(e: &mut LiveEngine) {
        for (i, s) in e.scratch().iter_mut().enumerate() {
            *s = ((i / 2) as f32 * 0.13).sin() * 0.2; // ~1 kHz at 48 kHz
        }
    }

    #[test]
    fn live_engine_picks_up_shared_params() {
        let session = EqSession::new(BandLayout::Ten);
        let params = SharedParams::new(&session);
        let mut eng = LiveEngine::new(BandLayout::Ten, 48_000.0, params.clone());

        fill(&mut eng);
        eng.process_scratch(1024);
        let flat = params.take_peaks()[2];

        params.set_gain(5, 12.0);
        fill(&mut eng);
        eng.process_scratch(1024);
        assert!(params.take_peaks()[2] > flat * 1.2);
    }
}