///|
const MASTER_DYNAMICS_DEFAULT_ATTACK : Double = 0.010

///|
const MASTER_DYNAMICS_DEFAULT_RELEASE : Double = 0.120

///|
const MASTER_DYNAMICS_MIN_THRESHOLD_DB : Double = -36.0

///|
const MASTER_DYNAMICS_MAX_RATIO : Double = 20.0

///|
const MASTER_DYNAMICS_MAX_ATTACK : Double = 1.0

///|
const MASTER_DYNAMICS_MAX_RELEASE : Double = 2.0

///|
const MASTER_DYNAMICS_MAX_MAKEUP_DB : Double = 12.0

///|
/// Soft-clipper knee drops from 1.0 (bypass) down to 0.35 at full drive.
const MASTER_DYNAMICS_CLIP_KNEE_SPAN : Double = 0.65

///|
/// Validated master bus dynamics configuration (stereo-linked bus compressor
/// followed by a C2-continuous unity-gain soft-knee `tanh` clipper).
///
/// The default configuration (`drive=0.0`, `ratio=1.0`, `makeup_db=0.0`) is
/// transparent: `MasterDynamics::process` bypasses it with zero modification.
#valtype
#derive(Eq, Debug)
pub struct MasterDynamicsConfig {
  priv drive : Double
  priv threshold_db : Double
  priv ratio : Double
  priv attack : Double
  priv release : Double
  priv makeup_db : Double
}

///|
pub fn MasterDynamicsConfig::MasterDynamicsConfig(
  drive~ : Double = 0.0,
  threshold_db~ : Double = 0.0,
  ratio~ : Double = 1.0,
  attack~ : Double = MASTER_DYNAMICS_DEFAULT_ATTACK,
  release~ : Double = MASTER_DYNAMICS_DEFAULT_RELEASE,
  makeup_db~ : Double = 0.0,
) -> MasterDynamicsConfig raise DspValueError {
  guard is_finite(drive) && drive >= 0.0 && drive <= 1.0 else {
    raise InvalidDrive(drive)
  }
  guard is_finite(threshold_db) &&
    threshold_db >= MASTER_DYNAMICS_MIN_THRESHOLD_DB &&
    threshold_db <= 0.0 else {
    raise InvalidThresholdDb(threshold_db)
  }
  guard is_finite(ratio) && ratio >= 1.0 && ratio <= MASTER_DYNAMICS_MAX_RATIO else {
    raise InvalidCompressorRatio(ratio)
  }
  guard is_finite_positive(attack) && attack <= MASTER_DYNAMICS_MAX_ATTACK else {
    raise InvalidDynamicsTime(attack)
  }
  guard is_finite_positive(release) && release <= MASTER_DYNAMICS_MAX_RELEASE else {
    raise InvalidDynamicsTime(release)
  }
  guard is_finite(makeup_db) &&
    makeup_db >= 0.0 &&
    makeup_db <= MASTER_DYNAMICS_MAX_MAKEUP_DB else {
    raise InvalidMakeupDb(makeup_db)
  }
  { drive, threshold_db, ratio, attack, release, makeup_db, }
}

