///|
#non_exhaustive
#derive(Eq, Debug)
pub(all) suberror GrooveError {
  InvalidSteps(Int32)
  InvalidPulses(pulses~ : Int32, steps~ : Int32)
  LengthMismatch(Int32, Int32)
  EmptyAccent
  InvalidSwaySteps(Int32)
  InsufficientLookahead(min_offset_ms~ : Float)
  NegativeDelay(Float)
}

///|
/// 1-scalar unboxed rhythm: lower 56 bits = step mask, upper 8 bits = length (1..56).
/// Note: 56-step cap is an explicit WasmGC 0-alloc single-scalar tradeoff.
#derive(Eq, Hash, Debug)
pub struct Rhythm(UInt64)

///|
const MASK_56 : UInt64 = (1UL << 56) - 1UL

///|
fn len_mask(steps : Int32) -> UInt64 {
  if steps == 56 {
    MASK_56
  } else {
    (1UL << steps) - 1UL
  }
}

///|
fn pack_rhythm(bits : UInt64, steps : Int32) -> Rhythm {
  let clean = bits & len_mask(steps)
  Rhythm(clean | (steps.to_uint64() << 56))
}

///|
pub fn Rhythm::euclid(
  pulses~ : Int32,
  steps~ : Int32,
) -> Rhythm raise GrooveError {
  if steps < 1 || steps > 56 {
    raise InvalidSteps(steps)
  }
  if pulses < 0 || pulses > steps {
    raise InvalidPulses(pulses~, steps~)
  }
  let mut bits = 0UL
  for i in 0..<steps {
    if i * pulses % steps < pulses {
      bits = bits | (1UL << i)
    }
  }
  pack_rhythm(bits, steps)
}

///|
pub fn Rhythm::from_bits(
  bits : UInt64,
  steps~ : Int32,
) -> Rhythm raise GrooveError {
  if steps < 1 || steps > 56 {
    raise InvalidSteps(steps)
  }
  pack_rhythm(bits, steps)
}

///|
pub fn Rhythm::steps(self : Rhythm) -> Int32 {
  (self.0 >> 56).to_int()
}

///|
pub fn Rhythm::pulses(self : Rhythm) -> Int32 {
  (self.0 & MASK_56).popcnt()
}

///|
#alias("_[_]")
pub fn Rhythm::at(self : Rhythm, step : Int32) -> Bool {
  let n = self.steps()
  let idx = (step % n + n) % n
  ((self.0 >> idx) & 1UL) != 0UL
}

///|
pub fn Rhythm::rotate(self : Rhythm, shift : Int32) -> Rhythm {
  let n = self.steps()
  let k = (shift % n + n) % n
  if k == 0 {
    return self
  }
  let m = len_mask(n)
  let bits = self.0 & m
  let rotated = ((bits << k) | (bits >> (n - k))) & m
  pack_rhythm(rotated, n)
}

///|
pub fn Rhythm::invert(self : Rhythm) -> Rhythm {
  let n = self.steps()
  let m = len_mask(n)
  pack_rhythm((self.0 & m) ^ m, n)
}

///|
/// Same-length bitwise OR (fails closed on length mismatch).
pub fn Rhythm::merge(self : Rhythm, other : Rhythm) -> Rhythm raise GrooveError {
  let n1 = self.steps()
  let n2 = other.steps()
  if n1 != n2 {
    raise LengthMismatch(n1, n2)
  }
  pack_rhythm((self.0 | other.0) & len_mask(n1), n1)
}

///|
/// Same-length bitwise AND (fails closed on length mismatch).
pub fn Rhythm::mask(self : Rhythm, other : Rhythm) -> Rhythm raise GrooveError {
  let n1 = self.steps()
  let n2 = other.steps()
  if n1 != n2 {
    raise LengthMismatch(n1, n2)
  }
  pack_rhythm(self.0 & other.0 & len_mask(n1), n1)
}

///|
pub impl Show for Rhythm with fn output(self, logger) {
  let n = self.steps()
  for i in 0..<n {
    logger.write_char(if self[i] { 'x' } else { '.' })
  }
}

///|
/// Signed micro-timing offset in milliseconds.
#derive(Eq, Compare, Debug)
pub(all) struct Ms(Float)

///|
pub fn Ms::value(self : Ms) -> Float {
  self.0
}

///|
pub impl Default for Ms with fn default() {
  Ms(0.0F)
}

///|
pub impl Add for Ms with fn add(self, other) {
  Ms(self.0 + other.0)
}

///|
pub impl Sub for Ms with fn sub(self, other) {
  Ms(self.0 - other.0)
}

///|
pub impl Neg for Ms with fn neg(self) {
  Ms(-self.0)
}

///|
pub impl Show for Ms with fn output(self, logger) {
  Show::output(self.0, logger)
  logger.write_string("ms")
}

