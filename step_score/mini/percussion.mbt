///|
#derive(Eq, Debug)
pub(all) suberror LoweringError {
  InvalidScore(@notation.SourceProblem)
  InvalidTempo(Double)
  UnsupportedSong
  QueryFailed(@pattern.QueryError)
  UnsupportedDelay
  UnsupportedSound(@sound.Sound, @time.Rational)
  UnsupportedControl(@control.Control, @time.Rational)
  OffGridOnset(@time.Rational)
  StepCollision(Int32)
}

///|
/// Capture drum onsets over the validated grid's cycle span and repeat that
/// prefix. The capture length is independent of the source pattern's period.
/// Onsets must land exactly on the grid and may not share a slot. Note
/// lengths are not retained. A slot plays an instrument at its root pitch, as
/// `s("name")` does. Other pitches, samples, event controls and nondefault
/// shared delay cannot be represented and are refused.
pub fn lower_drums(
  source : String,
  shape~ : @step_score.GridShape,
) -> @step_score.StepScore raise LoweringError {
  let window = @pattern.QueryWindow::for_cycles(shape.cycles)
  let pattern = @notation.capture_pattern(source, window) catch {
    InvalidSource(problem) => raise InvalidScore(problem)
    UnsupportedSong => raise UnsupportedSong
    QueryFailed(error) => raise QueryFailed(error)
  }
  guard pattern.delay == @notation.DelayConfig::default() else {
    raise UnsupportedDelay
  }
  let tempo = @transport.Tempo(pattern.bpm) catch {
    _ => raise InvalidTempo(pattern.bpm)
  }
  let rows = Array::make(shape.slot_count(), None)
  let subdivisions = shape.steps_per_cycle.to_int64()
  let control_keys = @control.Control::all()
  for (onset, sound, controls) in pattern.onsets {
    guard sound is Note(drum, pitch~) && pitch == drum.root_pitch().midi() else {
      raise UnsupportedSound(sound, onset)
    }
    let values = controls.values()
    for key in control_keys {
      if values.get(key) is Some(_) || controls.trace(key) is Some(_) {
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
/// To round-trip the grid, lower the emitted text with `shape=score.shape()`.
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
  let cycles = score.shape().cycles.count()
  if cycles > 1 {
    out <+ ".slow(\{cycles})"
  }
  out <+ "\n"
  out.to_string()
}
