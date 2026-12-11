// A Double mirror of `HitVoice` built from the unchanged production parts
// (`Oscillator`, `ParamRamp`, `Adsr`, `PhaseStep`): the reference for the
// short after-strike comparison and the host timing baseline. On a board the
// baseline is STRIKE's own voice.

///|
/// One hit in authoring units: Hz, ratios, turns, seconds.
priv struct Hit {
  hz : Double
  ratio : Double
  peak_turns : Double
  decay_s : Double
  depth_decay_share : Double
  pitch_drop_ratio : Double
  drive : Double
}

///|
/// A voice's attack (and glide) and pitch-drop decay, in seconds.
priv struct Timing {
  attack_s : Double
  drop_s : Double
}

///|
/// STRIKE's: a 3 ms attack and glide and a 35 ms pitch drop.
fn strike_timing() -> Timing {
  { attack_s: 0.003, drop_s: 0.035, }
}

///|
/// Power-of-two lengths in samples, whose increments the Double `Adsr`
/// accumulates without rounding, so it ends each stage on the exact tick:
/// the comparison then sees precision, not stage timing.
fn exact_timing() -> Timing {
  { attack_s: 128.0 / RATE, drop_s: 2048.0 / RATE, }
}

///|
/// A kick-like hit: a 12-semitone drop, and drive.
fn kick(timing : Timing) -> Hit {
  let exact = timing.attack_s == exact_timing().attack_s
  {
    hz: 55.0,
    ratio: 1.5,
    peak_turns: 0.6,
    decay_s: if exact {
      16384.0 / RATE
    } else {
      0.3
    },
    depth_decay_share: if exact {
      0.25
    } else {
      0.3
    },
    pitch_drop_ratio: 2.0,
    drive: 1.5,
  }
}

///|
/// A snare-like hit: brighter, shorter, no drop.
fn snare(timing : Timing) -> Hit {
  let exact = timing.attack_s == exact_timing().attack_s
  {
    hz: 180.0,
    ratio: 2.3,
    peak_turns: 0.35,
    decay_s: if exact {
      8192.0 / RATE
    } else {
      0.15
    },
    depth_decay_share: if exact {
      0.25
    } else {
      0.3
    },
    pitch_drop_ratio: 1.0,
    drive: 1.0,
  }
}

///|
fn Hit::tuning(self : Hit, timing : Timing) -> @float_voice.HitTuning {
  @float_voice.HitTuning(
    step_turns=self.hz / RATE,
    ratio=self.ratio,
    peak_turns=self.peak_turns,
    decay_samples=self.decay_s * RATE,
    depth_decay_share=self.depth_decay_share,
    pitch_drop_ratio=self.pitch_drop_ratio,
    pitch_drop_decay_samples=timing.drop_s * RATE,
    drive=self.drive,
  )
}

///|
fn float_voice(hit : Hit, timing : Timing) -> @float_voice.HitVoice {
  @float_voice.HitVoice(
    attack_samples=timing.attack_s * RATE,
    glide_samples=@math.ceil(timing.attack_s * RATE).to_int(),
    tuning=hit.tuning(timing),
  )
}

///|
#derive(Eq)
priv struct Turns(Double)

///|
impl @dsp.Smoothable for Turns with fn toward(current, target, keep) {
  Turns(keep * current.0 + (1.0 - keep) * target.0)
}

///|
priv struct DoubleHitVoice {
  timing : Timing
  amplitude : @dsp.Adsr
  depth : @dsp.Adsr
  pitch_drop : @dsp.Adsr
  pitch : @dsp.ParamRamp[Turns]
  modulator_pitch : @dsp.ParamRamp[Turns]
  drop_pitch : @dsp.ParamRamp[Turns]
  drop_modulator_pitch : @dsp.ParamRamp[Turns]
  drive : @dsp.ParamRamp[Turns]
  peak : @dsp.ParamRamp[Turns]
  carrier : @dsp.Oscillator
  modulator : @dsp.Oscillator
}

///|
fn seconds(s : Double) -> @dsp.StageTime {
  @dsp.StageTime::from_valid(s, rate48())
}

