///|
fn NoteRow::retime(self : NoteRow, clock : @transport.Clock) -> Unit {
  let end = clock.sample_at_tick(@read.finish_tick(self.span))
  let deadline = if self.ratio == 1.0 {
    end
  } else {
    let start = clock.sample_at_tick(@read.start_tick(self.span))
    start + ((end - start).to_double() * self.ratio).round().to_int64()
  }
  self.deadline = deadline.max(self.earliest)
}

///|
fn CompiledPlayback::collect(
  self : CompiledPlayback,
  i : Int32,
  row : NoteRow,
) -> Unit {
  let q = @read.rows(self.run)
  let onset = row.onset
  onset.epoch = @read.source_epoch(q)
  onset.atom = @read.source_atom(q, i)
  onset.frame = @read.source_frame(q, i)
  onset.position = @read.source_start(q, i)
  onset.part_index = @read.occurrence(q)
  onset.repetition = @read.part_repetition(q)
  onset.count = @read.copy_bindings(q, i, onset.bindings)
  onset.sound = self.catalog.sound_at(@read.sound(q, i))
  onset.pitch = @read.pitch(q, i)
  let slot = onset.sound.slot
  let instrument_slot = match onset.sound.kind {
    Instrument => {
      row.pool = 1 + slot
      slot
    }
    Sample => {
      row.pool = 0
      -1
    }
  }
  let layout = self.pools[row.pool].layout
  let schema = layout.schema
  row.schema = schema
  let absent = @control.ControlValue::absent()
  let slot_count = @read.schema_slot_count(schema)
  for j in 0..<slot_count {
    row.values[j] = absent
  }
  @read.begin_controls(self.cursor, q, i, instrument_slot~)
  while @read.next_control(self.cursor) {
    let code = @read.control_key_code(self.cursor)
    let outer = @read.control_value(self.cursor)
    let slot = @read.schema_slot_of_encoded(schema, code)
    if slot >= 0 {
      row.values[slot] = @control.Control::apply_encoded(
        code,
        current=row.values[slot],
        outer~,
      )
    }
  }
  if row.values[control_index(Pan)].is_absent() {
    row.values[control_index(Pan)] = @read.default_pan(q, i)
  }
  if row.values[control_index(Begin)].is_absent() {
    row.values[control_index(Begin)] = @read.default_begin(q, i)
  }
  if row.values[control_index(End)].is_absent() {
    row.values[control_index(End)] = @read.default_end(q, i)
  }
  row.values[control_index(Note)] = @control.ControlValue(onset.pitch)
  if onset.sound.kind is Sample {
    row.values[control_index(SampleNumber)] = @control.ControlValue(
      slot.to_double(),
    )
  }
  // Under `.duck`, what turns the others down keeps its own level.
  let keys = if onset.sound.triggers_duck() {
    row.values[control_index(Duck)] = @control.ControlValue(0.0)
    layout.trigger_keys
  } else {
    layout.keys
  }
  @read.bind_follower(row.binding, q, i, keys, schema~)
}

///|
fn resolve_onset_control(
  row : NoteRow,
  key : @control.Control,
  default : @control.ControlValue,
) -> @control.ControlValue {
  if default.is_absent() {
    default
  } else {
    row.value(key).or_else(default)
  }
}

