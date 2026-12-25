///|
/// Audible-sample upper-bound analysis directly on `PatternExpr` using
/// `@pattern.Pat` and `@pattern.ControlBus` (without `PatternDoc`).

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
/// A candidate sound paired with the source offset of the leaf that produced it.
#valtype
priv struct CandidateSound {
  sound : @sound.Sound
  pos : Int32
}

///|
/// Abstract payload for audible upper-bound evaluation.
/// Tracks the set of candidate sounds (with earliest source offset per sound)
/// and live `GateRatio` / `Hold` control buses evaluated at final onset time
/// after all enclosing time transforms (`ply`, `rev`, `slice`, `every`).
#valtype
priv struct CandidateEvent {
  sounds : Array[CandidateSound]
  buses : Array[@pattern.ControlBus]
}

///|
fn CandidateEvent::CandidateEvent(
  sound : @sound.Sound,
  pos : Int32,
) -> CandidateEvent {
  { sounds: [{ sound, pos, }], buses: [], }
}

///|
fn CandidateEvent::with_bus(
  self : CandidateEvent,
  bus : @pattern.ControlBus,
) -> CandidateEvent {
  { ..self, buses: @pattern.ControlBus::merge(self.buses[:], [bus]), }
}

///|
fn CandidateEvent::map_buses(
  self : CandidateEvent,
  f : (@pattern.ControlSignal) -> @pattern.ControlSignal,
) -> CandidateEvent {
  if self.buses.is_empty() {
    self
  } else {
    { ..self, buses: self.buses.map(bus => bus.map_control_signal(f)), }
  }
}

///|
fn CandidateEvent::is_heard_at(
  self : CandidateEvent,
  onset : @time.Rational,
) -> Bool {
  let mut gate_closed = false
  for bus in self.buses {
    let sampled = bus.value_at(onset) catch { _ => continue }
    match bus.key() {
      Hold => if !sampled.is_absent() { return true }
      GateRatio => if sampled.get() == Some(0.0) { gate_closed = true }
      _ => ()
    }
  }
  !gate_closed
}

///|
/// Abstract voice update in audible upper-bound mode:
/// - `Replace(v, pos)`: deterministic voice override replacing prior candidates.
/// - `Overlay(v, pos)`: probabilistic voice override (inside a `0 < p < 1`
///   `Degrade`) joining with prior candidates because the override may drop out.
priv enum VoiceChange {
  Replace(@sound.Sound, Int32)
  Overlay(@sound.Sound, Int32)
}

///|
fn add_candidate_sound(
  sounds : Array[CandidateSound],
  sound : @sound.Sound,
  pos : Int32,
) -> Unit {
  for i, existing in sounds {
    if existing.sound == sound {
      if pos < existing.pos {
        sounds[i] = { sound, pos, }
      }
      return
    }
  }
  sounds.push({ sound, pos, })
}

///|
fn apply_voice_change(
  event : CandidateEvent,
  change : VoiceChange,
) -> CandidateEvent {
  if event.sounds.is_empty() {
    return event
  }
  let sounds : Array[CandidateSound] = match change {
    Replace(sound, pos) => [{ sound, pos, }]
    Overlay(sound, pos) => {
      let next = event.sounds.copy()
      add_candidate_sound(next, sound, pos)
      next
    }
  }
  { ..event, sounds, }
}

///|
fn[L] count_tree_leaves(tree : PatternTree[L]) -> Int32 {
  match tree {
    Leaf(_) => 1
    Combine(structure) => {
      let mut total = 0
      structure.each_child(child => total = total + count_tree_leaves(child))
      total
    }
  }
}

///|
fn next_leaf_pos(positions : ArrayView[Int32], cursor : Ref[Int32]) -> Int32 {
  let index = cursor.val
  cursor.val = index + 1
  if index < positions.length() {
    positions[index]
  } else {
    0
  }
}

///|
fn collect_tree_samples(
  tree : PatternTree[@sound.Sound],
  positions : ArrayView[Int32],
  cursor : Ref[Int32],
  add : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  match tree {
    Leaf(sound) => add(sound, next_leaf_pos(positions, cursor))
    Combine(structure) =>
      structure.each_child(child => {
        collect_tree_samples(child, positions, cursor, add)
      })
  }
}

