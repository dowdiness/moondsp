///|
// A constant through a zero-release envelope makes scheduling audible as exact
// nonzero sample ranges, independently of oscillator phase.
fn transport_fixture(
  sample_rate~ : Double = 48000.0,
) -> (
  @scheduler.OfflineRenderer,
  @moondsp.VoicePool[@control.Control],
  @moondsp.StereoBuffer,
) raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=128,
  )
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let env = p.adsr(
      attack=p.bind(Attack),
      decay=p.bind(Decay),
      sustain=p.bind(Sustain),
      release=p.bind(Release),
      gate=p.gate(Gate),
    )
    p.constant(1.0).shaped_by(env, level=1.0)
  })
  let pool = @moondsp.VoicePool(
    patch,
    ctx,
    max_voices=4,
    gate_key=Gate,
    mix=@moondsp.VoiceMixKeys(pan=Pan),
  )
  (scheduler_on(pool, ctx), pool, ctx.make_stereo_buffer())
}

///|
fn transport_content(
  name : String,
  control : @pattern.ControlMap,
  duration : @time.Rational,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, Unit] raise {
  @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("transport:\{name}:value"),
    value=played(control),
  )
  .slow(
    id=@identity.PatternNodeId::from_string("transport:\{name}"),
    factor=try! TimeScale(duration),
  )
  .lower()
}

///|
/// One note from `begin` to `end_` that plays once; `physical` adds a second
/// note over the same span whose controls give it a physical gate.
fn single_span(
  begin : @time.Rational,
  end_ : @time.Rational,
  control~ : @pattern.ControlMap = @pattern.ControlMap::empty(),
  physical? : @pattern.ControlMap,
  section_length? : @time.Rational,
) -> @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] raise {
  let duration = end_ - begin
  let layers = [
    @song.SectionLayer(
      id=@identity.SectionLayerId::from_string("transport:note"),
      content=transport_content("note", control, duration),
    ),
  ]
  if physical is Some(physical) {
    layers.push(
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("transport:physical"),
        content=transport_content("physical", physical, duration),
      ),
    )
  }
  let section = @song.Section(
    id=@identity.SectionId::from_string("transport:section"),
    length_cycles=section_length.unwrap_or(duration),
    layers~,
  )
  @song.Song(parts=[
    @song.SongPart::at(
      id=@identity.OccurrenceId::from_string("transport:once"),
      start=begin,
      section~,
    ),
  ])
}

///|
test "audio starts and releases at exact samples within a block" {
  let (sched, _, output) = transport_fixture()
  let left = output.left()
  let pat = single_span(
    @time.Rational(17L, 96000L),
    @time.Rational(73L, 96000L),
  )
  sched.replace(pat)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  for i in 0..<128 {
    assert_eq(left.get(i) > 0.0, i >= 17 && i < 73)
  }
  assert_eq(sched.active_note_count(), 0)
}

///|
test "repeating a song keeps its opening rest on every pass" {
  // Each cycle lasts 256 frames. A third of a cycle of silence followed
  // by a half-cycle note puts the third attack exactly on a block boundary.
  let (renderer, _, output) = transport_fixture(sample_rate=128.0)
  let song = single_span(@time.Rational(1L, 3L), @time.Rational(5L, 6L))
  renderer.play(song.repeat())
  let attacks = [86, 299, 512, 726]
  for block in 0..<6 {
    assert_true(renderer.render(output=output.mut_view()) is Completed)
    for frame in 0..<128 {
      let sample = block * 128 + frame
      let sounding = attacks.any(at => at <= sample && sample < at + 128)
      assert_eq(output.left().get(frame) > 0.0, sounding)
    }
  }
  assert_eq(renderer.sample_counter(), 768L)
  assert_true(renderer.song_end() is Ahead)
}

///|
fn ceil_div(a : Int64, b : Int64) -> Int64 {
  (a + b - 1L) / b
}

