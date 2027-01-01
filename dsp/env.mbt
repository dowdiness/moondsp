///|
/// Public ADSR stage names for diagnostics and tests.
/// They have no payload: changing one in a tick would then allocate on Wasm-GC.
#derive(Eq)
pub enum EnvStage {
  Idle
  Attack
  Decay
  Sustain
  Release
}

///|
/// An ADSR envelope whose stages are straight lines in whole samples.
/// A whole stage takes its `StageTime` and ends on
/// its level exactly: 1 after the attack, the sustain level after the decay
/// and 0 after the release. A stage that starts partway (a gate-on from a
/// ringing level, or a stage whose setting changes or that is copied
/// partway) starts from the
/// present level and takes `⌈share · length⌉` samples for the share of the
/// stage left to cover; a gate-off releases over the whole release from any
/// level above 0. A stage with nothing to cover takes no sample, whether a
/// gate, a parameter change or the end of the stage before reaches it. The
/// level is the value the envelope is at: what it releases from and copies,
/// and where its next tick starts. Within a stage the levels are monotone
/// and stay between the stage's start and end; the first samples of a stage
/// longer than 5,592,405 samples can pass its start by less than 2⁻²⁰ of its
/// span (for a step of at least 2⁻¹²⁶ a sample; see `Segment`). Settings
/// change one at a time (`set_attack`, `set_decay`, `set_sustain`,
/// `set_release`), in the order given: a stage that one change ends is not
/// revived by the next. `tick` uses no `Double`, and neither do the gates
/// and the setters, which check nothing.
struct Adsr {
  mut attack : StageTime
  mut decay : StageTime
  mut sustain : SustainLevel
  mut release : StageTime
  mut stage : EnvStage
  mut level_at_release : Float
  segment : Segment
}

///|
/// An envelope stage length in whole samples: `⌈seconds · sample_rate⌉`.
// `pub` keeps the layout visible to `#valtype` holders in other packages.
#valtype
#warnings("-pub_struct_all_private")
pub struct StageTime {
  priv samples : Int32
}

///|
/// Refused unless `StageTime::is_valid(seconds, sample_rate)`.
pub fn StageTime::seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> StageTime raise DspValueError {
  guard whole_samples(seconds, sample_rate.hz) is Some(samples) else {
    raise InvalidStageTime(seconds)
  }
  { samples, }
}

///|
/// `StageTime::seconds(seconds, sample_rate)` for `seconds` known to be a stage
/// time at `sample_rate`, without raising; aborts otherwise.
pub fn StageTime::assume_valid_seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> StageTime {
  guard whole_samples(seconds, sample_rate.hz) is Some(samples) else {
    abort("not a stage time")
  }
  { samples, }
}

///|
/// Whether `StageTime::seconds(seconds, sample_rate)` accepts `seconds`:
/// finite, not negative, and at most 2,147,483,647 samples at `sample_rate`.
pub fn StageTime::is_valid(seconds : Double, sample_rate : SampleRate) -> Bool {
  whole_samples(seconds, sample_rate.hz) is Some(_)
}

///|
/// Whether `seconds` is a stage time at some sample rate: at the lowest,
/// where it takes the fewest samples.
pub fn StageTime::is_valid_at_some_rate(seconds : Double) -> Bool {
  whole_samples(seconds, LOWEST_SAMPLE_RATE_HZ) is Some(_)
}

///|
/// `⌈seconds · hz⌉` when `seconds` is not negative and the count fits an
/// `Int32`: `None` for NaN, an infinity, a negative time or one too long for
/// the rate. Stage and ramp lengths.
fn whole_samples(seconds : Double, hz : Double) -> Int32? {
  let samples = @math.ceil(seconds * hz)
  guard seconds >= 0.0 && samples <= 2147483647.0 else { return None }
  Some(samples.to_int())
}

///|
/// An envelope sustain level, from 0 to 1.
#valtype
struct SustainLevel {
  level : Float
}