///|
fn map_candidate_buses(
  pat : @pattern.Pat[CandidateEvent],
  f : (@pattern.ControlSignal) -> @pattern.ControlSignal,
) -> @pattern.Pat[CandidateEvent] {
  pat.map_with_repeat(@pattern.Repeat::steady(), e => e.map_buses(f))
}

///|
fn attach_candidate_bus(
  pat : @pattern.Pat[CandidateEvent],
  key : @control.Control,
  signal : @pattern.ControlSignal,
) -> @pattern.Pat[CandidateEvent] {
  let bus = @pattern.ControlBus(key~, signal~)
  pat.map_with_repeat(bus.repeat(), e => e.with_bus(bus))
}

///|
fn[A] eval_upper_tree_structure(
  structure : PatternStructure[@pattern.Pat[A]],
) -> @pattern.Pat[A] {
  match structure {
    Silence => @pattern.Pat::silence()
    Sequence(items) => @pattern.sequence(items.iter().collect())
    Stack([only]) => only
    Stack(items) => @pattern.stack(items.iter().collect())
    Weighted(slots) => @pattern.sequence_weighted(slots)
    Reverse(item) => item.rev()
    Fast(item, scale) => item.fast(scale)
    Slow(item, scale) => item.slow(scale)
    Iter(item, cycles) => item.iter(cycles)
    LoopCycle(item, span) => item.loop_cycle(span)
    Scramble(item, scramble) => item.scramble(scramble)
    Ply(item, count) => item.ply(count)
    Euclid(item, rhythm) => item.euclid(rhythm)
    Degrade(item, probability, _) =>
      if probability.value() >= 1.0 {
        @pattern.Pat::silence()
      } else {
        item
      }
    Every(left, right, cycles) => @pattern.every(cycles, _ => right, left)
  }
}

///|
fn eval_upper_candidate_structure(
  structure : PatternStructure[@pattern.Pat[CandidateEvent]],
) -> @pattern.Pat[CandidateEvent] {
  match structure {
    Silence => @pattern.Pat::silence()
    Sequence(items) => {
      let count = items.length()
      let mapped : Array[@pattern.Pat[CandidateEvent]] = []
      for index, item in items {
        mapped.push(
          map_candidate_buses(item, s => {
            @pattern.ControlSignal::sequence_slot(count, index, s)
          }),
        )
      }
      @pattern.sequence(mapped)
    }
    Stack([only]) => only
    Stack(items) => @pattern.stack(items.iter().collect())
    Weighted(slots) => {
      let weights = slots.weights()
      let mut idx = 0
      let mapped = slots.map(item => {
        let slot_index = idx
        idx = idx + 1
        map_candidate_buses(item, s => {
          @pattern.ControlSignal::weighted_slot(weights, slot_index, s)
        })
      })
      @pattern.sequence_weighted(mapped)
    }
    Reverse(item) => map_candidate_buses(item.rev(), s => s.reverse())
    Fast(item, scale) =>
      map_candidate_buses(item.fast(scale), s => s.fast(scale))
    Slow(item, scale) =>
      map_candidate_buses(item.slow(scale), s => s.slow(scale))
    Iter(item, cycles) =>
      map_candidate_buses(item.iter(cycles), s => s.iter(cycles))
    LoopCycle(item, span) =>
      map_candidate_buses(item.loop_cycle(span), s => s.loop_cycle(span))
    Scramble(item, scramble) =>
      map_candidate_buses(item.scramble(scramble), s => s.scramble(scramble))
    Ply(item, count) => item.ply(count)
    Euclid(item, rhythm) =>
      map_candidate_buses(item.euclid(rhythm), s => s.euclid(rhythm))
    Degrade(item, probability, _) =>
      if probability.value() >= 1.0 {
        @pattern.Pat::silence()
      } else {
        item
      }
    Every(left, right, cycles) => {
      let plain = map_candidate_buses(left, s => {
        @pattern.ControlSignal::every(
          cycles,
          s,
          @pattern.ControlSignal::absent(),
        )
      })
      let changed = map_candidate_buses(right, s => {
        @pattern.ControlSignal::every(
          cycles,
          @pattern.ControlSignal::absent(),
          s,
        )
      })
      @pattern.every(cycles, _ => changed, plain)
    }
  }
}