///|
test "a note sounds once, from the first sample at or after its onset, across blocks and a tempo edit" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32)) => {
    let (den, num, milli) = values
    let den = (den % 749251U).to_uint64().reinterpret_as_int64() + 750L
    let num = num.to_uint64().reinterpret_as_int64() % (den / 750L)
    let milli = (milli % 180001U).to_uint64().reinterpret_as_int64() + 60000L
    let scale = 11520000000L
    let first = 128L * 120000L
    let expected = if num * scale < first * den {
      ceil_div(num * scale, den * 120000L)
    } else {
      128L + ceil_div(num * scale - first * den, den * milli)
    }
    let (sched, _, output) = transport_fixture()
    let left = output.left()
    let onset = @time.Rational(num, den)
    sched.replace(single_span(onset, onset + @time.Rational::from_int(1)))
    let mut sounded = None
    for block in 0..<10 {
      assert_true(sched.render(output=output.mut_view()) is Completed)
      if block == 0 {
        sched.set_tempo(@transport.Tempo(milli.to_double() / 1000.0))
      }
      for i in 0..<128 {
        if sounded is None && left.get(i) > 0.0 {
          sounded = Some(block.to_int64() * 128L + i.to_int64())
        }
      }
    }
    assert_eq(sounded, Some(expected))
    assert_eq(sched.active_note_count(), 1)
    true
  })
}

///|
test "tempo follows remaining musical duration and preserves physical deadlines" {
  // At 128 Hz a block is one second: both notes initially end at 12 seconds.
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  // The second note's hold gives it a physical gate of twelve seconds.
  let pat = single_span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(6),
    physical=@pattern.ControlMap::empty().set(Hold, 12.0),
  )
  sched.replace(pat)
  for _ in 0..<10 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  let before = sched.cycle_position()
  sched.set_tempo(@transport.Tempo(60.0))
  assert_true(sched.cycle_position() == before)
  assert_eq(sched.sample_at(@time.Rational::from_int(6)), 1792L)
  for _ in 0..<2 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(sched.active_note_count(), 0)
  // Released notes cannot be resurrected by slowing again.
  sched.set_tempo(@transport.Tempo(30.0))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(sched.active_note_count(), 0)
  for i in 0..<128 {
    assert_eq(left.get(i), 0.0)
  }
}

///|
test "physical envelope lasts thirteen seconds across a tempo change" {
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  let control = @pattern.ControlMap::empty()
    .set(Attack, 2.0)
    .set(Hold, 3.0)
    .set(Release, 8.0)
  // Half a cycle at 120 BPM lasts one second.
  let song = single_span(
    @time.Rational::from_int(0),
    @time.Rational(1L, 2L),
    control=control.set(Pan, -1.0),
  )
  // Levels at each second: attack reaches its peak at 2s, hold ends at 5s,
  // and release reaches silence at 13s. The section itself ends at 1s.
  let levels = [
    0.5, 1.0, 1.0, 1.0, 1.0, 0.875, 0.75, 0.625, 0.5, 0.375, 0.25, 0.125, 0.0, 0.0,
  ]
  sched.replace(song)
  for second in 0..<14 {
    if second == 3 {
      sched.set_tempo(@transport.Tempo(240.0))
    }
    assert_true(sched.render(output=output.mut_view()) is Completed)
    assert_eq(sched.active_note_count(), if second < 4 { 1 } else { 0 })
    assert_true((left.get(127).to_double() - levels[second]).abs() < 0.000001)
  }
}

///|
test "zero hold finishes immediately and a negative hold rejects the note" {
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  sched.replace(
    single_span(
      @time.Rational::from_int(0),
      @time.Rational::from_int(1),
      control=@pattern.ControlMap::empty().set(Hold, 0.0),
    ),
  )
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(left.get(0), 0.0)
  assert_eq(sched.active_note_count(), 0)
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  sched.replace(
    single_span(
      @time.Rational::from_int(0),
      @time.Rational::from_int(1),
      control=@pattern.ControlMap::empty().set(Attack, 2.0).set(Hold, -1.0),
    ),
  )
  assert_true(sched.render(output=output.mut_view()) is Completed)
  // A hold outside its domain rejects the note: nothing sounds.
  assert_eq(sched.active_note_count(), 0)
  assert_eq(left.get(127), 0.0)
}

///|
test "without hold the event end releases an unfinished attack" {
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  let song = single_span(
    @time.Rational::from_int(0),
    @time.Rational(1L, 4L),
    control=@pattern.ControlMap::empty().set(Attack, 2.0).set(Release, 1.0),
  )
  // A quarter cycle at 120 BPM: the gate closes after half a second, during
  // the attack.
  sched.replace(song)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(left.get(63) > 0.0)
  assert_true(left.get(127) < left.get(63))
}