///|
fn PatternScheduler::dispatch(
  self : PatternScheduler,
  index : Int32,
  at : Int64,
) -> Unit {
  let c = self.compiled
  let row = c.rows[index]
  let { voices: pool, notes, layout, spec, .. } = c.pools[row.pool]
  let { takes_shape, .. } = spec
  let hold = if takes_shape {
    // One that never ends is a shape without a hold.
    let own = pool.default_value(Hold).unwrap_or(@moondsp.FOREVER)
    let seconds = row.value(Hold).unwrap_or(own)
    if seconds < @moondsp.FOREVER {
      @control.ControlValue(seconds)
    } else {
      @control.ControlValue::absent()
    }
  } else {
    row.value(Hold)
  }
  row.ratio = row.value(GateRatio).unwrap_or(1.0)
  if row.ratio == 0.0 && hold.is_absent() {
    @read.retire(row.binding)
    return
  }
  let held = if hold.is_absent() {
    0L
  } else {
    let hz = self.sample_rate.hz()
    let hold = hold.unwrap_or(0.0)
    let attack = row
      .value(Attack)
      .unwrap_or(pool.default_value(Attack).unwrap_or(0.0))
    if takes_shape {
      // A shape rounds each of its parts.
      at + physical_samples(attack, hz) + physical_samples(hold, hz)
    } else {
      at + physical_samples(attack + hold, hz)
    }
  }
  row.held = !hold.is_absent() && !takes_shape && pool_supports_hold(pool)
  row.earliest = if takes_shape { held } else { 0L }
  if row.held {
    row.deadline = held
    row.values[control_index(Decay)] = @control.ControlValue(0.0)
    row.values[control_index(Sustain)] = @control.ControlValue(1.0)
  } else {
    if row.ratio == 0.0 && !takes_shape {
      row.ratio = 1.0
    }
    row.retime(self.clock)
    // Without a level of its own to stay at, what falls goes on to 0.
    if !row.value(Decay).is_absent() &&
      row.value(Sustain).is_absent() &&
      pool.default_value(Sustain) is Some(1.0) {
      row.values[control_index(Sustain)] = @control.ControlValue(0.0)
    }
    // Without a hold, what is struck would sound in full, though the note has no length.
    if takes_shape && hold.is_absent() && row.deadline <= at {
      @read.retire(row.binding)
      return
    }
  }
  let cycles = row.value(LoopCycles)
  if !cycles.is_absent() {
    row.values[control_index(LoopCycles)] = @control.ControlValue(
      cycles.unwrap_or(0.0) *
      samples_per_cycle(self.bpm(), self.sample_rate.hz()),
    )
  }
  guard pool.note_on(row, value=NoteRow::value, follows=NoteRow::follows)
    is Started(handle) else {
    @read.retire(row.binding)
    self.rejected_notes += 1
    return
  }
  if row.into is Some(into) {
    pool.send_to(handle, into)
  }
  let previous = notes[handle.slot()]
  @read.retire(previous.binding)
  c.rows[index] = previous
  notes[handle.slot()] = row
  row.handle = handle
  row.gated = true
  row.observing = self.signal_observer is Some(_)
  if row.observing && @read.follower_work(row.binding) != 0 {
    row.cache_serials(layout.keys)
  }
  if row.onset.sound.triggers_duck() {
    self.mix.duck_envelope.trigger()
  }
  self.describe_playback(row, at)
  if c.observer is Some(report) && row.onset.epoch != 0L {
    report(at, row.onset)
  }
}

///|
/// Start the notes that are due at the next sample.
fn PatternScheduler::start_carried(self : PatternScheduler) -> Unit {
  let c = self.compiled
  for i in 0..<c.carried {
    self.dispatch(i, self.clock.sample())
  }
  c.carried = 0
}

///|
/// Record how the note starts. Every onset carries this, because its voice may
/// be observed after its dispatch.
fn PatternScheduler::describe_playback(
  self : PatternScheduler,
  row : NoteRow,
  at : Int64,
) -> Unit {
  let onset = row.onset
  onset.duration_samples = if row.deadline > at {
    row.deadline - at
  } else {
    0L
  }
  let defaults = self.compiled.pools[row.pool].layout.defaults
  onset.gain = resolve_onset_control(row, Gain, defaults.gain)
  onset.pan = resolve_onset_control(row, Pan, defaults.pan)
  match onset.sound.kind {
    Sample => {
      onset.slice_start = resolve_onset_control(row, Begin, defaults.begin)
      onset.slice_end = resolve_onset_control(row, End, defaults.end)
      let speed = resolve_onset_control(row, Speed, defaults.speed)
      onset.slice_rate = if speed.is_absent() {
        @control.ControlValue::absent()
      } else {
        @control.ControlValue(
          @moondsp.SamplePlayer::playback_rate(
            self.ctx.samples,
            id=onset.sound.slot,
            midi_pitch=onset.pitch,
            speed=speed.unwrap_or(1.0),
            loop_samples=row.value(LoopCycles).unwrap_or(0.0),
          ),
        )
      }
    }
    Instrument => {
      let absent = @control.ControlValue::absent()
      onset.slice_start = absent
      onset.slice_end = absent
      onset.slice_rate = absent
    }
  }
}

///|
fn PatternScheduler::push_pool_follows(
  self : PatternScheduler,
  pool : Pool,
) -> Unit {
  let c = self.compiled
  let { voices, notes, .. } = pool
  let live = c.live_feed
  let obs = c.obs_feed
  let sample = self.clock.sample()
  obs.report = self.signal_observer
  for row in notes {
    if @read.follower_work(row.binding) == 0 {
      continue
    }
    let sounding = match self.signal_observer {
      Some(_) if row.observing && row.onset.epoch > 0L =>
        if voices.voice_state(row.handle) is Idle {
          false
        } else {
          obs.row = row
          obs.sample = sample
          obs.material = @read.material_time(row.binding, c.bus, self.clock)
          voices.push_follows(row.handle, obs, value=ObservingFollowFeed::value)
        }
      _ => {
        live.binding = row.binding
        voices.push_follows(row.handle, live, value=LiveFollowFeed::value)
      }
    }
    if !sounding {
      @read.retire(row.binding)
    }
  }
  obs.report = None
}

