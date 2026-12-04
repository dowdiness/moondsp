///|
const DEMO_NOISE_SEED : UInt32 = 0x6D2B79F5U

///|
/// Encapsulates the mutable oscillator + noise state used by the browser
/// demo tick functions.  Each WASM entry point (root, browser/, browser_test/)
/// creates its own instance so module-level mutable globals stay per-package.
pub struct DemoSource {
  priv oscillator : Oscillator
  priv noise : Noise
}

///|
pub fn DemoSource::DemoSource() -> DemoSource {
  { oscillator: Oscillator(), noise: Noise(DEMO_NOISE_SEED), }
}

///|
/// Reset oscillator and noise state to the start of the waveform.
pub fn DemoSource::reset(self : DemoSource) -> Unit {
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
/// The browser passes `freq_hz` and `sample_rate` as plain numbers on every
/// call, so they are parsed here. JavaScript gets a number back and no
/// error, so an invalid sample rate or frequency gives 0.0 and leaves the
/// source unchanged.
pub fn DemoSource::tick_source(
  self : DemoSource,
  source_id~ : Int32,
  freq_hz~ : Double,
  sample_rate~ : Double,
) -> Double {
  guard is_sample_rate(sample_rate) else { return 0.0 }
  let waveform = match source_id {
    1 => Waveform::Saw
    2 => Waveform::Square
    3 => Waveform::Triangle
    4 => return self.noise.tick()
    _ => Waveform::Sine
  }
  guard is_finite(freq_hz) else { return 0.0 }
  let sample_rate : SampleRate = { hz: sample_rate, }
  self.oscillator.tick_waveform(
    waveform~,
    step=PhaseStep::or_abort(freq_hz, sample_rate),
  )
}
