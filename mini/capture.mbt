///|
/// Cap the total work of an offline capture, regardless of the number of
/// onsets kept. This bounds intermediate events and alias expansion, not
/// the time available to one realtime audio block.
const CAPTURE_WORK_LIMIT : Double = 65536.0

///|
/// The tempo, shared delay, and exact onsets of a finite pattern prefix.
/// Each onset carries its sound and controls; no editor identity is created.
pub struct PatternSlice {
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  onsets : ArrayView[(@time.Rational, @sound.Sound, @pattern.Controls)]
}

///|
#derive(Debug)
pub(all) suberror CaptureError {
  InvalidSource(SourceProblem)
  UnsupportedSong
  QueryFailed(@pattern.QueryError)
}

///|
pub extend CaptureError with Debug::{to_repr}

///|
/// Capture onsets in `[0, window.span())` without imposing the live player's
/// audio-block or repeat-period limits. Song sources are refused explicitly.
/// Reject a query whose work, nesting, or exact-time growth is unsafe before
/// lowering the document. An event already sounding at zero is not an onset.
pub fn capture_pattern(
  input : String,
  window : @pattern.QueryWindow,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PatternSlice raise CaptureError {
  let source = parse_source(input, catalog~) catch {
    problem => raise InvalidSource(problem)
  }
  guard source.body() is Pattern(doc) else { raise UnsupportedSong }
  let span = window.span()
  let width = span.to_double()
  let cost = doc.query_cost(width, from_cycle_start=true)
  // A fractional endpoint contributes both its numerator and denominator
  // to the exact times computed inside the query.
  let time_scale = span.num.max(span.den).to_double()
  if query_excess(cost, work_limit=CAPTURE_WORK_LIMIT, time_scale~)
    is Some(detail) {
    let layer = culprit_layer(doc, source.layers, detail.metric, width)
    raise InvalidSource(OverLimit(PatternExpansion({ ..detail, layer, })))
  }
  source.construction.require_lowerable() catch {
    problem => raise InvalidSource(problem)
  }
  let snapshot = doc.lower() catch {
    error => raise InvalidSource(lowering(error))
  }
  let arc = @pattern.TimeSpan(@time.Rational::from_int(0), span)
  let onsets = []
  for entry in snapshot.entries() {
    entry.query_into(
      arc,
      onsets=arc,
      item => {
        let event = item.event()
        // The onset window is the query itself. A retained attack starts
        // at its first visible instant, with no left-clipped continuations.
        (event.part.begin, event.value.sound, item.controls())
      },
      onsets,
    ) catch {
      error => raise QueryFailed(error)
    }
  }
  {
    bpm: source.bpm(),
    delay: source.delay(),
    master: source.master(),
    onsets: onsets[:],
  }
}
