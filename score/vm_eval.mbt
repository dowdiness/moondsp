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
  let next_time = frame.time.within_slot(cycle_start, slot_start, slot_fraction)
  if frame.kind.is_point() {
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
      let clipped_slot = intersect_spans(frame.query, slot_span)
      self.frames.push({
        ..frame,
        node: child,
        query: @time.Span(
          checked_add(
            checked_mul(checked_sub(clipped_slot.start, slot_start), slot_rate),
            cycle_start,
          ),
          checked_add(
            checked_mul(checked_sub(clipped_slot.end, slot_start), slot_rate),
            cycle_start,
          ),
        ),
        time: next_time,
      })
    }
  }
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
/// Fold one resolved control value into `event` in outer-to-inner nesting order
/// (`Override`: outermost wins; `Multiply`: product of all layers).
fn apply_control_value(
  program : ScoreProgram,
  slot : ControlSlot,
  value : Double,
  event : BufferedEvent,
) -> Unit {
  if program.control_keys[slot.0].nesting() is Multiply {
    if event.control_mask.has(slot) {
      event.control_values[slot.0] = event.control_values[slot.0] * value
    } else {
      event.control_values[slot.0] = value
      event.control_mask = event.control_mask.insert(slot)
      event.control_slots[event.control_count] = slot
      event.control_count += 1
    }
  } else if !event.control_mask.has(slot) {
    event.control_values[slot.0] = value
    event.control_mask = event.control_mask.insert(slot)
    event.control_slots[event.control_count] = slot
    event.control_count += 1
  }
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
/// Evaluate one `ControlLayer` at exact musical time `at` and fold into `event`.
fn ScoreVM::apply_control_layer(
  self : ScoreVM,
  program : ScoreProgram,
  layer : ControlLayer,
  at : @time.Rational,
  event : BufferedEvent,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  match layer.kind {
    Static => apply_control_value(program, layer.slot, layer.value, event)
    Signal =>
      apply_control_value(
        program,
        layer.slot,
        sample_signal_layer(program, layer, at),
        event,
      )
    Pattern => {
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
        self.pattern_control_values[matched.slot.0] = resolved
        matched_mask = matched_mask.insert(matched.slot)
      }
      while !matched_mask.is_empty() {
        let slot = matched_mask.first_slot()
        apply_control_value(
          program,
          slot,
          self.pattern_control_values[slot.0],
          event,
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
  event : BufferedEvent,
  into : EventBuffer,
) -> Unit raise VmQueryError {
  for index in range.base..<range.end {
    self.apply_control_layer(program, trail[index], at, event, into)
  }
}

///|
fn append_references(
  event : BufferedEvent,
  source : Trail[AnchorId],
  range : TrailRange,
) -> Unit {
  let mut count = event.reference_count
  for index in range.base..<range.end {
    if count < MAX_VM_REFERENCE_DEPTH {
      event.references[count] = source[index]
      count += 1
    }
  }
  event.reference_count = count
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
    let event_part = frame.time.map_span(clipped_cycle)
    let subdivisions = frame.ply
    let step_width = checked_div(
      checked_sub(event_whole.end, event_whole.start),
      @time.Rational::from_int(subdivisions),
    )
    for step_index in 0..<subdivisions {
      let ordered_step = if frame.ply_reversed {
        subdivisions - 1 - step_index
      } else {
        step_index
      }
      let subdivision_start = checked_add(
        event_whole.start,
        checked_mul(step_width, @time.Rational::from_int(ordered_step)),
      )
      let subdivision_whole = @time.Span(
        subdivision_start,
        checked_add(subdivision_start, step_width),
      )
      guard spans_overlap(subdivision_whole, event_part) else { continue }
      guard self.passes_degrades(
        frame.degrades,
        event_whole,
        subdivisions,
        ordered_step,
      ) else {
        continue
      }
      let part = intersect_spans(subdivision_whole, event_part)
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
      guard into.count < into.events.length() else {
        into.truncated = true
        return
      }
      let event = into.events[into.count]
      event.whole = subdivision_whole
      event.part = part
      event.sound = resolved_sound
      event.pitch = pitch
      event.reversed = reversed
      event.atom = atom
      event.control_mask = ControlMask::empty()
      event.control_count = 0
      event.reference_count = 0
      self.apply_control_range(
        program,
        self.control_trail,
        frame.controls,
        part.start,
        event,
        into,
      )
      append_references(event, self.reference_trail, frame.references)
      into.count += 1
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
    let event_part = frame.time.map_span(clipped_cycle)
    let subdivisions = frame.ply
    let step_width = checked_div(
      checked_sub(event_whole.end, event_whole.start),
      @time.Rational::from_int(subdivisions),
    )
    for step_index in 0..<subdivisions {
      let ordered_step = if frame.ply_reversed {
        subdivisions - 1 - step_index
      } else {
        step_index
      }
      let subdivision_start = checked_add(
        event_whole.start,
        checked_mul(step_width, @time.Rational::from_int(ordered_step)),
      )
      let subdivision_whole = @time.Span(
        subdivision_start,
        checked_add(subdivision_start, step_width),
      )
      guard spans_overlap(subdivision_whole, event_part) else { continue }
      guard self.passes_degrades(
        frame.degrades,
        event_whole,
        subdivisions,
        ordered_step,
      ) else {
        continue
      }
      let part = intersect_spans(subdivision_whole, event_part)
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
      let body_time = slice.time.to_local(
        slice.time.onset_edge(subdivision_whole),
      )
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
        guard into.count < into.events.length() else {
          into.truncated = true
          return
        }
        let body_event = self.slice_body_events[match_index]
        let event = into.events[into.count]
        event.whole = subdivision_whole
        event.part = part
        event.sound = if outer_voice.is_present() {
          outer_voice
        } else {
          body_event.sound
        }
        event.pitch = body_event.pitch
        event.reversed = reversed
        event.atom = body_event.atom
        event.control_mask = ControlMask::empty()
        event.control_count = 0
        event.reference_count = 0
        // Evaluate outer controls -> Slice Begin/End -> inner body controls
        // in exact outer-to-inner nesting order at `part.start`.
        self.apply_control_range(
          program,
          self.control_trail,
          frame.controls,
          part.start,
          event,
          into,
        )
        if slice.begin_slot.is_present() {
          apply_control_value(program, slice.begin_slot, slice_begin, event)
        }
        if slice.end_slot.is_present() {
          apply_control_value(program, slice.end_slot, slice_end, event)
        }
        self.apply_control_range(
          program,
          self.body_control_pool,
          body_event.controls,
          part.start,
          event,
          into,
        )
        append_references(event, self.reference_trail, frame.references)
        append_references(
          event,
          self.body_reference_pool,
          body_event.references,
        )
        into.count += 1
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
    Scale(child~, factor~) => {
      let inverse_factor = checked_div(@time.Rational::one(), factor)
      self.frames[top] = {
        ..frame,
        node: child,
        query: @time.Span(
          checked_mul(frame.query.start, factor),
          checked_mul(frame.query.end, factor),
        ),
        time: frame.time.scaled_by(inverse_factor),
        age: frame.age.scaled_by(inverse_factor),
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
    SetControl(child~, slot~, value~) => {
      self.control_trail.push(ControlLayer::static_value(slot, value))
      self.frames[top] = {
        ..frame,
        node: child,
        controls: frame.controls.with_end(self.control_trail.length),
      }
      true
    }
    FollowSignal(child~, slot~, bus~) => {
      self.control_trail.push(
        ControlLayer::signal(slot, bus, frame.time, frame.age),
      )
      self.frames[top] = {
        ..frame,
        node: child,
        controls: frame.controls.with_end(self.control_trail.length),
      }
      true
    }
    ModulateControl(child~, control~) => {
      self.control_trail.push(
        ControlLayer::pattern(control, frame.time, frame.age),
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
    ControlValue(slot~, value~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        self.control_matches.push(ControlLayer::static_value(slot, value))
      }
    ControlSignal(slot~, bus~) =>
      if frame.kind.is_point() && self.point_passes_degrades(frame) {
        self.control_matches.push(
          ControlLayer::signal(slot, bus, frame.time, frame.age),
        )
      }
    SliceIndex(begin~, end~) =>
      if frame.kind.is_point() {
        if self.point_passes_degrades(frame) {
          self.slice_index_hits += 1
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
    Weighted(start~, count~, total_weight~) => {
      guard count > 0 && total_weight > 0 else { return }
      let total = total_weight.to_int64()
      if frame.kind.is_point() {
        let cycle = cycle_containing(frame.query.start, frame.kind)
        let cycle_start = @time.Rational::from_int64(cycle)
        let position = checked_mul(
          checked_sub(frame.query.start, cycle_start),
          @time.Rational::from_int64(total),
        )
        let mut elapsed_weight = 0L
        for index in 0..<count {
          let slot_weight = program.weights[start + index].to_int64()
          let next_weight = elapsed_weight + slot_weight
          let lower = @time.Rational::from_int64(elapsed_weight)
          let upper = @time.Rational::from_int64(next_weight)
          let matches_slot = if frame.kind.is_before() {
            position > lower && position <= upper
          } else {
            position >= lower && position < upper
          }
          if matches_slot {
            self.push_subslot(
              frame,
              child=program.children[start + index],
              cycle_start~,
              slot_start=checked_add(
                cycle_start,
                checked_ratio(elapsed_weight, total),
              ),
              slot_end=checked_add(
                cycle_start,
                checked_ratio(next_weight, total),
              ),
              weight=slot_weight,
              total_weight=total,
            )
            break
          }
          elapsed_weight = next_weight
        }
      } else {
        let cycle = frame.query.start.floor()
        self.push_remaining_cycles(frame, cycle + 1L)
        let cycle_start = @time.Rational::from_int64(cycle)
        let cycle_query = intersect_spans(frame.query, unit_cycle_span(cycle))
        let mut remaining_weight = total
        let mut index = count - 1
        while index >= 0 {
          let slot_weight = program.weights[start + index].to_int64()
          let slot_weight_start = remaining_weight - slot_weight
          self.push_subslot(
            { ..frame, query: cycle_query, },
            child=program.children[start + index],
            cycle_start~,
            slot_start=checked_add(
              cycle_start,
              checked_ratio(slot_weight_start, total),
            ),
            slot_end=checked_add(
              cycle_start,
              checked_ratio(remaining_weight, total),
            ),
            weight=slot_weight,
            total_weight=total,
          )
          remaining_weight = slot_weight_start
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
        let mut slot = slots - 1L
        while slot >= 0L {
          let slot_span = @time.Span(
            checked_add(cycle_start, checked_ratio(slot, slots)),
            checked_add(cycle_start, checked_ratio(slot + 1L, slots)),
          )
          if spans_overlap(cycle_query, slot_span) {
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
          }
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
        let mut step = step_count - 1
        while step >= 0 {
          if rhythm[step] {
            self.push_subslot(
              { ..frame, query: cycle_query, },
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
          step -= 1
        }
      }
    }
    Slice(body~, indices~, ..) => {
      // Point-mode nested slice: count active hits in the inner index driver
      // and duplicate the resolved body events (zero pool copy).
      self.slice_index_hits = 0
      self.run_point_query(
        program,
        root=indices,
        at=frame.query.start,
        kind=frame.kind,
        time=Affine::identity(),
        age=Affine::identity(),
        into~,
      )
      let hit_count = self.slice_index_hits
      if hit_count > 0 {
        let match_start = self.slice_body_events.length
        let sub_base = self.frames.length
        self.frames.push({ ..frame, node: body, })
        self.eval_stack(program, sub_base, into)
        let added = self.slice_body_events.length - match_start
        if hit_count > 1 && added > 0 {
          for _ in 1..<hit_count {
            for offset in 0..<added {
              self.slice_body_events.push(
                self.slice_body_events[match_start + offset],
              )
            }
          }
        }
      }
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
/// Convenience query returning materialized `EvaluatedEvent`s, automatically
/// growing the output buffer when needed.
pub fn ScoreVM::events(
  self : ScoreVM,
  program : ScoreProgram,
  during~ : @time.Span = @time.Span::cycles(0, 1),
) -> Array[EvaluatedEvent] raise VmQueryError {
  let mut buffer_capacity = 256
  let max_capacity = 65536
  for ;; {
    let buffer = EventBuffer(capacity=buffer_capacity)
    self.query(program, during~, into=buffer)
    if !buffer.is_truncated() {
      return Array::makei(buffer.length(), index => {
        buffer.events[index].to_event(program)
      })
    }
    if buffer_capacity >= max_capacity {
      raise BudgetExceeded
    }
    buffer_capacity = if buffer_capacity * 2 <= max_capacity {
      buffer_capacity * 2
    } else {
      max_capacity
    }
  }
}
