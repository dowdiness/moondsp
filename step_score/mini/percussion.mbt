///|
#derive(Eq, Debug)
pub(all) suberror LoweringError {
  InvalidStepCount(Int32)
  InvalidCycleCount(Int32, Int32)
  InvalidScore(@notation.SourceProblem)
  InvalidTempo(Double)
  UnsupportedSong
  UnsupportedDelay
  UnsupportedSound(@sound.Sound, @time.Rational)
  UnsupportedControl(@control.Control, @time.Rational)
  OffGridOnset(@time.Rational)
  StepCollision(Int32)
}

///|
pub extend LoweringError with Eq::{equal, not_equal}

///|
pub extend LoweringError with Debug::{to_repr}

///|
/// Capture drum onsets in `[0, cycles)` and repeat that prefix as a grid.
/// Both grid dimensions are required; the capture length is independent of
/// the source pattern's period. Pass `cycles=1` to capture one cycle.
/// Onsets must land exactly on the grid and may not share a slot. Note
/// lengths are not retained. Event controls and nondefault shared delay
/// cannot be represented and are refused.
pub fn lower_drums(
  source : String,
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
) -> @step_score.StepScore raise LoweringError {
  let shape = @step_score.GridShape(steps_per_cycle~, cycles~) catch {
    _ =>
      if steps_per_cycle < 1 || steps_per_cycle > @step_score.MAX_STEPS {
        raise InvalidStepCount(steps_per_cycle)
      } else {
        raise InvalidCycleCount(cycles, steps_per_cycle)
      }
  }
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(cycles)).unwrap()
  let captured = @notation.capture_pattern(source, window) catch {
    problem => raise InvalidScore(problem)
  }
  guard captured is Some(pattern) else { raise UnsupportedSong }
  guard pattern.delay == @notation.DelayConfig::default() else {
    raise UnsupportedDelay
  }
  let tempo = @transport.Tempo(pattern.bpm) catch {
    _ => raise InvalidTempo(pattern.bpm)
  }
  let rows = Array::make(shape.slot_count(), None)
  let subdivisions = steps_per_cycle.to_int64()
  let control_keys = @control.Control::all()
  for item in pattern.onsets {
    let (onset, sound, controls) = item
    guard sound is Hit(drum) else { raise UnsupportedSound(sound, onset) }
    let values = controls.values()
    for key in control_keys {
      if values.get(key) is Some(_) || controls.reader(key) is Some(_) {
        raise UnsupportedControl(key, onset)
      }
    }
    // A reduced onset's denominator must divide subdivisions per cycle.
    // Divide first; the resulting index is strictly below the table length.
    guard subdivisions % onset.den == 0L else { raise OffGridOnset(onset) }
    let slot = (onset.num * (subdivisions / onset.den)).to_int()
    guard rows[slot] is None else { raise StepCollision(slot) }
    rows[slot] = Some(drum)
  }
  @step_score.StepScore::from_grid(tempo, shape, i => rows[i])
}

///|
/// Emit one equal-weight Mini atom per grid slot, including trailing rests.
/// A multi-cycle table stretches the flat phrase over its full loop length.
/// The transport's milli-BPM is written as a plain decimal, never an exponent.
/// To round-trip the grid, lower the emitted text with the score's original
/// `cycles()` and `steps_per_cycle()`.
pub fn emit_drums(score : @step_score.StepScore) -> String {
  let milli = (score.tempo().bpm() * 1000.0 + 0.5).to_int()
  let frac = milli % 1000
  let out = StringBuilder()
  out <+ "bpm(\{milli / 1000}"
  if frac != 0 {
    out <+ ".\{frac / 100}\{frac / 10 % 10}\{frac % 10}"
  }
  out <+ ");\ns(\""
  for i, drum in score.drums() {
    if i > 0 {
      out <+ " "
    }
    out.write_string(
      match drum {
        Some(drum) => drum.name()
        None => "~"
      },
    )
  }
  out <+ "\")"
  let cycles = score.cycles()
  if cycles > 1 {
    out <+ ".slow(\{cycles})"
  }
  out <+ "\n"
  out.to_string()
}
