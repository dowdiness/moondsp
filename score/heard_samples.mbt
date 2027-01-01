///|
/// Audible-sample upper-bound analysis directly on `PatternExpr` using
/// `@pattern.Pat` and `@pattern.ControlSignal`.

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
/// A candidate sound paired with the source offset of the leaf that produced it.
#valtype
priv struct CandidateSound {
  sound : @palette.Sound
  pos : Int32
}

///|
/// Abstract payload for audible upper-bound evaluation: the candidate sounds (with the
/// earliest source offset of each), and what is `around` them. Of the controls only
/// `GateRatio` and `Hold` are there, as upper bounds.
#valtype
priv struct CandidateEvent {
  sounds : Array[CandidateSound]
  around : Around
}

///|
fn CandidateEvent::CandidateEvent(
  sound : @palette.Sound,
  pos : Int32,
) -> CandidateEvent {
  { sounds: [{ sound, pos, }], around: Nothing, }
}

///|
fn CandidateEvent::is_heard_at(
  self : CandidateEvent,
  onset : @time.Rational,
) -> Bool {
  let { controls, .. } = self.around.read_at(onset) catch { _ => return true }
  controls.contains(Hold) || controls.get(GateRatio) != Some(0.0)
}

///|
/// Abstract voice update in audible upper-bound mode:
/// - `Replace(v, pos)`: deterministic voice override replacing prior candidates.
/// - `Overlay(v, pos)`: probabilistic voice override (inside a `0 < p < 1`
///   `Degrade`) joining with prior candidates because the override may drop out.
priv enum VoiceChange {
  Replace(@palette.Sound, Int32)
  Overlay(@palette.Sound, Int32)
}

///|
fn add_candidate_sound(
  sounds : Array[CandidateSound],
  sound : @palette.Sound,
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
  tree : PatternTree[@palette.Sound],
  positions : ArrayView[Int32],
  cursor : Ref[Int32],
  add : (@palette.Sound, Int32) -> Unit raise?,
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
/// A step that can be dropped may play, if it is not always dropped.
fn[N, A] may_play(
  _ : N,
  pat : @pattern.Pat[A],
  probability : @pattern.Probability,
  _ : Int32?,
) -> @pattern.Pat[A] {
  if probability.value >= 1.0 {
    @pattern.Pat::silence()
  } else {
    pat
  }
}

///|
fn eval_upper_voice(
  tree : PatternTree[@palette.Sound],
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
      if p.value >= 1.0 {
        cursor.val = cursor.val + count_tree_leaves(child)
        @pattern.Pat::silence()
      } else {
        eval_upper_voice(
          child,
          positions,
          cursor,
          uncertain=uncertain || p.value > 0.0,
        )
      }
    Combine(structure) =>
      structure.play(
        child => eval_upper_voice(child, positions, cursor, uncertain~),
        dropped=may_play,
      )
  }
}

///|
/// Upper-bound `GateRatio` control signal: because `GateRatio` nests by
/// multiplication, any probabilistic factor (`Degrade` with `p > 0`) can drop
/// out (multiplying by 1) and therefore cannot deterministically close a gate.
/// Non-periodic `Ramp` signals are abstracted to a constant (`0` only when both
/// endpoints are `0`) so the resulting signal remains periodic.
fn eval_upper_gate(tree : PatternTree[ControlInput]) -> @pattern.ControlSignal {
  match tree {
    Combine(Degrade(_, p, _)) if p.value > 0.0 =>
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
            period=@pattern.Period::one(),
          )
      }
      base.through(@pattern.TimeMap::scaled(rate))
    }
  }
}

