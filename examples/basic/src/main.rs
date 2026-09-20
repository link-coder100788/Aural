use aural_dsp::ParametricEq;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: eq_wav <in.wav> <out.wav>");
        std::process::exit(1);
    }
    let mut reader = hound::WavReader::open(&args[1]).expect("open input");
    let spec = reader.spec();
    let mut samples: Vec<f32> = match spec.sample_format {
        hound::SampleFormat::Float => reader.samples::<f32>().map(|s| s.unwrap()).collect(),
        hound::SampleFormat::Int => {
            let scale = (1i64 << (spec.bits_per_sample - 1)) as f32;
            reader.samples::<i32>().map(|s| s.unwrap() as f32 / scale).collect()
        }
    };
    let channels = spec.channels as usize;
    let mut eq = ParametricEq::ten_band_graphic(spec.sample_rate as f64, channels);
    eq.set_band_gain(2, 12.0);
    eq.set_band_gain(1, 12.0);
    eq.set_band_gain(0, 12.0);
    eq.set_band_gain(9, 50.0);
    eq.set_preamp_db(12.0);
    for block in samples.chunks_mut(512 * channels) {
        eq.process_interleaved(block);
    }
    let out_spec = hound::WavSpec {
        channels: spec.channels,
        sample_rate: spec.sample_rate,
        bits_per_sample: 32,
        sample_format: hound::SampleFormat::Float,
    };
    let mut writer = hound::WavWriter::create(&args[2], out_spec).expect("create output");
    for s in samples {
        writer.write_sample(s).unwrap();
    }
    writer.finalize().unwrap();
}
