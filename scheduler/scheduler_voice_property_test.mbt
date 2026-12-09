///|
priv struct SchedulerGen {
  mut state : UInt32
}

///|
fn SchedulerGen::SchedulerGen(seed : Int32) -> SchedulerGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn SchedulerGen::next(self : SchedulerGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn SchedulerGen::between(
  self : SchedulerGen,
  low : Double,
  high : Double,
) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
/// The notes `kept` keeps, as a stack under "scope-root": those of group 0
/// directly, those of groups 1 and 2 in a nested stack each; silence when it
/// keeps none. Note `i`, of group `groups[i]`, plays pitch 60 + `i`.
fn scope_doc(
  groups : Array[Int32],
  kept : (Int32) -> Bool,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  let note = (i : Int32) => {
    note_doc(pid("scope-note-\{i}"), 60.0 + i.to_double())
  }
  let docs = [ for i, group in groups if group == 0 && kept(i) => note(i) ]
  for group in 1..<3 {
    let members = [
      for i, owner in groups if owner == group && kept(i) => note(i)
    ]
    if members.length() > 0 {
      docs.push(
        @pattern.PatternDoc::stack(id=pid("scope-group-\{group}"), docs=members),
      )
    }
  }
  if docs.length() == 0 {
    @pattern.PatternDoc::silence(id=pid("scope-root"))
  } else {
    @pattern.PatternDoc::stack(id=pid("scope-root"), docs~)
  }
}

///|
/// A scheduler over two test pools, the pools, their ids, and the
/// `VoicePools` it was made from.
priv struct ScopeFixture {
  sched : @scheduler.PatternScheduler
  pools : Array[@moondsp.VoicePool]
  ids : Array[@scheduler.PoolId]
  voice_pools : @scheduler.VoicePools
}

///|
/// A scope fixture routing note `i` to pool `instruments[i]`.
fn scope_scheduler(instruments : Array[Int32]) -> ScopeFixture raise {
  let (first, _, ctx) = make_test_pool()
  let (second, _, _) = make_test_pool()
  let pools = [first, second]
  let voice_pools = @scheduler.VoicePools::VoicePools()
  let ids = pools.map(pool => voice_pools.add(pool))
  let sched = @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools=voice_pools,
    route=sound => {
      if sound is Note(_, pitch~) {
        ids[instruments[(pitch - 60.0).to_int()]]
      } else {
        ids[0]
      }
    },
  )
  { sched, pools, ids, voice_pools, }
}

///|
/// One to four sounding notes, some grouped in nested stacks, each on one of
/// two instruments; then Kill, or a Retune muting one instrument's gain,
/// applied to the voices of the root, a group, or a note. Kill detaches the
/// notes under that node and silences their voices at once; Retune changes
/// the voices of those notes on its instrument and detaches nothing. The
/// counts say so, and the scheduler then sounds exactly as one that never
/// played the selected notes.
fn effect_acts_on_its_scope(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let count = 1 + gen.next(4)
  let instruments = Array::makei(count, _ => gen.next(2))
  let groups = Array::makei(count, _ => gen.next(3))
  let scope = gen.next(3 + count)
  let node = match scope {
    0 => pid("scope-root")
    1 | 2 => pid("scope-group-\{scope}")
    _ => pid("scope-note-\{scope - 3}")
  }
  let retuned = if gen.next(2) == 0 { None } else { Some(gen.next(2)) }
  let selected = (i : Int32) => {
    (
      scope == 0 ||
      ((scope == 1 || scope == 2) && groups[i] == scope) ||
      scope == 3 + i
    ) &&
    (retuned is None || retuned == Some(instruments[i]))
  }
  let chosen = for i in 0..<count; total = 0 {
    continue total + (if selected(i) { 1 } else { 0 })
  } nobreak {
    total
  }
  let { sched, pools, ids, .. } = scope_scheduler(instruments)
  let { sched: reference, pools: reference_pools, .. } = scope_scheduler(
    instruments,
  )
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      scope_doc(groups, _ => true).lower().looping().unwrap(),
    ),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      scope_doc(groups, i => !selected(i)).lower().looping().unwrap(),
    ),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  let expected_left = @moondsp.AudioBuffer::filled(128)
  let expected_right = @moondsp.AudioBuffer::filled(128)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  let effect : @scheduler.ActiveVoiceEffect = match retuned {
    None => Kill
    Some(instrument) => {
      let batch = @scheduler.VoiceControlBatch(pool=ids[instrument], 1)
      batch.push(pools[instrument].slot(Gain).unwrap(), 0.0)
      Retune(batch)
    }
  }
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  guard sched.apply_pattern_voice_effect(
      @scheduler.PatternVoiceScope::node(node),
      effect,
      outcome,
    )
    is None else {
    return false
  }
  let counted = match retuned {
    None =>
      outcome.detached_note_count == chosen &&
      outcome.retuned_voice_count == 0 &&
      sched.active_note_count() == count - chosen &&
      pools[0].active_voice_count() == reference_pools[0].active_voice_count() &&
      pools[1].active_voice_count() == reference_pools[1].active_voice_count()
    Some(_) =>
      outcome.retuned_voice_count == chosen &&
      outcome.detached_note_count == 0 &&
      sched.active_note_count() == count
  }
  guard counted else { return false }
  for _ in 0..<2 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
    assert_true(
      reference.render_block(
        output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
      )
      is None,
    )
    for i in 0..<128 {
      guard left.get(i) == expected_left.get(i) &&
        right.get(i) == expected_right.get(i) else {
        return false
      }
    }
  }
  true
}