///|
/// Upper-bound `Hold` control signal: preserves `Hold` presence across
/// downstream time transforms (`ply`, `rev`, `slice`, `every`).
fn eval_upper_hold(tree : PatternTree[ControlInput]) -> @pattern.ControlSignal {
  match tree {
    Combine(Degrade(child, p, _)) =>
      if p.value >= 1.0 {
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
fn[T] eval_upper_structure(tree : PatternTree[T]) -> @pattern.Pat[Unit] {
  match tree {
    Leaf(_) => @pattern.Pat::pure(())
    Combine(structure) => structure.play(eval_upper_structure, dropped=may_play)
  }
}

///|
fn eval_upper_expr(
  expr : PatternExpr,
  expr_pos~ : (PatternExpr) -> Int32,
  voice_pos~ : (PatternExpr) -> ArrayView[Int32],
) -> @pattern.Pat[CandidateEvent] {
  expr.fold_memo((node, child) => {
    match node.kind {
      Play(note) =>
        @pattern.Pat::pure(CandidateEvent(note.sound, expr_pos(node)))
      Chord(sound, notes) =>
        if notes.is_empty() {
          @pattern.Pat::silence()
        } else {
          @pattern.Pat::pure(CandidateEvent(sound, expr_pos(node)))
        }
      Combine(structure) =>
        structure.play(
          child,
          entered=(event, way) => {
            ..event,
            around: Within(way, event.around),
          },
          dropped=may_play,
        )
      Reference(_, inner, ..) => child(inner)
      Jux(base, changed) => @pattern.stack([child(base), child(changed)])
      Instruments(base, voices) => {
        let right = eval_upper_voice(voices, voice_pos(node), Ref(0))
        child(base).merge_values(right, apply_voice_change)
      }
      Retrigger(base, Slice(indices, _)) =>
        child(base).retrigger_structure(eval_upper_structure(indices))
      Retrigger(base, Struct(rhythm)) =>
        child(base).retrigger_structure(eval_upper_structure(rhythm))
      Control(inner, control, values) => {
        let signal = match control {
          Common(GateRatio) => eval_upper_gate(values)
          Common(Hold) => eval_upper_hold(values)
          _ => return child(inner)
        }
        let keys = control.keys()
        child(inner).map_values(repeat=signal.repeat(), event => {
          ..event,
          around: Controlled(keys, signal, event.around),
        })
      }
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
  Shift(@time.Rational)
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
    Shift(delta) => PatternExpr(Combine(Shift(expr, delta)))
    Iter(cycles) => PatternExpr(Combine(Iter(expr, cycles)))
    LoopCycle(span) => PatternExpr(Combine(LoopCycle(expr, span)))
    Ply(count) => PatternExpr(Combine(Ply(expr, count)))
    Euclid(rhythm) => PatternExpr(Combine(Euclid(expr, rhythm)))
    ClosedGate =>
      PatternExpr(Control(expr, Common(GateRatio), Leaf(Value(0.0))))
    Held => PatternExpr(Control(expr, Common(Hold), Leaf(Value(1.0))))
  }
}

///|
/// Persistent innermost-first chain of outer operations for O(1) push,
/// structural `Eq`/`Hash` memoization, and direct inside-out wrapping.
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
fn within_onset_budget(cost : QueryCost) -> Bool {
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
  visit : (@palette.Sound) -> Unit raise?,
) -> Unit raise? {
  self.each_heard_sample_at(expr_pos=_ => 0, voice_pos=_ => [], (sound, _pos) => {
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
  visit : (@palette.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  let seen_heard : Set[(PatternExpr, OuterOps)] = Set([])
  let seen_reachable : Set[(PatternExpr, Bool)] = Set([])
  let hold_memo : Map[PatternExpr, Bool] = Map([])
  let best_pos : Map[Int32, Int32] = Map([])

  fn add(sound : @palette.Sound, pos : Int32) -> Unit raise? {
    guard sound.kind is Sample else { return }
    match best_pos.get(sound.slot) {
      Some(prev) if prev <= pos => ()
      _ => {
        best_pos[sound.slot] = pos
        visit(sound, pos)
      }
    }
  }

  fn may_set_hold(expr : PatternExpr) -> Bool {
    hold_memo.get_or_init(expr, () => {
      match expr.kind {
        Play(_) | Chord(_, _) => false
        Combine(structure) => structure.any_child(may_set_hold)
        Reference(_, child, ..) | Retrigger(child, _) | Instruments(child, _) =>
          may_set_hold(child)
        Jux(base, changed) => may_set_hold(base) || may_set_hold(changed)
        Control(child, control, _) =>
          control is Common(Hold) || may_set_hold(child)
      }
    })
  }

  fn collect_reachable(expr : PatternExpr, outer_held : Bool) -> Unit raise? {
    guard seen_reachable.insert_and_check((expr, outer_held)) else { return }
    match expr.kind {
      Play(note) => add(note.sound, expr_pos(expr))
      Chord(sound, _) => add(sound, expr_pos(expr))
      Combine(structure) =>
        structure.each_child(child => collect_reachable(child, outer_held))
      Reference(_, child, ..) | Retrigger(child, _) =>
        collect_reachable(child, outer_held)
      Control(child, control, values) =>
        match (control, values) {
          (Common(Hold), _) => collect_reachable(child, true)
          (Common(GateRatio), Leaf(Value(value))) if value == 0.0 &&
            !outer_held &&
            !may_set_hold(child) => ()
          _ => collect_reachable(child, outer_held)
        }
      Jux(base, changed) => {
        collect_reachable(base, outer_held)
        collect_reachable(changed, outer_held)
      }
      Instruments(base, voices) => {
        collect_reachable(base, outer_held)
        collect_tree_samples(voices, voice_pos(expr), Ref(0), add)
      }
    }
  }

  fn project_onsets(
    expr : PatternExpr,
    outer : OuterContext,
  ) -> Array[(@time.Rational, CandidateEvent)]? {
    let wrapped = outer.ops.wrap_expr(expr)
    guard within_onset_budget(wrapped.query_cost(0.0)) else { return None }
    let pat = eval_upper_expr(wrapped, expr_pos~, voice_pos~)
    guard pat.repeat_from_start() is Some(period) else { return None }
    let length = period.cycles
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
          Combine(Degrade(child, p, _)) if p.value < 1.0 =>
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
          Combine(Turns(turns)) if !outer.has_time_transform =>
            for part in turns.parts {
              collect_heard(part, outer)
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
          Combine(Shift(child, delta)) =>
            collect_heard(child, outer.push(Shift(delta)))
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
          Control(child, control, Leaf(Value(value))) => {
            let next_outer = match control {
              Common(Hold) => outer.push(Held)
              Common(GateRatio) if value == 0.0 => outer.push(ClosedGate)
              _ => outer
            }
            collect_heard(child, next_outer)
          }
          Control(child, control, _) if !(control is Common(GateRatio | Hold)) =>
            collect_heard(child, outer)
          _ => collect_reachable(expr, outer.gate is Held)
        }
    }
  }

  collect_heard(self, OuterContext::empty())
}