///|
test "a block's query window is its span at the fastest tempo" {
  // 128 frames / 48000 Hz * 1000 beats/min / 60 / 4 beats per cycle = 1/90 cycle.
  let window = @scheduler.max_query_window_for(
    sample_rate=@transport.SampleRate(48000.0),
    frames=@transport.BlockFrames(128),
  )
  assert_true(window.span() == @time.Rational(1L, 90L))
}

///|
test "prop: a scheduler refuses exactly the sample rates and block sizes the transport cannot count" {
  @qc.quick_check_fn_error((values : (UInt32, Bool, UInt32)) => {
    let (whole, half, size) = values
    let hz = (whole % 800000U).to_double() +
      1.0 +
      (if half { 0.5 } else { 0.0 })
    let size = (size % 70000U).reinterpret_as_int()
    let ctx = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(hz),
      block_size=size,
    )
    let expected = if half || hz > 384000.0 {
      Some(@scheduler.UnsupportedSampleRate)
    } else if size < 1 || size > 65536 {
      Some(@scheduler.UnsupportedBlockSize)
    } else {
      None
    }
    let tempo = tempo(120.0)
    let made : Result[@scheduler.OfflineRenderer, @scheduler.SetupError] = Ok(
      @scheduler.OfflineRenderer::OfflineRenderer(
        tempo~,
        ctx~,
        pools=@scheduler.VoicePools::VoicePools(),
        route=_ => abort("no sound plays"),
      ),
    ) catch {
      error => Err(error)
    }
    match made {
      Ok(_) => assert_eq(expected, None)
      Err(error) => assert_eq(Some(error), expected)
    }
    true
  })
}

///|
test "a refused offline restart preserves tempo, transport and active notes" {
  // Tracked material records each onset's pitch, so the test can tell which
  // material plays. Each plays one onset per cycle.
  fn snapshot(
    name : String,
    note : Double,
  ) -> @scheduler.PlaybackSnapshot raise {
    let epoch = @identity.SourceEpoch::SourceEpoch(1L)
    @scheduler.PlaybackSnapshot(
      @pattern.PatternDoc::atom(
        id=@identity.PatternNodeId::from_string(name),
        source_atom=@identity.SourceAtomId::SourceAtomId(epoch, note.to_int64()),
        value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=note)),
      ).lower_tracked(),
    )
  }
  let (second, _, output) = transport_fixture(sample_rate=128.0)
  let left = output.left()
  let observer = RecordingObserver::attached(second)
  second.replace(snapshot("old", 60.0))
  assert_true(second.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(observer.onsets.map(onset => onset.1), [Some(60.0)])
  let before = second.cycle_position()
  let next = snapshot("new", 80.0)
  let tempo = @transport.Tempo(60.0)
  assert_true(
    (Ok(
      second.play(
        single_span(
          @time.Rational::from_int(0),
          @time.Rational(2000000000L, 1L),
        ),
        tempo~,
      ),
    ) catch {
      e => Err(e)
    })
    is Err(@scheduler.FitError::SongEndOutOfRange),
  )
  assert_eq(second.bpm(), 120.0)
  assert_true(second.cycle_position() == before)
  assert_eq(second.active_note_count(), 1)
  // The refused material is not staged: nothing waits for a boundary, and
  // the old material keeps playing with no new onset.
  assert_true(second.render(output=output.mut_view()) is Completed)
  assert_true(left.get(0) > 0.0)
  @debug.assert_eq(observer.onsets.length(), 1)
  second.play(next, tempo~)
  assert_eq(second.bpm(), 60.0)
  assert_eq(second.sample_counter(), 0L)
  assert_true(second.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(observer.onsets.map(onset => onset.1), [
    Some(60.0),
    Some(80.0),
  ])
}

///|
/// One occurrence `id`, at 0, of a section played at `rate`, `length`
/// cycles long.
fn rated_song(
  id : String,
  rate : Int64,
  length~ : Int64 = 4L,
) -> @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] raise {
  let section = @song.Section(
    id=@identity.SectionId::from_string("rated"),
    length_cycles=@time.Rational(length, 1L),
    rate=try! TimeScale(@time.Rational(rate, 1L)),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("main"),
        content=@pattern.PatternDoc::pure(
          id=@identity.PatternNodeId::from_string("rated"),
          value=played(@pattern.ControlMap::empty()),
        ).lower(),
      ),
    ],
  )
  @song.Song(parts=[
    @song.SongPart::at(
      id=@identity.OccurrenceId::from_string(id),
      start=@time.Rational::from_int(0),
      section~,
    ),
  ])
}

