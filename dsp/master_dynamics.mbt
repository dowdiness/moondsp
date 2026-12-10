///|
const DEFAULT_ATTACK_SECONDS : Double = 0.010

///|
const DEFAULT_RELEASE_SECONDS : Double = 0.120

///|
const MIN_THRESHOLD_DB : Double = -36.0

///|
const MAX_COMPRESSOR_RATIO : Double = 20.0

///|
const MAX_ATTACK_SECONDS : Double = 1.0

///|
const MAX_RELEASE_SECONDS : Double = 2.0

///|
const MAX_MAKEUP_GAIN_DB : Double = 12.0

///|
/// Soft-clipper knee drops from 1.0 (transparent bypass) down to 0.35 at full drive.
const CLIP_KNEE_SPAN : Double = 0.65

///|
/// Validated master bus dynamics configuration: a stereo-linked bus compressor
/// followed by a C2-continuous, unity-gain soft-knee `tanh` clipper.
///
/// The default configuration (`drive=0.0`, `ratio=1.0`, `makeup_gain_db=0.0`)
/// is transparent: `MasterDynamics::process` bypasses it without touching audio.
#valtype
#derive(Eq, Debug)
pub struct MasterDynamicsConfig {
  priv drive : Double
  priv threshold_db : Double
  priv ratio : Double
  priv attack : Double
  priv release : Double
  priv makeup_gain_db : Double
}

///|
pub fn MasterDynamicsConfig::MasterDynamicsConfig(
  drive~ : Double = 0.0,
  threshold_db~ : Double = 0.0,
  ratio~ : Double = 1.0,
  attack~ : Double = DEFAULT_ATTACK_SECONDS,
  release~ : Double = DEFAULT_RELEASE_SECONDS,
  makeup_gain_db~ : Double = 0.0,
) -> MasterDynamicsConfig raise DspValueError {
  guard is_finite(drive) && drive >= 0.0 && drive <= 1.0 else {
    raise InvalidDrive(drive)
  }
  guard is_finite(threshold_db) &&
    threshold_db >= MIN_THRESHOLD_DB &&
    threshold_db <= 0.0 else {
    raise InvalidThresholdDb(threshold_db)
  }
  guard is_finite(ratio) && ratio >= 1.0 && ratio <= MAX_COMPRESSOR_RATIO else {
    raise InvalidCompressorRatio(ratio)
  }
  guard is_finite_positive(attack) && attack <= MAX_ATTACK_SECONDS else {
    raise InvalidDynamicsTime(attack)
  }
  guard is_finite_positive(release) && release <= MAX_RELEASE_SECONDS else {
    raise InvalidDynamicsTime(release)
  }
  guard is_finite(makeup_gain_db) &&
    makeup_gain_db >= 0.0 &&
    makeup_gain_db <= MAX_MAKEUP_GAIN_DB else {
    raise InvalidMakeupGainDb(makeup_gain_db)
  }
  { drive, threshold_db, ratio, attack, release, makeup_gain_db, }
}

///|
/// Musical macro constructor mapping normalized `drive` (`0..1`) and
/// `compression` (`0..1`) amounts to calibrated stereo bus dynamics parameters.
///
/// `compression == 0.0` leaves the compressor and makeup gain bypassed;
/// `compression > 0.0` scales threshold (`-6` to `-20 dB`), ratio (`1:1` to
/// `4:1`), and makeup gain (`0` to `+3.5 dB`) with 10 ms attack / 120 ms release.
pub fn MasterDynamicsConfig::glue(
  drive~ : Double = 0.0,
  compression~ : Double = 0.0,
) -> MasterDynamicsConfig raise DspValueError {
  guard is_finite(drive) && drive >= 0.0 && drive <= 1.0 else {
    raise InvalidDrive(drive)
  }
  guard is_finite(compression) && compression >= 0.0 && compression <= 1.0 else {
    raise InvalidCompression(compression)
  }
  if compression == 0.0 {
    {
      drive,
      threshold_db: 0.0,
      ratio: 1.0,
      attack: DEFAULT_ATTACK_SECONDS,
      release: DEFAULT_RELEASE_SECONDS,
      makeup_gain_db: 0.0,
    }
  } else {
    {
      drive,
      threshold_db: -6.0 - 14.0 * compression,
      ratio: 1.0 + 3.0 * compression,
      attack: DEFAULT_ATTACK_SECONDS,
      release: DEFAULT_RELEASE_SECONDS,
      makeup_gain_db: 3.5 * compression,
    }
  }
}