///|
pub fn SustainLevel::SustainLevel(
  level : Double,
) -> SustainLevel raise DspValueError {
  guard SustainLevel::is_valid(level) else { raise InvalidSustainLevel(level) }
  { level: Float::from_double(level), }
}

///|
/// `SustainLevel(level)` for `level` known to be a sustain level, without
/// raising; aborts otherwise.
pub fn SustainLevel::assume_valid(level : Double) -> SustainLevel {
  guard SustainLevel::is_valid(level) else { abort("not a sustain level") }
  { level: Float::from_double(level), }
}

///|
/// Whether `SustainLevel(level)` accepts `level`.
pub fn SustainLevel::is_valid(level : Double) -> Bool {
  level >= 0.0 && level <= 1.0
}

///|
/// An idle envelope with these stage lengths and sustain level.
pub fn Adsr::Adsr(
  attack~ : StageTime,
  decay~ : StageTime,
  sustain~ : SustainLevel,
  release~ : StageTime,
) -> Adsr {
  {
    attack,
    decay,
    sustain,
    release,
    stage: Idle,
    level_at_release: 0.0,
    segment: Segment::resting(0.0),
  }
}

///|
/// Return the current envelope stage.
pub fn Adsr::stage(self : Adsr) -> EnvStage {
  self.stage
}

///|
/// The level the envelope is at.
pub fn Adsr::level(self : Adsr) -> Float {
  self.segment.value()
}

///|
/// Take the source's stage and level, and go on at this envelope's lengths.
pub fn Adsr::copy_state_from(self : Adsr, source : Adsr) -> Unit {
  self.level_at_release = source.level_at_release
  self.segment.rest(source.level())
  self.enter(source.stage)
}

///|
/// Start an attack from the present level.
pub fn Adsr::gate_on(self : Adsr) -> Unit {
  self.enter(Attack)
}

///|
/// Take these stage lengths and sustain level and start an attack from the
/// present level, as a struck sound restrikes with a new shape. The present
/// stage is not reshaped first, as setters would: the attack starts from
/// the level the envelope is at, whatever the new decay or sustain level,
/// and takes the new attack's share of its length.
pub fn Adsr::gate_on_with(
  self : Adsr,
  attack~ : StageTime,
  decay~ : StageTime,
  sustain~ : SustainLevel,
  release~ : StageTime,
) -> Unit {
  self.attack = attack
  self.decay = decay
  self.sustain = sustain
  self.release = release
  self.enter(Attack)
}

///|
/// Release from the present level over the whole release length; from 0,
/// at once.
pub fn Adsr::gate_off(self : Adsr) -> Unit {
  self.level_at_release = self.level()
  self.enter(Release)
}

///|
/// Reset the envelope to idle silence.
pub fn Adsr::reset(self : Adsr) -> Unit {
  self.enter(Idle)
}

///|
/// Start `stage` from the present level, going on at once through stages
/// with nothing to cover (at most attack, then decay, into sustain).
fn Adsr::enter(self : Adsr, stage : EnvStage) -> Unit {
  let moving = match stage {
    Attack => self.move_to(0.0, 1.0, self.attack)
    Decay => self.move_to(1.0, self.sustain.level, self.decay)
    Release => self.move_to(self.level_at_release, 0.0, self.release)
    Sustain => {
      self.segment.rest(self.sustain.level)
      true
    }
    Idle => {
      self.segment.rest(0.0)
      true
    }
  }
  if moving {
    self.stage = stage
  } else {
    self.enter(next_stage(stage))
  }
}

///|
/// The stage after `stage` ends.
fn next_stage(stage : EnvStage) -> EnvStage {
  match stage {
    Attack => Decay
    Decay => Sustain
    Release => Idle
    Sustain | Idle => stage
  }
}