///|
fn eval_upper_voice(
  tree : PatternTree[@sound.Sound],
  positions : ArrayView[Int32],
  cursor : Ref[Int32],
  uncertain~ : Bool = false,
) -> @pattern.Pat[VoiceChange] {
  match tree {
    Leaf(voice) => {
      let pos = next_leaf_pos(positions, cursor)
      let change : VoiceChange = if uncertain {
        Overlay(voice, pos)
      } else {
        Replace(voice, pos)
      }
      @pattern.Pat::pure(change)
    }
    Combine(Degrade(child, p, _)) =>
      if p.value() >= 1.0 {
        cursor.val = cursor.val + count_tree_leaves(child)
        @pattern.Pat::silence()
      } else {
        eval_upper_voice(
          child,
          positions,
          cursor,
          uncertain=uncertain || p.value() > 0.0,
        )
      }
    Combine(structure) =>
      eval_upper_tree_structure(
        structure.map(child => {
          eval_upper_voice(child, positions, cursor, uncertain~)
        }),
      )
  }
}

///|
/// Upper-bound `GateRatio` control signal: because `GateRatio` nests by
/// multiplication, any probabilistic factor (`Degrade` with `p > 0`) can drop
/// out (multiplying by 1) and therefore cannot deterministically close a gate.
fn eval_upper_gate(tree : PatternTree[ControlInput]) -> @pattern.ControlSignal {
  match tree {
    Combine(Degrade(_, p, _)) if p.value() > 0.0 =>
      @pattern.ControlSignal::absent()
    Combine(structure) =>
      compile_control_structure(structure.map(eval_upper_gate))
    Leaf(Value(value)) => @pattern.ControlSignal::of_value(value)
    Leaf(Signal(shape, low~, high~, rate~)) => {
      let base = match shape {
        Ramp => {
          let value = if low == 0.0 && high == 0.0 { 0.0 } else { 1.0 }
          @pattern.ControlSignal::of_value(value)
        }
        _ =>
          @pattern.ControlSignal::continuous(
            scaled_signal(shape, low, high),
            Some(@pattern.Period::one()),
          )
      }
      if rate == @pattern.TimeScale::unit() {
        base
      } else {
        base.fast(rate)
      }
    }
  }
}

///|
/// Upper-bound `Hold` control signal: preserves `Hold` presence across
/// downstream time transforms (`ply`, `rev`, `slice`, `every`).
fn eval_upper_hold(tree : PatternTree[ControlInput]) -> @pattern.ControlSignal {
  match tree {
    Combine(Degrade(child, p, _)) =>
      if p.value() >= 1.0 {
        @pattern.ControlSignal::absent()
      } else {
        eval_upper_hold(child)
      }
    Combine(structure) =>
      compile_control_structure(structure.map(eval_upper_hold))
    Leaf(Value(value)) => @pattern.ControlSignal::of_value(value)
    Leaf(Signal(_, ..)) => @pattern.ControlSignal::of_value(1.0)
  }
}

///|
fn eval_upper_slice(tree : PatternTree[Int32]) -> @pattern.Pat[Unit] {
  tree.fold(combine=eval_upper_tree_structure, leaf=_ => @pattern.Pat::pure(()))
}

///|
fn eval_upper_expr(
  expr : PatternExpr,
  expr_pos~ : ((PatternExpr) -> Int32)?,
  voice_pos~ : ((PatternExpr) -> ArrayView[Int32])?,
) -> @pattern.Pat[CandidateEvent] {
  expr.fold_memo((node, child) => {
    match node.kind {
      Play(note) => {
        let pos = match expr_pos {
          Some(f) => f(node)
          None => 0
        }
        @pattern.Pat::pure(CandidateEvent(note.sound, pos))
      }
      Chord(sound, notes) =>
        if notes.is_empty() {
          @pattern.Pat::silence()
        } else {
          let pos = match expr_pos {
            Some(f) => f(node)
            None => 0
          }
          @pattern.Pat::pure(CandidateEvent(sound, pos))
        }
      Combine(structure) => eval_upper_candidate_structure(structure.map(child))
      Reference(_, inner, ..) => child(inner)
      Jux(base, changed) => @pattern.stack([child(base), child(changed)])
      Instruments(base, voices) => {
        let positions : ArrayView[Int32] = match voice_pos {
          Some(f) => f(node)
          None => []
        }
        let right = eval_upper_voice(voices, positions, Ref(0))
        child(base).merge_values(right, apply_voice_change)
      }
      Slice(base, indices, _) =>
        child(base).retrigger_structure(eval_upper_slice(indices))
      SetControl(inner, Common(GateRatio | Hold as key), value) =>
        attach_candidate_bus(
          child(inner),
          key,
          @pattern.ControlSignal::of_value(value),
        )
      SetControl(inner, _, _) => child(inner)
      ModulateControl(inner, values, Common(GateRatio)) =>
        attach_candidate_bus(child(inner), GateRatio, eval_upper_gate(values))
      ModulateControl(inner, values, Common(Hold)) =>
        attach_candidate_bus(child(inner), Hold, eval_upper_hold(values))
      ModulateControl(inner, _, _) => child(inner)
    }
  })
}

