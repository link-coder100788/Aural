use crate::AudioClip;

#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Peak {
    pub min: f32,
    pub max: f32,
}

impl AudioClip {
    pub fn peaks(&self, buckets: usize) -> Vec<Peak> {
        let ch = self.channels.max(1) as usize;
        let frames = self.frames();
        if buckets == 0 || frames == 0 {
            return vec![Peak::default(); buckets];
        }
        (0..buckets)
            .map(|b| {
                let start = b * frames / buckets;
                let end = ((b + 1) * frames / buckets).max(start + 1).min(frames);
                let (mut lo, mut hi) = (f32::MAX, f32::MIN);
                for f in start..end {
                    let mono = self.samples[f * ch..(f + 1) * ch].iter().sum::<f32>() / ch as f32;
                    lo = lo.min(mono);
                    hi = hi.max(mono);
                }
                Peak { min: lo, max: hi }
            })
            .collect()
    }
}
