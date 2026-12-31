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
  SampleRefused(@palette.Sample, @moondsp.SampleRegistrationError)
}

///|
pub impl Show for SampleRefused with fn output(self, logger) {
  let SampleRefused(sample, error) = self
  logger <+ "\{sample.sound.name()} \{error}"
}

///|
pub fn recorded() -> Array[@palette.Sample] {
  [
    for sample in @palette.Catalog::standard().samples() if sample.waveform
    is Bundled => sample
  ]
}

///|
pub fn generate(
  generator : @palette.Generator,
  rate : @moondsp.SampleRate,
) -> @moondsp.Pcm {
  let frames = generator_frame_count(generator, rate.hz)
  let values = match generator {
    Ping => FixedArray::makei(frames, i => ping_at(i, rate.hz))
    Burst => {
      let mut state = BURST_SEED
      FixedArray::makei(frames, i => {
        state = burst_next(state)
        burst_at(i, state, rate.hz)
      })
    }
  }
  { values, layout: Mono, }
}

///|
/// Write the generated waveforms of the standard catalog to a store that the host fills,
/// each to the entry with the number of its slot.
pub fn load_generated(
  store : @moondsp.SampleStore,
  rate : @moondsp.SampleRate,
) -> Unit raise SampleRefused {
  for sample in @palette.Catalog::standard().samples() {
    if sample.waveform is Generated(generator) {
      register_pcm(store, sample, generate(generator, rate))
    }
  }
}

///|
/// Register a waveform for a host that fills the store itself. The store copies it.
pub fn register_pcm(
  store : @moondsp.SampleStore,
  sample : @palette.Sample,
  pcm : @moondsp.Pcm,
) -> Unit raise SampleRefused {
  if store.register(
      id=sample.sound.slot,
      pcm.values,
      layout=pcm.layout,
      root_pitch=sample.sound.root,
    )
    is Some(error) {
    raise SampleRefused(sample, error)
  }
}