///|
fn silent() -> @dsp.SustainLevel {
  @dsp.SustainLevel::from_valid(0.0)
}

///|
fn DoubleHitVoice::DoubleHitVoice(hit : Hit, timing : Timing) -> DoubleHitVoice {
  let envelope = (decay : Double) => {
    @dsp.Adsr(
      attack=seconds(timing.attack_s),
      decay=seconds(decay),
      sustain=silent(),
      release=seconds(0.0),
    )
  }
  let glide = @dsp.RampTime::from_valid(timing.attack_s, rate48())
  let ramp = (value : Double) => @dsp.ParamRamp(Turns(value), duration=glide)
  let step = hit.hz / RATE
  {
    timing,
    amplitude: envelope(hit.decay_s),
    depth: envelope(hit.depth_decay_share * hit.decay_s),
    pitch_drop: envelope(timing.drop_s),
    pitch: ramp(step),
    modulator_pitch: ramp(step * hit.ratio),
    drop_pitch: ramp(step * hit.pitch_drop_ratio),
    drop_modulator_pitch: ramp(step * hit.ratio * hit.pitch_drop_ratio),
    drive: ramp(hit.drive),
    peak: ramp(hit.peak_turns),
    carrier: @dsp.Oscillator(),
    modulator: @dsp.Oscillator(),
  }
}

///|
fn DoubleHitVoice::strike(self : DoubleHitVoice, hit : Hit) -> Unit {
  let step = hit.hz / RATE
  let targets = [
    (self.pitch, step),
    (self.modulator_pitch, step * hit.ratio),
    (self.drop_pitch, step * hit.pitch_drop_ratio),
    (self.drop_modulator_pitch, step * hit.ratio * hit.pitch_drop_ratio),
    (self.drive, hit.drive),
  ]
  let from_silence = self.amplitude.level() == 0.0
  for target in targets {
    if from_silence {
      target.0.reset(Turns(target.1))
    } else {
      target.0.set_target(Turns(target.1))
    }
  }
  if self.depth.level() == 0.0 {
    self.peak.reset(Turns(hit.peak_turns))
  } else {
    self.peak.set_target(Turns(hit.peak_turns))
  }
  if hit.pitch_drop_ratio > 1.0 {
    self.pitch_drop.configure(
      attack=seconds(if from_silence { 0.0 } else { self.timing.attack_s }),
      decay=seconds(self.timing.drop_s),
      sustain=silent(),
      release=seconds(0.0),
    )
    self.pitch_drop.gate_on()
  } else {
    self.pitch_drop.reset()
  }
  for
    envelope in [
      (self.amplitude, hit.decay_s),
      (self.depth, hit.depth_decay_share * hit.decay_s),
    ] {
    envelope.0.configure(
      attack=seconds(self.timing.attack_s),
      decay=seconds(envelope.1),
      sustain=silent(),
      release=seconds(0.0),
    )
    envelope.0.gate_on()
  }
}

///|
fn DoubleHitVoice::tick(self : DoubleHitVoice) -> Double {
  let base_pitch = self.pitch.tick().0
  let base_modulator = self.modulator_pitch.tick().0
  ignore(self.pitch_drop.tick())
  let drop = self.pitch_drop.level()
  let curve = drop * drop
  let carrier_turns = curve * self.drop_pitch.tick().0 +
    (1.0 - curve) * base_pitch
  let modulator_turns = curve * self.drop_modulator_pitch.tick().0 +
    (1.0 - curve) * base_modulator
  let modulation = self.modulator
    .tick_sine(
      step=@dsp.PhaseStep::from_valid(modulator_turns * RATE, rate48()),
    )
    .to_double()
  let offset = self.depth.tick().to_double() * self.peak.tick().0 * modulation
  let carrier = self.carrier
    .tick_sine(
      step=@dsp.PhaseStep::from_valid(carrier_turns * RATE, rate48()),
      phase_offset_turns=Float::from_double(offset),
    )
    .to_double()
  let raw = self.amplitude.tick().to_double() * carrier
  let d = self.drive.tick().0
  d * raw / (1.0 + (d - 1.0) * raw.abs())
}