///|
/// From the present level, head for `end` in a stage that runs from `start`
/// to `end` over `length`. False, resting at `end`, when the stage is
/// instant or has nothing left to cover.
fn Adsr::move_to(
  self : Adsr,
  start : Float,
  end : Float,
  length : StageTime,
) -> Bool {
  let level = self.segment.value()
  // The share of the stage still to cover: positive when there is some, NaN
  // or not positive when there is none, and infinite for a decay to a
  // sustain level of 1, which never rises from a lower level.
  let share = (end - level) / (end - start)
  guard length.samples > 0 && share > 0.0 && share.is_finite() else {
    self.segment.rest(end)
    false
  }
  self.segment.start(level, end, samples_for(share, length.samples))
  true
}

///|
/// The samples a stage of `length` takes for a positive, finite `share` of
/// it: all of them from a share of 1, otherwise `⌈share · length⌉`, at
/// least 1.
fn samples_for(share : Float, length : Int32) -> Int32 {
  if share >= 1.0 {
    length
  } else {
    (share * Float::from_int(length)).ceil().to_int().max(1)
  }
}

///|
/// Advance the envelope by one sample. A stage's last tick plays its end
/// level and enters the next stage.
pub fn Adsr::tick(self : Adsr) -> Float {
  let left = self.segment.left
  guard left > 0 else { return self.segment.end }
  let value = self.segment.tick()
  if left == 1 {
    self.enter(next_stage(self.stage))
  }
  value
}

///|
/// Fill a buffer with successive envelope values.
pub fn Adsr::fill(self : Adsr, output : MutArrayView[Float]) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick()
  }
}

///|
/// Take these settings without restarting. When the present stage's length
/// or end level changes, it goes on from the present level at its new
/// length, for the share of it left; otherwise it goes on untouched, so a
/// setting given again costs no rounding.
fn Adsr::reshape(
  self : Adsr,
  attack~ : StageTime,
  decay~ : StageTime,
  sustain~ : SustainLevel,
  release~ : StageTime,
) -> Unit {
  let length = self.stage_length()
  let end = self.stage_end()
  self.attack = attack
  self.decay = decay
  self.sustain = sustain
  self.release = release
  if self.stage_length() != length || self.stage_end() != end {
    self.enter(self.stage)
  }
}

///|
/// Change the attack, keeping the other settings. If that changes the
/// present stage's length, the stage goes on from the present level at its
/// new length, for the share of it left; otherwise it goes on untouched.
pub fn Adsr::set_attack(self : Adsr, attack : StageTime) -> Unit {
  self.reshape(
    attack~,
    decay=self.decay,
    sustain=self.sustain,
    release=self.release,
  )
}

///|
/// Change the decay, keeping the other settings, as `set_attack` changes
/// the attack.
pub fn Adsr::set_decay(self : Adsr, decay : StageTime) -> Unit {
  self.reshape(
    attack=self.attack,
    decay~,
    sustain=self.sustain,
    release=self.release,
  )
}

///|
/// Change the sustain level, keeping the other settings. A decay goes on
/// from the present level toward the new level for the share left, or ends
/// at once when the level is already past it; a sustain moves to it at once.
pub fn Adsr::set_sustain(self : Adsr, sustain : SustainLevel) -> Unit {
  self.reshape(
    attack=self.attack,
    decay=self.decay,
    sustain~,
    release=self.release,
  )
}

///|
/// Change the release, keeping the other settings, as `set_attack` changes
/// the attack.
pub fn Adsr::set_release(self : Adsr, release : StageTime) -> Unit {
  self.reshape(
    attack=self.attack,
    decay=self.decay,
    sustain=self.sustain,
    release~,
  )
}

///|
/// The present stage's length in samples; 0 at rest.
fn Adsr::stage_length(self : Adsr) -> Int32 {
  match self.stage {
    Attack => self.attack.samples
    Decay => self.decay.samples
    Release => self.release.samples
    Sustain | Idle => 0
  }
}

///|
/// The level the present stage ends or rests on.
fn Adsr::stage_end(self : Adsr) -> Float {
  match self.stage {
    Attack => 1.0
    Decay | Sustain => self.sustain.level
    Release | Idle => 0.0
  }
}
