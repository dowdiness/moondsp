///|
fn ping_length(rate : Double) -> Int32 {
  (rate * @sample_bank.PING_SECONDS).round().to_int()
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
fn burst_length(rate : Double) -> Int32 {
  (rate * @sample_bank.BURST_SECONDS).round().to_int()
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
  Limit(@sound.Sound, @moondsp.SampleLimit)
  /// An instrument has no waveform to load.
  NotASample(@sound.Sound)
  /// A sample of the waveform is NaN or infinite.
  NotFinite(@sound.Sound)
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
      logger <+ "\{sample.name()} exceeds the store's \{what}"
    }
    NotASample(sound) => logger <+ "\{sound.name()} is not a sample"
    NotFinite(sample) => logger <+ "\{sample.name()} has a non-finite sample"
  }
}

///|
pub struct Recording {
  priv rate : Double
  priv waveform : FixedArray[Float]
  priv layout : @moondsp.PcmLayout
}

///|
/// Snapshot mono PCM. The caller can reuse its mutable array.
pub fn Recording::from_mono(
  waveform : FixedArray[Float],
  rate : @moondsp.SampleRate,
) -> Recording {
  { rate: rate.hz(), waveform: waveform.copy(), layout: Mono, }
}

///|
/// Snapshot interleaved left/right PCM. Reject an incomplete final frame.
pub fn Recording::from_stereo(
  waveform : FixedArray[Float],
  rate : @moondsp.SampleRate,
) -> Recording? {
  guard waveform.length() % 2 == 0 else { return None }
  Some({ rate: rate.hz(), waveform: waveform.copy(), layout: Stereo, })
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
pub fn recorded() -> Array[@sound.Sound] {
  [
    for sample in @sound.Catalog::standard().samples() if sample.source
    is Sample(waveform=Recorded, ..) => sample
  ]
}

///|
fn slot_of(sample : @sound.Sound) -> Int32 raise SampleRefused {
  guard sample.source is Sample(slot~, ..) else { raise NotASample(sample) }
  slot
}

///|
fn begin(
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  length : Int32,
) -> Unit raise SampleRefused {
  if store.begin(
      id=slot_of(sample),
      layout=Mono,
      frames=@moondsp.FrameCount(length),
      root_pitch=sample.root,
    )
    is Some(limit) {
    raise Limit(sample, limit)
  }
}

///|
fn append(
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  value : Float,
) -> Unit raise SampleRefused {
  match store.append(value) {
    None => ()
    Some(NotFinite) => raise NotFinite(sample)
    Some(NoRegistration | Full) =>
      abort("a begun waveform takes its declared number of samples")
  }
}

///|
fn load_ping(
  store : @moondsp.SampleStore,
  ping : @sound.Sound,
  hz : Double,
) -> Unit raise SampleRefused {
  let length = ping_length(hz)
  begin(store, ping, length)
  for i in 0..<length {
    append(store, ping, ping_at(i, hz))
  }
  ignore(store.commit())
}

///|
fn load_burst(
  store : @moondsp.SampleStore,
  burst : @sound.Sound,
  hz : Double,
) -> Unit raise SampleRefused {
  let length = burst_length(hz)
  begin(store, burst, length)
  let mut state = BURST_SEED
  for i in 0..<length {
    state = burst_next(state)
    append(store, burst, burst_at(i, state, hz))
  }
  ignore(store.commit())
}

///|
/// Install the generated waveforms from a selection, such as `cue.samples()`.
/// With no selection, install the standard bank's generators.
pub fn load_generated(
  store : @moondsp.SampleStore,
  rate : @moondsp.SampleRate,
  samples~ : ArrayView[@sound.Sound] = @sound.Catalog::standard().samples(),
) -> Unit raise SampleRefused {
  for sample in samples {
    match sample.source {
      Sample(waveform=Generated(Ping), ..) =>
        load_ping(store, sample, rate.hz())
      Sample(waveform=Generated(Burst), ..) =>
        load_burst(store, sample, rate.hz())
      Sample(waveform=Recorded, ..) | Instrument(_) => ()
    }
  }
}

///|
pub fn Recording::register(
  self : Recording,
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  rate : @moondsp.SampleRate,
) -> Unit raise SampleRefused {
  guard self.rate == rate.hz() else { raise OtherRate(self.rate) }
  register_pcm(store, sample, self.waveform, layout=self.layout)
}

///|
/// Register interleaved PCM already at the store rate. Only the store keeps
/// a copy; use Recording instead when retaining PCM for later registration.
pub fn register_pcm(
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  pcm : FixedArray[Float],
  layout~ : @moondsp.PcmLayout,
) -> Unit raise SampleRefused {
  let id = slot_of(sample)
  let root_pitch = sample.root
  match store.register(id~, pcm, layout~, root_pitch~) {
    None => ()
    Some(Limit(limit)) => raise Limit(sample, limit)
    Some(NotFinite) => raise NotFinite(sample)
  }
}
