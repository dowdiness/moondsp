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
fn Hit::tuning(
  self : Hit,
  timing : Timing,
) -> @study.HitTuning raise @float_voice.InvalidSetting {
  @study.HitTuning(
    step_turns=self.hz / RATE,
    ratio=self.ratio,
    peak_turns=self.peak_turns,
    decay_s=self.decay_s,
    depth_decay_share=self.depth_decay_share,
    pitch_drop_ratio=self.pitch_drop_ratio,
    pitch_drop_decay_s=timing.drop_s,
    drive=self.drive,
    sample_rate=rate(),
  )
}

///|
fn float_voice(
  hit : Hit,
  timing : Timing,
) -> @study.HitVoice raise @float_voice.InvalidSetting {
  @study.HitVoice(
    attack_s=timing.attack_s,
    sample_rate=rate(),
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
/// A hit prepared for the Double mirror, as `HitTuning` is for the candidate
/// voice: steps in turns and stage times, validated outside the strike.
priv struct DoubleTuning {
  step : Double
  modulator_step : Double
  drop_step : Double
  drop_modulator_step : Double
  drive : Double
  peak_turns : Double
  has_drop : Bool
  amplitude_decay : @dsp.StageTime
  depth_decay : @dsp.StageTime
}

///|
fn Hit::double_tuning(self : Hit) -> DoubleTuning {
  let step = self.hz / RATE
  {
    step,
    modulator_step: step * self.ratio,
    drop_step: step * self.pitch_drop_ratio,
    drop_modulator_step: step * self.ratio * self.pitch_drop_ratio,
    drive: self.drive,
    peak_turns: self.peak_turns,
    has_drop: self.pitch_drop_ratio > 1.0,
    amplitude_decay: seconds(self.decay_s),
    depth_decay: seconds(self.depth_decay_share * self.decay_s),
  }
}

///|
priv struct DoubleHitVoice {
  timing : Timing
  rate : @dsp.SampleRate
  instant : @dsp.StageTime
  attack : @dsp.StageTime
  drop_decay : @dsp.StageTime
  silent : @dsp.SustainLevel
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
fn DoubleHitVoice::DoubleHitVoice(hit : Hit, timing : Timing) -> DoubleHitVoice {
  let silent = @dsp.SustainLevel::from_valid(0.0)
  let instant = seconds(0.0)
  let attack = seconds(timing.attack_s)
  let envelope = (decay : Double) => {
    @dsp.Adsr(attack~, decay=seconds(decay), sustain=silent, release=instant)
  }
  let glide = @dsp.RampTime::from_valid(timing.attack_s, rate48())
  let ramp = (value : Double) => @dsp.ParamRamp(Turns(value), duration=glide)
  let step = hit.hz / RATE
  {
    timing,
    rate: rate48(),
    instant,
    attack,
    drop_decay: seconds(timing.drop_s),
    silent,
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
/// Jump to `value` from silence, else glide to it.
fn retune(
  ramp : @dsp.ParamRamp[Turns],
  value : Double,
  from_silence : Bool,
) -> Unit {
  if from_silence {
    ramp.reset(Turns(value))
  } else {
    ramp.set_target(Turns(value))
  }
}

///|
fn DoubleHitVoice::strike(self : DoubleHitVoice, hit : DoubleTuning) -> Unit {
  let from_silence = self.amplitude.level() == 0.0
  retune(self.pitch, hit.step, from_silence)
  retune(self.modulator_pitch, hit.modulator_step, from_silence)
  retune(self.drop_pitch, hit.drop_step, from_silence)
  retune(self.drop_modulator_pitch, hit.drop_modulator_step, from_silence)
  retune(self.drive, hit.drive, from_silence)
  retune(self.peak, hit.peak_turns, self.depth.level() == 0.0)
  if hit.has_drop {
    self.pitch_drop.configure(
      attack=if from_silence { self.instant } else { self.attack },
      decay=self.drop_decay,
      sustain=self.silent,
      release=self.instant,
    )
    self.pitch_drop.gate_on()
  } else {
    self.pitch_drop.reset()
  }
  self.amplitude.configure(
    attack=self.attack,
    decay=hit.amplitude_decay,
    sustain=self.silent,
    release=self.instant,
  )
  self.amplitude.gate_on()
  self.depth.configure(
    attack=self.attack,
    decay=hit.depth_decay,
    sustain=self.silent,
    release=self.instant,
  )
  self.depth.gate_on()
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
      step=@dsp.PhaseStep::from_valid(modulator_turns * RATE, self.rate),
    )
    .to_double()
  let offset = self.depth.tick().to_double() * self.peak.tick().0 * modulation
  let carrier = self.carrier
    .tick_sine(
      step=@dsp.PhaseStep::from_valid(carrier_turns * RATE, self.rate),
      phase_offset_turns=Float::from_double(offset),
    )
    .to_double()
  let raw = self.amplitude.tick().to_double() * carrier
  let d = self.drive.tick().0
  d * raw / (1.0 + (d - 1.0) * raw.abs())
}
