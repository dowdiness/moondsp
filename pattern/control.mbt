///|
/// Numeric control map — the contract between Pattern and DSP engines.
/// Values are immutable to callers; entries() returns an owned copy.
#derive(Debug, Eq)
pub struct ControlMap {
  priv values : Map[@control.Control, Double]
}

///|
pub impl Show for ControlMap with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
let empty_control_map : ControlMap = { values: Map([]), }

///|
pub fn ControlMap::empty() -> ControlMap {
  empty_control_map
}

///|
pub fn ControlMap::single(key : @control.Control, value : Double) -> ControlMap {
  let m : Map[@control.Control, Double] = Map([])
  m[key] = value
  { values: m, }
}

///|
/// Build a control map from an iterator of `(control, value)` pairs in a single
/// pass. Later pairs overwrite earlier ones for the same key.
pub fn ControlMap::from_iter(
  entries : Iter[(@control.Control, Double)],
) -> ControlMap {
  let values : Map[@control.Control, Double] = Map([])
  for entry in entries {
    values[entry.0] = entry.1
  }
  if values.is_empty() {
    empty_control_map
  } else {
    { values, }
  }
}

///|
pub fn ControlMap::get(self : ControlMap, key : @control.Control) -> Double? {
  self.values.get(key)
}

///|
pub fn ControlMap::each(
  self : ControlMap,
  f : (@control.Control, Double) -> Unit,
) -> Unit {
  self.values.each(f)
}

///|
/// Return a fresh map snapshot of this control map.
pub fn ControlMap::entries(self : ControlMap) -> Map[@control.Control, Double] {
  let result : Map[@control.Control, Double] = Map([])
  self.values.each(fn(k, v) { result[k] = v })
  result
}

///|
/// Return a new control map with this value replaced; leave self unchanged.
pub fn ControlMap::set(
  self : ControlMap,
  key : @control.Control,
  value : Double,
) -> ControlMap {
  let result = self.entries()
  result[key] = value
  { values: result, }
}

///|
/// Return a new control map with the other values overriding self.
pub fn ControlMap::merge(self : ControlMap, other : ControlMap) -> ControlMap {
  if self.values.is_empty() {
    return other
  }
  if other.values.is_empty() {
    return self
  }
  let result = self.entries()
  other.values.each(fn(k, v) { result[k] = v })
  { values: result, }
}

///|
/// The exact input to a control function. The phase is in [0, 1).
/// At a discontinuity `before` selects the limit from below, including
/// the end of the preceding cycle when the phase is zero.
#valtype
pub struct SignalTime {
  cycle : Int64
  phase : @time.Rational
  before : Bool
}

///|
fn signal_time(t : @clock_grid.Position, before : Bool) -> SignalTime {
  { cycle: t.c, phase: @time.Rational(t.num, t.den), before, }
}

///|
/// Approximate the full position for functions that depend on elapsed
/// cycles. Use `phase` directly for periodic signals.
pub fn SignalTime::to_double(self : SignalTime) -> Double {
  // Convert at the continuous-function boundary, rounding the quotient once.
  let d = self.phase.denominator.to_double()
  let n = if self.cycle < 0L {
    (self.cycle + 1L).to_double() * d -
    (self.phase.denominator - self.phase.numerator).to_double()
  } else {
    self.cycle.to_double() * d + self.phase.numerator.to_double()
  }
  n / d
}

///|
/// A continuous control sampled at the start of the queried part.
pub fn continuous(
  key : @control.Control,
  f : (SignalTime) -> Double,
  period~ : Period? = None,
) -> Pat[ControlMap] {
  let repeat = match period {
    Some(p) => Repeat::every(p)
    None => Repeat::steady().varying()
  }
  make_pat(
    (arc, out) => {
      out.push({
        whole: None,
        part: arc,
        value: ControlMap::single(
          key,
          f(signal_time(position(arc.start), false)),
        ),
      })
    },
    Some(Period::one()),
    Opaque([]),
    Anonymous,
    "",
    repeat~,
  )
}

///|
pub fn lowpass(frequency_hz : Double, resonance? : Double) -> Pat[ControlMap] {
  let cutoff = ControlMap::single(LowpassCutoff, frequency_hz)
  controls(
    match resonance {
      None => cutoff
      Some(q) => cutoff.set(LowpassResonance, q)
    },
  )
}

