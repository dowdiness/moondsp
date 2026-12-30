///|
/// Cap the total work of an offline capture, regardless of the number of
/// onsets kept. This bounds intermediate events and alias expansion, not
/// the time available to one realtime audio block.
const CAPTURE_WORK_LIMIT : Double = 65536.0

///|
/// One captured onset within a `PatternSlice`, carrying its exact onset time,
/// sounding note, resolved onset control values, and every control key bound
/// to the event (even when a control pattern is silent at the onset).
pub struct CapturedOnset {
  at : @time.Rational
  note : @palette.Note
  controls : @pattern.ControlMap
  bound_controls : ArrayView[@control.Control]
}

///|
/// The tempo, shared delay, and exact onsets of a finite pattern prefix.
/// Each onset carries its note and controls; no editor identity is created.
pub struct PatternSlice {
  bpm : Double
  delay : @song.DelayConfig
  master : @song.MasterConfig
  onsets : ArrayView[CapturedOnset]
}

///|
#derive(Debug)
pub(all) suberror CaptureError {
  InvalidSource(SourceProblem)
  UnsupportedSong
  QueryFailed(@pattern.QueryError)
}

///|
/// Capture onsets in `[0, window.span)` without imposing the live player's
/// audio-block or repeat-period limits. Song sources are refused explicitly.
/// Reject a query whose work, nesting, or exact-time growth is unsafe before
/// compiling. An event already sounding at zero is not an onset.
pub fn capture_pattern(
  input : String,
  window : @pattern.QueryWindow,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> PatternSlice raise CaptureError {
  let source = parse_source(input, catalog~) catch {
    problem => raise InvalidSource(problem)
  }
  guard source.body() is Pattern(expr) else { raise UnsupportedSong }
  let span = window.span
  let width = span.to_double()
  // A fractional endpoint contributes both its numerator and denominator
  // to the exact times computed inside the query.
  let time_scale = span.numerator.max(span.denominator).to_double()
  try {
    @song.check_expr_limits(
      expr,
      width,
      work_limit=CAPTURE_WORK_LIMIT,
      time_scale~,
      from_cycle_start=true,
      culprit_source=(culprit, section) => {
        source.info.sources.culprit_source(culprit, section?)
      },
    ) catch {
      err => raise SourceProblem::from_song(err)
    }
    source.construction.require_compilable()
  } catch {
    problem => raise InvalidSource(problem)
  }
  let program = @score.ScoreProgram::compile_expr(expr) catch {
    error => raise InvalidSource(OverLimit(VmBudget(error)))
  }
  let arc = @time.Span(@time.Rational::from_int(0), span)
  let events = @score.ScoreVM().events(program, during=arc) catch {
    TimeOverflow => raise QueryFailed(@pattern.QueryError::TimeOverflow)
    BudgetExceeded =>
      raise InvalidSource(Internal("score VM capture event budget exceeded"))
  }
  let onsets : Array[CapturedOnset] = []
  for event in events {
    // The onset window is the query itself. A retained attack starts at its
    // first visible instant, with no left-clipped continuations.
    if event.part.start == event.whole.start &&
      event.whole.start >= arc.start &&
      event.whole.start < arc.end {
      onsets.push({
        at: event.part.start,
        note: event.value.note,
        controls: event.value.controls,
        bound_controls: event.bound_controls[:],
      })
    }
  }
  {
    bpm: source.bpm(),
    delay: source.delay(),
    master: source.master(),
    onsets: onsets[:],
  }
}
