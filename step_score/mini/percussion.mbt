///|
#derive(Eq, Debug)
pub(all) suberror LoweringError {
  InvalidStepCount(Int32)
  InvalidCycleCount(Int32, Int32)
  InvalidDraft(@notation.DraftEditError)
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
/// Capture the drum triggers in the first cycle of a Mini pattern.
pub fn lower_drums(
  source : String,
  steps_per_cycle~ : Int32,
) -> @step_score.StepScore raise LoweringError {
  lower_drums_over_cycles(source, steps_per_cycle~, cycles=1)
}

///|
/// Capture drum triggers in `[0, cycles)` as a repeating grid. Onsets must
/// land exactly on the requested subdivisions and may not share a slot.
/// Note lengths are not part of the grid. Per-event controls and nondefault
/// shared delay cannot be represented and are refused.
pub fn lower_drums_over_cycles(
  source : String,
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
) -> @step_score.StepScore raise LoweringError {
  guard steps_per_cycle >= 1 && steps_per_cycle <= @step_score.MAX_STEPS else {
    raise InvalidStepCount(steps_per_cycle)
  }
  guard cycles >= 1 && cycles <= @step_score.MAX_STEPS / steps_per_cycle else {
    raise InvalidCycleCount(cycles, steps_per_cycle)
  }
  let end_ = @time.Rational(cycles.to_int64(), 1L)
  let window = @pattern.QueryWindow::from_span(end_).unwrap()
  let draft = @notation.Draft(source) catch {
    error => raise InvalidDraft(error)
  }
  let playable = match draft.check_playback_within(window) {
    Ok(playable) => playable
    Err(diagnostic) => raise InvalidScore(diagnostic.problem())
  }
  guard playable.material() is Loop(material) else { raise UnsupportedSong }
  guard playable.delay() == @notation.DelayConfig::default() else {
    raise UnsupportedDelay
  }
  let bpm = playable.bpm()
  let tempo = @transport.Tempo(bpm) catch { _ => raise InvalidTempo(bpm) }
  let arc = @pattern.TimeSpan(@time.Rational(0L, 1L), end_)
  let playback = material.playback()
  let rows = Array::make(steps_per_cycle * cycles, None)
  let subdivisions = steps_per_cycle.to_int64()
  let control_keys = @control.Control::all()
  let events = []
  let at = @pattern.Placement()
  for i, _ in material.entries() {
    playback.query_for_entry_into(
      i,
      arc,
      at~,
      onsets_only=true,
      (event, _, controls, _) => (event, controls),
      events,
    )
    for item in events {
      let (event, controls) = item
      // The onset-only query supplies events whose whole begins inside arc.
      let onset = event.whole.unwrap().begin
      guard event.value.sound is Hit(drum) else {
        raise UnsupportedSound(event.value.sound, onset)
      }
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
    events.clear()
  }
  try! @step_score.StepScore::over_cycles(tempo, rows[:], cycles~)
}

///|
/// Emit one equal-weight Mini atom per grid slot, including trailing rests.
/// A multi-cycle table stretches the flat phrase over its full loop length.
/// The transport's milli-BPM is written as a plain decimal, never an exponent.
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
