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
fn scramble_offset(
  cycle : Int64,
  slot : Int64,
  slots : Int64,
  threshold : UInt64,
  seed : Int32,
) -> Int64 {
  let draw_base = slot * 2L
  @clock_grid.scramble_offset(
    slot~,
    slots~,
    threshold~,
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw_base),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw_base + 1L),
  )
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
  let offset = scramble_offset(cycle, slot, slots, threshold, seed)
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
  let query = if frame.kind.is_point() {
    let point = in_slot(frame.query.start, slot_start, rate, cycle_start)
    @time.Span(point, point)
  } else {
    let slot_end = checked_add(cycle_start, checked_ratio(end, total))
    let slot = @time.Span(slot_start, slot_end)
    guard spans_overlap(frame.query, slot) else { return }
    let piece = intersect_spans(frame.query, slot)
    @time.Span(
      in_slot(piece.start, slot_start, rate, cycle_start),
      in_slot(piece.end, slot_start, rate, cycle_start),
    )
  }
  self.frames.push({
    ..frame,
    node: child,
    entered: frame.way(index),
    query,
    time: frame.time.within_slot(
      cycle_start,
      slot_start,
      checked_ratio(end - start, total),
    ),
  })
}

///|
/// The way to the clock of child `branch`.
fn EvalFrame::way(self : EvalFrame, branch : Int32) -> ClockStep {
  { node: self.node, branch, }
}

///|
fn ScoreVM::push_shifted(
  self : ScoreVM,
  frame : EvalFrame,
  child~ : InstructionId,
  clipped~ : @time.Span,
  shift~ : @time.Rational,
  branch~ : Int32,
) -> Unit raise VmQueryError {
  self.frames.push({
    ..frame,
    node: child,
    entered: frame.way(branch),
    query: shift_span(clipped, shift),
    time: frame.time.shifted_by(shift),
  })
}

///|
/// Ask what plays at the one point `at`. Its clock is reached from the root by `ways`, a part
/// of `trail`. The notes there are seen on the clock of the events by `time`.
fn ScoreVM::run_point_query(
  self : ScoreVM,
  program : ScoreProgram,
  root~ : InstructionId,
  at~ : @time.Rational,
  kind~ : QueryKind,
  time~ : Affine,
  trail~ : Trail[ClockStep],
  ways~ : TrailRange,
  into~ : EventBuffer,
) -> Unit raise VmQueryError {
  let saved_frame_depth = self.frames.length
  let marks = self.save_marks()
  let clocks = self.clock_trail.append_range(trail, ways)
  self.frames.push(
    EvalFrame::point(node=root, at~, kind~, time~, clocks~, marks~),
  )
  self.eval_stack(program, saved_frame_depth, into)
  self.restore_marks(marks)
}

///|
/// Take `self.moment` to the clock that is reached from the root by `ways`, a part of
/// `trail`, at the time when controls are read now. False if it is in a branch of an
/// `Every` that does not play then.
fn ScoreVM::enter_clock(
  self : ScoreVM,
  program : ScoreProgram,
  trail : Trail[ClockStep],
  ways : TrailRange,
) -> Bool raise VmQueryError {
  let { moment, .. } = self
  let start = self.root_time.to_local(self.sampled_at)
  let { time, .. } = moment
  time.set_fraction(start.numerator, start.denominator)
  moment.start(time, After, has_progress=true)
  for index in ways.base..<ways.end {
    let { node, branch, } = trail[index]
    let fits = match program.instructions[node.0] {
      Affine(factor~, offset~, ..) =>
        moment.try_change_rate(
          rate_num=factor.numerator,
          rate_den=factor.denominator,
        ) &&
        moment.try_delay(offset.numerator, offset.denominator)
      Reverse(..) => moment.try_mirror()
      Iter(cycles~, ..) =>
        moment.try_move(
          @clock_grid.rotation(moment.cycle(), cycles),
          pieces=cycles,
        )
      LoopCycle(start~, cycles~, ..) =>
        moment.try_move(
          @clock_grid.loop_offset(moment.cycle(), start, cycles),
          pieces=1L,
        )
      Scramble(slots~, threshold~, seed~, ..) => {
        let slot = @clock_grid.uniform_slot_index(
          moment.time,
          slots.to_int(),
          moment.side,
        )
        let offset = scramble_offset(
          moment.cycle(),
          slot.to_int64(),
          slots,
          threshold,
          seed,
        )
        moment.try_move(offset, pieces=slots)
      }
      Every(cycles~, ..) => {
        let is_alternate = @clock_grid.rotation(moment.cycle(), cycles) == 0L
        guard is_alternate == (branch != 0) else { return false }
        true
      }
      Sequence(count~, ..) => StepBounds::equal(branch, count).try_enter(moment)
      Euclid(rhythm~, ..) =>
        StepBounds::equal(branch, rhythm.steps()).try_enter(moment)
      Weighted(weight_start~, total_weight~, ..) =>
        program
        .weighted_bounds(weight_start, branch, total_weight, by_cycles=false)
        .try_enter(moment)
      Turns(weight_start~, lap~, ..) =>
        program
        .weighted_bounds(weight_start, branch, lap, by_cycles=true)
        .try_enter(moment)
      _ => true
    }
    guard fits else { raise TimeOverflow }
  }
  true
}

