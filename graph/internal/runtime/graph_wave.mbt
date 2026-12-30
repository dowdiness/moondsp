///|
/// A wave that is played. A saw and a square jump, which makes tones that belong to
/// no pitch, so their steps are rounded over two samples.
priv enum Wave {
  Smooth(Oscillator, @dsp.Waveform)
  Stepped(@dsp.BandLimitedOscillator, @dsp.BandLimitedWaveform)
}

///|
fn Wave::Wave(waveform : @dsp.Waveform) -> Wave {
  match waveform {
    Sine | Triangle => Smooth(Oscillator(), waveform)
    Saw => Stepped(BandLimitedOscillator(), Saw)
    Square => Stepped(BandLimitedOscillator(), Square)
  }
}

///|
fn Wave::tick(self : Wave, step : @dsp.PhaseStep) -> Float {
  match self {
    Smooth(osc, waveform) => osc.tick_waveform(waveform~, step~)
    Stepped(osc, waveform) => osc.tick_waveform(waveform~, step~)
  }
}

///|
/// Read `phase_offset_turns` away from the phase.
fn Wave::tick_offset(
  self : Wave,
  step : @dsp.PhaseStep,
  phase_offset_turns : Float,
) -> Float {
  match self {
    Smooth(osc, waveform) =>
      osc.tick_waveform_offset(waveform~, step~, phase_offset_turns~)
    Stepped(osc, waveform) =>
      osc.tick_waveform_offset(waveform~, step~, phase_offset_turns~)
  }
}

///|
fn Wave::reset(self : Wave) -> Unit {
  match self {
    Smooth(osc, _) => osc.reset()
    Stepped(osc, _) => osc.reset()
  }
}
