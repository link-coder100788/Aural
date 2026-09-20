use aural_dsp::{EqBand, ParametricEq};

use crate::AudioClip;

pub const GAIN_RANGE_DB: f32 = 12.0;
const BLOCK_FRAMES: usize = 512;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BandLayout {
    Ten,
    Fifteen,
    Twenty,
}

impl BandLayout {
    pub const ALL: [BandLayout; 3] = [BandLayout::Ten, BandLayout::Fifteen, BandLayout::Twenty];

    pub const fn label(self) -> &'static str {
        match self {
            BandLayout::Ten => "10-band",
            BandLayout::Fifteen => "15-band",
            BandLayout::Twenty => "20-band",
        }
    }
}

pub fn build_eq(layout: BandLayout, sample_rate: f64, channels: usize) -> ParametricEq {
    match layout {
        BandLayout::Ten => ParametricEq::ten_band_graphic(sample_rate, channels),
        BandLayout::Fifteen => ParametricEq::fifteen_band_graphic(sample_rate, channels),
        BandLayout::Twenty => ParametricEq::twenty_band_graphic(sample_rate, channels),
    }
}

#[allow(unused)]
pub fn build_log_eq(layout: BandLayout, sample_rate: f64, channels: usize) -> ParametricEq {
    match layout {
        BandLayout::Ten => log_spaced(10, 25.0, 16_000.0, sample_rate, channels),
        BandLayout::Fifteen => log_spaced(15, 25.0, 16_000.0, sample_rate, channels),
        BandLayout::Twenty => log_spaced(20, 20.0, 18_000.0, sample_rate, channels),
    }
}

#[allow(unused)]
fn log_spaced(n: usize, lo: f32, hi: f32, sample_rate: f64, channels: usize) -> ParametricEq {
    let step = (hi / lo).log2() / (n - 1) as f32; // octaves between neighbours
    let q = 1.0 / (2.0 * ((std::f32::consts::LN_2 / 2.0) * step).sinh());
    let bands = (0..n)
        .map(|i| EqBand::peaking(lo * 2f32.powf(step * i as f32), 0.0, q))
        .collect();
    ParametricEq::new(sample_rate, channels, bands)
}

#[derive(Debug, Clone)]
pub struct EqSession {
    pub layout: BandLayout,
    pub gains_db: Vec<f32>,
    pub freqs: Vec<f32>,
    pub preamp_db: f32,
    pub bypass: bool,
}

impl EqSession {
    pub fn new(layout: BandLayout) -> Self {
        let mut s = Self {
            layout,
            gains_db: Vec::new(),
            freqs: Vec::new(),
            preamp_db: 0.0,
            bypass: false,
        };
        s.set_layout(layout);
        s
    }

    pub fn set_layout(&mut self, layout: BandLayout) {
        let eq = build_eq(layout, 48_000.0, 2);
        self.layout = layout;
        self.freqs = eq.bands().iter().map(|b| b.frequency).collect();
        self.gains_db = vec![0.0; self.freqs.len()];
    }

    pub fn reset(&mut self) {
        self.gains_db.iter_mut().for_each(|g| *g = 0.0);
        self.preamp_db = 0.0;
    }

    pub fn set_gain(&mut self, band: usize, db: f32) {
        if let Some(g) = self.gains_db.get_mut(band) {
            *g = (db.clamp(-GAIN_RANGE_DB, GAIN_RANGE_DB) * 10.0).round() / 10.0 + 0.0;
        }
    }

    pub fn set_preamp(&mut self, db: f32) {
        self.preamp_db = db.clamp(-24.0, 12.0);
    }

    pub fn render(&self, clip: &AudioClip) -> AudioClip {
        let mut out = clip.clone();
        if self.bypass {
            return out;
        }
        let channels = clip.channels as usize;
        let mut eq = build_eq(self.layout, clip.sample_rate as f64, channels);
        for (i, &g) in self.gains_db.iter().enumerate() {
            eq.set_band_gain(i, g);
        }
        eq.set_preamp_db(self.preamp_db);
        for block in out.samples.chunks_mut(BLOCK_FRAMES * channels) {
            eq.process_interleaved(block);
        }
        out
    }

    pub fn response_db(&self, sample_rate: f64, freqs: &[f32]) -> Vec<f32> {
        if self.bypass {
            return vec![0.0; freqs.len()];
        }
        let mut eq = build_eq(self.layout, sample_rate, 2);
        for (i, &g) in self.gains_db.iter().enumerate() {
            eq.set_band_gain(i, g);
        }
        freqs.iter().map(|&f| eq.magnitude_db(f as f64) as f32).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone() -> AudioClip {
        AudioClip {
            samples: (0..9600)
                .map(|i| ((i / 2) as f32 * 0.05).sin() * 0.4)
                .collect(),
            sample_rate: 48_000,
            channels: 2,
        }
    }

    #[test]
    fn flat_session_is_transparent() {
        let clip = tone();
        let out = EqSession::new(BandLayout::Twenty).render(&clip);
        for (a, b) in out.samples.iter().zip(&clip.samples) {
            assert!((a - b).abs() < 1e-4);
        }
    }

    #[test]
    fn boosting_a_band_changes_the_signal() {
        let clip = tone();
        let mut s = EqSession::new(BandLayout::Ten);
        s.set_gain(5, 12.0);
        assert!(s.render(&clip).peak_db() > clip.peak_db() + 1.0);
        s.bypass = true;
        assert_eq!(s.render(&clip).samples, clip.samples);
    }

    #[test]
    fn layout_switch_resets_bands() {
        let mut s = EqSession::new(BandLayout::Ten);
        s.set_gain(3, 6.0);
        s.set_layout(BandLayout::Twenty);
        assert_eq!(s.gains_db.len(), 20);
        assert!(s.gains_db.iter().all(|&g| g == 0.0));
    }
}