///|
pub fn highpass(frequency_hz : Double, resonance? : Double) -> Pat[ControlMap] {
  let cutoff = ControlMap::single(HighpassCutoff, frequency_hz)
  controls(
    match resonance {
      None => cutoff
      Some(q) => cutoff.set(HighpassResonance, q)
    },
  )
}

///|
pub fn gain(level : Double) -> Pat[ControlMap] {
  control(Gain, level)
}

///|
pub fn pan(position : Double) -> Pat[ControlMap] {
  control(Pan, position)
}

///|
/// Strudel-style stereo split. Plays `self` panned hard left and
/// `f(self)` panned hard right, both stacked. Pre-existing `pan`
/// values on the input are overridden by the ±1 outer pan (Strudel-
/// correct: `jux` sets pan unconditionally).
///
/// Doubles per-pool concurrency only when `f` causes same-sound
/// coincidence (e.g. `fast(2)` packs the right channel denser, or
/// `rev` over a single-sound layer like `hh*16` puts left's hh at
/// slot t and right's hh at slot 1-t). For sparse multi-sound
/// patterns like `s("bd sd hh sd").jux(rev)` the per-pool pressure
/// stays at 1.
/// Arbitrary callback content is unknown. Use TimeTransform for known operations.
pub fn[A : WithControls] Pat::jux(
  self : Pat[A],
  f : (Pat[A]) -> Pat[A],
) -> Pat[A] {
  self.jux_known(f, "")
}

///|
fn[A : WithControls] Pat::jux_known(
  self : Pat[A],
  f : (Pat[A]) -> Pat[A],
  signature : String,
) -> Pat[A] {
  jux_branch(self, f(self), A::with_controls, signature)
}

///|
fn[A] jux_branch(
  pat : Pat[A],
  transformed : Pat[A],
  merge : (A, ControlMap) -> A,
  signature : String,
) -> Pat[A] {
  if signature != "" && pat.body is Silence && transformed.body is Silence {
    return pat
  }
  let left = merge_control_kernel(pat, pan(-1.0), merge)
  let right = merge_control_kernel(transformed, pan(1.0), merge)
  let combined = stack([left, right])
  make_pat(
    combined.append,
    pat.metadata.period,
    Opaque([]),
    pat.metadata.scope,
    transformed_signature(
      pat.entry_signature(),
      if signature == "" {
        ""
      } else {
        "jux:" + signature
      },
    ),
    repeat=combined.metadata.repeat,
  )
}

///|
/// Merge overlapping right-hand payloads into each left-hand event (`jux`).
fn[A, B] merge_control_kernel(
  a : Pat[A],
  b : Pat[B],
  merge : (A, B) -> A,
) -> Pat[A] {
  if a.body is Silence {
    return a
  }
  let left = a
  let children = a.transform_children(p => merge_control_kernel(p, b, merge))
  let b_scratch : Array[Event[B]] = []
  make_pat(
    (arc, out) => {
      let b_base = b_scratch.length()
      defer b_scratch.truncate(b_base)
      b.query_into(arc, b_scratch)
      let b_end = b_scratch.length()
      let base = out.length()
      left.query_into(arc, out)
      let out_end = out.length()
      let a_len = out_end - base
      // Each step of the fold below is work admission bounds (ADR-0039).
      probe_fold_steps(a_len.to_int64() * (b_end - b_base).to_int64())
      for i in base..<out_end {
        let ae = out[i]
        let mut merged = ae.value
        for j in b_base..<b_end {
          let be = b_scratch[j]
          // Sample the control at the fragment start, so the value does not
          // depend on how long the query arc is.
          if be.part.contains(ae.part.start) {
            merged = merge(merged, be.value)
          }
        }
        out[i] = { whole: ae.whole, part: ae.part, value: merged, }
      }
    },
    a.metadata.period,
    Opaque(children),
    a.metadata.scope,
    merged_signature(a, b.entry_signature()),
    repeat=a.metadata.repeat & b.metadata.repeat,
  )
}

