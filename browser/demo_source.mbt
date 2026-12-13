///|
const DEMO_NOISE_SEED : UInt32 = 0x6D2B79F5U

///|
/// Encapsulates the mutable oscillator + noise state used by the browser
/// demo tick functions.  Each WASM entry point (root, browser/, browser_test/)
/// creates its own instance so module-level mutable globals stay per-package.
priv struct DemoSource {
  oscillator : @moondsp.Oscillator
  noise : @moondsp.Noise
  sample_rate : @moondsp.SampleRate
}

///|
fn DemoSource::DemoSource(sample_rate : @moondsp.SampleRate) -> DemoSource {
  {
    oscillator: @moondsp.Oscillator(),
    noise: @moondsp.Noise(DEMO_NOISE_SEED),
    sample_rate,
  }
}

///|
/// Reset oscillator and noise state to the start of the waveform.
fn DemoSource::reset(self : DemoSource) -> Unit {
  self.oscillator.reset()
  self.noise.reset(DEMO_NOISE_SEED)
}

///|
/// Generate one sample from the selected source.
///
/// Source ids:
/// - `0`: sine (default)
/// - `1`: saw
/// - `2`: square
/// - `3`: triangle
/// - `4`: noise
///
/// The browser passes `freq_hz` as a plain number on every call, so it is
/// checked here. JavaScript gets a number back and no error, so a non-finite
/// frequency gives 0.0 and leaves the source unchanged.
fn DemoSource::tick_source(
  self : DemoSource,
  source_id~ : Int32,
  freq_hz~ : Double,
) -> Float {
  let waveform = match source_id {
    1 => @moondsp.Waveform::Saw
    2 => @moondsp.Waveform::Square
    3 => @moondsp.Waveform::Triangle
    4 => return self.noise.tick()
    _ => @moondsp.Waveform::Sine
  }
  guard !freq_hz.is_nan() && !freq_hz.is_inf() else { return 0.0 }
  self.oscillator.tick_waveform(
    waveform~,
    step=@moondsp.PhaseStep::assume_valid_hz(freq_hz, self.sample_rate),
  )
}
