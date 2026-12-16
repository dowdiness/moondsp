///|
/// Why a `@pattern.Pat` cannot be compiled into a `@transport.Steps` table.
#derive(Eq, Debug)
pub(all) suberror StepCompileError {
  /// The requested or inferred step count is outside `1..=@transport.MAX_STEPS`.
  InvalidStepCount
  QueryFailed(@pattern.QueryError)
  /// The pattern is not guaranteed to repeat identically every single cycle
  /// (e.g. `slow(2)`, `fast(3/2)`, `every(2, ...)`, `degrade_by`, or an opaque
  /// `Pat::from_query`).
  NotOneCycle
  /// The pattern emits a continuous (whole-less) event during `[0, 1)`.
  ContinuousEvent
  /// An event onset does not land on an exact step boundary `k / steps`.
  OffGridOnset(@time.Rational)
  /// Two or more events share the same onset on the step grid.
  SimultaneousOnset(@time.Rational)
}

///|
pub extend StepCompileError with Eq::{not_equal, equal}

///|
pub extend StepCompileError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn StepCompileError::message(self : StepCompileError) -> String {
  match self {
    InvalidStepCount =>
      "step count must be between 1 and \{@transport.MAX_STEPS}"
    QueryFailed(TimeOverflow) => "pattern time exceeds the exact query range"
    NotOneCycle => "pattern does not repeat every single cycle"
    ContinuousEvent => "continuous (whole-less) events cannot compile to steps"
    OffGridOnset(onset) => "event onset \{onset} is not on the step grid"
    SimultaneousOnset(onset) => "multiple events share the same onset \{onset}"
  }
}

///|
fn compile_gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = a
  let mut y = b
  while y != 0L {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn[T] query_cycle_onsets(
  pat : @pattern.Pat[T],
) -> Array[(@time.Rational, T)] raise StepCompileError {
  guard pat.repeats_every_cycle() else { raise NotOneCycle }
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = pat.query(cycle) catch { error => raise QueryFailed(error) }
  let onsets : Array[(@time.Rational, T)] = []
  for event in events {
    match event.whole {
      None => raise ContinuousEvent
      Some(whole) =>
        if cycle.contains(whole.begin) {
          onsets.push((whole.begin, event.value))
        }
    }
  }
  onsets
}

///|
fn[T] build_steps(
  onsets : Array[(@time.Rational, T)],
  steps : Int32,
) -> @transport.Steps[T] raise StepCompileError {
  guard steps >= 1 && steps <= @transport.MAX_STEPS else {
    raise InvalidStepCount
  }
  let steps64 = steps.to_int64()
  let table : Array[T?] = Array::make(steps, None)
  for (onset, value) in onsets {
    guard steps64 % onset.den == 0L else { raise OffGridOnset(onset) }
    let index = (steps64 / onset.den * onset.num).to_int()
    if table[index] is Some(_) {
      raise SimultaneousOnset(onset)
    }
    table[index] = Some(value)
  }
  @transport.Steps(table[:], cycles=1) catch {
    @transport.InvalidStepCount => raise InvalidStepCount
  }
}

///|
/// Compile one cycle (`[0, 1)`) of `pat` into a `@transport.Steps[T]` table of
/// exactly `steps` equal slots.
///
/// Compilation runs once at preparation time; playing the resulting `Steps[T]`
/// on `@transport.Sequencer` or `@transport.StepCursor` allocates nothing on
/// the render path. Onsets are never rounded or silently dropped: off-grid
/// onsets, simultaneous onsets, non-1-cycle patterns, continuous events, and
/// out-of-range step counts are refused explicitly.
pub fn[T] compile_steps(
  pat : @pattern.Pat[T],
  steps~ : Int32,
) -> @transport.Steps[T] raise StepCompileError {
  guard steps >= 1 && steps <= @transport.MAX_STEPS else {
    raise InvalidStepCount
  }
  let onsets = query_cycle_onsets(pat)
  build_steps(onsets, steps)
}

///|
/// Compile one cycle (`[0, 1)`) of `pat` into the coarsest `@transport.Steps[T]`
/// table (at most `max_steps` slots, defaulting to `@transport.MAX_STEPS`) that
/// places every onset on an exact step boundary without rounding.
///
/// Silent patterns compile to a 1-step rest table `[None]`.
pub fn[T] compile_steps_auto(
  pat : @pattern.Pat[T],
  max_steps~ : Int32 = @transport.MAX_STEPS,
) -> @transport.Steps[T] raise StepCompileError {
  guard max_steps >= 1 && max_steps <= @transport.MAX_STEPS else {
    raise InvalidStepCount
  }
  let onsets = query_cycle_onsets(pat)
  let limit = max_steps.to_int64()
  let mut grid = 1L
  for (onset, _) in onsets {
    let den = onset.den
    let step = grid / compile_gcd(grid, den)
    guard den <= limit / step else { raise InvalidStepCount }
    grid = step * den
  }
  build_steps(onsets, grid.to_int())
}
