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
    slices: self.slice_trail.length,
  }
}

///|
fn ScoreVM::restore_marks(self : ScoreVM, marks : TrailMarks) -> Unit {
  self.control_trail.rewind(marks.controls)
  self.degrade_trail.rewind(marks.degrades)
  self.voice_trail.rewind(marks.voices)
  self.reference_trail.rewind(marks.references)
  self.slice_trail.rewind(marks.slices)
}

///|
fn ScoreVM::rewind_to_frame(self : ScoreVM, frame : EvalFrame) -> Unit {
  self.control_trail.rewind(frame.controls.end)
  self.degrade_trail.rewind(frame.degrades.end)
  self.voice_trail.rewind(frame.voices.end)
  self.reference_trail.rewind(frame.references.end)
  self.slice_trail.rewind(frame.slice_end)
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
fn ScoreVM::point_passes_degrades(
  self : ScoreVM,
  frame : EvalFrame,
) -> Bool raise VmQueryError {
  if frame.degrades.is_empty() {
    return true
  }
  let cycle = cycle_containing(frame.query.start, frame.kind)
  let event_whole = frame.time.map_span(unit_cycle_span(cycle))
  self.passes_degrades(frame.degrades, event_whole, 1, 0)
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
fn ScoreVM::push_scaled_subslot(
  self : ScoreVM,
  frame : EvalFrame,
  child~ : InstructionId,
  cycle_start~ : @time.Rational,
  slot_start~ : @time.Rational,
  slot_end~ : @time.Rational,
  slot_fraction~ : @time.Rational,
  slot_rate~ : @time.Rational,
) -> Unit raise VmQueryError {
  if frame.kind.is_point() {
    let next_time = frame.time.within_slot(
      cycle_start, slot_start, slot_fraction,
    )
    let local_point = checked_add(
      checked_mul(checked_sub(frame.query.start, slot_start), slot_rate),
      cycle_start,
    )
    self.frames.push({
      ..frame,
      node: child,
      query: @time.Span(local_point, local_point),
      time: next_time,
    })
  } else {
    let slot_span = @time.Span(slot_start, slot_end)
    if spans_overlap(frame.query, slot_span) {
      let next_time = frame.time.within_slot(
        cycle_start, slot_start, slot_fraction,
      )
      let clipped_slot = intersect_spans(frame.query, slot_span)
      let local_start = if clipped_slot.start == slot_start {
        cycle_start
      } else {
        checked_add(
          checked_mul(checked_sub(clipped_slot.start, slot_start), slot_rate),
          cycle_start,
        )
      }
      let local_end = if clipped_slot.end == slot_end {
        checked_add(cycle_start, @time.Rational::one())
      } else {
        checked_add(
          checked_mul(checked_sub(clipped_slot.end, slot_start), slot_rate),
          cycle_start,
        )
      }
      self.frames.push({
        ..frame,
        node: child,
        query: @time.Span(local_start, local_end),
        time: next_time,
      })
    }
  }
}

///|
fn ScoreVM::push_subslot(
  self : ScoreVM,
  frame : EvalFrame,
  child~ : InstructionId,
  cycle_start~ : @time.Rational,
  slot_start~ : @time.Rational,
  slot_end~ : @time.Rational,
  weight~ : Int64,
  total_weight~ : Int64,
) -> Unit raise VmQueryError {
  let slot_fraction = checked_ratio(weight, total_weight)
  let slot_rate = checked_ratio(total_weight, weight)
  self.push_scaled_subslot(
    frame,
    child~,
    cycle_start~,
    slot_start~,
    slot_end~,
    slot_fraction~,
    slot_rate~,
  )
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
fn sample_signal_layer(
  program : ScoreProgram,
  layer : ControlLayer,
  at : @time.Rational,
) -> Double raise VmQueryError {
  let bus = program.buses[layer.bus.0]
  let coordinate = if bus.shape is Ramp { layer.age } else { layer.time }
  bus.sample_in_frame(coordinate, at)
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
      let sampled = sample_signal_layer(program, layer, at)
      let mut mask = layer.slots
      while !mask.is_empty() {
        let slot = mask.first_slot()
        into.apply_control(event_index, program, slot, sampled)
        mask = mask.without_lowest()
      }
    }
    Pattern => {
      into.mark_bound(event_index, layer.slots)
      let local_time = layer.time.to_local(at)
      let point_kind = QueryKind::from_point_direction(layer.time.is_reversed())
      self.control_matches.clear()
      self.run_point_query(
        program,
        root=layer.control_root,
        at=local_time,
        kind=point_kind,
        time=layer.time,
        age=layer.age,
        into~,
      )
      // Within a single ModulateControl layer, simultaneous matches on the same
      // slot resolve last-wins (matching `merge_control` semantics).
      let mut matched_mask = ControlMask::empty()
      for index in 0..<self.control_matches.length {
        let matched = self.control_matches[index]
        let resolved = match matched.kind {
          Signal => sample_signal_layer(program, matched, at)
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
fn ScoreVM::emit_sliced_events(
  self : ScoreVM,
  program : ScoreProgram,
  frame : EvalFrame,
  slice_begin : Double,
  slice_end : Double,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  guard frame.slice.is_present() else { return }
  let slice = self.slice_trail[frame.slice.0]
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
      let slice_whole = ply_visible_span(
        event_whole,
        subdivisions,
        ordered_step,
        slice.outer_ply,
      )
      let body_time = slice.time.to_local(slice.time.onset_edge(slice_whole))
      self.slice_body_events.clear()
      self.body_control_pool.clear()
      self.body_reference_pool.clear()
      self.run_point_query(
        program,
        root=slice.body,
        at=body_time,
        kind=PointAtStart,
        time=slice.time,
        age=slice.age,
        into~,
      )
      for match_index in 0..<self.slice_body_events.length {
        let body_event = self.slice_body_events[match_index]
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
        if slice.begin_slot.is_present() {
          into.apply_control(
            event_index,
            program,
            slice.begin_slot,
            slice_begin,
          )
        }
        if slice.end_slot.is_present() {
          into.apply_control(event_index, program, slice.end_slot, slice_end)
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
/// Apply single-child environment modifiers directly to the top frame in place
/// with O(1) trail append and zero copying. Returns `true` when handled.
fn ScoreVM::apply_environment_modifier(
  self : ScoreVM,
  program : ScoreProgram,
  top : Int32,
  frame : EvalFrame,
) -> Bool raise VmQueryError {
  match program.instructions[frame.node.0] {
    Scale(child~, factor~, inverse~) => {
      self.frames[top] = {
        ..frame,
        node: child,
        query: @time.Span(
          checked_mul(frame.query.start, factor),
          checked_mul(frame.query.end, factor),
        ),
        time: frame.time.scaled_by(inverse),
        age: frame.age.scaled_by(inverse),
      }
      true
    }
    Ply(child~, count~) => {
      self.frames[top] = {
        ..frame,
        node: child,
        ply: if frame.kind.is_point() {
          frame.ply
        } else {
          frame.ply * count
        },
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
      self.control_trail.push(ControlLayer::static_value(slots, value))
      self.frames[top] = {
        ..frame,
        node: child,
        controls: frame.controls.with_end(self.control_trail.length),
      }
      true
    }
    FollowSignal(child~, slots~, bus~) => {
      self.control_trail.push(
        ControlLayer::signal(slots, bus, frame.time, frame.age),
      )
      self.frames[top] = {
        ..frame,
        node: child,
        controls: frame.controls.with_end(self.control_trail.length),
      }
      true
    }
    ModulateControl(child~, control~, bound_mask~) => {
      self.control_trail.push(
        ControlLayer::pattern(control, bound_mask, frame.time, frame.age),
      )
      self.frames[top] = {
        ..frame,
        node: child,
        controls: frame.controls.with_end(self.control_trail.length),
      }
      true
    }
    Slice(body~, indices~, begin_slot~, end_slot~) if !frame.kind.is_point() => {
      let slice_id = SliceId(self.slice_trail.length)
      self.slice_trail.push({
        body,
        time: frame.time,
        age: frame.age,
        begin_slot,
        end_slot,
        outer_ply: frame.ply,
      })
      self.frames[top] = {
        ..frame,
        node: indices,
        slice: slice_id,
        slice_end: self.slice_trail.length,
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
          let cycle = cycle_containing(frame.query.start, frame.kind)
          let event_whole = frame.time.map_span(unit_cycle_span(cycle))
          resolved_sound = self.resolve_voice(
            program,
            frame.voices,
            event_whole,
            1,
            0,
            sound,
            into,
          )
        }
        let controls = self.body_control_pool.append_range(
          self.control_trail,
          frame.controls,
        )
        let references = self.body_reference_pool.append_range(
          self.reference_trail,
          frame.references,
        )
        self.slice_body_events.push({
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
    SliceIndex(begin~, end~) =>
      if frame.kind.is_point() {
        if self.point_passes_degrades(frame) {
          let cycle = cycle_containing(frame.query.start, frame.kind)
          let index_whole = frame.time.map_span(unit_cycle_span(cycle))
          self.slice_index_onsets.push(index_whole.start)
        }
      } else {
        self.emit_sliced_events(program, frame, begin, end, into)
      }
    Stack(start~, count~) => {
      let mut index = count - 1
      while index >= 0 {
        self.frames.push({ ..frame, node: program.children[start + index], })
        index -= 1
      }
    }
    Sequence(start~, count~) => {
      guard count > 0 else { return }
      let total = count.to_int64()
      let slot_fraction = checked_ratio(1L, total)
      let slot_rate = @time.Rational::from_int64(total)
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let cycle_start = @time.Rational::from_int64(cycle)
        let position = checked_mul(
          checked_sub(frame.query.start, cycle_start),
          slot_rate,
        )
        let index = if frame.kind.is_before() {
          (position.ceil() - 1L).to_int()
        } else {
          position.floor().to_int()
        }
        guard index >= 0 && index < count else { return }
        let child = program.children[start + index]
        if program.instructions[child.0] is Silence {
          return
        }
        let slot_i = index.to_int64()
        self.push_scaled_subslot(
          frame,
          child~,
          cycle_start~,
          slot_start=checked_add(cycle_start, checked_ratio(slot_i, total)),
          slot_end=checked_add(cycle_start, checked_ratio(slot_i + 1L, total)),
          slot_fraction~,
          slot_rate~,
        )
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let slots = uniform_slot_range(cycle_query, cycle_start, slot_rate)
        let first_index = slots.first.to_int()
        let last_index = slots.last.to_int()
        let cycle_frame = { ..frame, query: cycle_query, }
        let mut index = last_index
        while index >= first_index {
          let child = program.children[start + index]
          if !(program.instructions[child.0] is Silence) {
            let slot_i = index.to_int64()
            self.push_scaled_subslot(
              cycle_frame,
              child~,
              cycle_start~,
              slot_start=checked_add(cycle_start, checked_ratio(slot_i, total)),
              slot_end=checked_add(
                cycle_start,
                checked_ratio(slot_i + 1L, total),
              ),
              slot_fraction~,
              slot_rate~,
            )
          }
          index -= 1
        }
      }
    }
    Weighted(start~, weight_start~, count~, total_weight~) => {
      guard count > 0 && total_weight > 0 else { return }
      let total = total_weight.to_int64()
      let total_rat = @time.Rational::from_int64(total)
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let cycle_start = @time.Rational::from_int64(cycle)
        let position = checked_mul(
          checked_sub(frame.query.start, cycle_start),
          total_rat,
        )
        let index = if frame.kind.is_before() {
          find_weighted_slot_ge(
            program.cumulative_weights,
            weight_start,
            count,
            position.ceil(),
          )
        } else {
          find_weighted_slot_gt(
            program.cumulative_weights,
            weight_start,
            count,
            position.floor(),
          )
        }
        let child = program.children[start + index]
        if program.instructions[child.0] is Silence {
          return
        }
        let w_lo = if index == 0 {
          0L
        } else {
          program.cumulative_weights[weight_start + index - 1].to_int64()
        }
        let w_hi = program.cumulative_weights[weight_start + index].to_int64()
        self.push_subslot(
          frame,
          child~,
          cycle_start~,
          slot_start=checked_add(cycle_start, checked_ratio(w_lo, total)),
          slot_end=checked_add(cycle_start, checked_ratio(w_hi, total)),
          weight=w_hi - w_lo,
          total_weight=total,
        )
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let start_pos = checked_mul(
          checked_sub(cycle_query.start, cycle_start),
          total_rat,
        )
        let end_pos = checked_mul(
          checked_sub(cycle_query.end, cycle_start),
          total_rat,
        )
        let first_index = find_weighted_slot_gt(
          program.cumulative_weights,
          weight_start,
          count,
          start_pos.floor(),
        )
        let last_index = find_weighted_slot_ge(
          program.cumulative_weights,
          weight_start,
          count,
          end_pos.ceil(),
        )
        let cycle_frame = { ..frame, query: cycle_query, }
        let mut index = last_index
        while index >= first_index {
          let child = program.children[start + index]
          if !(program.instructions[child.0] is Silence) {
            let w_lo = if index == 0 {
              0L
            } else {
              program.cumulative_weights[weight_start + index - 1].to_int64()
            }
            let w_hi = program.cumulative_weights[weight_start + index].to_int64()
            self.push_subslot(
              cycle_frame,
              child~,
              cycle_start~,
              slot_start=checked_add(cycle_start, checked_ratio(w_lo, total)),
              slot_end=checked_add(cycle_start, checked_ratio(w_hi, total)),
              weight=w_hi - w_lo,
              total_weight=total,
            )
          }
          index -= 1
        }
      }
    }
    Reverse(child~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let anchor = @time.Rational::from_int64(2L * cycle + 1L)
        let reflected = checked_sub(anchor, frame.query.start)
        self.frames.push({
          ..frame,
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
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(frame, child~, clipped=frame.query, shift~)
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let shift = checked_ratio(@clock_grid.rotation(cycle, cycles), cycles)
        self.push_shifted(frame, child~, clipped=cycle_query, shift~)
      }
    LoopCycle(child~, start~, cycles~) =>
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let shift = @time.Rational::from_int64(
          @clock_grid.loop_offset(cycle, start, cycles),
        )
        self.push_shifted(frame, child~, clipped=frame.query, shift~)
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
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let cycle_start = @time.Rational::from_int64(cycle)
        let scaled = checked_mul(
          checked_sub(frame.query.start, cycle_start),
          @time.Rational::from_int64(slots),
        )
        let mut slot = if frame.kind.is_before() && scaled.is_integer() {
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
          target_draw=@random.draw_pair_u53(
            seed~,
            first=cycle,
            second=draw_base + 1L,
          ),
        )
        self.push_shifted(
          frame,
          child~,
          clipped=frame.query,
          shift=checked_ratio(offset, slots),
        )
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
        let selected = if @clock_grid.rotation(cycle, cycles) == 0L {
          alternate
        } else {
          base
        }
        self.frames.push({ ..frame, node: selected, })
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
      let step_count = rhythm.steps()
      let steps_i64 = step_count.to_int64()
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let cycle_start = @time.Rational::from_int64(cycle)
        let scaled = checked_mul(
          checked_sub(frame.query.start, cycle_start),
          @time.Rational::from_int64(steps_i64),
        )
        let mut step = if frame.kind.is_before() && scaled.is_integer() {
          scaled.numerator.to_int() - 1
        } else {
          scaled.floor().to_int()
        }
        if step < 0 {
          step = 0
        } else if step >= step_count {
          step = step_count - 1
        }
        if rhythm[step] {
          self.push_subslot(
            frame,
            child~,
            cycle_start~,
            slot_start=checked_add(
              cycle_start,
              checked_ratio(step.to_int64(), steps_i64),
            ),
            slot_end=checked_add(
              cycle_start,
              checked_ratio(step.to_int64() + 1L, steps_i64),
            ),
            weight=1L,
            total_weight=steps_i64,
          )
        }
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let slot_fraction = checked_ratio(1L, steps_i64)
        let slot_rate = @time.Rational::from_int64(steps_i64)
        let step_range = uniform_slot_range(cycle_query, cycle_start, slot_rate)
        let cycle_frame = { ..frame, query: cycle_query, }
        let mut step = step_range.last.to_int()
        let first_i = step_range.first.to_int()
        while step >= first_i {
          if rhythm[step] {
            let step_i64 = step.to_int64()
            self.push_scaled_subslot(
              cycle_frame,
              child~,
              cycle_start~,
              slot_start=checked_add(
                cycle_start,
                checked_ratio(step_i64, steps_i64),
              ),
              slot_end=checked_add(
                cycle_start,
                checked_ratio(step_i64 + 1L, steps_i64),
              ),
              slot_fraction~,
              slot_rate~,
            )
          }
          step -= 1
        }
      }
    }
    Slice(body~, indices~, ..) => {
      // Point-mode nested slice: collect each active index event's local onset
      // and sample `body` at that onset (`PointAtStart`).
      let onset_base = self.slice_index_onsets.length
      self.run_point_query(
        program,
        root=indices,
        at=frame.query.start,
        kind=frame.kind,
        time=Affine::identity(),
        age=Affine::identity(),
        into~,
      )
      let onset_end = self.slice_index_onsets.length
      for idx in onset_base..<onset_end {
        let onset = self.slice_index_onsets[idx]
        let sub_base = self.frames.length
        self.frames.push({
          ..frame,
          node: body,
          query: @time.Span(onset, onset),
          kind: PointAtStart,
        })
        self.eval_stack(program, sub_base, into)
      }
      self.slice_index_onsets.rewind(onset_base)
    }
    Scale(..)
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
  self.slice_trail.clear()
  self.slice_index_onsets.clear()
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