///|
fn as_rational(
  position : @clock_grid.Position,
) -> @time.Rational raise VmQueryError {
  guard position.fits_fraction() else { raise TimeOverflow }
  @time.Rational(position.numerator(), position.den)
}

///|
/// What `bus` gives at `self.moment`.
fn ScoreVM::sample(
  self : ScoreVM,
  program : ScoreProgram,
  bus : BusId,
) -> Double raise VmQueryError {
  let bus = program.buses[bus.0]
  let { time, side, progress, .. } = self.moment
  if bus.shape is Ramp {
    bus.sample_at(as_rational(progress))
  } else {
    bus.sample_at(as_rational(time), before=side is Before)
  }
}

///|
/// Give each control of `slots` the `value` in the event that is written now.
fn EventBuffer::apply_controls(
  self : EventBuffer,
  event_index : Int32,
  program : ScoreProgram,
  slots : ControlMask,
  value : Double,
) -> Unit {
  let mut mask = slots
  while !mask.is_empty() {
    self.apply_control(event_index, program, mask.first_slot(), value)
    mask = mask.without_lowest()
  }
}

///|
/// Evaluate one `ControlLayer` at exact musical time `at` and fold into `into[event_index]`.
fn ScoreVM::apply_control_layer(
  self : ScoreVM,
  program : ScoreProgram,
  layer : ControlLayer,
  trail : Trail[ClockStep],
  event_index : Int32,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  guard self.enter_clock(program, trail, layer.clocks) else { return }
  match layer.kind {
    Static =>
      into.apply_controls(event_index, program, layer.slots, layer.value)
    Signal => {
      let value = self.sample(program, layer.bus)
      into.apply_controls(event_index, program, layer.slots, value)
    }
    Pattern => {
      into.mark_bound(event_index, layer.slots)
      let { time, side, .. } = self.moment
      self.control_matches.clear()
      self.run_point_query(
        program,
        root=layer.control_root,
        at=as_rational(time),
        kind=QueryKind::from_point_direction(side is Before),
        trail~,
        ways=layer.clocks,
        time=Affine::identity(),
        into~,
      )
      // Within a single ModulateControl layer, simultaneous matches on the same
      // slot resolve last-wins (matching `merge_control` semantics).
      let mut matched_mask = ControlMask::empty()
      for index in 0..<self.control_matches.length {
        let matched = self.control_matches[index]
        let mut mask = matched.slots
        while !mask.is_empty() {
          let slot = mask.first_slot()
          self.pattern_control_values[slot.0] = matched.value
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
  controls : Trail[ControlLayer],
  range : TrailRange,
  trail : Trail[ClockStep],
  at : @time.Rational,
  event_index : Int32,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  self.sampled_at = at
  for index in range.base..<range.end {
    self.apply_control_layer(program, controls[index], trail, event_index, into)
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
      trail=self.clock_trail,
      ways=TrailRange::at(0),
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
        self.clock_trail,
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
        ways=retrigger.clocks,
        trail=self.clock_trail,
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
          self.clock_trail,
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
          self.body_clock_pool,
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
  self.control_trail.push(layer)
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
      if has_scale {
        next_time = next_time.scaled_by(inverse)
      }
      if has_offset {
        next_time = next_time.delayed_by(offset)
      }
      self.frames[top] = {
        ..frame,
        node: child,
        entered: frame.way(0),
        query: next_query,
        time: next_time,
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
        ControlLayer::static_value(slots, value, frame.clocks),
      )
      true
    }
    FollowSignal(child~, slots~, bus~) => {
      self.push_control_layer(
        top,
        frame,
        child,
        ControlLayer::signal(slots, bus, frame.clocks),
      )
      true
    }
    ModulateControl(child~, control~, bound_mask~) => {
      self.push_control_layer(
        top,
        frame,
        child,
        ControlLayer::pattern(control, bound_mask, frame.clocks),
      )
      true
    }
    Retrigger(body~, triggers~, begin_slot~, end_slot~) if !frame.kind.is_point() => {
      let retrigger_id = RetriggerId(self.retrigger_trail.length)
      self.retrigger_trail.push({
        body,
        time: frame.time,
        clocks: frame.clocks,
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
/// Ask the branch of an `Every` that plays in `cycle`.
fn ScoreVM::push_branch(
  self : ScoreVM,
  frame : EvalFrame,
  base~ : InstructionId,
  alternate~ : InstructionId,
  cycles~ : Int64,
  cycle~ : Int64,
) -> Unit raise VmQueryError {
  let is_alternate = @clock_grid.rotation(cycle, cycles) == 0L
  self.frames.push({
    ..frame,
    node: if is_alternate {
      alternate
    } else {
      base
    },
    entered: frame.way(if is_alternate { 1 } else { 0 }),
  })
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
        let clocks = self.body_clock_pool.append_range(
          self.clock_trail,
          frame.clocks,
        )
        let first_control = self.body_control_pool.length
        for index in frame.controls.base..<frame.controls.end {
          // The clocks of a layer are the first of those of the note in it.
          let layer = self.control_trail[index]
          self.body_control_pool.push({
            ..layer,
            clocks: clocks.with_end(clocks.base + layer.clocks.length()),
          })
        }
        let controls = {
          base: first_control,
          end: self.body_control_pool.length,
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
        self.control_matches.push({ slots, value, })
      }
    ControlSignal(slots~, bus~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        if self.enter_clock(program, self.clock_trail, frame.clocks) {
          let value = self.sample(program, bus)
          self.control_matches.push({ slots, value, })
        }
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
          by_cycles=false,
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
            by_cycles=false,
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
      let step = program.weighted_bounds(
        weight_start,
        index,
        lap,
        by_cycles=true,
      )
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
      let shift = @time.Rational::from_int64(
        @clock_grid.cycle_in_turn(
          cycle,
          start=step.start,
          end=step.end,
          lap=step.total,
        ) -
        cycle,
      )
      self.push_shifted(frame, child~, clipped=piece, shift~, branch=index)
    }
    Reverse(child~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let anchor = @time.Rational::from_int64(2L * cycle + 1L)
        let reflected = checked_sub(anchor, frame.query.start)
        self.frames.push({
          ..frame,
          node: child,
          entered: frame.way(0),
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
          entered: frame.way(0),
          query: @time.Span(
            checked_sub(anchor, cycle_query.end),
            checked_sub(anchor, cycle_query.start),
          ),
          time: frame.time.reflected_around(anchor),
        })
      }
    Iter(child~, cycles~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(frame, child~, clipped=frame.query, shift~, branch=0)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(frame, child~, clipped=cycle_query, shift~, branch=0)
      }
    LoopCycle(child~, start~, cycles~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        self.push_shifted(frame, child~, clipped=frame.query, shift~, branch=0)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        self.push_shifted(frame, child~, clipped=cycle_query, shift~, branch=0)
      }
    Scramble(child~, slots~, threshold~, seed~) =>
      if frame.kind.is_point() {
        let shift = scramble_shift_at_point(
          frame.query.start,
          frame.kind,
          slots,
          threshold,
          seed,
        )
        self.push_shifted(frame, child~, clipped=frame.query, shift~, branch=0)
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
          let offset = scramble_offset(cycle, slot, slots, threshold, seed)
          self.push_shifted(
            frame,
            child~,
            clipped=clipped_slot,
            shift=checked_ratio(offset, slots),
            branch=0,
          )
          slot -= 1L
        }
      }
    Every(base~, alternate~, cycles~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        self.push_branch(frame, base~, alternate~, cycles~, cycle~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let in_cycle = { ..frame, query, }
        self.push_branch(in_cycle, base~, alternate~, cycles~, cycle~)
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
        trail=self.clock_trail,
        ways=TrailRange::at(0),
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
              TrailRange::at(0),
            ),
          )
        }
        if end_slot.is_present() {
          self.control_trail.push(
            ControlLayer::static_value(
              ControlMask::single(end_slot),
              trigger_point.end,
              TrailRange::at(0),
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
/// `frame` with the way to its clock on the trail.
fn ScoreVM::on_its_clock(
  self : ScoreVM,
  frame : EvalFrame,
) -> EvalFrame raise VmQueryError {
  guard frame.entered.node.is_present() else { return frame }
  self.clock_trail.push(frame.entered)
  let clocks = frame.clocks.with_end(self.clock_trail.length)
  { ..frame, clocks, entered: ClockStep::none(), }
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
    self.rewind_to_frame(self.frames[top])
    let frame = self.on_its_clock(self.frames[top])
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
      self.root_time = Affine::identity()
      self.frames.push(
        EvalFrame::interval(node=root, during~, time=Affine::identity()),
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
          self.root_time = section_affine
          self.frames.push(
            EvalFrame::interval(
              node=section.root,
              during=@time.Span(local_start, local_end),
              time=section_affine,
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
