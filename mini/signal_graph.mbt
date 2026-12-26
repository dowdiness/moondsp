///|
/// Samples per bucket of a signal curve, so a bucket shows its extremes.
const SIGNAL_GRAPH_SUBSAMPLES : Int32 = 8

///|
/// The longest window a pattern's signal graph shows, in cycles.
const SIGNAL_GRAPH_MAX_CYCLES : Int32 = 64

///|
/// A signal argument written in the draft and the values the music gives it:
/// the curves the voices it controls follow, with every transform around it
/// and the song's placement of its sections applied.
pub struct SignalGraph {
  priv range : SourceRange
  priv window : @time.Rational
  priv song : Bool
  priv curves : Array[SignalCurve]
}

///|
pub fn SignalGraph::range(self : SignalGraph) -> SourceRange {
  self.range
}

///|
/// Cycles the graph spans from cycle 0: the song's length, or for a pattern
/// the whole cycles after which every curve repeats or where a one-shot
/// curve's change ends, at most 64.
pub fn SignalGraph::window(self : SignalGraph) -> @time.Rational {
  self.window
}

///|
pub fn SignalGraph::is_song(self : SignalGraph) -> Bool {
  self.song
}

///|
/// One curve per bus that follows the signal: one, unless a binding is used
/// more than once, `jux` copies it, or an inner setting of the same control
/// combines with it.
pub fn SignalGraph::curves(self : SignalGraph) -> ArrayView[SignalCurve] {
  self.curves[:]
}

///|
/// One use of a signal over a graph's window, split into equal buckets.
pub struct SignalCurve {
  priv lows : Array[@control.ControlValue]
  priv highs : Array[@control.ControlValue]
  priv spans : Array[@time.Span]
  priv first : @control.ControlValue
  priv last : @control.ControlValue
}

///|
/// The least value in each bucket; absent where the curve has no value.
pub fn SignalCurve::lows(
  self : SignalCurve,
) -> ArrayView[@control.ControlValue] {
  self.lows[:]
}

///|
/// The greatest value in each bucket; absent where the curve has no value.
pub fn SignalCurve::highs(
  self : SignalCurve,
) -> ArrayView[@control.ControlValue] {
  self.highs[:]
}

///|
/// Where the curve has a value: the whole window for a pattern, and each
/// section occurrence that plays it for a song.
pub fn SignalCurve::spans(self : SignalCurve) -> ArrayView[@time.Span] {
  self.spans[:]
}

///|
/// The value where the first span begins.
pub fn SignalCurve::first(self : SignalCurve) -> @control.ControlValue {
  self.first
}

///|
/// The value just before the last span ends.
pub fn SignalCurve::last(self : SignalCurve) -> @control.ControlValue {
  self.last
}

///|
pub(all) suberror SignalGraphError {
  InvalidBucketCount
  Source(SourceProblem)
  Query(@pattern.QueryError)
}

///|
pub fn SignalGraphError::message(self : SignalGraphError) -> String {
  match self {
    InvalidBucketCount => "Invalid number of signal preview buckets."
    Source(problem) => problem.message()
    Query(TimeOverflow) => "Signal preview exceeds the exact time range."
  }
}

///|
/// A successful empty result means the draft has no visible signals.
/// Reject an invalid draft, resolution or sampling clock as a whole.
pub fn Draft::signal_graphs(
  self : Draft,
  buckets~ : Int32,
) -> Array[SignalGraph] raise SignalGraphError {
  guard buckets > 0 && buckets <= 2147483647 / SIGNAL_GRAPH_SUBSAMPLES else {
    raise InvalidBucketCount
  }
  let source = match self.analysis {
    Unchecked(Parsed(source)) | Checked(_, Affordable(source, _)) => source
    Unchecked(Unparsable(error))
    | Checked(_, Unparsable(error))
    | Checked(_, TooCostly(_, error)) => raise Source(error.problem())
  }
  let signals = self.sources.atoms.filter(atom => atom.kind == "signal")
  guard !signals.is_empty() else { return [] }
  let anchors = source.anchors
  match source.body() {
    Pattern(expr) => {
      try {
        check_expr_compilable(expr, source.info.sources, anchors?)
        source.construction.require_compilable()
      } catch {
        e => raise Source(e)
      }
      let buses = expr.control_buses(anchors?)
      signals.filter_map(signal => {
        let traces = @pattern.ControlBus::traces_for(buses[:], signal.id)
        guard !traces.is_empty() else { return None }
        let window = signal_pattern_window(traces)
        let span = @time.Span(@time.Rational::from_int(0), window)
        Some({
          range: SourceRange(signal.span),
          window,
          song: false,
          curves: traces.map(trace => {
            signal_curve([(span, trace)], window, buckets)
          }),
        })
      }) catch {
        e => raise Query(e)
      }
    }
    Arrangement(song, _) => {
      try {
        for occurrence in song.occurrences() {
          for layer in occurrence.section().layers() {
            check_expr_compilable(
              layer.content(),
              source.info.sources,
              anchors?,
            )
          }
        }
        source.construction.require_compilable()
      } catch {
        e => raise Source(e)
      }
      let layer_buses : Map[@score.PatternExpr, Array[@pattern.ControlBus]] = Map([],
      )
      fn buses_for(expr : @score.PatternExpr) -> Array[@pattern.ControlBus] {
        match layer_buses.get(expr) {
          Some(cached) => cached
          None => {
            let compiled = expr.control_buses(anchors?)
            layer_buses[expr] = compiled
            compiled
          }
        }
      }
      let window = song.duration()
      signals.filter_map(signal => {
        // Curve i follows the i-th trace in every occurrence, placed as
        // playback places that occurrence's events.
        let curves : Array[Array[(@time.Span, @pattern.ControlTrace)]] = []
        for occurrence in song.occurrences() {
          let section = occurrence.section()
          let placement = @pattern.Placement(
            origin=occurrence.start(),
            rate=section.rate(),
          )
          let mut index = 0
          for layer in section.layers() {
            let traces = @pattern.ControlBus::traces_for(
              buses_for(layer.content())[:],
              signal.id,
            )
            for trace in traces {
              if index == curves.length() {
                curves.push([])
              }
              curves[index].push((occurrence.span(), trace.placed(placement)))
              index += 1
            }
          }
        }
        guard !curves.is_empty() else { return None }
        Some({
          range: SourceRange(signal.span),
          window,
          song: true,
          curves: curves.map(segments => signal_curve(segments, window, buckets)),
        })
      }) catch {
        e => raise Query(e)
      }
    }
  }
}