///|
test "prop: Kill and Retune act on exactly the voices their scope selects, Retune only on its instrument" {
  @qc.quick_check_fn(
    seed => effect_acts_on_its_scope(seed) catch { _ => false },
    max_success=100,
  )
}

///|
/// One to four notes sounding on two pools, then a Retune muting the gain of
/// every voice under the root on a pool of another `VoicePools`, or on one
/// added after construction: it applies with both counts at zero, and the
/// scheduler sounds exactly as one that never received it.
fn foreign_retune_changes_no_voice(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let count = 1 + gen.next(4)
  let instruments = Array::makei(count, _ => gen.next(2))
  let { sched, voice_pools, .. } = scope_scheduler(instruments)
  let { sched: reference, .. } = scope_scheduler(instruments)
  let doc = scope_doc(Array::make(count, 0), _ => true).lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.looping().unwrap()),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  let expected_left = @moondsp.AudioBuffer::filled(128)
  let expected_right = @moondsp.AudioBuffer::filled(128)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  let (pool, _, _) = make_test_pool()
  let target = if gen.next(2) == 0 {
    let foreign = @scheduler.VoicePools::VoicePools()
    for _ in 0..<gen.next(2) {
      let (filler, _, _) = make_test_pool()
      ignore(foreign.add(filler))
    }
    foreign.add(pool)
  } else {
    voice_pools.add(pool)
  }
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let batch = @scheduler.VoiceControlBatch(pool=target, 1)
  batch.push(pool.slot(Gain).unwrap(), 0.0)
  guard sched.apply_pattern_voice_effect(
      @scheduler.PatternVoiceScope::node(pid("scope-root")),
      Retune(batch),
      outcome,
    )
    is None &&
    outcome.retuned_voice_count == 0 &&
    outcome.detached_note_count == 0 &&
    sched.active_note_count() == count else {
    return false
  }
  for _ in 0..<2 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
    assert_true(
      reference.render_block(
        output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
      )
      is None,
    )
    for i in 0..<128 {
      guard left.get(i) == expected_left.get(i) &&
        right.get(i) == expected_right.get(i) else {
        return false
      }
    }
  }
  true
}

///|
test "prop: a Retune naming a pool the scheduler does not play changes no voice" {
  @qc.quick_check_fn(
    seed => foreign_retune_changes_no_voice(seed) catch { _ => false },
    max_success=100,
  )
}

///|
/// A note with a random pan, either end included, and a random room, played
/// beside the same note with neither, while every output starts with
/// leftover audio. Each block the note's dry channels are the centred
/// note's at the pan's equal-power gains over the centre's, and its send
/// channels are the dry ones times the room.
fn pan_and_room_reach_the_voice(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let pan = match gen.next(4) {
    0 => -1.0
    1 => 1.0
    _ => gen.between(-1.0, 1.0)
  }
  let room = match gen.next(4) {
    0 => 0.0
    1 => 1.0
    _ => gen.between(0.0, 1.0)
  }
  let note = @pattern.ControlMap::single(Note, gen.between(48.0, 72.0))
  let (_, sched, left, right) = make_test_sched()
  let (_, centred, centre_left, centre_right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      @pattern.PatternDoc::pure(
        id=pid("panned"),
        value=played(note.set(Pan, pan).set(Room, room)),
      )
      .lower()
      .looping()
      .unwrap(),
    ),
  )
  centred.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      @pattern.PatternDoc::pure(id=pid("centred"), value=played(note))
      .lower()
      .looping()
      .unwrap(),
    ),
  )
  let send_left = @moondsp.AudioBuffer::filled(128)
  let send_right = @moondsp.AudioBuffer::filled(128)
  let position = @moondsp.PanPosition::PanPosition(pan)
  let centre = @moondsp.PanPosition::PanPosition(0.0)
  let left_scale = @moondsp.pan_left_gain(position) /
    @moondsp.pan_left_gain(centre)
  let right_scale = @moondsp.pan_right_gain(position) /
    @moondsp.pan_right_gain(centre)
  // The centred reference already rounded once at a different pan gain.
  let close = (got : Float, wanted : Float) => {
    (got - wanted).abs() <= 2.4e-7 * wanted.abs()
  }
  for _ in 0..<3 {
    for buffer in [left, right, send_left, send_right] {
      buffer.fill(Float::from_double(gen.between(-1.0, 1.0)))
    }
    assert_true(
      sched.render_block(
        output=@moondsp.StereoBuffer(left~, right~),
        reverb_send=@moondsp.StereoBuffer(left=send_left, right=send_right),
      )
      is None,
    )
    assert_true(
      centred.render_block(
        output=@moondsp.StereoBuffer(left=centre_left, right=centre_right),
      )
      is None,
    )
    guard centre_left.any(sample => sample != 0.0) else { return false }
    for i in 0..<128 {
      let dry_left = centre_left.get(i) * left_scale
      let dry_right = centre_right.get(i) * right_scale
      guard close(left.get(i), dry_left) &&
        close(right.get(i), dry_right) &&
        send_left.get(i) == left.get(i) * Float::from_double(room) &&
        send_right.get(i) == right.get(i) * Float::from_double(room) else {
        return false
      }
    }
  }
  true
}

