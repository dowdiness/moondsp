// #396. Filters, decays and phase reads derived from two updates:
//   Leak: value' = retain * value + feed * input
//   Turn: phase' = phase + step, wrapping at one turn
// Decay adds the finite life that neither update has. All coefficients are
// prepared at construction. This file is also compiled into the host probe.

///|
/// The recurrence shared by a low-pass, a target follower and a decay.
/// `pull` moves it; reading `value` does not.
priv struct Leak {
  retain : Float
  feed : Float
  mut value : Float
}

///|
/// Reach 1/e of the initial distance after `tau_samples`.
fn Leak::over(tau_samples : Double) -> Leak {
  guard tau_samples.is_finite() && tau_samples > 0.0 else {
    abort("invalid time constant")
  }
  let retain = Float::from_double(@math.exp(-1.0 / tau_samples))
  { retain, feed: 1.0F - retain, value: 0.0, }
}

///|
/// Fall by 60 dB in `samples`: ln(1000) time constants.
fn Leak::t60(samples : Double) -> Leak {
  Leak::over(samples / @math.ln(1000.0))
}

///|
fn Leak::pull(self : Leak, target : Float) -> Unit {
  self.value = self.retain * self.value + self.feed * target
}

///|
/// Read after moving: this frame's input already counts. A low-pass passes a
/// signal here, a follower passes the target it holds.
impl TrialStage for Leak with fn tick(self, x) {
  self.pull(x)
  self.value
}

///|
impl TrialStage for Leak with fn reset(self) {
  self.value = 0.0
}

///|
extend Leak with TrialStage::{tick}

///|
/// The shape of a decay. `next` returns this frame's level, with `left`
/// frames still to play including this one, then moves.
priv trait Curve {
  fn begin(Self, Float, Int32) -> Unit
  fn next(Self, Int32) -> Float
}

///|
impl Curve for Leak with fn begin(self, peak, _length) {
  self.value = peak
}

///|
/// Read before moving, so the first frame is the peak.
impl Curve for Leak with fn next(self, _left) {
  let y = self.value
  self.pull(0.0)
  y
}

///|
/// A straight line to zero, indexed by the frames left. Nothing accumulates.
priv struct Line {
  mut peak : Float
  mut step : Float
  mut length : Int32
}

///|
fn Line::Line() -> Line {
  { peak: 0.0, step: 0.0, length: 0, }
}

///|
impl Curve for Line with fn begin(self, peak, length) {
  self.peak = peak
  self.step = peak / Float::from_int(length)
  self.length = length
}

///|
impl Curve for Line with fn next(self, left) {
  if left == self.length {
    self.peak
  } else {
    Float::from_int(left) * self.step
  }
}

///|
/// A triggered decay: a curve heard for exactly `length` frames, then exact
/// zero. A trigger restarts from its peak, whatever is still sounding.
priv struct Decay[C] {
  curve : C
  length : Int32
  mut left : Int32
}

///|
fn[C] Decay::Decay(curve : C, length : Int32) -> Decay[C] {
  guard length >= 0 else { abort("invalid decay length") }
  { curve, length, left: 0, }
}

///|
/// A zero peak or a zero length is idle at once and plays no frame.
fn[C : Curve] Decay::start(self : Decay[C], peak : Float) -> Unit {
  self.left = if peak == 0.0F { 0 } else { self.length }
  if self.left > 0 {
    self.curve.begin(peak, self.length)
  }
}

///|
fn[C : Curve] Decay::tick(self : Decay[C]) -> Float {
  guard self.left > 0 else { return 0.0 }
  let y = self.curve.next(self.left)
  self.left -= 1
  y
}

///|
/// Q0.32 units of a turn, truncated toward zero. Folding into [-1/2, 1/2)
/// is exact in Float, and a tone's own steps and offsets rarely need it. A
/// non-finite value has no position: 0.
fn turn_units(turns : Float) -> UInt32 {
  let near = if turns.abs() < 0.5F {
    turns
  } else if turns.is_finite() {
    let part = turns - turns.trunc()
    if part >= 0.5F {
      part - 1.0F
    } else if part < -0.5F {
      part + 1.0F
    } else {
      part
    }
  } else {
    0.0F
  }
  (near * 4294967296.0F).to_int().reinterpret_as_uint()
}

///|
/// Bounded accumulation with nothing about the waveform or its readers.
priv struct Turn {
  mut phase : UInt32
}

///|
fn Turn::Turn() -> Turn {
  { phase: 0, }
}

///|
/// Read before moving. Only `step` advances the stored phase, so a reader may
/// add any offset to the result without bending the clock.
fn Turn::advance(self : Turn, step : UInt32) -> UInt32 {
  let phase = self.phase
  self.phase = phase + step
  phase
}

///|
/// The two-operator tone of `StraightPM`, derived from two accumulators.
priv struct TurnPM {
  modulator : Turn
  carrier : Turn
}

///|
fn TurnPM::TurnPM() -> TurnPM {
  { modulator: Turn(), carrier: Turn(), }
}

///|
impl DrumTone for TurnPM with fn sample(self, turns, depth, level) {
  let m = @trig.sine_of_q32(self.modulator.advance(turn_units(3.125F * turns)))
  let phase = self.carrier.advance(turn_units(turns))
  level * @trig.sine_of_q32(phase + turn_units(depth * m))
}

///|
impl DrumTone for TurnPM with fn rewind(self) {
  self.modulator.phase = 0
  self.carrier.phase = 0
}

///|
/// `PmDrum` from the parts above, with a free choice of modulation shape.
priv struct DerivedHit[C] {
  tone : TurnPM
  volume : Decay[Leak]
  index : Decay[C]
  drop : Decay[Leak]
}

///|
fn[C] DerivedHit::DerivedHit(index : Decay[C]) -> DerivedHit[C] {
  {
    tone: TurnPM(),
    volume: Decay(Leak::over(960.0), 7680),
    index,
    drop: Decay(Leak::over(576.0), 4608),
  }
}

///|
fn[C : Curve] DerivedHit::strike(
  self : DerivedHit[C],
  velocity : Float,
) -> Unit {
  DrumTone::rewind(self.tone)
  self.volume.start(0.75F * velocity)
  self.index.start(0.44F * velocity)
  self.drop.start(192.0F / 48000.0F * velocity)
}

///|
fn[C : Curve] DerivedHit::tick(self : DerivedHit[C]) -> Float {
  guard self.volume.left > 0 else { return 0.0 }
  let turns = 144.0F / 48000.0F + self.drop.tick()
  DrumTone::sample(self.tone, turns, self.index.tick(), self.volume.tick())
}