///|
/// Transparent default master dynamics configuration (compressor and soft
/// clipper both bypassed).
pub fn MasterDynamicsConfig::default() -> MasterDynamicsConfig {
  {
    drive: 0.0,
    threshold_db: 0.0,
    ratio: 1.0,
    attack: DEFAULT_ATTACK_SECONDS,
    release: DEFAULT_RELEASE_SECONDS,
    makeup_gain_db: 0.0,
  }
}

///|
pub fn MasterDynamicsConfig::drive(self : MasterDynamicsConfig) -> Double {
  self.drive
}

///|
pub fn MasterDynamicsConfig::threshold_db(
  self : MasterDynamicsConfig,
) -> Double {
  self.threshold_db
}

///|
pub fn MasterDynamicsConfig::ratio(self : MasterDynamicsConfig) -> Double {
  self.ratio
}

///|
pub fn MasterDynamicsConfig::attack(self : MasterDynamicsConfig) -> Double {
  self.attack
}

///|
pub fn MasterDynamicsConfig::release(self : MasterDynamicsConfig) -> Double {
  self.release
}

///|
pub fn MasterDynamicsConfig::makeup_gain_db(
  self : MasterDynamicsConfig,
) -> Double {
  self.makeup_gain_db
}

///|
/// True when both the compressor/makeup stage and soft clipper are inactive.
pub fn MasterDynamicsConfig::is_transparent(
  self : MasterDynamicsConfig,
) -> Bool {
  self.drive == 0.0 && self.ratio == 1.0 && self.makeup_gain_db == 0.0
}

///|
fn decibels_to_linear_gain(decibels : Double) -> Float {
  Float::from_double(@math.pow(10.0, decibels / 20.0))
}

///|
fn one_pole_smoothing_coeff(seconds : Double, sample_rate : Double) -> Float {
  let samples = seconds * sample_rate
  if samples <= 0.0 {
    (1.0 : Float)
  } else {
    Float::from_double(1.0 - @math.exp(-1.0 / samples))
  }
}

///|
fn finite_or_silence(sample : Float) -> Float {
  if sample.is_nan() || sample.is_inf() {
    (0.0 : Float)
  } else {
    sample
  }
}

///|
fn stereo_peak_amplitude(left_sample : Float, right_sample : Float) -> Float {
  let zero : Float = 0.0
  let left_amplitude = if left_sample < zero {
    -left_sample
  } else {
    left_sample
  }
  let right_amplitude = if right_sample < zero {
    -right_sample
  } else {
    right_sample
  }
  if left_amplitude >= right_amplitude {
    left_amplitude
  } else {
    right_amplitude
  }
}

///|
fn follow_peak_envelope(
  current_envelope : Float,
  peak : Float,
  attack_coeff : Float,
  release_coeff : Float,
) -> Float {
  let coeff = if peak > current_envelope { attack_coeff } else { release_coeff }
  current_envelope + coeff * (peak - current_envelope)
}

///|
fn compression_gain(
  envelope : Float,
  threshold_linear : Float,
  reduction_exponent : Float,
  makeup_gain : Float,
) -> Float {
  let zero : Float = 0.0
  if envelope > threshold_linear && reduction_exponent > zero {
    let gain_reduction = Float::from_double(
      @math.pow(
        (threshold_linear / envelope).to_double(),
        reduction_exponent.to_double(),
      ),
    )
    gain_reduction * makeup_gain
  } else {
    makeup_gain
  }
}

///|
/// C2-continuous, odd-symmetric soft-knee saturation with unity gain for
/// `|sample| <= knee` and an asymptotic ceiling of `±1.0` above `knee`.
fn soft_clip_above_knee(
  sample : Float,
  knee : Float,
  headroom : Float,
) -> Float {
  let zero : Float = 0.0
  let amplitude = if sample < zero { -sample } else { sample }
  if amplitude <= knee {
    return sample
  }
  let overshoot = (amplitude - knee) / headroom
  let shaped_amplitude = knee +
    headroom * Float::from_double(@math.tanh(overshoot.to_double()))
  if sample < zero {
    -shaped_amplitude
  } else {
    shaped_amplitude
  }
}

