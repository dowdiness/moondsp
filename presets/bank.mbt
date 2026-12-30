///|
/// Default sample-store arena capacity in Float values, including pending and
/// retired blocks.
pub const DEFAULT_STORE_SCALARS : Int32 = 8_388_608

///|
/// Default maximum frame count for a single stored sample waveform.
pub const DEFAULT_SAMPLE_MAX_FRAMES : Int32 = 1_440_000

///|
/// Duration in seconds of a built-in generated waveform.
pub fn generator_duration(generator : @palette.Generator) -> Double {
  match generator {
    Ping => 1.5
    Burst => 0.3
  }
}

///|
fn generator_frame_count(
  generator : @palette.Generator,
  rate : Double,
) -> Int32 {
  (generator_duration(generator) * rate).round().max(1.0).to_int()
}

///|
/// Total frame count occupied by the generated waveforms in `samples` at
/// `rate`. With no selection, sums the standard bank's generators.
pub fn generated_frames(
  rate : @moondsp.SampleRate,
  samples~ : ArrayView[@palette.Sample] = @palette.Catalog::standard().samples(),
) -> Int32 {
  let mut total = 0
  for sample in samples {
    if sample.waveform is Generated(generator) {
      total += generator_frame_count(generator, rate.hz)
    }
  }
  total
}

///|
fn ping_at(i : Int32, rate : Double) -> Float {
  let t = i.to_double() / rate
  let tone = @math.sin(2.0 * @math.PI * 440.0 * t) +
    0.25 * @math.sin(2.0 * @math.PI * 880.0 * t)
  let attack = if t * 2000.0 < 1.0 { t * 2000.0 } else { 1.0 }
  Float::from_double(0.6 * tone * @math.exp(-t * 4.0) * attack)
}

///|
const BURST_SEED : UInt32 = 0x2545f491

///|
fn burst_next(state : UInt32) -> UInt32 {
  state * 1664525U + 1013904223U
}

///|
fn burst_at(i : Int32, state : UInt32, rate : Double) -> Float {
  let white = state.to_double() / 2147483648.0 - 1.0
  Float::from_double(0.85 * white * @math.exp(i.to_double() / rate * -14.0))
}

///|
#derive(Debug)
pub(all) suberror SampleRefused {
  OtherRate(Double)
  Limit(@palette.Sample, @moondsp.SampleLimit)
  /// A sample of the waveform is NaN or infinite.
  NotFinite(@palette.Sample)
}

///|
pub impl Show for SampleRefused with fn output(self, logger) {
  match self {
    OtherRate(hz) =>
      logger <+ "a recording at \{hz} Hz is not at the store's rate"
    Limit(sample, limit) => {
      let what = match limit {
        Entries => "sample numbers"
        Length => "waveform length"
        Memory => "memory"
      }
      logger <+ "\{sample.sound.name()} exceeds the store's \{what}"
    }
    NotFinite(sample) =>
      logger <+ "\{sample.sound.name()} has a non-finite sample"
  }
}

///|
struct Recording {
  rate : Double
  waveform : FixedArray[Float]
  layout : @moondsp.PcmLayout
}

///|
/// Snapshot mono PCM. The caller can reuse its mutable array.
pub fn Recording::from_mono(
  waveform : FixedArray[Float],
  rate : @moondsp.SampleRate,
) -> Recording {
  { rate: rate.hz, waveform: waveform.copy(), layout: Mono, }
}

///|
/// Snapshot interleaved left/right PCM. Reject an incomplete final frame.
pub fn Recording::from_stereo(
  waveform : FixedArray[Float],
  rate : @moondsp.SampleRate,
) -> Recording? {
  guard waveform.length() % 2 == 0 else { return None }
  Some({ rate: rate.hz, waveform: waveform.copy(), layout: Stereo, })
}

///|
pub fn Recording::layout(self : Recording) -> @moondsp.PcmLayout {
  self.layout
}

///|
pub fn Recording::frames(self : Recording) -> @moondsp.FrameCount {
  @moondsp.FrameCount(self.waveform.length() / self.layout.width())
}

///|
pub fn Recording::scalar_count(self : Recording) -> @moondsp.ScalarCount {
  @moondsp.ScalarCount(self.waveform.length())
}

///|
/// Interleaved scalar values at the prepared rate.
pub fn Recording::samples(self : Recording) -> ArrayView[Float] {
  self.waveform[:]
}

///|
pub fn recorded() -> Array[@palette.Sample] {
  [
    for sample in @palette.Catalog::standard().samples() if sample.waveform
    is Recorded => sample
  ]
}

///|
/// The mono waveform of a generator.
pub fn generate(
  generator : @palette.Generator,
  rate : @moondsp.SampleRate,
) -> FixedArray[Float] {
  let frames = generator_frame_count(generator, rate.hz)
  match generator {
    Ping => FixedArray::makei(frames, i => ping_at(i, rate.hz))
    Burst => {
      let mut state = BURST_SEED
      FixedArray::makei(frames, i => {
        state = burst_next(state)
        burst_at(i, state, rate.hz)
      })
    }
  }
}

///|
/// Install the generated waveforms from a selection, such as `cue.samples()`.
/// With no selection, install the standard bank's generators.
pub fn load_generated(
  store : @moondsp.SampleStore,
  rate : @moondsp.SampleRate,
  samples~ : ArrayView[@palette.Sample] = @palette.Catalog::standard().samples(),
) -> Unit raise SampleRefused {
  for sample in samples {
    if sample.waveform is Generated(generator) {
      register_pcm(store, sample, generate(generator, rate), layout=Mono)
    }
  }
}

///|
pub fn Recording::register(
  self : Recording,
  store : @moondsp.SampleStore,
  sample : @palette.Sample,
  rate : @moondsp.SampleRate,
) -> Unit raise SampleRefused {
  guard self.rate == rate.hz else { raise OtherRate(self.rate) }
  register_pcm(store, sample, self.waveform, layout=self.layout)
}

///|
/// Register interleaved PCM already at the store rate. Only the store keeps
/// a copy; use Recording instead when retaining PCM for later registration.
pub fn register_pcm(
  store : @moondsp.SampleStore,
  sample : @palette.Sample,
  pcm : FixedArray[Float],
  layout~ : @moondsp.PcmLayout,
) -> Unit raise SampleRefused {
  match
    store.register(
      id=sample.sound.slot,
      pcm,
      layout~,
      root_pitch=sample.sound.root,
    ) {
    None => ()
    Some(Limit(limit)) => raise Limit(sample, limit)
    Some(NotFinite) => raise NotFinite(sample)
  }
}