///|
/// Musical macro constructor mapping normalized `drive` (`0..1`) and `comp`
/// (`0..1`) amounts to calibrated stereo bus dynamics parameters.
///
/// `comp == 0.0` leaves the compressor and makeup gain bypassed; `comp > 0.0`
/// scales threshold (`-6` to `-20 dB`), ratio (`1:1` to `4:1`), and makeup
/// gain (`0` to `+3.5 dB`) with 10 ms attack / 120 ms release.
pub fn MasterDynamicsConfig::glue(
  drive~ : Double = 0.0,
  comp~ : Double = 0.0,
) -> MasterDynamicsConfig raise DspValueError {
  guard is_finite(drive) && drive >= 0.0 && drive <= 1.0 else {
    raise InvalidDrive(drive)
  }
  guard is_finite(comp) && comp >= 0.0 && comp <= 1.0 else {
    raise InvalidCompAmount(comp)
  }
  if comp == 0.0 {
    {
      drive,
      threshold_db: 0.0,
      ratio: 1.0,
      attack: MASTER_DYNAMICS_DEFAULT_ATTACK,
      release: MASTER_DYNAMICS_DEFAULT_RELEASE,
      makeup_db: 0.0,
    }
  } else {
    {
      drive,
      threshold_db: -6.0 - 14.0 * comp,
      ratio: 1.0 + 3.0 * comp,
      attack: MASTER_DYNAMICS_DEFAULT_ATTACK,
      release: MASTER_DYNAMICS_DEFAULT_RELEASE,
      makeup_db: 3.5 * comp,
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
    attack: MASTER_DYNAMICS_DEFAULT_ATTACK,
    release: MASTER_DYNAMICS_DEFAULT_RELEASE,
    makeup_db: 0.0,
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
pub fn MasterDynamicsConfig::makeup_db(self : MasterDynamicsConfig) -> Double {
  self.makeup_db
}

///|
/// True when both the compressor/makeup stage and soft clipper are inactive.
pub fn MasterDynamicsConfig::is_transparent(
  self : MasterDynamicsConfig,
) -> Bool {
  self.drive == 0.0 && self.ratio == 1.0 && self.makeup_db == 0.0
}

///|
fn db_to_linear(db : Double) -> Float {
  Float::from_double(@math.pow(10.0, db / 20.0))
}

///|
fn smoothing_coeff(seconds : Double, sample_rate : Double) -> Float {
  let samples = seconds * sample_rate
  if samples <= 0.0 {
    (1.0 : Float)
  } else {
    Float::from_double(1.0 - @math.exp(-1.0 / samples))
  }
}

///|
/// C2-continuous, odd-symmetric soft-knee saturation with unity gain for
/// `|sample| <= knee` and an asymptotic ceiling of `±1.0` above `knee`.
fn soft_clip_sample(sample : Float, knee : Float, headroom : Float) -> Float {
  let zero : Float = 0.0
  let mag = if sample < zero { -sample } else { sample }
  if mag <= knee {
    return sample
  }
  let shaped = knee +
    headroom *
    Float::from_double(@math.tanh(((mag - knee) / headroom).to_double()))
  if sample < zero {
    -shaped
  } else {
    shaped
  }
}

///|
/// Allocation-free stereo-linked master bus dynamics processor: an optional
/// peak-envelope bus compressor with makeup gain followed by an optional
/// unity-gain soft-knee `tanh` clipper.
pub struct MasterDynamics {
  priv sample_rate : Double
  priv mut config : MasterDynamicsConfig
  priv mut threshold_lin : Float
  priv mut comp_exponent : Float
  priv mut attack_coeff : Float
  priv mut release_coeff : Float
  priv mut makeup_gain : Float
  priv mut clip_knee : Float
  priv mut clip_headroom : Float
  priv mut env : Float
}

///|
pub fn MasterDynamics::MasterDynamics(
  sample_rate : SampleRate,
  config~ : MasterDynamicsConfig = MasterDynamicsConfig::default(),
) -> MasterDynamics {
  let processor : MasterDynamics = {
    sample_rate: sample_rate.hz(),
    config,
    threshold_lin: (1.0 : Float),
    comp_exponent: (0.0 : Float),
    attack_coeff: (1.0 : Float),
    release_coeff: (1.0 : Float),
    makeup_gain: (1.0 : Float),
    clip_knee: (1.0 : Float),
    clip_headroom: (0.0 : Float),
    env: (0.0 : Float),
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
  self.threshold_lin = db_to_linear(config.threshold_db)
  self.comp_exponent = Float::from_double(1.0 - 1.0 / config.ratio)
  self.attack_coeff = smoothing_coeff(config.attack, self.sample_rate)
  self.release_coeff = smoothing_coeff(config.release, self.sample_rate)
  self.makeup_gain = db_to_linear(config.makeup_db)
  let headroom = config.drive * MASTER_DYNAMICS_CLIP_KNEE_SPAN
  self.clip_knee = Float::from_double(1.0 - headroom)
  self.clip_headroom = Float::from_double(headroom)
}

///|
/// Clear the detector envelope state (e.g. when restarting playback).
pub fn MasterDynamics::reset(self : MasterDynamics) -> Unit {
  self.env = (0.0 : Float)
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
  let threshold_lin = self.threshold_lin
  let comp_exponent = self.comp_exponent
  let attack_coeff = self.attack_coeff
  let release_coeff = self.release_coeff
  let makeup_gain = self.makeup_gain
  let clip_knee = self.clip_knee
  let clip_headroom = self.clip_headroom
  let zero : Float = 0.0
  let one : Float = 1.0
  let comp_active = comp_exponent > zero || makeup_gain != one
  let clip_active = clip_headroom > zero
  let mut env = self.env
  for i in 0..<sample_count {
    let raw_l = left.get(i)
    let raw_r = right.get(i)
    let mut l = if raw_l.is_nan() || raw_l.is_inf() { zero } else { raw_l }
    let mut r = if raw_r.is_nan() || raw_r.is_inf() { zero } else { raw_r }
    if comp_active {
      let abs_l = if l < zero { -l } else { l }
      let abs_r = if r < zero { -r } else { r }
      let peak = if abs_l >= abs_r { abs_l } else { abs_r }
      let coeff = if peak > env { attack_coeff } else { release_coeff }
      env = env + coeff * (peak - env)
      let gain = if env > threshold_lin && comp_exponent > zero {
        Float::from_double(
          @math.pow(
            (threshold_lin / env).to_double(),
            comp_exponent.to_double(),
          ),
        ) *
        makeup_gain
      } else {
        makeup_gain
      }
      l = l * gain
      r = r * gain
    }
    if clip_active {
      l = soft_clip_sample(l, clip_knee, clip_headroom)
      r = soft_clip_sample(r, clip_knee, clip_headroom)
    }
    left.set(i, l)
    right.set(i, r)
  }
  self.env = env
}