///|
/// Allocation-free stereo-linked master bus dynamics processor: an optional
/// peak-envelope bus compressor with makeup gain followed by an optional
/// unity-gain soft-knee `tanh` clipper.
pub struct MasterDynamics {
  priv sample_rate : Double
  priv mut config : MasterDynamicsConfig
  priv mut threshold_linear : Float
  priv mut reduction_exponent : Float
  priv mut attack_coeff : Float
  priv mut release_coeff : Float
  priv mut makeup_gain : Float
  priv mut clip_knee : Float
  priv mut clip_headroom : Float
  priv mut envelope : Float
}

///|
pub fn MasterDynamics::MasterDynamics(
  sample_rate : SampleRate,
  config~ : MasterDynamicsConfig = MasterDynamicsConfig::default(),
) -> MasterDynamics {
  let processor : MasterDynamics = {
    sample_rate: sample_rate.hz(),
    config,
    threshold_linear: (1.0 : Float),
    reduction_exponent: (0.0 : Float),
    attack_coeff: (1.0 : Float),
    release_coeff: (1.0 : Float),
    makeup_gain: (1.0 : Float),
    clip_knee: (1.0 : Float),
    clip_headroom: (0.0 : Float),
    envelope: (0.0 : Float),
  }
  processor.configure(config)
  processor
}

///|
pub fn MasterDynamics::config(self : MasterDynamics) -> MasterDynamicsConfig {
  self.config
}

///|
/// Update dynamics parameters in place without allocating.
pub fn MasterDynamics::configure(
  self : MasterDynamics,
  config : MasterDynamicsConfig,
) -> Unit {
  self.config = config
  self.threshold_linear = decibels_to_linear_gain(config.threshold_db)
  self.reduction_exponent = Float::from_double(1.0 - 1.0 / config.ratio)
  self.attack_coeff = one_pole_smoothing_coeff(config.attack, self.sample_rate)
  self.release_coeff = one_pole_smoothing_coeff(
    config.release,
    self.sample_rate,
  )
  self.makeup_gain = decibels_to_linear_gain(config.makeup_gain_db)
  let headroom = config.drive * CLIP_KNEE_SPAN
  self.clip_knee = Float::from_double(1.0 - headroom)
  self.clip_headroom = Float::from_double(headroom)
}

///|
/// Clear the detector envelope state (e.g. when restarting playback).
pub fn MasterDynamics::reset(self : MasterDynamics) -> Unit {
  self.envelope = (0.0 : Float)
}

///|
/// Process `buffer` in place for one audio block. When configured transparently,
/// returns immediately without modifying any sample.
pub fn MasterDynamics::process(
  self : MasterDynamics,
  context : DspContext,
  buffer : StereoBuffer,
) -> Unit {
  let sample_count = effective_sample_count(context, buffer.left())
  if sample_count <= 0 || self.config.is_transparent() {
    return
  }
  let left = buffer.left()
  let right = buffer.right()
  let threshold_linear = self.threshold_linear
  let reduction_exponent = self.reduction_exponent
  let attack_coeff = self.attack_coeff
  let release_coeff = self.release_coeff
  let makeup_gain = self.makeup_gain
  let clip_knee = self.clip_knee
  let clip_headroom = self.clip_headroom
  let zero : Float = 0.0
  let unity : Float = 1.0
  let compressor_active = reduction_exponent > zero || makeup_gain != unity
  let clipper_active = clip_headroom > zero
  let mut envelope = self.envelope
  for sample_index in 0..<sample_count {
    let mut left_sample = finite_or_silence(left.get(sample_index))
    let mut right_sample = finite_or_silence(right.get(sample_index))
    if compressor_active {
      let peak = stereo_peak_amplitude(left_sample, right_sample)
      envelope = follow_peak_envelope(
        envelope, peak, attack_coeff, release_coeff,
      )
      let gain = compression_gain(
        envelope, threshold_linear, reduction_exponent, makeup_gain,
      )
      left_sample = left_sample * gain
      right_sample = right_sample * gain
    }
    if clipper_active {
      left_sample = soft_clip_above_knee(left_sample, clip_knee, clip_headroom)
      right_sample = soft_clip_above_knee(
        right_sample, clip_knee, clip_headroom,
      )
    }
    left.set(sample_index, left_sample)
    right.set(sample_index, right_sample)
  }
  self.envelope = envelope
}