///|
/// Outer time transform or scalar audibility control preserved when
/// decomposing a `Stack` on `ONSET_WORK_LIMIT` overflow.
#derive(Eq, Hash)
priv enum OuterOp {
  Reverse
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Iter(@time.CycleCount)
  LoopCycle(@time.CycleLoop)
  Ply(@pattern.PlyCount)
  Euclid(@rhythm.Rhythm)
  ClosedGate
  Held
}

///|
fn OuterOp::wrap_expr(self : OuterOp, expr : PatternExpr) -> PatternExpr {
  match self {
    Reverse => PatternExpr(Combine(Reverse(expr)))
    Fast(scale) => PatternExpr(Combine(Fast(expr, scale)))
    Slow(scale) => PatternExpr(Combine(Slow(expr, scale)))
    Iter(cycles) => PatternExpr(Combine(Iter(expr, cycles)))
    LoopCycle(span) => PatternExpr(Combine(LoopCycle(expr, span)))
    Ply(count) => PatternExpr(Combine(Ply(expr, count)))
    Euclid(rhythm) => PatternExpr(Combine(Euclid(expr, rhythm)))
    ClosedGate => PatternExpr(SetControl(expr, Common(GateRatio), 0.0))
    Held => PatternExpr(SetControl(expr, Common(Hold), 1.0))
  }
}

///|
fn OuterOp::apply_pat(
  self : OuterOp,
  pat : @pattern.Pat[CandidateEvent],
) -> @pattern.Pat[CandidateEvent] {
  match self {
    Reverse => map_candidate_buses(pat.rev(), s => s.reverse())
    Fast(scale) => map_candidate_buses(pat.fast(scale), s => s.fast(scale))
    Slow(scale) => map_candidate_buses(pat.slow(scale), s => s.slow(scale))
    Iter(cycles) => map_candidate_buses(pat.iter(cycles), s => s.iter(cycles))
    LoopCycle(span) =>
      map_candidate_buses(pat.loop_cycle(span), s => s.loop_cycle(span))
    Ply(count) => pat.ply(count)
    Euclid(rhythm) =>
      map_candidate_buses(pat.euclid(rhythm), s => s.euclid(rhythm))
    ClosedGate =>
      attach_candidate_bus(
        pat,
        GateRatio,
        @pattern.ControlSignal::of_value(0.0),
      )
    Held =>
      attach_candidate_bus(pat, Hold, @pattern.ControlSignal::of_value(1.0))
  }
}

///|
/// Persistent innermost-first chain of outer operations for O(1) push,
/// structural `Eq`/`Hash` memoization, and direct inside-out application.
#derive(Eq, Hash)
priv enum OuterOps {
  Empty
  Wrap(OuterOp, OuterOps)
}

///|
fn OuterOps::wrap_expr(self : OuterOps, expr : PatternExpr) -> PatternExpr {
  match self {
    Empty => expr
    Wrap(op, rest) => rest.wrap_expr(op.wrap_expr(expr))
  }
}

///|
fn OuterOps::apply_pat(
  self : OuterOps,
  pat : @pattern.Pat[CandidateEvent],
) -> @pattern.Pat[CandidateEvent] {
  match self {
    Empty => pat
    Wrap(op, rest) => rest.apply_pat(op.apply_pat(pat))
  }
}

