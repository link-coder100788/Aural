use crate::biquad::{Biquad, Coeffs, FilterType};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EqBand {
    pub frequency: f32,
    pub gain_db: f32,
    pub q: f32,
    pub filter_type: FilterType,
    pub enabled: bool,
}

impl EqBand {
    pub fn peaking(frequency: f32, gain_db: f32, q: f32) -> Self {
        Self { frequency, gain_db, q, filter_type: FilterType::Peaking, enabled: true }
    }
}

pub struct ParametricEq {
    sample_rate: f64,
    channels: usize,
    bands: Vec<EqBand>,
    filters: Vec<Vec<Biquad>>,
    preamp: f64,
}

impl ParametricEq {
    pub fn new(sample_rate: f64, channels: usize, bands: Vec<EqBand>) -> Self {
        let filters = (0..channels)
            .map(|_| {
                bands
                    .iter()
                    .map(|b| Biquad::new(Self::band_coeffs(sample_rate, b)))
                    .collect()
            })
            .collect();
        Self { sample_rate, channels, bands, filters, preamp: 1.0 }
    }

    pub fn ten_band_graphic(sample_rate: f64, channels: usize) -> Self {
        const CENTERS: [f32; 10] = [
            31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
        ];
        let bands = CENTERS.iter().map(|&f| EqBand::peaking(f, 0.0, 1.41)).collect();
        Self::new(sample_rate, channels, bands)
    }

    pub fn fifteen_band_graphic(sample_rate: f64, channels: usize) -> Self {
        const CENTERS: [f32; 15] = [
            25.0, 40.0, 63.0, 100.0, 160.0, 250.0, 400.0, 630.0, 1000.0, 1600.0,
            2500.0, 4000.0, 6300.0, 10_000.0, 16_000.0,
        ];
        let bands = CENTERS.iter().map(|&f| EqBand::peaking(f, 0.0, 1.41)).collect();
        Self::new(sample_rate, channels, bands)
    }

    pub fn twenty_band_graphic(sample_rate: f64, channels: usize) -> Self {
        const CENTERS: [f32; 20] = [
            31.5, 45.0, 63.0, 90.0, 125.0, 180.0, 250.0, 355.0, 500.0, 710.0,
            1000.0, 1400.0, 2000.0, 2800.0, 4000.0, 5600.0, 8000.0, 11_200.0, 14_000.0, 16_000.0,
        ];
        let bands = CENTERS.iter().map(|&f| EqBand::peaking(f, 0.0, 1.41)).collect();
        Self::new(sample_rate, channels, bands)
    }

    fn band_coeffs(sample_rate: f64, b: &EqBand) -> Coeffs {
        if b.enabled {
            Coeffs::new(
                b.filter_type,
                sample_rate,
                b.frequency as f64,
                b.gain_db as f64,
                b.q as f64,
            )
        } else {
            Coeffs::IDENTITY
        }
    }

    pub fn bands(&self) -> &[EqBand] {
        &self.bands
    }

    pub fn set_band(&mut self, index: usize, band: EqBand) {
        self.bands[index] = band;
        let coeffs = Self::band_coeffs(self.sample_rate, &band);
        for ch in &mut self.filters {
            ch[index].set_coeffs(coeffs);
        }
    }

    pub fn set_band_gain(&mut self, index: usize, gain_db: f32) {
        let mut band = self.bands[index];
        band.gain_db = gain_db;
        self.set_band(index, band);
    }

    pub fn set_preamp_db(&mut self, db: f32) {
        self.preamp = 10f64.powf(db as f64 / 20.0);
    }

    pub fn process_interleaved(&mut self, buf: &mut [f32]) {
        for frame in buf.chunks_exact_mut(self.channels) {
            for (ch, sample) in frame.iter_mut().enumerate() {
                let mut x = *sample as f64 * self.preamp;
                for biquad in self.filters[ch].iter_mut() {
                    x = biquad.process_sample(x);
                }
                *sample = x as f32;
            }
        }
    }

    pub fn magnitude_db(&self, freq: f64) -> f64 {
        let preamp_db = 20.0 * self.preamp.log10();
        preamp_db
            + self
                .bands
                .iter()
                .map(|b| Self::band_coeffs(self.sample_rate, b).magnitude_db(freq, self.sample_rate))
                .sum::<f64>()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flat_eq_is_transparent() {
        let mut eq = ParametricEq::ten_band_graphic(48_000.0, 2);
        let original: Vec<f32> = (0..2048).map(|i| (i as f32 * 0.01).sin()).collect();
        let mut buf = original.clone();
        eq.process_interleaved(&mut buf);
        for (a, b) in buf.iter().zip(&original) {
            assert!((a - b).abs() < 1e-5);
        }
    }

    #[test]
    fn boosted_band_shows_up_in_curve() {
        let mut eq = ParametricEq::ten_band_graphic(48_000.0, 2);
        eq.set_band_gain(5, 9.0); // 1 kHz
        assert!(eq.magnitude_db(1000.0) > 8.5);
        assert!(eq.magnitude_db(100.0).abs() < 2.0);
    }
}