///|
/// Query no farther than the current fragment or the distance back to
/// its onset, whichever is shorter.
fn onset_window(
  arc : @time.Span,
  onset : @time.Rational,
) -> @time.Span raise QueryError {
  let back = arc.start.sub_checked(onset) catch { _ => raise TimeOverflow }
  let duration = arc.end.sub_checked(arc.start) catch {
    _ => raise TimeOverflow
  }
  let width = if back < duration { back } else { duration }
  let end_ = onset.add_checked(width) catch { _ => raise TimeOverflow }
  @time.Span(onset, end_)
}

///|
/// Give each event of `a` the overlapping value of `b` at the event's onset,
/// however its fragment is cut. An event no value overlaps keeps its own.
fn[A, B] merge_at_onset_kernel(
  a : Pat[A],
  b : Pat[B],
  merge : (A, B) -> A,
) -> Pat[A] {
  if a.body is Silence {
    return a
  }
  let children = a.transform_children(p => merge_at_onset_kernel(p, b, merge))
  let provider = b.entry_signature()
  let in_arc_scratch : Array[Event[B]] = []
  let onset_scratch : Array[Event[B]] = []
  make_pat(
    (arc, out) => {
      let in_arc_base = in_arc_scratch.length()
      defer in_arc_scratch.truncate(in_arc_base)
      b.query_into(arc, in_arc_scratch)
      let in_arc_end = in_arc_scratch.length()
      let base = out.length()
      a.query_into(arc, out)
      let out_end = out.length()
      for i in base..<out_end {
        let ae = out[i]
        let onset = match ae.whole {
          Some(whole) => whole.start
          None => ae.part.start
        }
        // A fragment that starts after its onset reads the onset's values,
        // from a span beginning there no wider than this query.
        let mut merged = ae.value
        if onset < arc.start {
          let onset_base = onset_scratch.length()
          b.query_into(onset_window(arc, onset), onset_scratch)
          let onset_end = onset_scratch.length()
          // Each step of the fold below is work admission bounds (ADR-0039).
          probe_fold_steps((onset_end - onset_base).to_int64())
          for j in onset_base..<onset_end {
            let be = onset_scratch[j]
            if be.part.contains(onset) {
              merged = merge(merged, be.value)
            }
          }
          onset_scratch.truncate(onset_base)
        } else {
          // Each step of the fold below is work admission bounds (ADR-0039).
          probe_fold_steps((in_arc_end - in_arc_base).to_int64())
          for j in in_arc_base..<in_arc_end {
            let be = in_arc_scratch[j]
            if be.part.contains(onset) {
              merged = merge(merged, be.value)
            }
          }
        }
        out[i] = { whole: ae.whole, part: ae.part, value: merged, }
      }
    },
    a.metadata.period,
    Opaque(children),
    a.metadata.scope,
    transformed_signature(
      a.entry_signature(),
      if provider == "" {
        ""
      } else {
        "onset:" + provider
      },
    ),
    repeat=a.metadata.repeat & b.metadata.repeat,
  )
}