///|
/// Lattice of outer scalar audibility controls (`Open < Closed < Held`), where
/// `Hold` always overrides `GateRatio(0)`.
priv enum GateState {
  Open
  Closed
  Held
}

///|
#valtype
priv struct OuterContext {
  ops : OuterOps
  has_time_transform : Bool
  gate : GateState
}

///|
fn OuterContext::empty() -> OuterContext {
  { ops: Empty, has_time_transform: false, gate: Open, }
}

///|
fn OuterContext::push(self : OuterContext, op : OuterOp) -> OuterContext {
  let gate = match (self.gate, op) {
    (GateState::Held, _) | (_, OuterOp::Held) => GateState::Held
    (_, ClosedGate) => Closed
    (gate, _) => gate
  }
  {
    ops: Wrap(op, self.ops),
    has_time_transform: self.has_time_transform || !(op is (ClosedGate | Held)),
    gate,
  }
}

///|
fn within_onset_budget(cost : @pattern.QueryCost) -> Bool {
  cost.work <= ONSET_WORK_LIMIT &&
  cost.events <= ONSET_WORK_LIMIT &&
  cost.depth <= 64
}

///|
/// Visit every distinct sample that can sound in `self`, evaluated through
/// candidate-set periodic upper-bound analysis in deterministic onset order.
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sound) -> Unit raise?,
) -> Unit raise? {
  self.each_heard_sample_impl(expr_pos=None, voice_pos=None, (sound, _pos) => {
    visit(sound)
  })
}

///|
/// Visit every sample that can sound in `self` paired with the source offset of
/// each audible candidate occurrence (invoking `visit` on first occurrence and
/// again only when a strictly earlier audible source offset is discovered).
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample_at(
  self : PatternExpr,
  expr_pos~ : (PatternExpr) -> Int32,
  voice_pos~ : (PatternExpr) -> ArrayView[Int32],
  visit : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  self.each_heard_sample_impl(
    expr_pos=Some(expr_pos),
    voice_pos=Some(voice_pos),
    visit,
  )
}

