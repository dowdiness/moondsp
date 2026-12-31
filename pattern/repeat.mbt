///|
/// When the last one-shot change has finished. The cases are in time order.
#derive(Eq, Compare, Debug)
pub enum Settling {
  /// Nothing changes only once.
  Already
  At(@time.Rational)
  Never
}

///|
/// How values continue after every one-shot change has finished.
#derive(Eq, Debug)
pub enum Continuation {
  Steady
  Repeats(Period)
  Varies
}

///|
/// From `settles` on, values continue as `then` says.
#derive(Eq, Debug)
pub struct Repeat {
  settles : Settling
  then : Continuation
}

///|
/// Finite unless the time is unknown or past what a `Rational` holds.
fn Settling::from(
  at : () -> @time.Rational raise @time.RationalError,
) -> Settling {
  At(at()) catch {
    _ => Never
  }
}

///|
fn Continuation::of(period : Period?) -> Continuation {
  period.map_or(Varies, p => Repeats(p))
}

///|
/// What two things sounding together do: a commutative monoid whose identity
/// is `Repeat::steady()`.
pub impl BitAnd for Repeat with fn land(a : Repeat, b : Repeat) -> Repeat {
  {
    settles: @cmp.maximum(a.settles, b.settles),
    then: match (a.then, b.then) {
      (Varies, _) | (_, Varies) => Varies
      (Steady, x) | (x, Steady) => x
      (Repeats(p), Repeats(q)) => Continuation::of(p.lcm(q))
    },
  }
}

///|
pub fn Repeat::steady() -> Repeat {
  { settles: Already, then: Steady, }
}

///|
pub fn Repeat::every(period : Period) -> Repeat {
  { settles: Already, then: Repeats(period), }
}

///|
pub fn Repeat::every_cycle() -> Repeat {
  Repeat::every(Period::one())
}

///|
pub fn Repeat::once_until(end : @time.Rational) -> Repeat {
  { settles: At(end), then: Steady, }
}

///|
pub fn Repeat::varying(self : Repeat) -> Repeat {
  { ..self, then: Varies, }
}

///|
pub fn Repeat::aligned_to(self : Repeat, grid : Period) -> Repeat {
  let then = match self.then {
    Steady => Steady
    Repeats(p) => Continuation::of(p.lcm(grid))
    Varies => Varies
  }
  { ..self, then, }
}

///|
/// Of a step that plays in some part of each cycle. By the end of the cycle the change has
/// finished, wherever in the cycle the step is.
#internal(score_compilation)
pub fn Repeat::settled_with_cycle(self : Repeat) -> Repeat {
  guard self.settles is At(end) else { return self }
  let whole = Settling::from(() => @time.Rational::from_int64(end.ceil()))
  { ..self, settles: whole, }
}

///|
/// Of a part that plays `cycles` of its own in each `lap`.
#internal(score_compilation)
pub fn Repeat::in_turn(
  self : Repeat,
  cycles : @time.CycleCount,
  lap~ : @time.CycleCount,
) -> Repeat {
  let { settles, .. } = self
    .scaled_by(TimeScale::whole(cycles))
    .settled_with_cycle()
    .scaled_by(TimeScale::whole(lap).inverse())
  let then = match self.then {
    Repeats(period) => Continuation::of(period.in_turn(cycles, lap~))
    // The turns themselves repeat.
    Steady => Repeats(Period::whole(lap))
    Varies => Varies
  }
  { settles, then, }
}

///|
pub fn Repeat::scaled_by(self : Repeat, scale : TimeScale) -> Repeat {
  let settles = match self.settles {
    At(end) => Settling::from(() => end.div_checked(scale.factor))
    other => other
  }
  let then = match self.then {
    Steady => Steady
    Repeats(p) => Continuation::of(p.scaled_by(scale))
    Varies => Varies
  }
  { settles, then, }
}

///|
pub fn Repeat::shifted(self : Repeat, delta : @time.Rational) -> Repeat {
  if delta.is_zero() {
    return self
  }
  let settles = match self.settles {
    At(end) =>
      match Settling::from(() => end.add_checked(delta)) {
        At(shifted) if !shifted.is_positive() => Already
        other => other
      }
    other => other
  }
  { settles, then: self.then, }
}

///|
pub fn Repeat::looped(self : Repeat, cycles : @time.CycleCount) -> Repeat {
  { settles: self.settles, then: Repeats(Period::whole(cycles)), }
}

///|
fn Repeat::all(parts : Iter[Repeat]) -> Repeat {
  parts.fold(init=Repeat::steady(), (a, b) => a & b)
}

///|
/// A period past `MAX_PERIOD` counts as none.
fn Repeat::bounded(self : Repeat) -> Repeat {
  guard self.then is Repeats(period) else { return self }
  { ..self, then: Continuation::of(bounded_period(period)), }
}

///|
/// The period when it holds from the first cycle.
fn Repeat::from_start(self : Repeat) -> Period? {
  match self {
    { settles: At(end), .. } if end.is_positive() => None
    { settles: Already | At(_), then: Repeats(p), } => Some(p)
    { settles: Already | At(_), then: Steady, } => Some(Period::one())
    { settles: Never, .. } | { then: Varies, .. } => None
  }
}

///|
/// A one-shot reads how far its pattern has come, and that is not changed by a map that
/// only changes the order of time. Everything else reads its position, which every map
/// moves.
fn TimeMap::repeat(self : TimeMap, inner : Repeat) -> Repeat {
  let settles = match (self, inner.settles) {
    (Affine(at), At(end)) =>
      Settling::from(() => {
        end.div_checked(at.rate.factor).add_checked(at.origin)
      })
    (Slots(_), _) => inner.settled_with_cycle().settles
    (_, settles) => settles
  }
  let then = match (self, inner.then) {
    (Slots(_), Steady) => Repeats(Period::one())
    (_, Steady) => Steady
    (Turns(..), then) => then
    (LoopCycles(_), _) => Continuation::of(self.period(None))
    (ScrambleSlots(scramble), Repeats(_)) if !scramble.is_identity() => Varies
    (_, Repeats(p)) => Continuation::of(self.period(Some(p)))
    (_, Varies) => Varies
  }
  { settles, then, }
}
