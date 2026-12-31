///|
fn checked_add(
  left : @time.Rational,
  right : @time.Rational,
) -> @time.Rational raise VmQueryError {
  left.add_checked(right) catch {
    _ => raise TimeOverflow
  }
}

///|
fn checked_sub(
  left : @time.Rational,
  right : @time.Rational,
) -> @time.Rational raise VmQueryError {
  left.sub_checked(right) catch {
    _ => raise TimeOverflow
  }
}

///|
fn checked_mul(
  left : @time.Rational,
  right : @time.Rational,
) -> @time.Rational raise VmQueryError {
  left.mul_checked(right) catch {
    _ => raise TimeOverflow
  }
}

///|
fn checked_div(
  left : @time.Rational,
  right : @time.Rational,
) -> @time.Rational raise VmQueryError {
  left.div_checked(right) catch {
    _ => raise TimeOverflow
  }
}

///|
fn checked_neg(value : @time.Rational) -> @time.Rational raise VmQueryError {
  value.neg_checked() catch {
    _ => raise TimeOverflow
  }
}

///|
fn checked_ratio(
  numerator : Int64,
  denominator : Int64,
) -> @time.Rational raise VmQueryError {
  @time.Rational::checked(numerator, denominator) catch {
    _ => raise TimeOverflow
  }
}

///|
fn Affine::map_point(
  self : Affine,
  local_time : @time.Rational,
) -> @time.Rational raise VmQueryError {
  checked_add(checked_mul(self.scale, local_time), self.offset)
}

///|
fn Affine::map_span(
  self : Affine,
  local_span : @time.Span,
) -> @time.Span raise VmQueryError {
  let mapped_start = self.map_point(local_span.start)
  let mapped_end = self.map_point(local_span.end)
  if self.is_reversed() {
    @time.Span(mapped_end, mapped_start)
  } else {
    @time.Span(mapped_start, mapped_end)
  }
}

///|
fn Affine::to_local(
  self : Affine,
  output_time : @time.Rational,
) -> @time.Rational raise VmQueryError {
  checked_div(checked_sub(output_time, self.offset), self.scale)
}

///|
fn Affine::scaled_by(
  self : Affine,
  inverse_factor : @time.Rational,
) -> Affine raise VmQueryError {
  { scale: checked_mul(self.scale, inverse_factor), offset: self.offset, }
}

///|
fn Affine::shifted_by(
  self : Affine,
  shift : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: self.scale,
    offset: checked_sub(self.offset, checked_mul(self.scale, shift)),
  }
}

///|
fn Affine::delayed_by(
  self : Affine,
  delay : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: self.scale,
    offset: checked_add(self.offset, checked_mul(self.scale, delay)),
  }
}

///|
fn Affine::reflected_around(
  self : Affine,
  anchor : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: checked_neg(self.scale),
    offset: checked_add(checked_mul(self.scale, anchor), self.offset),
  }
}

///|
fn Affine::within_slot(
  self : Affine,
  cycle_start : @time.Rational,
  slot_start : @time.Rational,
  slot_fraction : @time.Rational,
) -> Affine raise VmQueryError {
  let scaled_origin = checked_sub(
    slot_start,
    checked_mul(cycle_start, slot_fraction),
  )
  {
    scale: checked_mul(self.scale, slot_fraction),
    offset: checked_add(checked_mul(self.scale, scaled_origin), self.offset),
  }
}

///|
fn SignalBus::sample_in_frame(
  self : SignalBus,
  frame_time : Affine,
  output_time : @time.Rational,
) -> Double raise VmQueryError {
  self.sample_at(
    frame_time.to_local(output_time),
    before=frame_time.is_reversed(),
  )
}

///|
/// Zero-allocation overlap check (avoids `Option[#valtype]` boxing on Native C).
fn spans_overlap(left : @time.Span, right : @time.Span) -> Bool {
  left.start < right.end && right.start < left.end
}

///|
/// Zero-allocation intersection of two overlapping spans.
fn intersect_spans(left : @time.Span, right : @time.Span) -> @time.Span {
  @time.Span(
    if left.start > right.start {
      left.start
    } else {
      right.start
    },
    if left.end < right.end {
      left.end
    } else {
      right.end
    },
  )
}

///|
fn shift_span(
  span : @time.Span,
  offset : @time.Rational,
) -> @time.Span raise VmQueryError {
  span.shift(offset) catch {
    _ => raise TimeOverflow
  }
}

///|
fn cycle_containing(point : @time.Rational, kind : QueryKind) -> Int64 {
  if kind.is_before() && point.is_integer() {
    point.numerator - 1L
  } else {
    point.floor()
  }
}

///|
fn unit_cycle_span(cycle : Int64) -> @time.Span {
  @time.Span(
    @time.Rational::from_int64(cycle),
    @time.Rational::from_int64(cycle + 1L),
  )
}

///|
/// Compute the event `whole` span visible to a layer (`Degrade` or
/// `Instruments`) entered at `outer_ply`. Layers inside `Ply` see the pre-ply
/// span; layers outside `Ply` see the post-ply subdivided span.
fn ply_visible_span(
  event_whole : @time.Span,
  total_ply : Int32,
  ordered_step : Int32,
  outer_ply : Int32,
) -> @time.Span raise VmQueryError {
  if outer_ply >= total_ply {
    return event_whole
  }
  let inner_ply = total_ply / outer_ply
  let step_index = ordered_step / outer_ply
  let step_width = checked_div(
    checked_sub(event_whole.end, event_whole.start),
    @time.Rational::from_int(inner_ply),
  )
  let step_start = checked_add(
    event_whole.start,
    checked_mul(step_width, @time.Rational::from_int(step_index)),
  )
  @time.Span(step_start, checked_add(step_start, step_width))
}

///|
fn DegradeLayer::survives(
  self : DegradeLayer,
  output_whole : @time.Span,
) -> Bool raise VmQueryError {
  let local_onset = self.time.to_local(self.time.onset_edge(output_whole))
  @random.draw_pair_u53(
    seed=self.seed,
    first=local_onset.numerator,
    second=local_onset.denominator,
  ) >=
  self.threshold
}

///|
fn ScoreVM::save_marks(self : ScoreVM) -> TrailMarks {
  {
    controls: self.control_trail.length,
    degrades: self.degrade_trail.length,
    voices: self.voice_trail.length,
    references: self.reference_trail.length,
    retriggers: self.retrigger_trail.length,
    clocks: self.clock_trail.length,
  }
}

///|
fn ScoreVM::restore_marks(self : ScoreVM, marks : TrailMarks) -> Unit {
  self.control_trail.rewind(marks.controls)
  self.degrade_trail.rewind(marks.degrades)
  self.voice_trail.rewind(marks.voices)
  self.reference_trail.rewind(marks.references)
  self.retrigger_trail.rewind(marks.retriggers)
  self.clock_trail.rewind(marks.clocks)
}