///|
test "a section's rate is content, its occurrences are arrangement" {
  let (sched, _, output) = transport_fixture()
  let tempo = @transport.Tempo(120.0)
  sched.replace(rated_song("a", 1L), tempo~)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  // Playing the section twice as fast continues.
  sched.replace(rated_song("a", 2L), tempo~)
  // Another length, or another occurrence, is another arrangement.
  let longer = rated_song("a", 2L, length=5L)
  assert_true(
    (Ok(sched.replace(longer, tempo~)) catch { e => Err(e) })
    is Err(@scheduler.OfflineEditError::ArrangementChanged),
  )
  let other = rated_song("b", 2L)
  assert_true(
    (Ok(sched.replace(other, tempo~)) catch { e => Err(e) })
    is Err(@scheduler.OfflineEditError::ArrangementChanged),
  )
  sched.check_fits(rated_song("b", 2L), tempo)
}

///|
test "the scheduler reports reaching the accepted song's finite end" {
  let (sched, _, output) = transport_fixture(sample_rate=128.0)
  // Half a cycle at 120 BPM is one second, one block at 128 Hz.
  let song = single_span(@time.Rational::from_int(0), @time.Rational(1L, 2L))
  sched.replace(song)
  assert_true(sched.song_end() is Ahead)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  guard sched.song_end() is Reached(sample, position) else {
    fail("expected the end to be reached")
  }
  assert_eq(sample, 128L)
  assert_eq(position, @time.Rational(1L, 2L))
  sched.reset_transport()
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(sched.song_end() is Ahead)
  // A pattern has no finite end.
  sched.replace(
    @pattern.PatternDoc::pure(
      id=@identity.PatternNodeId::from_string("end:pattern"),
      value=played(@pattern.ControlMap::empty()),
    ).lower(),
  )
  assert_true(sched.song_end() is Ahead)
}

///|
test "fit is checked from the snapshot: repetition and finite end" {
  let (sched, _, _) = transport_fixture()
  let tempo = @transport.Tempo(120.0)
  let fast = @transport.Tempo(1000.0)
  // A 1/750-cycle repetition is one block at 120 BPM and less at 1000.
  let section = @song.Section(
    id=@identity.SectionId::from_string("fit"),
    length_cycles=@time.Rational(1L, 750L),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("main"),
        content=@pattern.PatternDoc::pure(
          id=@identity.PatternNodeId::from_string("fit"),
          value=played(@pattern.ControlMap::empty()),
        ).lower(),
      ),
    ],
  )
  let repeating = @song.Song(parts=[
    @song.SongPart(id=@identity.OccurrenceId::from_string("fit"), section~),
  ]).repeat()
  sched.check_fits(repeating, tempo)
  assert_true(
    (Ok(sched.check_fits(repeating, fast)) catch { e => Err(e) })
    is Err(RepeatShorterThanBlock),
  )
  sched.replace(repeating)
  assert_true(
    (Ok(sched.set_tempo(fast)) catch { e => Err(e) })
    is Err(RepeatShorterThanBlock),
  )
  assert_eq(sched.bpm(), 120.0)
}

///|
test "a block that fails to render is silent and leaves no note sounding" {
  let reached = [false, false]
  @qc.quick_check_fn_error((cycles : UInt32) => {
    let (sched, _, output) = transport_fixture()
    let left = output.left()
    let right = output.right()
    let reverb_send = @moondsp.StereoBuffer::filled(128, init=1.0)
    let send_left = reverb_send.left()
    let send_right = reverb_send.right()
    let end_ = (cycles % 2000000000U).to_uint64().reinterpret_as_int64() + 1L
    sched.replace(
      // The arrangement fits, but this voice may sustain beyond the clock.
      single_span(
        @time.Rational::from_int(0),
        @time.Rational(end_, 1L),
        section_length=@time.Rational::from_int(1),
      ),
    )
    match
      sched.render(output=output.mut_view(), reverb_send=reverb_send.mut_view()) {
      Exhausted => {
        reached[0] = true
        for buffer in [left, right, send_left, send_right] {
          for i in 0..<128 {
            assert_eq(buffer.get(i), 0.0)
          }
        }
        assert_eq(sched.active_note_count(), 0)
        ignore(sched.render(output=output.mut_view()))
        for i in 0..<128 {
          assert_eq(left.get(i), 0.0)
        }
      }
      Completed => {
        reached[1] = true
        assert_true(left.get(0) > 0.0)
        assert_eq(sched.active_note_count(), 1)
      }
    }
    true
  })
  assert_eq(reached, [true, true])
}