///|
fn PatternScheduler::retire_idle_rows(self : PatternScheduler) -> Unit {
  for pool in self.compiled.pools {
    for row in pool.notes {
      if @read.follower_work(row.binding) == 0 {
        continue
      }
      if pool.voices.voice_state(row.handle) is Idle {
        @read.retire(row.binding)
      }
    }
  }
}

///|
fn PatternScheduler::next_deadline(
  self : PatternScheduler,
  at : Int64,
  stop : Int64,
) -> Int64 {
  let mut next = stop
  for pool in self.compiled.pools {
    for row in pool.notes {
      if !row.gated {
        continue
      }
      if row.deadline <= at {
        ignore(pool.voices.note_off(row.handle))
        row.gated = false
      } else {
        next = next.min(row.deadline)
      }
    }
  }
  next
}

///|
/// Both renderers sample changing controls at fixed frame boundaries,
/// independent of the caller's buffer sizes. Zero means due now.
fn control_offset(sample : Int64, block_size : Int32) -> Int32 {
  let phase = (sample % block_size.to_int64()).to_int()
  if phase == 0 {
    0
  } else {
    block_size - phase
  }
}

///|
fn PatternScheduler::render_compiled(
  self : PatternScheduler,
  frames : Int32,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
) -> @transport.ClockStatus {
  let update = control_offset(self.clock.sample(), self.ctx.block_size)
  let first = if update == 0 { frames } else { frames.min(update) }
  let result = self.render_window(0, first, update == 0, output, reverb, delay)
  if result is Exhausted || first == frames {
    return result
  }
  self.render_window(first, frames - first, true, output, reverb, delay)
}

///|
fn PatternScheduler::render_window(
  self : PatternScheduler,
  offset : Int32,
  frames : Int32,
  update_controls : Bool,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
) -> @transport.ClockStatus {
  let c = self.compiled
  let begin = self.clock.sample()
  let end = begin + frames.to_int64()
  // process has bounded the nonempty interval by the admitted block.
  let window = if frames == self.ctx.block_size {
    self.block_frames
  } else {
    try! @transport.BlockFrames(frames)
  }
  if @read.begin_window(c.run, up_to=window) is Exhausted {
    return Exhausted
  }
  ignore(self.next_deadline(begin, end))
  if update_controls {
    for pool in c.pools {
      self.push_pool_follows(pool)
    }
    // The places go to what is read in a line until the next update. A step that falls
    // due before the one after that has to be over by then.
    let ahead = self.clock.block_ticks(self.block_frames) * 2L
    self.mix.places.follow(c.place_reader, c.cursor, c.run, ahead)
  }
  self.start_carried()
  let mut count = 0
  while @read.next_entry(c.run) {
    self.mix.places.play(@read.occurrence(@read.rows(c.run)))
    for i in 0..<@read.row_count(@read.rows(c.run)) {
      if !@read.is_onset(@read.rows(c.run), i) {
        continue
      }
      let row = c.rows[count]
      if @read.project_span(@read.rows(c.run), i, row.span) is Exhausted {
        return Exhausted
      }
      c.collect(i, row)
      row.into = self.mix.places.input(@read.place(@read.rows(c.run), i))
      let mut j = count
      while j > 0 &&
            @read.start_tick(c.rows[j - 1].span) > @read.start_tick(row.span) {
        c.rows[j] = c.rows[j - 1]
        j -= 1
      }
      c.rows[j] = row
      count += 1
    }
  }
  let mut cursor = begin
  for i in 0..<=count {
    let stop = if i == count {
      end
    } else {
      self.clock.sample_at_tick(@read.start_tick(c.rows[i].span))
    }
    while cursor < stop {
      let next = self.next_deadline(cursor, stop)
      self.mix.render_pools_slice(
        c.pools,
        offset + (cursor - begin).to_int(),
        (next - cursor).to_int(),
        output,
        reverb,
        delay,
      )
      cursor = next
    }
    ignore(self.next_deadline(cursor, stop))
    if stop == end {
      for j in i..<count {
        c.rows.swap(j, j - i)
      }
      c.carried = count - i
      break
    }
    self.dispatch(i, stop)
  }
  self.retire_idle_rows()
  let status = self.clock.advance(frames.reinterpret_as_uint())
  if c.stop >= 0L && self.clock.tick() >= c.stop {
    @session.detach(c.session)
  }
  status
}