///|
test "prop: a note's pan and room reach its voice, dry at the pan's gains and sent at room times dry" {
  @qc.quick_check_fn(
    seed => pan_and_room_reach_the_voice(seed) catch { _ => false },
    max_success=100,
  )
}

///|
/// A pool of one instrument playing a constant `level` while its gate is on.
fn level_pool(
  level : Double,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool raise {
  let graph = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("level", @moondsp.DspNode::constant(level)),
    ("tone", @moondsp.DspNode::mul("level", "osc")),
    (
      "env",
      @moondsp.DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.01),
    ),
    (
      "amp",
      @moondsp.DspNode::envelope_gain(input="tone", envelope="env", amount=1.0),
    ),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(graph), [
      @moondsp.ControlBinding::graph(
        key=@moondsp.Control::Note,
        node="osc",
        param=@moondsp.GraphParam::Frequency,
        unit=MidiToHz,
      ),
      @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
      @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
      @moondsp.VoiceParam::Send.binding(@moondsp.Control::Room),
      @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
    ]),
    ctx,
    max_voices=1,
  )
}

///|
/// Two instruments at levels up to the largest Float, each playing one
/// note with the same room: each block the scheduler's dry and send are
/// the sums of what each plays alone, 0 where a sum overflows.
fn scheduler_replaces_overflow(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let levels = [0.5, -0.5, 2.8e38, -2.8e38, 3.4028234663852886e38]
  let chosen = [
    levels[gen.next(levels.length())],
    levels[gen.next(levels.length())],
  ]
  let room = if gen.next(2) == 0 { 1.0 } else { gen.between(0.0, 1.0) }
  let note = (pitch : Double) => {
    @pattern.PatternDoc::pure(
      id=pid("level-\{pitch}"),
      value=played(@pattern.ControlMap::single(Note, pitch).set(Room, room)),
    )
  }
  let pools = @scheduler.VoicePools::VoicePools()
  let low = pools.add(level_pool(chosen[0], ctx))
  let high = pools.add(level_pool(chosen[1], ctx))
  let both = @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=sound => if sound is Note(_, pitch=60.0) { low } else { high },
  )
  both.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      @pattern.PatternDoc::stack(id=pid("levels"), docs=[note(60.0), note(61.0)])
      .lower()
      .looping()
      .unwrap(),
    ),
  )
  let alone = [60.0, 61.0].mapi((index, pitch) => {
    let sched = scheduler_on(level_pool(chosen[index], ctx), ctx)
    sched.queue_playback_snapshot(
      @scheduler.PlaybackSnapshot::pattern(
        note(pitch).lower().looping().unwrap(),
      ),
    )
    sched
  })
  let buffers = () => Array::makei(4, _ => @moondsp.AudioBuffer::filled(128))
  let got = buffers()
  let parts = [buffers(), buffers()]
  let clean = (value : Float) => {
    if @moondsp.is_finite(value.to_double()) {
      value
    } else {
      0.0
    }
  }
  for _ in 0..<3 {
    assert_true(
      both.render_block(
        output=@moondsp.StereoBuffer(left=got[0], right=got[1]),
        reverb_send=@moondsp.StereoBuffer(left=got[2], right=got[3]),
      )
      is None,
    )
    for index, sched in alone {
      let part = parts[index]
      assert_true(
        sched.render_block(
          output=@moondsp.StereoBuffer(left=part[0], right=part[1]),
          reverb_send=@moondsp.StereoBuffer(left=part[2], right=part[3]),
        )
        is None,
      )
    }
    for channel in 0..<4 {
      for i in 0..<128 {
        let wanted = clean(parts[0][channel].get(i) + parts[1][channel].get(i))
        guard got[channel].get(i) == wanted else { return false }
      }
    }
  }
  true
}

///|
test "prop: a scheduler plays its instruments' sum, 0 where the sum overflows" {
  @qc.quick_check_fn(
    seed => scheduler_replaces_overflow(seed) catch { _ => false },
    max_success=100,
  )
}