///|
fn ScoreVM::rewind_to_frame(self : ScoreVM, frame : EvalFrame) -> Unit {
  self.control_trail.rewind(frame.controls.end)
  self.degrade_trail.rewind(frame.degrades.end)
  self.voice_trail.rewind(frame.voices.end)
  self.reference_trail.rewind(frame.references.end)
  self.retrigger_trail.rewind(frame.retrigger_end)
  self.clock_trail.rewind(frame.clocks.end)
}

///|
fn ScoreVM::record_clock_step(
  self : ScoreVM,
  frame : EvalFrame,
  branch~ : Int32 = 0,
) -> EvalFrame raise VmQueryError {
  let (base_time, base_age) = if frame.clocks.is_empty() {
    (frame.time, frame.age)
  } else {
    (frame.clock_base_time, frame.clock_base_age)
  }
  self.clock_trail.push({ node: frame.node, branch, })
  {
    ..frame,
    clock_base_time: base_time,
    clock_base_age: base_age,
    clocks: frame.clocks.with_end(self.clock_trail.length),
  }
}

///|
fn scramble_shift_at_point(
  point : @time.Rational,
  kind : QueryKind,
  slots : Int64,
  threshold : UInt64,
  seed : Int32,
) -> @time.Rational raise VmQueryError {
  let cycle = cycle_containing(point, kind)
  let cycle_start = @time.Rational::from_int64(cycle)
  let scaled = checked_mul(
    checked_sub(point, cycle_start),
    @time.Rational::from_int64(slots),
  )
  let mut slot = if kind.is_before() && scaled.is_integer() {
    scaled.numerator - 1L
  } else {
    scaled.floor()
  }
  if slot < 0L {
    slot = 0L
  } else if slot >= slots {
    slot = slots - 1L
  }
  let draw_base = slot * 2L
  let offset = @clock_grid.scramble_offset(
    slot~,
    slots~,
    threshold~,
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw_base),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw_base + 1L),
  )
  checked_ratio(offset, slots)
}

///|
fn ScoreVM::passes_degrades(
  self : ScoreVM,
  degrades : TrailRange,
  event_whole : @time.Span,
  total_ply : Int32,
  ordered_step : Int32,
) -> Bool raise VmQueryError {
  for index in degrades.base..<degrades.end {
    let layer = self.degrade_trail[index]
    let visible = ply_visible_span(
      event_whole,
      total_ply,
      ordered_step,
      layer.outer_ply,
    )
    if !layer.survives(visible) {
      return false
    }
  }
  true
}

///|
#valtype
priv struct PointEvent {
  whole : @time.Span
  step : Int32
}

///|
#valtype
priv struct ResolvedClock {
  time : Affine
  age : Affine
  active : Bool
}

///|
fn ScoreVM::point_passes_degrades(
  self : ScoreVM,
  frame : EvalFrame,
) -> Bool raise VmQueryError {
  if frame.degrades.is_empty() {
    return true
  }
  let event = frame.point_event()
  self.passes_degrades(frame.degrades, event.whole, frame.ply, event.step)
}

///|
/// The whole of the event under a point, and which `Ply` repeat of it the point
/// falls in, counted in output order.
fn EvalFrame::point_event(self : EvalFrame) -> PointEvent raise VmQueryError {
  let cycle = cycle_containing(self.query.start, self.kind)
  {
    whole: self.time.map_span(unit_cycle_span(cycle)),
    step: self.point_step(
      @time.Rational::from_int64(cycle),
      @time.Rational::one(),
    ),
  }
}

///|
fn EvalFrame::point_step(
  self : EvalFrame,
  start : @time.Rational,
  width : @time.Rational,
) -> Int32 raise VmQueryError {
  guard self.ply > 1 else { return 0 }
  let position = checked_div(
    checked_mul(
      checked_sub(self.query.start, start),
      @time.Rational::from_int(self.ply),
    ),
    width,
  )
  let step = cycle_containing(position, self.kind).to_int()
  if self.time.is_reversed() {
    self.ply - 1 - step
  } else {
    step
  }
}

///|
/// Push a single continuation frame for any remaining cycles `[next_cycle, query.end)`
/// so multi-cycle queries and high `Fast` factors stay within O(tree depth) stack.
fn ScoreVM::push_remaining_cycles(
  self : ScoreVM,
  frame : EvalFrame,
  next_cycle : Int64,
) -> Unit raise VmQueryError {
  let next_start = @time.Rational::from_int64(next_cycle)
  if frame.query.end > next_start {
    self.frames.push({
      ..frame,
      query: @time.Span(next_start, frame.query.end),
    })
  }
}

///|
#valtype
priv struct SlotRange {
  first : Int64
  last : Int64
}

///|
/// Inclusive `[first, last]` slot indices overlapping `cycle_query` within a
/// cycle divided into equal slots (`slot_rate = count`).
fn uniform_slot_range(
  cycle_query : @time.Span,
  cycle_start : @time.Rational,
  slot_rate : @time.Rational,
) -> SlotRange raise VmQueryError {
  let start_pos = checked_mul(
    checked_sub(cycle_query.start, cycle_start),
    slot_rate,
  )
  let end_pos = checked_mul(
    checked_sub(cycle_query.end, cycle_start),
    slot_rate,
  )
  { first: start_pos.floor(), last: end_pos.ceil() - 1L, }
}