///|
/// The cycles from cycle 0 that the graph shows, at most 64: the whole cycles
/// after which periodic traces repeat, or where one-shot traces' change ends
/// (and at least one full repeating period when combined with a periodic
/// signal).
fn signal_pattern_window(
  traces : Array[@pattern.ControlTrace],
) -> @time.Rational {
  let max = @time.Rational::from_int(SIGNAL_GRAPH_MAX_CYCLES)
  let zero = @time.Rational::from_int(0)
  let one = @time.Rational::from_int(1)
  let mut periodic : @time.Rational? = None
  let mut change_end : @time.Rational? = None
  for trace in traces {
    match trace.period() {
      Some(period) => {
        let base = periodic.unwrap_or(one)
        let next = base.lcm(period.cycles()) catch { _ => return max }
        guard next <= max else { return max }
        periodic = Some(next)
      }
      None => {
        guard trace.change_end() is Some(end) else { return max }
        if end > max {
          return max
        }
        change_end = Some(
          match change_end {
            Some(prev) => if end > prev { end } else { prev }
            None => end
          },
        )
        if trace.tail_period() is Some(period) {
          let base = periodic.unwrap_or(one)
          let next = base.lcm(period.cycles()) catch { _ => return max }
          guard next <= max else { return max }
          periodic = Some(next)
        }
      }
    }
  }
  match (periodic, change_end) {
    (Some(p), Some(e)) => if e > p { e } else { p }
    (Some(p), None) => p
    (None, Some(e)) => if e > zero { e } else { one }
    (None, None) => one
  }
}

///|
/// Sample `segments`, each a span and the trace it plays there, into `buckets`
/// buckets of `window`. Where segments overlap, the later one plays.
fn signal_curve(
  segments : Array[(@time.Span, @pattern.ControlTrace)],
  window : @time.Rational,
  buckets : Int32,
) -> SignalCurve raise @pattern.QueryError {
  let absent = @control.ControlValue::absent()
  let lows = Array::make(buckets, absent)
  let highs = Array::make(buckets, absent)
  fn add(bucket : Int32, value : @control.ControlValue) {
    guard value.get() is Some(v) else { return }
    if lows[bucket].get() is Some(low) && low <= v {
      ()
    } else {
      lows[bucket] = value
    }
    if highs[bucket].get() is Some(high) && high >= v {
      ()
    } else {
      highs[bucket] = value
    }
  }
  // The bucket holding `time`, or with `before`, the one holding the instant
  // just before it.
  fn bucket_of(
    time : @time.Rational,
    before : Bool,
  ) -> Int32 raise @pattern.QueryError {
    let position = time
      .mul_checked(@time.Rational::from_int64(buckets.to_int64()))
      .div_checked(window) catch {
        _ => raise @pattern.QueryError::TimeOverflow
      }
    let index = position.floor() -
      (if before && position.is_integer() { 1L } else { 0L })
    index.to_int().clamp(min=0, max=buckets - 1)
  }
  let samples = buckets * SIGNAL_GRAPH_SUBSAMPLES
  for i in 0..<samples {
    let time = window.mul_checked(
      @time.Rational(i.to_int64(), samples.to_int64()),
    ) catch {
      _ => raise @pattern.QueryError::TimeOverflow
    }
    let mut value = absent
    for (span, trace) in segments {
      if span.start <= time && time < span.end {
        value = trace.value_at(time)
      }
    }
    add(i / SIGNAL_GRAPH_SUBSAMPLES, value)
  }
  // The grid can miss a segment's exact ends; they are its extremes for a saw.
  for (span, trace) in segments {
    add(bucket_of(span.start, false), trace.value_at(span.start))
    add(bucket_of(span.end, true), trace.value_before(span.end))
  }
  let (first_span, first_trace) = segments[0]
  let (last_span, last_trace) = segments[segments.length() - 1]
  {
    lows,
    highs,
    spans: segments.map(segment => segment.0),
    first: first_trace.value_at(first_span.start),
    last: last_trace.value_before(last_span.end),
  }
}