///|
test "a song reaches its end at the sample its end converts to, across tempo changes" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, Array[UInt32])) => {
    let (num, den, tempos) = values
    let (sched, _, output) = transport_fixture(sample_rate=128.0)
    let end_ = @time.Rational(
      (num % 64U).to_uint64().reinterpret_as_int64() + 1L,
      (den % 4U).to_uint64().reinterpret_as_int64() + 1L,
    )
    sched.replace(single_span(@time.Rational::from_int(0), end_))
    let mut reached = false
    for step = 0; !reached; step = step + 1 {
      let bpm = if tempos.is_empty() {
        120.0
      } else {
        (60U + tempos[step % tempos.length()] % 941U)
        .reinterpret_as_int()
        .to_double()
      }
      sched.set_tempo(@transport.Tempo(bpm))
      let expected = sched.sample_at(end_)
      assert_true(sched.render(output=output.mut_view()) is Completed)
      reached = sched.sample_counter() >= expected
      match sched.song_end() {
        Reached(sample, position) =>
          assert_true(reached && sample == expected && position == end_)
        Ahead => assert_true(!reached)
      }
    }
    true
  })
}

///|
test "offline query failure never publishes a prefix of the block" {
  let (renderer, _, output) = transport_fixture()
  let epoch = @identity.SourceEpoch(1L)
  fn note(
    name : String,
    serial : Int64,
  ) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    @pattern.PatternDoc::atom(
      id=bus_id(name),
      value=played(@pattern.ControlMap::single(Note, 60.0)),
      source_atom=@identity.SourceAtomId(epoch, serial),
    )
  }
  // The loop period fits. Mapping the first block end (1/750) does not.
  let large = @pattern.TimeScale(
    @time.Rational(9223372036854775806L, 9223372036854775807L),
  )
  let first = note("first", 1L)
  let doc = @pattern.PatternDoc::stack(id=bus_id("layers"), docs=[
    first,
    note("late", 2L).fast(id=bus_id("rate"), factor=large),
  ])
  let mut hits = 0
  renderer.observe_onsets(Some((_, _) => hits += 1))
  renderer.replace(doc.lower_tracked())
  let result = Ok(renderer.render(output=output.mut_view())) catch {
    e => Err(e)
  }
  assert_true(result is Err(TimeOverflow))
  assert_eq(renderer.sample_counter(), 0L)
  assert_eq(hits, 0)
  assert_eq(renderer.active_note_count(), 0)
  assert_eq(renderer.rejected_note_count(), 0)
  for i in 0..<128 {
    assert_eq(output.left().get(i), 0.0)
    assert_eq(output.right().get(i), 0.0)
  }
  renderer.replace(first.lower_tracked())
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  assert_eq(renderer.sample_counter(), 128L)
  assert_eq(hits, 1)
}

///|
test "refusing an unreachable end preserves the previously queued block" {
  let (renderer, _, output) = transport_fixture(sample_rate=128.0)
  let zero = @time.Rational::from_int(0)
  let stop = @time.Rational(1L, 4L)
  renderer.queue(single_span(zero, stop))
  let far = single_span(zero, @time.Rational::from_int(2000000000))
  let result = Ok(renderer.queue(far)) catch { e => Err(e) }
  assert_true(result is Err(SongEndOutOfRange))
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  assert_true(output.left().get(0) > 0.0)
  assert_true(renderer.song_end() is Reached(64L, end_) && end_ == stop)
}

///|
test "only a pool belonging to this mixer can trigger ducking" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let (_, voice, _) = transport_fixture()
  let pools = @scheduler.VoicePools()
  let trigger = pools.add(voice)
  let foreign = @scheduler.VoicePools().add(voice)
  let tempo = @transport.Tempo(120.0)
  let route = (_ : @sound.Sound) => trigger
  ignore(
    @scheduler.OfflineRenderer(
      tempo~,
      ctx~,
      pools~,
      route~,
      duck_trigger=trigger,
    ),
  )
  try
    @scheduler.OfflineRenderer(
      tempo~,
      ctx~,
      pools~,
      route~,
      duck_trigger=foreign,
    )
  catch {
    InvalidDuckTrigger => ()
    error => raise error
  } noraise {
    _ => fail("a foreign trigger must not silently disable ducking")
  }
}