///|
/// Drive event structure (onsets, durations, rests) from `structure`, sampling
/// `source` at each structure event's onset without time-squeezing `source`.
/// Rests in either pattern stay silent; simultaneous events in `source` are all
/// emitted with the structure event's controls merged in.
fn[A, B] retrigger_with_controls_kernel(
  structure : Pat[B],
  source : Pat[A],
  merge : (A, B) -> A,
) -> Pat[A] {
  if structure.body is Silence || source.body is Silence {
    return Pat::silence()
  }
  let struct_scratch : Array[Event[B]] = []
  let in_arc_scratch : Array[Event[A]] = []
  let onset_scratch : Array[Event[A]] = []
  let provider = structure.entry_signature()
  make_pat(
    (arc, out) => {
      let struct_base = struct_scratch.length()
      defer struct_scratch.truncate(struct_base)
      structure.query_into(arc, struct_scratch)
      let struct_end = struct_scratch.length()
      let in_arc_base = in_arc_scratch.length()
      defer in_arc_scratch.truncate(in_arc_base)
      source.query_into(arc, in_arc_scratch)
      let in_arc_end = in_arc_scratch.length()
      for i in struct_base..<struct_end {
        let se = struct_scratch[i]
        let onset = match se.whole {
          Some(whole) => whole.start
          None => se.part.start
        }
        if onset < arc.start {
          let onset_base = onset_scratch.length()
          source.query_into(onset_window(arc, onset), onset_scratch)
          let onset_end = onset_scratch.length()
          probe_fold_steps((onset_end - onset_base).to_int64())
          for j in onset_base..<onset_end {
            let be = onset_scratch[j]
            if be.part.contains(onset) {
              out.push({
                whole: se.whole,
                part: se.part,
                value: merge(be.value, se.value),
              })
            }
          }
          onset_scratch.truncate(onset_base)
        } else {
          probe_fold_steps((in_arc_end - in_arc_base).to_int64())
          for j in in_arc_base..<in_arc_end {
            let be = in_arc_scratch[j]
            if be.part.contains(onset) {
              out.push({
                whole: se.whole,
                part: se.part,
                value: merge(be.value, se.value),
              })
            }
          }
        }
      }
    },
    structure.metadata.period,
    Opaque([]),
    source.metadata.scope,
    transformed_signature(
      source.entry_signature(),
      if provider == "" {
        ""
      } else {
        "right:" + provider
      },
    ),
    repeat=source.metadata.repeat & structure.metadata.repeat,
  )
}

///|
/// Constant-provider form of `merge_at_onset_kernel`: applies `apply` to every
/// event of `a` in one layer with the same signature and entry structure,
/// avoiding redundant provider queries and onset re-queries.
fn[A] map_at_onset_kernel(
  a : Pat[A],
  provider : String,
  apply : (A) -> A,
) -> Pat[A] {
  if a.body is Silence {
    return a
  }
  let children = a.transform_children(p => {
    map_at_onset_kernel(p, provider, apply)
  })
  make_pat(
    (arc, out) => {
      let base = out.length()
      a.query_into(arc, out)
      for i in base..<out.length() {
        let ae = out[i]
        out[i] = { whole: ae.whole, part: ae.part, value: apply(ae.value), }
      }
    },
    a.metadata.period,
    Opaque(children),
    a.metadata.scope,
    transformed_signature(
      a.entry_signature(),
      if provider == "" {
        ""
      } else {
        "onset:" + provider
      },
    ),
    repeat=a.metadata.repeat,
  )
}

///|
/// The content of `a` with controls whose content is `provider` merged in.
fn[A] merged_signature(a : Pat[A], provider : String) -> String {
  let change = if provider == "" { "" } else { "merge:" + provider }
  transformed_signature(a.entry_signature(), change)
}

///|
/// The shape and content of `merge_control_kernel(a, b, _)`, where `b` has
/// content `provider`, without querying `b`: `bind` maps each event of `a`.
/// Lowering uses this when buses supply the merged values.
fn[A] bind_control_kernel(
  a : Pat[A],
  provider : String,
  provider_repeat : Repeat,
  bind : (A) -> A,
) -> Pat[A] {
  if a.body is Silence {
    return a
  }
  let children = a.transform_children(p => {
    bind_control_kernel(p, provider, provider_repeat, bind)
  })
  make_pat(
    (arc, out) => {
      let base = out.length()
      a.query_into(arc, out)
      for i in base..<out.length() {
        let ae = out[i]
        out[i] = { whole: ae.whole, part: ae.part, value: bind(ae.value), }
      }
    },
    a.metadata.period,
    Opaque(children),
    a.metadata.scope,
    merged_signature(a, provider),
    repeat=a.metadata.repeat & provider_repeat,
  )
}

///|
/// A control's name as content, telling one instrument's from another's.
fn content_name(key : @control.Control) -> String {
  match key {
    OnsetParam(_, instrument=Some(number))
    | FollowParam(_, instrument=Some(number)) => "\{key}@\{number}"
    _ => key.name()
  }
}

///|
/// A scalar control source whose content is tracked automatically.
pub fn control(key : @control.Control, value : Double) -> Pat[ControlMap] {
  controls(ControlMap::single(key, value))
}