///|
/// Smallest slot index `i` in `0..<count` with `cumulative[weight_start + i] > target`.
fn find_weighted_slot_gt(
  cumulative : ReadOnlyArray[Int32],
  weight_start : Int32,
  count : Int32,
  target : Int64,
) -> Int32 {
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if cumulative[weight_start + mid].to_int64() > target {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// Smallest slot index `i` in `0..<count` with `cumulative[weight_start + i] >= target`.
fn find_weighted_slot_ge(
  cumulative : ReadOnlyArray[Int32],
  weight_start : Int32,
  count : Int32,
  target : Int64,
) -> Int32 {
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if cumulative[weight_start + mid].to_int64() >= target {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// The clocks of the child of this step, from `time` and `age` outside it, as they are at the
/// output time `at`, or just `before` it. After its end the step goes on as if it played
/// alone, until it starts again.
///
/// An age is how far the pattern has come. In each cycle outside, the step comes as far as is
/// heard there, whichever cycle that is of. In a mirrored cycle the steps come in the other
/// order, each one mirrored, and so it still goes forward.
fn StepBounds::enter(
  self : StepBounds,
  time : Affine,
  age : Affine,
  at~ : @time.Rational,
  before~ : Bool,
) -> ResolvedClock raise VmQueryError {
  let is_mirrored = time.is_reversed()
  let side = QueryKind::from_point_direction(before)
  let cycle = cycle_containing(
    time.to_local(at),
    QueryKind::from_point_direction(before != is_mirrored),
  )
  let forward = if is_mirrored {
    time.reflected_around(@time.Rational::from_int64(2L * cycle + 1L))
  } else {
    time
  }
  let own_cycle = self.own_cycle(cycle)
  let forward = if self.turns {
    forward.shifted_by(@time.Rational::from_int64(own_cycle - cycle))
  } else {
    let { start, end, total, .. } = self
    let start = checked_ratio(
      if is_mirrored {
        total - end
      } else {
        start
      },
      total,
    )
    let cycle_start = @time.Rational::from_int64(cycle)
    let slot_start = checked_add(cycle_start, start)
    let now = forward.to_local(at)
    // Before the step starts in this cycle, the one of the last cycle can sound.
    let back = if now < slot_start || (now == slot_start && before) {
      @time.Rational::one()
    } else {
      @time.Rational::zero()
    }
    forward.within_slot(
      checked_sub(cycle_start, back),
      checked_sub(slot_start, back),
      checked_ratio(end - self.start, total),
    )
  }
  let further = self.own_cycle(cycle_containing(age.to_local(at), side)) -
    own_cycle
  {
    time: if is_mirrored {
      let cycle = cycle_containing(forward.to_local(at), side)
      forward.reflected_around(@time.Rational::from_int64(2L * cycle + 1L))
    } else {
      forward
    },
    age: forward.shifted_by(@time.Rational::from_int64(further)),
    active: true,
  }
}

///|
/// `frame` on the clocks of the child of `step`, for the `piece` of its query that lies in
/// the step.
fn ScoreVM::enter_step(
  self : ScoreVM,
  frame : EvalFrame,
  step : StepBounds,
  index~ : Int32,
  piece~ : @time.Span,
) -> EvalFrame raise VmQueryError {
  let { time, age, .. } = step.enter(
    frame.time,
    frame.age,
    at=frame.time.map_span(piece).start,
    before=frame.kind.is_before() != frame.time.is_reversed() &&
      frame.kind.is_point(),
  )
  let clocks = if frame.kind.is_point() && !frame.clocks.is_empty() {
    self.clock_trail.push({ node: frame.node, branch: index, })
    frame.clocks.with_end(self.clock_trail.length)
  } else {
    frame.clocks
  }
  { ..frame, time, age, clocks, }
}

///|
fn in_slot(
  time : @time.Rational,
  slot_start : @time.Rational,
  rate : @time.Rational,
  cycle_start : @time.Rational,
) -> @time.Rational raise VmQueryError {
  checked_add(checked_mul(checked_sub(time, slot_start), rate), cycle_start)
}

///|
/// Ask the child in the step `index` for what of the query lies in that step of `cycle`.
fn ScoreVM::push_step(
  self : ScoreVM,
  program : ScoreProgram,
  frame : EvalFrame,
  child : InstructionId,
  step : StepBounds,
  index~ : Int32,
  cycle~ : Int64,
) -> Unit raise VmQueryError {
  if program.instructions[child.0] is Silence {
    return
  }
  let { start, end, total, .. } = step
  let cycle_start = @time.Rational::from_int64(cycle)
  let slot_start = checked_add(cycle_start, checked_ratio(start, total))
  let rate = checked_ratio(total, end - start)
  let (piece, query) = if frame.kind.is_point() {
    let point = in_slot(frame.query.start, slot_start, rate, cycle_start)
    (frame.query, @time.Span(point, point))
  } else {
    let slot_end = checked_add(cycle_start, checked_ratio(end, total))
    let slot = @time.Span(slot_start, slot_end)
    guard spans_overlap(frame.query, slot) else { return }
    let piece = intersect_spans(frame.query, slot)
    (
      piece,
      @time.Span(
        in_slot(piece.start, slot_start, rate, cycle_start),
        in_slot(piece.end, slot_start, rate, cycle_start),
      ),
    )
  }
  let entered = self.enter_step(frame, step, index~, piece~)
  self.frames.push({ ..entered, node: child, query, })
}

///|
fn ScoreVM::push_shifted(
  self : ScoreVM,
  frame : EvalFrame,
  child~ : InstructionId,
  clipped~ : @time.Span,
  shift~ : @time.Rational,
) -> Unit raise VmQueryError {
  let next_time = frame.time.shifted_by(shift)
  if frame.kind.is_point() {
    let shifted_point = checked_add(frame.query.start, shift)
    self.frames.push({
      ..frame,
      node: child,
      query: @time.Span(shifted_point, shifted_point),
      time: next_time,
    })
  } else {
    self.frames.push({
      ..frame,
      node: child,
      query: shift_span(clipped, shift),
      time: next_time,
    })
  }
}

///|
fn ScoreVM::run_point_query(
  self : ScoreVM,
  program : ScoreProgram,
  root~ : InstructionId,
  at~ : @time.Rational,
  kind~ : QueryKind,
  time~ : Affine,
  age~ : Affine,
  into~ : EventBuffer,
) -> Unit raise VmQueryError {
  let saved_frame_depth = self.frames.length
  let marks = self.save_marks()
  self.frames.push(EvalFrame::point(node=root, at~, kind~, time~, age~, marks~))
  self.eval_stack(program, saved_frame_depth, into)
  self.restore_marks(marks)
}

///|
fn sample_signal_bus(
  program : ScoreProgram,
  bus_id : BusId,
  time : Affine,
  age : Affine,
  at : @time.Rational,
) -> Double raise VmQueryError {
  let bus = program.buses[bus_id.0]
  let coordinate = if bus.shape is Ramp { age } else { time }
  bus.sample_in_frame(coordinate, at)
}

///|
/// Re-apply any non-linear `Slice` body clock steps at `at`, returning the
/// local `(time, age)` affines and whether all `Every` guards are active.
fn ScoreVM::resolve_control_clock(
  self : ScoreVM,
  program : ScoreProgram,
  layer : ControlLayer,
  at : @time.Rational,
) -> ResolvedClock raise VmQueryError {
  if layer.clock.is_empty() {
    return { time: layer.time, age: layer.age, active: true, }
  }
  let mut time = layer.time
  let mut age = layer.age
  for idx in layer.clock.base..<layer.clock.end {
    let step = self.body_clock_pool[idx]
    match program.instructions[step.node.0] {
      Affine(factor~, inverse~, offset~, ..) => {
        if factor != @time.Rational::one() {
          time = time.scaled_by(inverse)
          age = age.scaled_by(inverse)
        }
        if !offset.is_zero() {
          time = time.delayed_by(offset)
          age = age.delayed_by(offset)
        }
      }
      Reverse(..) => {
        let point = time.to_local(at)
        let kind = QueryKind::from_point_direction(time.is_reversed())
        let cycle = cycle_containing(point, kind)
        let anchor = @time.Rational::from_int64(2L * cycle + 1L)
        time = time.reflected_around(anchor)
      }
      Iter(cycles~, ..) => {
        let point = time.to_local(at)
        let kind = QueryKind::from_point_direction(time.is_reversed())
        let cycle = cycle_containing(point, kind)
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        time = time.shifted_by(shift)
      }
      LoopCycle(start~, cycles~, ..) => {
        let point = time.to_local(at)
        let kind = QueryKind::from_point_direction(time.is_reversed())
        let cycle = cycle_containing(point, kind)
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        time = time.shifted_by(shift)
      }
      Scramble(slots~, threshold~, seed~, ..) => {
        let point = time.to_local(at)
        let kind = QueryKind::from_point_direction(time.is_reversed())
        let shift = scramble_shift_at_point(point, kind, slots, threshold, seed)
        time = time.shifted_by(shift)
      }
      Every(cycles~, ..) => {
        let point = time.to_local(at)
        let kind = QueryKind::from_point_direction(time.is_reversed())
        let cycle = cycle_containing(point, kind)
        let is_alt = @clock_grid.rotation(cycle, cycles) == 0L
        if is_alt != (step.branch != 0) {
          return { time, age, active: false, }
        }
      }
      Sequence(count~, ..) => {
        let bounds = StepBounds::equal(step.branch, count)
        let entered = bounds.enter(time, age, at~, before=false)
        time = entered.time
        age = entered.age
      }
      Euclid(rhythm~, ..) => {
        let bounds = StepBounds::equal(step.branch, rhythm.steps())
        let entered = bounds.enter(time, age, at~, before=false)
        time = entered.time
        age = entered.age
      }
      Weighted(weight_start~, total_weight~, ..) => {
        let bounds = program.weighted_bounds(
          weight_start,
          step.branch,
          total_weight,
          turns=false,
        )
        let entered = bounds.enter(time, age, at~, before=false)
        time = entered.time
        age = entered.age
      }
      Turns(weight_start~, lap~, ..) => {
        let bounds = program.weighted_bounds(
          weight_start,
          step.branch,
          lap,
          turns=true,
        )
        let entered = bounds.enter(time, age, at~, before=false)
        time = entered.time
        age = entered.age
      }
      _ => ()
    }
  }
  { time, age, active: true, }
}

///|
/// Evaluate one `ControlLayer` at exact musical time `at` and fold into `into[event_index]`.
fn ScoreVM::apply_control_layer(
  self : ScoreVM,
  program : ScoreProgram,
  layer : ControlLayer,
  at : @time.Rational,
  event_index : Int32,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  let resolved = self.resolve_control_clock(program, layer, at)
  guard resolved.active else { return }
  let resolved_time = resolved.time
  let resolved_age = resolved.age
  match layer.kind {
    Static => {
      let mut mask = layer.slots
      while !mask.is_empty() {
        let slot = mask.first_slot()
        into.apply_control(event_index, program, slot, layer.value)
        mask = mask.without_lowest()
      }
    }
    Signal => {
      let sampled = sample_signal_bus(
        program,
        layer.bus,
        resolved_time,
        resolved_age,
        at,
      )
      let mut mask = layer.slots
      while !mask.is_empty() {
        let slot = mask.first_slot()
        into.apply_control(event_index, program, slot, sampled)
        mask = mask.without_lowest()
      }
    }
    Pattern => {
      into.mark_bound(event_index, layer.slots)
      let local_time = resolved_time.to_local(at)
      let point_kind = QueryKind::from_point_direction(
        resolved_time.is_reversed(),
      )
      self.control_matches.clear()
      self.run_point_query(
        program,
        root=layer.control_root,
        at=local_time,
        kind=point_kind,
        time=resolved_time,
        age=resolved_age,
        into~,
      )
      // Within a single ModulateControl layer, simultaneous matches on the same
      // slot resolve last-wins (matching `merge_control` semantics).
      let mut matched_mask = ControlMask::empty()
      for index in 0..<self.control_matches.length {
        let matched = self.control_matches[index]
        let resolved = match matched.kind {
          Signal =>
            sample_signal_bus(
              program,
              matched.bus,
              matched.time,
              matched.age,
              at,
            )
          Static | Pattern => matched.value
        }
        let mut mask = matched.slots
        while !mask.is_empty() {
          let slot = mask.first_slot()
          self.pattern_control_values[slot.0] = resolved
          matched_mask = matched_mask.insert(slot)
          mask = mask.without_lowest()
        }
      }
      while !matched_mask.is_empty() {
        let slot = matched_mask.first_slot()
        into.apply_control(
          event_index,
          program,
          slot,
          self.pattern_control_values[slot.0],
        )
        matched_mask = matched_mask.without_lowest()
      }
    }
  }
}

///|
fn ScoreVM::apply_control_range(
  self : ScoreVM,
  program : ScoreProgram,
  trail : Trail[ControlLayer],
  range : TrailRange,
  at : @time.Rational,
  event_index : Int32,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  for index in range.base..<range.end {
    self.apply_control_layer(program, trail[index], at, event_index, into)
  }
}

///|
fn ScoreVM::resolve_voice(
  self : ScoreVM,
  program : ScoreProgram,
  voices : TrailRange,
  event_whole : @time.Span,
  total_ply : Int32,
  ordered_step : Int32,
  fallback_sound : SoundId,
  into : EventBuffer,
) -> SoundId raise VmQueryError {
  for index in voices.base..<voices.end {
    let voice_layer = self.voice_trail[index]
    let visible = ply_visible_span(
      event_whole,
      total_ply,
      ordered_step,
      voice_layer.outer_ply,
    )
    let local_time = voice_layer.time.to_local(
      voice_layer.time.onset_edge(visible),
    )
    self.resolved_voice = SoundId::none()
    self.run_point_query(
      program,
      root=voice_layer.root,
      at=local_time,
      kind=PointAtStart,
      time=Affine::identity(),
      age=Affine::identity(),
      into~,
    )
    if self.resolved_voice.is_present() {
      return self.resolved_voice
    }
  }
  fallback_sound
}

///|
fn ScoreVM::emit_sound_events(
  self : ScoreVM,
  program : ScoreProgram,
  frame : EvalFrame,
  sound : SoundId,
  pitch : Double,
  atom : AtomId,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  let reversed = frame.time.is_reversed()
  let first_cycle = frame.query.start.floor()
  let last_cycle = frame.query.end.floor()
  for cycle in first_cycle..<=last_cycle {
    let cycle_span = unit_cycle_span(cycle)
    guard spans_overlap(frame.query, cycle_span) else { continue }
    let clipped_cycle = intersect_spans(frame.query, cycle_span)
    let event_whole = frame.time.map_span(cycle_span)
    let event_part = if clipped_cycle == cycle_span {
      event_whole
    } else {
      frame.time.map_span(clipped_cycle)
    }
    let subdivisions = frame.ply
    let step_width = if subdivisions == 1 {
      @time.Rational::zero()
    } else {
      checked_div(
        checked_sub(event_whole.end, event_whole.start),
        @time.Rational::from_int(subdivisions),
      )
    }
    for step_index in 0..<subdivisions {
      let (ordered_step, subdivision_whole, part) = if subdivisions == 1 {
        (0, event_whole, event_part)
      } else {
        let ordered = if frame.ply_reversed {
          subdivisions - 1 - step_index
        } else {
          step_index
        }
        let subdivision_start = checked_add(
          event_whole.start,
          checked_mul(step_width, @time.Rational::from_int(ordered)),
        )
        let whole = @time.Span(
          subdivision_start,
          checked_add(subdivision_start, step_width),
        )
        guard spans_overlap(whole, event_part) else { continue }
        (ordered, whole, intersect_spans(whole, event_part))
      }
      guard self.passes_degrades(
        frame.degrades,
        event_whole,
        subdivisions,
        ordered_step,
      ) else {
        continue
      }
      let resolved_sound = if frame.voices.is_empty() {
        sound
      } else {
        self.resolve_voice(
          program,
          frame.voices,
          event_whole,
          subdivisions,
          ordered_step,
          sound,
          into,
        )
      }
      let event_index = into.try_begin_event(
        whole=subdivision_whole,
        part~,
        sound=resolved_sound,
        pitch~,
        reversed~,
        atom~,
      )
      guard event_index >= 0 else { return }
      self.apply_control_range(
        program,
        self.control_trail,
        frame.controls,
        part.start,
        event_index,
        into,
      )
      into.append_references(
        event_index,
        self.reference_trail,
        frame.references,
      )
      into.commit_event()
    }
  }
}

///|
fn ScoreVM::record_retrigger_point(
  self : ScoreVM,
  frame : EvalFrame,
  begin : Double,
  end : Double,
) -> Unit raise VmQueryError {
  if self.point_passes_degrades(frame) {
    let cycle = cycle_containing(frame.query.start, frame.kind)
    let whole = frame.time.map_span(unit_cycle_span(cycle))
    self.retrigger_points.push({ whole, begin, end, })
  }
}

///|
fn ScoreVM::emit_retriggered_events(
  self : ScoreVM,
  program : ScoreProgram,
  frame : EvalFrame,
  slice_begin : Double,
  slice_end : Double,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  guard frame.retrigger.is_present() else { return }
  let retrigger = self.retrigger_trail[frame.retrigger.0]
  let reversed = frame.time.is_reversed()
  let first_cycle = frame.query.start.floor()
  let last_cycle = frame.query.end.floor()
  for cycle in first_cycle..<=last_cycle {
    let cycle_span = unit_cycle_span(cycle)
    guard spans_overlap(frame.query, cycle_span) else { continue }
    let clipped_cycle = intersect_spans(frame.query, cycle_span)
    let event_whole = frame.time.map_span(cycle_span)
    let event_part = if clipped_cycle == cycle_span {
      event_whole
    } else {
      frame.time.map_span(clipped_cycle)
    }
    let subdivisions = frame.ply
    let step_width = if subdivisions == 1 {
      @time.Rational::zero()
    } else {
      checked_div(
        checked_sub(event_whole.end, event_whole.start),
        @time.Rational::from_int(subdivisions),
      )
    }
    for step_index in 0..<subdivisions {
      let (ordered_step, subdivision_whole, part) = if subdivisions == 1 {
        (0, event_whole, event_part)
      } else {
        let ordered = if frame.ply_reversed {
          subdivisions - 1 - step_index
        } else {
          step_index
        }
        let subdivision_start = checked_add(
          event_whole.start,
          checked_mul(step_width, @time.Rational::from_int(ordered)),
        )
        let whole = @time.Span(
          subdivision_start,
          checked_add(subdivision_start, step_width),
        )
        guard spans_overlap(whole, event_part) else { continue }
        (ordered, whole, intersect_spans(whole, event_part))
      }
      guard self.passes_degrades(
        frame.degrades,
        event_whole,
        subdivisions,
        ordered_step,
      ) else {
        continue
      }
      let outer_voice = if frame.voices.is_empty() {
        SoundId::none()
      } else {
        self.resolve_voice(
          program,
          frame.voices,
          event_whole,
          subdivisions,
          ordered_step,
          SoundId::none(),
          into,
        )
      }
      let trigger_whole = ply_visible_span(
        event_whole,
        subdivisions,
        ordered_step,
        retrigger.outer_ply,
      )
      let body_time = retrigger.time.to_local(
        retrigger.time.onset_edge(trigger_whole),
      )
      self.retrigger_body_events.clear()
      self.body_control_pool.clear()
      self.body_reference_pool.clear()
      self.body_clock_pool.clear()
      self.run_point_query(
        program,
        root=retrigger.body,
        at=body_time,
        kind=PointAtStart,
        time=retrigger.time,
        age=retrigger.age,
        into~,
      )
      for match_index in 0..<self.retrigger_body_events.length {
        let body_event = self.retrigger_body_events[match_index]
        let event_index = into.try_begin_event(
          whole=subdivision_whole,
          part~,
          sound=if outer_voice.is_present() {
            outer_voice
          } else {
            body_event.sound
          },
          pitch=body_event.pitch,
          reversed~,
          atom=body_event.atom,
        )
        guard event_index >= 0 else { return }
        // Evaluate outer controls -> Slice Begin/End -> inner body controls
        // in exact outer-to-inner nesting order at `part.start`.
        self.apply_control_range(
          program,
          self.control_trail,
          frame.controls,
          part.start,
          event_index,
          into,
        )
        if retrigger.begin_slot.is_present() {
          into.apply_control(
            event_index,
            program,
            retrigger.begin_slot,
            slice_begin,
          )
        }
        if retrigger.end_slot.is_present() {
          into.apply_control(
            event_index,
            program,
            retrigger.end_slot,
            slice_end,
          )
        }
        self.apply_control_range(
          program,
          self.body_control_pool,
          body_event.controls,
          part.start,
          event_index,
          into,
        )
        into.append_references(
          event_index,
          self.reference_trail,
          frame.references,
        )
        into.append_references(
          event_index,
          self.body_reference_pool,
          body_event.references,
        )
        into.commit_event()
      }
    }
  }
}

///|
fn ScoreVM::push_control_layer(
  self : ScoreVM,
  top : Int32,
  frame : EvalFrame,
  child : InstructionId,
  layer : ControlLayer,
) -> Unit raise VmQueryError {
  let recorded = if frame.kind.is_point() && !frame.clocks.is_empty() {
    {
      ..layer,
      time: frame.clock_base_time,
      age: frame.clock_base_age,
      clock: frame.clocks,
    }
  } else {
    layer
  }
  self.control_trail.push(recorded)
  self.frames[top] = {
    ..frame,
    node: child,
    controls: frame.controls.with_end(self.control_trail.length),
  }
}

///|
/// Apply single-child environment modifiers directly to the top frame in place
/// with O(1) trail append and zero copying. Returns `true` when handled.
fn ScoreVM::apply_environment_modifier(
  self : ScoreVM,
  program : ScoreProgram,
  top : Int32,
  frame : EvalFrame,
) -> Bool raise VmQueryError {
  match program.instructions[frame.node.0] {
    Affine(child~, factor~, inverse~, offset~) => {
      let next_clocks = if frame.kind.is_point() && !frame.clocks.is_empty() {
        self.clock_trail.push({ node: frame.node, branch: 0, })
        frame.clocks.with_end(self.clock_trail.length)
      } else {
        frame.clocks
      }
      let has_scale = factor != @time.Rational::one()
      let has_offset = !offset.is_zero()
      let next_query = if frame.kind.is_point() {
        let mut pt = frame.query.start
        if has_scale {
          pt = checked_mul(pt, factor)
        }
        if has_offset {
          pt = checked_sub(pt, offset)
        }
        @time.Span(pt, pt)
      } else {
        let mut s = frame.query.start
        let mut e = frame.query.end
        if has_scale {
          s = checked_mul(s, factor)
          e = checked_mul(e, factor)
        }
        if has_offset {
          s = checked_sub(s, offset)
          e = checked_sub(e, offset)
        }
        @time.Span(s, e)
      }
      let mut next_time = frame.time
      let mut next_age = frame.age
      if has_scale {
        next_time = next_time.scaled_by(inverse)
        next_age = next_age.scaled_by(inverse)
      }
      if has_offset {
        next_time = next_time.delayed_by(offset)
        next_age = next_age.delayed_by(offset)
      }
      self.frames[top] = {
        ..frame,
        node: child,
        query: next_query,
        time: next_time,
        age: next_age,
        clocks: next_clocks,
      }
      true
    }
    Ply(child~, count~) => {
      self.frames[top] = {
        ..frame,
        node: child,
        ply: frame.ply * count,
        ply_reversed: if frame.kind.is_point() {
          frame.ply_reversed
        } else if frame.ply == 1 {
          frame.time.is_reversed()
        } else {
          frame.ply_reversed
        },
      }
      true
    }
    Degrade(child~, seed~, threshold~) => {
      self.degrade_trail.push({
        seed,
        threshold,
        time: frame.time,
        outer_ply: frame.ply,
      })
      self.frames[top] = {
        ..frame,
        node: child,
        degrades: frame.degrades.with_end(self.degrade_trail.length),
      }
      true
    }
    Instruments(child~, voices~) => {
      self.voice_trail.push({
        root: voices,
        time: frame.time,
        outer_ply: frame.ply,
      })
      self.frames[top] = {
        ..frame,
        node: child,
        voices: frame.voices.with_end(self.voice_trail.length),
      }
      true
    }
    Reference(child~, anchor~) => {
      self.reference_trail.push(anchor)
      self.frames[top] = {
        ..frame,
        node: child,
        references: frame.references.with_end(self.reference_trail.length),
      }
      true
    }
    SetControl(child~, slots~, value~) => {
      self.push_control_layer(
        top,
        frame,
        child,
        ControlLayer::static_value(slots, value),
      )
      true
    }
    FollowSignal(child~, slots~, bus~) => {
      self.push_control_layer(
        top,
        frame,
        child,
        ControlLayer::signal(slots, bus, frame.time, frame.age),
      )
      true
    }
    ModulateControl(child~, control~, bound_mask~) => {
      self.push_control_layer(
        top,
        frame,
        child,
        ControlLayer::pattern(control, bound_mask, frame.time, frame.age),
      )
      true
    }
    Retrigger(body~, triggers~, begin_slot~, end_slot~) if !frame.kind.is_point() => {
      let retrigger_id = RetriggerId(self.retrigger_trail.length)
      self.retrigger_trail.push({
        body,
        time: frame.time,
        age: frame.age,
        begin_slot,
        end_slot,
        outer_ply: frame.ply,
      })
      self.frames[top] = {
        ..frame,
        node: triggers,
        retrigger: retrigger_id,
        retrigger_end: self.retrigger_trail.length,
      }
      true
    }
    _ => false
  }
}

///|
/// Execute a popped leaf or branching instruction on the VM stack.
fn ScoreVM::step_instruction(
  self : ScoreVM,
  program : ScoreProgram,
  frame : EvalFrame,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  match program.instructions[frame.node.0] {
    Silence => ()
    Play(sound~, pitch~, atom~) =>
      if !frame.kind.is_point() {
        self.emit_sound_events(program, frame, sound, pitch, atom, into)
      } else if self.point_passes_degrades(frame) {
        let mut resolved_sound = sound
        if !frame.voices.is_empty() {
          let event = frame.point_event()
          resolved_sound = self.resolve_voice(
            program,
            frame.voices,
            event.whole,
            frame.ply,
            event.step,
            sound,
            into,
          )
        }
        let controls = if frame.clocks.is_empty() {
          self.body_control_pool.append_range(
            self.control_trail,
            frame.controls,
          )
        } else {
          let copied_clocks = self.body_clock_pool.append_range(
            self.clock_trail,
            frame.clocks,
          )
          let ctrl_base = self.body_control_pool.length
          for idx in frame.controls.base..<frame.controls.end {
            let layer = self.control_trail[idx]
            let relocated : TrailRange = if layer.clock.is_empty() {
              TrailRange::at(0)
            } else {
              {
                base: copied_clocks.base +
                (layer.clock.base - frame.clocks.base),
                end: copied_clocks.base + (layer.clock.end - frame.clocks.base),
              }
            }
            self.body_control_pool.push({ ..layer, clock: relocated, })
          }
          { base: ctrl_base, end: self.body_control_pool.length, }
        }
        let references = self.body_reference_pool.append_range(
          self.reference_trail,
          frame.references,
        )
        self.retrigger_body_events.push({
          sound: resolved_sound,
          pitch,
          atom,
          controls,
          references,
        })
      }
    Voice(sound~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        self.resolved_voice = sound
      }
    ControlValue(slots~, value~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        self.control_matches.push(ControlLayer::static_value(slots, value))
      }
    ControlSignal(slots~, bus~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        self.control_matches.push(
          ControlLayer::signal(slots, bus, frame.time, frame.age),
        )
      }
    SliceTrigger(begin~, end~) =>
      if frame.kind.is_point() {
        self.record_retrigger_point(frame, begin, end)
      } else {
        self.emit_retriggered_events(program, frame, begin, end, into)
      }
    Pulse =>
      if frame.kind.is_point() {
        self.record_retrigger_point(frame, 0.0, 0.0)
      } else {
        self.emit_retriggered_events(program, frame, 0.0, 0.0, into)
      }
    Stack(start~, count~) => {
      let mut index = count - 1
      while index >= 0 {
        self.frames.push({ ..frame, node: program.children[start + index], })
        index -= 1
      }
    }
    Sequence(start~, count~) => {
      let total = @time.Rational::from_int(count)
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let position = checked_mul(
          checked_sub(frame.query.start, @time.Rational::from_int64(cycle)),
          total,
        )
        let index = if frame.kind.is_before() {
          (position.ceil() - 1L).to_int()
        } else {
          position.floor().to_int()
        }
        guard index >= 0 && index < count else { return }
        let child = program.children[start + index]
        let step = StepBounds::equal(index, count)
        self.push_step(program, frame, child, step, index~, cycle~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let slots = uniform_slot_range(
          query,
          @time.Rational::from_int64(cycle),
          total,
        )
        let cycle_frame = { ..frame, query, }
        let mut index = slots.last.to_int()
        while index >= slots.first.to_int() {
          let child = program.children[start + index]
          let step = StepBounds::equal(index, count)
          self.push_step(program, cycle_frame, child, step, index~, cycle~)
          index -= 1
        }
      }
    }
    Weighted(start~, weight_start~, count~, total_weight~) => {
      let total = @time.Rational::from_int(total_weight)
      let ends = program.cumulative_weights
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let position = checked_mul(
          checked_sub(frame.query.start, @time.Rational::from_int64(cycle)),
          total,
        )
        let index = if frame.kind.is_before() {
          find_weighted_slot_ge(ends, weight_start, count, position.ceil())
        } else {
          find_weighted_slot_gt(ends, weight_start, count, position.floor())
        }
        let child = program.children[start + index]
        let step = program.weighted_bounds(
          weight_start,
          index,
          total_weight,
          turns=false,
        )
        self.push_step(program, frame, child, step, index~, cycle~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let first = checked_mul(checked_sub(query.start, cycle_start), total)
        let last = checked_mul(checked_sub(query.end, cycle_start), total)
        let first_index = find_weighted_slot_gt(
          ends,
          weight_start,
          count,
          first.floor(),
        )
        let cycle_frame = { ..frame, query, }
        let mut index = find_weighted_slot_ge(
          ends,
          weight_start,
          count,
          last.ceil(),
        )
        while index >= first_index {
          let child = program.children[start + index]
          let step = program.weighted_bounds(
            weight_start,
            index,
            total_weight,
            turns=false,
          )
          self.push_step(program, cycle_frame, child, step, index~, cycle~)
          index -= 1
        }
      }
    }
    Turns(start~, weight_start~, count~, lap~) => {
      let cycle = cycle_containing(frame.query.start, frame.kind)
      let index = find_weighted_slot_gt(
        program.cumulative_weights,
        weight_start,
        count,
        @clock_grid.rotation(cycle, lap.to_int64()),
      )
      let step = program.weighted_bounds(weight_start, index, lap, turns=true)
      let turn_starts = cycle -
        (@clock_grid.rotation(cycle, step.total) - step.start)
      let turn_ends = turn_starts + (step.end - step.start)
      self.push_remaining_cycles(frame, turn_ends)
      let child = program.children[start + index]
      if program.instructions[child.0] is Silence {
        return
      }
      let piece = if frame.kind.is_point() {
        frame.query
      } else {
        let turn = @time.Span(
          @time.Rational::from_int64(turn_starts),
          @time.Rational::from_int64(turn_ends),
        )
        intersect_spans(frame.query, turn)
      }
      let entered = self.enter_step(frame, step, index~, piece~)
      let query = shift_span(
        piece,
        @time.Rational::from_int64(step.own_cycle(cycle) - cycle),
      )
      self.frames.push({ ..entered, node: child, query, })
    }
    Reverse(child~) =>
      if frame.kind.is_point() {
        let clocked = self.record_clock_step(frame)
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let anchor = @time.Rational::from_int64(2L * cycle + 1L)
        let reflected = checked_sub(anchor, frame.query.start)
        self.frames.push({
          ..clocked,
          node: child,
          query: @time.Span(reflected, reflected),
          time: frame.time.reflected_around(anchor),
          kind: frame.kind.flipped_point(),
        })
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let anchor = @time.Rational::from_int64(2L * cycle + 1L)
        self.frames.push({
          ..frame,
          node: child,
          query: @time.Span(
            checked_sub(anchor, cycle_query.end),
            checked_sub(anchor, cycle_query.start),
          ),
          time: frame.time.reflected_around(anchor),
        })
      }
    Iter(child~, cycles~) =>
      if frame.kind.is_point() {
        let clocked = self.record_clock_step(frame)
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(clocked, child~, clipped=frame.query, shift~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(frame, child~, clipped=cycle_query, shift~)
      }
    LoopCycle(child~, start~, cycles~) =>
      if frame.kind.is_point() {
        let clocked = self.record_clock_step(frame)
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        self.push_shifted(clocked, child~, clipped=frame.query, shift~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        self.push_shifted(frame, child~, clipped=cycle_query, shift~)
      }
    Scramble(child~, slots~, threshold~, seed~) =>
      if frame.kind.is_point() {
        let clocked = self.record_clock_step(frame)
        let shift = scramble_shift_at_point(
          frame.query.start,
          frame.kind,
          slots,
          threshold,
          seed,
        )
        self.push_shifted(clocked, child~, clipped=frame.query, shift~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let slot_range = uniform_slot_range(
          cycle_query,
          cycle_start,
          @time.Rational::from_int64(slots),
        )
        let mut slot = slot_range.last
        while slot >= slot_range.first {
          let slot_span = @time.Span(
            checked_add(cycle_start, checked_ratio(slot, slots)),
            checked_add(cycle_start, checked_ratio(slot + 1L, slots)),
          )
          let clipped_slot = intersect_spans(cycle_query, slot_span)
          let draw_base = slot * 2L
          let offset = @clock_grid.scramble_offset(
            slot~,
            slots~,
            threshold~,
            jump_draw=@random.draw_pair_u53(
              seed~,
              first=cycle,
              second=draw_base,
            ),
            target_draw=@random.draw_pair_u53(
              seed~,
              first=cycle,
              second=draw_base + 1L,
            ),
          )
          self.push_shifted(
            frame,
            child~,
            clipped=clipped_slot,
            shift=checked_ratio(offset, slots),
          )
          slot -= 1L
        }
      }
    Every(base~, alternate~, cycles~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let is_alt = @clock_grid.rotation(cycle, cycles) == 0L
        let clocked = self.record_clock_step(
          frame,
          branch=if is_alt { 1 } else { 0 },
        )
        let selected = if is_alt { alternate } else { base }
        self.frames.push({ ..clocked, node: selected, })
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let selected = if @clock_grid.rotation(cycle, cycles) == 0L {
          alternate
        } else {
          base
        }
        self.frames.push({ ..frame, node: selected, query: cycle_query, })
      }
    Euclid(child~, rhythm~) => {
      let steps = rhythm.steps()
      let total = @time.Rational::from_int(steps)
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let scaled = checked_mul(
          checked_sub(frame.query.start, @time.Rational::from_int64(cycle)),
          total,
        )
        let index = if frame.kind.is_before() {
          (scaled.ceil() - 1L).to_int()
        } else {
          scaled.floor().to_int()
        }
        if rhythm[index] {
          let step = StepBounds::equal(index, steps)
          self.push_step(program, frame, child, step, index~, cycle~)
        }
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let slots = uniform_slot_range(
          query,
          @time.Rational::from_int64(cycle),
          total,
        )
        let cycle_frame = { ..frame, query, }
        let mut index = slots.last.to_int()
        while index >= slots.first.to_int() {
          if rhythm[index] {
            let step = StepBounds::equal(index, steps)
            self.push_step(program, cycle_frame, child, step, index~, cycle~)
          }
          index -= 1
        }
      }
    }
    Retrigger(body~, triggers~, begin_slot~, end_slot~) => {
      // Point-mode nested retrigger: collect each active trigger event, then
      // treat it as one event. Everything outside this `Retrigger` is decided
      // on the trigger event's own whole; `body` is sampled at that event's
      // onset with fresh degrade and voice layers and any slice begin/end
      // controls pushed inside outer controls.
      let trigger_base = self.retrigger_points.length
      self.run_point_query(
        program,
        root=triggers,
        at=frame.query.start,
        kind=frame.kind,
        time=Affine::identity(),
        age=Affine::identity(),
        into~,
      )
      let trigger_end = self.retrigger_points.length
      for idx in trigger_base..<trigger_end {
        let trigger_point = self.retrigger_points[idx]
        let trigger_whole = trigger_point.whole
        let event_whole = frame.time.map_span(trigger_whole)
        let step = frame.point_step(
          trigger_whole.start,
          checked_sub(trigger_whole.end, trigger_whole.start),
        )
        guard self.passes_degrades(frame.degrades, event_whole, frame.ply, step) else {
          continue
        }
        let outer_voice = self.resolve_voice(
          program,
          frame.voices,
          event_whole,
          frame.ply,
          step,
          SoundId::none(),
          into,
        )
        let first_event = self.retrigger_body_events.length
        let sub_base = self.frames.length
        let control_base = self.control_trail.length
        if begin_slot.is_present() {
          self.control_trail.push(
            ControlLayer::static_value(
              ControlMask::single(begin_slot),
              trigger_point.begin,
            ),
          )
        }
        if end_slot.is_present() {
          self.control_trail.push(
            ControlLayer::static_value(
              ControlMask::single(end_slot),
              trigger_point.end,
            ),
          )
        }
        self.frames.push({
          ..frame,
          node: body,
          query: @time.Span(trigger_whole.start, trigger_whole.start),
          kind: PointAtStart,
          ply: 1,
          controls: {
            base: frame.controls.base,
            end: self.control_trail.length,
          },
          degrades: TrailRange::at(self.degrade_trail.length),
          voices: TrailRange::at(self.voice_trail.length),
        })
        self.eval_stack(program, sub_base, into)
        self.control_trail.rewind(control_base)
        if outer_voice.is_present() {
          for event in first_event..<self.retrigger_body_events.length {
            self.retrigger_body_events[event] = {
              ..self.retrigger_body_events[event],
              sound: outer_voice,
            }
          }
        }
      }
      self.retrigger_points.rewind(trigger_base)
    }
    Affine(..)
    | Ply(..)
    | Degrade(..)
    | Instruments(..)
    | Reference(..)
    | SetControl(..)
    | FollowSignal(..)
    | ModulateControl(..) => ()
  }
}

///|
/// Single unified stack-VM interpreter running until `self.frames.length == base_depth`.
fn ScoreVM::eval_stack(
  self : ScoreVM,
  program : ScoreProgram,
  base_depth : Int32,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  while self.frames.length > base_depth {
    let top = self.frames.length - 1
    let frame = self.frames[top]
    self.rewind_to_frame(frame)
    if !frame.kind.is_point() && frame.query.is_empty() {
      self.frames.rewind(top)
      continue
    }
    if self.apply_environment_modifier(program, top, frame) {
      continue
    }
    self.frames.rewind(top)
    self.step_instruction(program, frame, into)
  }
}

///|
/// Hot-path query into a pre-allocated `EventBuffer`: zero recursion, zero
/// bottom-up rewrites, and zero Native C heap allocations.
pub fn ScoreVM::query(
  self : ScoreVM,
  program : ScoreProgram,
  during~ : @time.Span,
  into~ : EventBuffer,
) -> Unit raise VmQueryError {
  into.count = 0
  into.truncated = false
  self.frames.clear()
  self.control_trail.clear()
  self.degrade_trail.clear()
  self.voice_trail.clear()
  self.reference_trail.clear()
  self.clock_trail.clear()
  self.retrigger_trail.clear()
  self.retrigger_points.clear()
  guard !during.is_empty() else { return }
  let unit = @time.Rational::one()
  match program.mode {
    Loop(root) => {
      self.frames.push(
        EvalFrame::interval(
          node=root,
          during~,
          time=Affine::identity(),
          age=Affine::identity(),
        ),
      )
      self.eval_stack(program, 0, into)
    }
    Song(sections, duration, repeat) => {
      guard duration.is_positive() else { return }
      let first_pass = if repeat {
        checked_div(during.start, duration).floor()
      } else {
        0L
      }
      let last_pass = if repeat {
        checked_div(during.end, duration).floor()
      } else {
        0L
      }
      for pass in first_pass..<=last_pass {
        let pass_offset = checked_mul(
          @time.Rational::from_int64(pass),
          duration,
        )
        let pass_span = @time.Span(
          pass_offset,
          checked_add(pass_offset, duration),
        )
        guard spans_overlap(during, pass_span) else { continue }
        let clipped_pass = intersect_spans(during, pass_span)
        for index in 0..<sections.length() {
          let section = sections[index]
          let section_start = checked_add(section.start, pass_offset)
          let section_end = checked_add(section.end, pass_offset)
          let section_span = @time.Span(section_start, section_end)
          guard spans_overlap(clipped_pass, section_span) else { continue }
          let clipped_section = intersect_spans(clipped_pass, section_span)
          let local_start = checked_mul(
            checked_sub(clipped_section.start, section_start),
            section.rate,
          )
          let local_end = checked_mul(
            checked_sub(clipped_section.end, section_start),
            section.rate,
          )
          let section_affine : Affine = {
            scale: checked_div(unit, section.rate),
            offset: section_start,
          }
          self.frames.push(
            EvalFrame::interval(
              node=section.root,
              during=@time.Span(local_start, local_end),
              time=section_affine,
              age=section_affine,
            ),
          )
          self.eval_stack(program, 0, into)
        }
      }
    }
  }
}

///|
/// Convenience query returning materialized `EvaluatedEvent`s, reusing an
/// internal `EventBuffer` and automatically growing it when needed.
pub fn ScoreVM::events(
  self : ScoreVM,
  program : ScoreProgram,
  during~ : @time.Span = @time.Span::cycles(0, 1),
) -> Array[EvaluatedEvent] raise VmQueryError {
  let max_capacity = 65536
  let mut buffer = match self.events_buffer {
    Some(existing) => existing
    None => {
      let cycles = (during.end.sub_checked(during.start) catch {
        _ => @time.Rational::one()
      }).ceil()
      let span_cycles = if cycles > 1L { cycles } else { 1L }
      let density = if program.static_cost_per_cycle > 1L {
        program.static_cost_per_cycle
      } else {
        1L
      }
      let initial_capacity = if span_cycles > 256L / density {
        256
      } else {
        let est = (span_cycles * density).to_int()
        if est < 16 {
          16
        } else {
          est
        }
      }
      let created = EventBuffer(capacity=initial_capacity)
      self.events_buffer = Some(created)
      created
    }
  }
  for ;; {
    self.query(program, during~, into=buffer)
    if !buffer.is_truncated() {
      return Array::makei(buffer.length(), index => {
        buffer[index].to_event(program)
      })
    }
    let current_capacity = buffer.capacity()
    if current_capacity >= max_capacity {
      raise BudgetExceeded
    }
    let next_capacity = if current_capacity * 2 <= max_capacity {
      current_capacity * 2
    } else {
      max_capacity
    }
    buffer = EventBuffer(capacity=next_capacity)
    self.events_buffer = Some(buffer)
  }
}