///|
fn PatternExpr::each_heard_sample_impl(
  self : PatternExpr,
  expr_pos~ : ((PatternExpr) -> Int32)?,
  voice_pos~ : ((PatternExpr) -> ArrayView[Int32])?,
  visit : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  let seen_heard : Set[(PatternExpr, OuterOps)] = Set([])
  let seen_reachable : Set[(PatternExpr, Bool)] = Set([])
  let hold_memo : Map[PatternExpr, Bool] = Map([])
  let best_pos : Map[Int32, Int32] = Map([])

  fn add(sound : @sound.Sound, pos : Int32) -> Unit raise? {
    guard sound.kind is Sample else { return }
    match best_pos.get(sound.slot) {
      Some(prev) if expr_pos is None || prev <= pos => ()
      _ => {
        best_pos[sound.slot] = pos
        visit(sound, pos)
      }
    }
  }

  fn get_expr_pos(expr : PatternExpr) -> Int32 {
    match expr_pos {
      Some(f) => f(expr)
      None => 0
    }
  }

  fn get_voice_pos(expr : PatternExpr) -> ArrayView[Int32] {
    match voice_pos {
      Some(f) => f(expr)
      None => []
    }
  }

  fn may_set_hold(expr : PatternExpr) -> Bool {
    hold_memo.get_or_init(expr, () => {
      match expr.kind {
        Play(_) | Chord(_, _) => false
        Combine(structure) => structure.any_child(may_set_hold)
        Reference(_, child, ..) | Slice(child, _, _) | Instruments(child, _) =>
          may_set_hold(child)
        Jux(base, changed) => may_set_hold(base) || may_set_hold(changed)
        SetControl(child, control, _) | ModulateControl(child, _, control) =>
          control is Common(Hold) || may_set_hold(child)
      }
    })
  }

  fn collect_reachable(expr : PatternExpr, outer_held : Bool) -> Unit raise? {
    guard seen_reachable.insert_and_check((expr, outer_held)) else { return }
    match expr.kind {
      Play(note) => add(note.sound, get_expr_pos(expr))
      Chord(sound, _) => add(sound, get_expr_pos(expr))
      Combine(structure) =>
        structure.each_child(child => collect_reachable(child, outer_held))
      Reference(_, child, ..) | Slice(child, _, _) =>
        collect_reachable(child, outer_held)
      SetControl(child, control, value) =>
        match control {
          Common(Hold) => collect_reachable(child, true)
          Common(GateRatio) if value == 0.0 &&
            !outer_held &&
            !may_set_hold(child) => ()
          _ => collect_reachable(child, outer_held)
        }
      ModulateControl(child, _, control) =>
        collect_reachable(child, outer_held || control is Common(Hold))
      Jux(base, changed) => {
        collect_reachable(base, outer_held)
        collect_reachable(changed, outer_held)
      }
      Instruments(base, voices) => {
        collect_reachable(base, outer_held)
        collect_tree_samples(voices, get_voice_pos(expr), Ref(0), add)
      }
    }
  }

  fn project_onsets(
    expr : PatternExpr,
    outer : OuterContext,
  ) -> Array[(@time.Rational, CandidateEvent)]? {
    let wrapped = outer.ops.wrap_expr(expr)
    guard within_onset_budget(wrapped.query_cost(0.0)) else { return None }
    let pat = outer.ops.apply_pat(eval_upper_expr(expr, expr_pos~, voice_pos~))
    guard pat.repeat_from_start() is Some(period) else { return None }
    let length = period.cycles()
    guard within_onset_budget(
      wrapped.query_cost(length.to_double(), from_cycle_start=true),
    ) else {
      return None
    }
    pat.onsets_in(@time.Span(@time.Rational::from_int(0), length))
  }

  fn collect_heard(expr : PatternExpr, outer : OuterContext) -> Unit raise? {
    guard seen_heard.insert_and_check((expr, outer.ops)) else { return }
    if outer.gate is Closed && !may_set_hold(expr) {
      return
    }
    match project_onsets(expr, outer) {
      Some(events) =>
        for pair in events {
          let (onset, event) = pair
          if event.is_heard_at(onset) {
            for candidate in event.sounds {
              add(candidate.sound, candidate.pos)
            }
          }
        }
      None =>
        match expr.kind {
          Combine(Degrade(child, p, _)) if p.value() < 1.0 =>
            collect_heard(child, outer)
          Combine(Silence | Degrade(_, _, _)) => ()
          Combine(Stack(children)) =>
            for child in children {
              collect_heard(child, outer)
            }
          Combine(Sequence(children)) if !outer.has_time_transform =>
            for child in children {
              collect_heard(child, outer)
            }
          Combine(Weighted(slots)) if !outer.has_time_transform =>
            for child in slots.members() {
              collect_heard(child, outer)
            }
          Combine(Every(base, changed, cycles)) if !outer.has_time_transform => {
            if cycles.count != 1 {
              collect_heard(base, outer)
            }
            collect_heard(changed, outer)
          }
          Combine(Reverse(child)) => collect_heard(child, outer.push(Reverse))
          Combine(Fast(child, scale)) =>
            collect_heard(child, outer.push(Fast(scale)))
          Combine(Slow(child, scale)) =>
            collect_heard(child, outer.push(Slow(scale)))
          Combine(Iter(child, cycles)) =>
            collect_heard(child, outer.push(Iter(cycles)))
          Combine(LoopCycle(child, span)) =>
            collect_heard(child, outer.push(LoopCycle(span)))
          Combine(Scramble(child, _)) if !outer.has_time_transform =>
            collect_heard(child, outer)
          Combine(Ply(child, count)) =>
            collect_heard(child, outer.push(Ply(count)))
          Combine(Euclid(child, rhythm)) =>
            collect_heard(child, outer.push(Euclid(rhythm)))
          Reference(_, child, ..) => collect_heard(child, outer)
          Jux(base, changed) if !outer.has_time_transform => {
            collect_heard(base, outer)
            collect_heard(changed, outer)
          }
          SetControl(child, control, value) => {
            let next_outer = match control {
              Common(Hold) => outer.push(Held)
              Common(GateRatio) if value == 0.0 => outer.push(ClosedGate)
              _ => outer
            }
            collect_heard(child, next_outer)
          }
          ModulateControl(child, _, control) if !(control
            is Common(GateRatio | Hold)) => collect_heard(child, outer)
          _ => collect_reachable(expr, outer.gate is Held)
        }
    }
  }

  collect_heard(self, OuterContext::empty())
}
