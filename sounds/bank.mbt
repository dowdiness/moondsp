///|
fn ping_length(rate : Double) -> Int32 {
  (rate * 1.5).round().to_int()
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
  (rate * 0.3).round().to_int()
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
  NotMono(Int32)
  OtherRate(Int32)
  Limit(@sound.Sample, @moondsp.SampleLimit)
  /// A sample of the waveform is NaN or infinite.
  NotFinite(@sound.Sample)
}

///|
pub extend SampleRefused with Debug::{to_repr}

///|
pub impl Show for SampleRefused with fn output(self, logger) {
  match self {
    NotMono(channels) =>
      logger.write_string("a recording has \{channels} channels, not 1")
    OtherRate(hz) =>
      logger.write_string("a recording at \{hz} Hz is not at the store's rate")
    Limit(sample, limit) => {
      let what = match limit {
        Entries => "sample numbers"
        Length => "waveform length"
        Memory => "memory"
      }
      logger.write_string("\{sample.name()} exceeds the store's \{what}")
    }
    NotFinite(sample) =>
      logger.write_string("\{sample.name()} has a non-finite sample")
  }
}

///|
pub struct Recording {
  priv rate : Int32
  priv waveform : FixedArray[Float]
}

///|
pub fn Recording::Recording(
  samples : ArrayView[Double],
  sample_rate~ : Int32,
  channels~ : Int32,
) -> Recording raise SampleRefused {
  guard channels == 1 else { raise NotMono(channels) }
  {
    rate: sample_rate,
    waveform: FixedArray::makei(samples.length(), i => {
      Float::from_double(samples[i])
    }),
  }
}

///|
pub fn recorded() -> Array[@sound.Sample] {
  @sound.Catalog::standard().samples().to_owned().filter(sample => sample.source() is Recorded)
}

///|
fn begin(
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
  length : Int32,
) -> Unit raise SampleRefused {
  if store.begin(id=sample.number(), length~, root_pitch=sample.root_pitch())
    is Some(limit) {
    raise Limit(sample, limit)
  }
}

///|
/// Write sample `offset`, below the length `begin` took, of `sample`'s
/// pending waveform.
fn write(
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
  offset : Int32,
  value : Float,
) -> Unit raise SampleRefused {
  match store.write(offset~, sample=value) {
    None => ()
    Some(NotFinite) => raise NotFinite(sample)
    Some(NoRegistration | Offset) =>
      abort("a begun waveform takes every offset below its length")
  }
}

///|
fn load_ping(
  store : @moondsp.SampleStore,
  ping : @sound.Sample,
  hz : Double,
) -> Unit raise SampleRefused {
  let length = ping_length(hz)
  begin(store, ping, length)
  for i in 0..<length {
    write(store, ping, i, ping_at(i, hz))
  }
  ignore(store.commit())
}

///|
fn load_burst(
  store : @moondsp.SampleStore,
  burst : @sound.Sample,
  hz : Double,
) -> Unit raise SampleRefused {
  let length = burst_length(hz)
  begin(store, burst, length)
  let mut state = BURST_SEED
  for i in 0..<length {
    state = burst_next(state)
    write(store, burst, i, burst_at(i, state, hz))
  }
  ignore(store.commit())
}

///|
pub fn load_bank(
  store : @moondsp.SampleStore,
  rate : @moondsp.SampleRate,
  recordings : Array[(@sound.Sample, Recording)],
) -> Unit raise SampleRefused {
  let hz = rate.hz()
  for sample in @sound.Catalog::standard().samples().to_owned() {
    match sample.name() {
      "ping" => load_ping(store, sample, hz)
      "burst" => load_burst(store, sample, hz)
      _ => ()
    }
  }
  for entry in recordings {
    let (sample, recording) = entry
    guard recording.rate.to_double() == hz else {
      raise OtherRate(recording.rate)
    }
    match
      store.register(
        id=sample.number(),
        recording.waveform,
        root_pitch=sample.root_pitch(),
      ) {
      None => ()
      Some(Limit(limit)) => raise Limit(sample, limit)
      Some(NotFinite) => raise NotFinite(sample)
    }
  }
}