///|
/// Polymetric velocity/decay accent cycle.
pub struct Accent {
  priv levels : FixedArray[Float]
}

///|
pub fn Accent::Accent(levels : ArrayView[Float]) -> Accent raise GrooveError {
  if levels.length() == 0 {
    raise EmptyAccent
  }
  { levels: FixedArray::makei(levels.length(), fn(i) { levels[i] }), }
}

///|
pub fn Accent::steps(self : Accent) -> Int32 {
  self.levels.length()
}

///|
#alias("_[_]")
pub fn Accent::at(self : Accent, step : Int32) -> Float {
  let n = self.levels.length()
  let idx = (step % n + n) % n
  self.levels[idx]
}

///|
/// Linearly map the accent level at `step` into [min, max].
pub fn Accent::map(
  self : Accent,
  step : Int32,
  min~ : Float,
  max~ : Float,
) -> Float {
  min + (max - min) * self[step]
}

///|
/// Lightweight step timing context unifying Ms -> Int64 sample quantization in one place.
#derive(Eq, Debug)
pub(all) struct StepFrame {
  step : Int32
  sample : Int64
  sample_rate : Float
}

///|
fn StepFrame::delay_unchecked(self : StepFrame, offset : Ms) -> Int64 {
  let delta = (offset.0.to_double() * self.sample_rate.to_double() / 1000.0 +
  0.5).to_int64()
  self.sample + delta
}

///|
/// Single quantization boundary: fails closed if offset < 0ms.
pub fn StepFrame::delay(
  self : StepFrame,
  offset : Ms,
) -> Int64 raise GrooveError {
  if offset.0 < 0.0F {
    raise NegativeDelay(offset.0)
  }
  self.delay_unchecked(offset)
}

///|
fn fabs(x : Float) -> Float {
  if x < 0.0F {
    -x
  } else {
    x
  }
}

///|
fn validate_pocket_causality(
  offset : Ms,
  sway : Ms,
  jitter : Ms,
  lookahead : Ms,
) -> Unit raise GrooveError {
  let min_ms = lookahead.0 + offset.0 - fabs(sway.0) - fabs(jitter.0)
  if min_ms < 0.0F {
    raise InsufficientLookahead(min_offset_ms=min_ms)
  }
}

///|
/// Per-track micro-timing pocket.
/// Enforces causality (lookahead + offset - |sway| - |jitter| >= 0) by construction,
/// so hot-path `schedule` is guaranteed non-negative with zero clamping and zero errors.
pub struct Pocket {
  priv mut offset : Ms
  priv mut sway : Ms
  priv sway_steps : Int32
  priv jitter : Ms
  priv lookahead : Ms
}

///|
pub fn Pocket::Pocket(
  offset~ : Ms = Ms(0.0F),
  sway~ : Ms = Ms(0.0F),
  sway_steps~ : Int32 = 48,
  jitter~ : Ms = Ms(0.0F),
  lookahead~ : Ms = Ms(25.0F),
) -> Pocket raise GrooveError {
  if sway_steps <= 0 {
    raise InvalidSwaySteps(sway_steps)
  }
  validate_pocket_causality(offset, sway, jitter, lookahead)
  { offset, sway, sway_steps, jitter, lookahead, }
}

///|
pub impl Default for Pocket with fn default() {
  {
    offset: Ms(0.0F),
    sway: Ms(0.0F),
    sway_steps: 48,
    jitter: Ms(0.0F),
    lookahead: Ms(25.0F),
  }
}

///|
pub fn Pocket::set_offset(self : Pocket, offset : Ms) -> Unit raise GrooveError {
  validate_pocket_causality(offset, self.sway, self.jitter, self.lookahead)
  self.offset = offset
}

///|
pub fn Pocket::set_sway(self : Pocket, sway : Ms) -> Unit raise GrooveError {
  validate_pocket_causality(self.offset, sway, self.jitter, self.lookahead)
  self.sway = sway
}

///|
/// Compute total non-negative delay in Ms (guaranteed >= 0 for jitter in [-1, 1]).
pub fn Pocket::offset(
  self : Pocket,
  step~ : Int32,
  jitter~ : Float = 0.0F,
) -> Ms {
  let idx = (step % self.sway_steps + self.sway_steps) % self.sway_steps
  let phase = 2.0 * @math.PI * idx.to_double() / self.sway_steps.to_double()
  let sway_ms = Ms(
    Float::from_double(self.sway.0.to_double() * @math.sin(phase)),
  )
  let jitter_ms = Ms(self.jitter.0 * jitter)
  self.lookahead + self.offset + sway_ms + jitter_ms
}

///|
/// Non-raising hot-path scheduling backed by Pocket's construction-time causality invariant.
pub fn Pocket::schedule(
  self : Pocket,
  frame : StepFrame,
  jitter~ : Float = 0.0F,
) -> Int64 {
  frame.delay_unchecked(self.offset(step=frame.step, jitter~))
}