///|
/// A source carrying several controls on one event, whose content is tracked
/// automatically. Combine controls on one event here; nested controls that
/// follow their own timing belong to `PatternDoc::merge_control`.
pub fn controls(values : ControlMap) -> Pat[ControlMap] {
  let pat = Pat::pure(values)
  let parts : Array[String] = []
  values.values.each((key, value) => {
    let name = content_name(key)
    parts.push("control:\{name.length()}:\{name}:\{value}")
  })
  make_pat(
    pat.append,
    pat.metadata.period,
    pat.body,
    pat.metadata.scope,
    parts.join("+"),
    repeat=pat.metadata.repeat,
  )
}

///|
/// Select events carrying a control; optionally require an exact value.
pub fn[A : WithControls] Pat::select_control(
  self : Pat[A],
  key : @control.Control,
  value? : Double,
) -> Pat[A] {
  select_control_kernel(self, A::controls, key, value)
}

///|
fn[A] select_control_kernel(
  pat : Pat[A],
  controls : (A) -> ControlMap,
  key : @control.Control,
  value : Double?,
) -> Pat[A] {
  let name = content_name(key)
  let condition = match value {
    Some(v) => "equals:\{v}"
    None => "present"
  }
  pat.filter_map_known(
    payload => {
      match controls(payload).get(key) {
        None => None
        Some(v) =>
          if value is Some(expected) && v != expected {
            None
          } else {
            Some(payload)
          }
      }
    },
    "select:\{name.length()}:\{name}:" + condition,
  )
}

///|
/// A payload that carries controls. The document layer reads and writes an
/// event's controls through this trait (ADR-0022).
pub(open) trait WithControls {
  fn controls(Self) -> ControlMap
  /// The payload with `controls` set over its own.
  fn with_controls(Self, ControlMap) -> Self
}

///|
/// A payload's `WithControls`, captured by a document node whose lowering
/// reads or writes controls. Only payloads with controls can build such a
/// node, so lowering itself needs no bound.
priv struct ControlAccess[A] {
  controls : (A) -> ControlMap
  with_controls : (A, ControlMap) -> A
}

///|
fn[A : WithControls] ControlAccess::of() -> ControlAccess[A] {
  { controls: A::controls, with_controls: A::with_controls, }
}

///|
pub impl WithControls for ControlMap with fn controls(self) {
  self
}

///|
pub impl WithControls for ControlMap with fn with_controls(self, controls) {
  self.merge(controls)
}

///|
pub extend ControlMap with Show::{to_string, output}

///|
/// Merge right-hand values sampled at each left-hand event's onset.
#internal(score_compilation)
pub fn[A, B] Pat::merge_values(
  self : Pat[A],
  right : Pat[B],
  combine : (A, B) -> A,
) -> Pat[A] {
  merge_at_onset_kernel(self, right, combine)
}

///|
/// Transform each event payload while combining this pattern's repetition
/// metadata with `extra_repeat` (e.g. from an attached control bus).
#internal(score_compilation)
pub fn[A] Pat::map_with_repeat(
  self : Pat[A],
  extra_repeat : Repeat,
  f : (A) -> A,
) -> Pat[A] {
  bind_control_kernel(self, "", extra_repeat, f)
}

///|
/// Retrigger `self`'s values on `structure`'s event timing without time-squeezing.
#internal(score_compilation)
pub fn[A] Pat::retrigger_structure(
  self : Pat[A],
  structure : Pat[Unit],
) -> Pat[A] {
  retrigger_with_controls_kernel(structure, self, (a, _) => a)
}

///|
/// The repeating period from cycle 0 when this pattern repeats from the start.
#internal(score_compilation)
pub fn[A] Pat::repeat_from_start(self : Pat[A]) -> Period? {
  self.metadata.repeat.from_start()
}

///|
/// Collect all `(onset, payload)` pairs whose onsets fall within `arc`,
/// returning `None` on time overflow.
#internal(score_compilation)
pub fn[A] Pat::onsets_in(
  self : Pat[A],
  arc : @time.Span,
) -> Array[(@time.Rational, A)]? {
  let events = self.query(arc) catch { TimeOverflow => return None }
  Some(
    [
      for event in events if event.whole is Some(whole) &&
      arc.contains(whole.start) &&
      event.part.start == whole.start => (whole.start, event.value)
    ],
  )
}
