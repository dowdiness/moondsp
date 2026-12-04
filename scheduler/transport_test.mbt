///|
// A constant through a zero-release envelope makes scheduling audible as exact
// nonzero sample ranges, independently of oscillator phase.
fn transport_fixture(
  sample_rate~ : Double = 48000.0,
) -> (
  @scheduler.PatternScheduler,
  @moondsp.VoicePool,
  @moondsp.AudioBuffer,
  @moondsp.AudioBuffer,
) raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=128,
  )
  let template = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      (
        "env",
        @moondsp.DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0),
      ),
      (
        "amp",
        @moondsp.DspNode::envelope_gain(
          input="constant",
          envelope="env",
          amount=1.0,
        ),
      ),
      ("out", @moondsp.DspNode::output("amp")),
    ]),
  )
  let pool = @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(template, [
      @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
      @moondsp.ControlBinding::graph(
        key=Attack,
        node="env",
        param=@moondsp.GraphParam::Attack,
      ),
      @moondsp.ControlBinding::graph(
        key=Decay,
        node="env",
        param=@moondsp.GraphParam::Decay,
      ),
      @moondsp.ControlBinding::graph(
        key=Sustain,
        node="env",
        param=@moondsp.GraphParam::Sustain,
      ),
      @moondsp.ControlBinding::graph(
        key=Release,
        node="env",
        param=@moondsp.GraphParam::Release,
      ),
      @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
    ]),
    ctx,
    max_voices=4,
  )
  (scheduler_on(pool, ctx), pool, ctx.make_buffer(), ctx.make_buffer())
}

///|
fn transport_content(
  name : String,
  control : @pattern.ControlMap,
  duration : @pattern.Rational,
) -> @pattern.UntrackedPatternSnapshot[@score.ScoreEvent] raise {
  @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("transport:\{name}:value"),
    value=played(control),
  )
  .slow(
    id=@identity.PatternNodeId::from_string("transport:\{name}"),
    factor=@pattern.TimeScale::new(duration).unwrap(),
  )
  .lower()
}

///|
/// One note from `begin` to `end_` that plays once; `physical` adds a second
/// note over the same span whose controls give it a physical gate.
fn single_span(
  begin : @pattern.Rational,
  end_ : @pattern.Rational,
  control~ : @pattern.ControlMap = @pattern.ControlMap::empty(),
  physical? : @pattern.ControlMap,
) -> @scheduler.PlaybackSnapshot raise {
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
    length_cycles=duration,
    layers~,
  )
  let song = @song.Song(parts=[
    @song.SongPart::at(
      id=@identity.OccurrenceId::from_string("transport:once"),
      start=begin,
      section~,
    ),
  ])
  @scheduler.PlaybackSnapshot::song(song)
}

///|
test "audio starts and releases at exact samples within a block" {
  let (sched, _, left, right) = transport_fixture()
  let pat = single_span(
    @pattern.Rational(17L, 96000L),
    @pattern.Rational(73L, 96000L),
  )
  sched.accept_playback_snapshot(pat)
  assert_true(sched.render_block(left, right) is None)
  for i in 0..<128 {
    assert_eq(left.get(i) > 0.0, i >= 17 && i < 73)
  }
  assert_eq(sched.active_note_count(), 0)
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
    let (sched, _, left, right) = transport_fixture()
    let onset = @pattern.Rational(num, den)
    sched.accept_playback_snapshot(
      single_span(onset, onset + @pattern.Rational::from_int(1)),
    )
    let mut sounded = None
    for block in 0..<10 {
      assert_true(sched.render_block(left, right) is None)
      if block == 0 {
        sched
        .set_tempo(
          @scheduler.Tempo::from_bpm(milli.to_double() / 1000.0).unwrap(),
        )
        .unwrap()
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
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  // The second note's hold gives it a physical gate of twelve seconds.
  let pat = single_span(
    @pattern.Rational::from_int(0),
    @pattern.Rational::from_int(6),
    physical=@pattern.ControlMap::empty().set(Hold, 12.0),
  )
  sched.accept_playback_snapshot(pat)
  for _ in 0..<10 {
    assert_true(sched.render_block(left, right) is None)
  }
  let before = sched.cycle_position()
  sched.set_tempo(@scheduler.Tempo::from_bpm(60.0).unwrap()).unwrap()
  assert_true(sched.cycle_position() == before)
  assert_eq(sched.sample_at(@pattern.Rational::from_int(6)).unwrap(), 1792L)
  for _ in 0..<2 {
    assert_true(sched.render_block(left, right) is None)
  }
  assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render_block(left, right) is None)
  assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render_block(left, right) is None)
  assert_eq(sched.active_note_count(), 0)
  // Released notes cannot be resurrected by slowing again.
  sched.set_tempo(@scheduler.Tempo::from_bpm(30.0).unwrap()).unwrap()
  assert_true(sched.render_block(left, right) is None)
  assert_eq(sched.active_note_count(), 0)
  for i in 0..<128 {
    assert_eq(left.get(i), 0.0)
  }
}

///|
test "set_tempo rejects atomically when an endpoint is unrepresentable" {
  let (sched, _, left, right) = transport_fixture()
  sched.set_tempo(@scheduler.Tempo::from_bpm(0.001).unwrap()).unwrap()
  let endpoint = @pattern.Rational(100000000L, 10000019L * 100000003L)
  sched.accept_playback_snapshot(
    single_span(@pattern.Rational::from_int(0), endpoint),
  )
  assert_true(sched.render_block(left, right) is None)
  assert_eq(sched.active_note_count(), 1)
  let before = sched.cycle_position()
  let tempo = @scheduler.Tempo::from_bpm(1000.0).unwrap()
  assert_true(sched.set_tempo(tempo) is Err(_))
  @debug.assert_eq(sched.bpm(), 0.001)
  assert_true(sched.cycle_position() == before)
}

///|
test "physical envelope lasts thirteen seconds across a tempo change" {
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  let control = @pattern.ControlMap::empty()
    .set(Attack, 2.0)
    .set(Hold, 3.0)
    .set(Release, 8.0)
  // Half a cycle at 120 BPM lasts one second.
  let song = single_span(
    @pattern.Rational::from_int(0),
    @pattern.Rational(1L, 2L),
    control=control.set(Pan, -1.0),
  )
  // Levels at each second: attack reaches its peak at 2s, hold ends at 5s,
  // and release reaches silence at 13s. The section itself ends at 1s.
  let levels = [
    0.5, 1.0, 1.0, 1.0, 1.0, 0.875, 0.75, 0.625, 0.5, 0.375, 0.25, 0.125, 0.0, 0.0,
  ]
  sched.accept_playback_snapshot(song)
  for second in 0..<14 {
    if second == 3 {
      sched.set_tempo(@scheduler.Tempo::from_bpm(240.0).unwrap()).unwrap()
    }
    assert_true(sched.render_block(left, right) is None)
    assert_eq(sched.active_note_count(), if second < 4 { 1 } else { 0 })
    assert_true((left.get(127) - levels[second]).abs() < 0.000001)
  }
}

///|
test "zero hold finishes immediately and a negative hold rejects the note" {
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  sched.accept_playback_snapshot(
    single_span(
      @pattern.Rational::from_int(0),
      @pattern.Rational::from_int(1),
      control=@pattern.ControlMap::empty().set(Hold, 0.0),
    ),
  )
  assert_true(sched.render_block(left, right) is None)
  assert_eq(left.get(0), 0.0)
  assert_eq(sched.active_note_count(), 0)
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  sched.accept_playback_snapshot(
    single_span(
      @pattern.Rational::from_int(0),
      @pattern.Rational::from_int(1),
      control=@pattern.ControlMap::empty().set(Attack, 2.0).set(Hold, -1.0),
    ),
  )
  assert_true(sched.render_block(left, right) is None)
  // A hold outside its domain rejects the note: nothing sounds.
  assert_eq(sched.active_note_count(), 0)
  assert_eq(left.get(127), 0.0)
}

///|
test "without hold the event end releases an unfinished attack" {
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  let song = single_span(
    @pattern.Rational::from_int(0),
    @pattern.Rational(1L, 4L),
    control=@pattern.ControlMap::empty().set(Attack, 2.0).set(Release, 1.0),
  )
  // A quarter cycle at 120 BPM: the gate closes after half a second, during
  // the attack.
  sched.accept_playback_snapshot(song)
  assert_true(sched.render_block(left, right) is None)
  assert_true(left.get(63) > 0.0)
  assert_true(left.get(127) < left.get(63))
}

///|
test "tempo sample spans preserve exact millibpm arithmetic" {
  let tempo = @scheduler.Tempo::from_bpm(120.1234).unwrap()
  let span = tempo.span_for_samples(128, sample_rate=48000.0).unwrap()
  assert_true(span == @pattern.Rational(128L * 120123L, 11520000000L))
  // The exact block boundary maps back to its final sample without drift.
  assert_eq(tempo.sample_at_start(span, sample_rate=48000.0).unwrap(), 128L)
  assert_true(
    tempo.span_for_samples(128, sample_rate=128.0).unwrap() ==
    @pattern.Rational(128L * 120123L, 128L * 240000L),
  )
  assert_true(
    tempo.span_for_samples(0, sample_rate=48000.0).unwrap() ==
    @pattern.Rational::from_int(0),
  )
}

///|
test "a block's query window is its span at the fastest tempo" {
  // 128 frames / 48000 Hz * 1000 beats/min / 60 / 4 beats per cycle = 1/90 cycle.
  let window = @scheduler.max_query_window_for(
    sample_rate=48000.0,
    block_size=128,
  ).unwrap()
  assert_true(window.span() == @pattern.Rational(1L, 90L))
  for block_size in [0, -1, 65537] {
    assert_true(
      @scheduler.max_query_window_for(sample_rate=48000.0, block_size~)
      is Err(InvalidBlockSize),
    )
  }
  assert_true(
    @scheduler.max_query_window_for(sample_rate=44100.5, block_size=128)
    is Err(InvalidSampleRate),
  )
}

///|
test "tempo sample spans reject invalid sample counts and rates" {
  let tempo = @scheduler.Tempo::from_bpm(120.0).unwrap()
  assert_true(tempo.span_for_samples(-1, sample_rate=48000.0) is Err(_))
  for sample_rate in [0.0, 48000.5, 384001.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_true(tempo.span_for_samples(128, sample_rate~) is Err(_))
  }
}

///|
test "material admission rejects before retiming and restart recovers capacity" {
  // Tracked material records each onset's pitch, so the test can tell which
  // material plays. Each plays one onset per cycle.
  fn snapshot(
    name : String,
    note : Double,
  ) -> @scheduler.PlaybackSnapshot raise {
    let epoch = @identity.SourceEpoch::SourceEpoch(1L)
    @scheduler.PlaybackSnapshot::pattern(
      @pattern.PatternDoc::atom(
        id=@identity.PatternNodeId::from_string(name),
        source_atom=@identity.SourceAtomId::SourceAtomId(epoch, note.to_int64()),
        value=@score.note(note).query(
            @pattern.TimeSpan(
              @pattern.Rational::from_int(0),
              @pattern.Rational::from_int(1),
            ),
          )[0].value,
      )
      .lower_tracked()
      .looping()
      .unwrap(),
    )
  }
  let (second, _, left, right) = transport_fixture(sample_rate=128.0)
  let observer = RecordingObserver::attached(second)
  second.accept_playback_snapshot(snapshot("old", 60.0))
  assert_true(second.render_block(left, right) is None)
  @debug.assert_eq(observer.onsets.map(onset => onset.1), [Some(60.0)])
  let before = second.cycle_position()
  let next = snapshot("new", 80.0)
  let tempo = @scheduler.Tempo::from_bpm(60.0).unwrap()
  assert_true(
    second.accept_playback(next, tempo, material_limit=1) is Err(MaterialLimit),
  )
  assert_eq(second.bpm(), 120.0)
  assert_true(second.cycle_position() == before)
  assert_eq(second.active_note_count(), 1)
  // The refused material is not staged: nothing waits for a boundary, and
  // the old material keeps playing with no new onset.
  assert_eq(second.pending_material_change_count(), 0)
  assert_true(second.render_block(left, right) is None)
  assert_true(left.get(0) > 0.0)
  @debug.assert_eq(observer.onsets.length(), 1)
  second.prepare_start(next, tempo, material_limit=1).unwrap().start()
  assert_eq(second.bpm(), 60.0)
  assert_eq(second.sample_counter(), 0L)
  assert_eq(second.pending_material_change_count(), 0)
  assert_true(second.render_block(left, right) is None)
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
) -> @scheduler.PlaybackSnapshot raise {
  let section = @song.Section(
    id=@identity.SectionId::from_string("rated"),
    length_cycles=@pattern.Rational(length, 1L),
    rate=@pattern.TimeScale::new(@pattern.Rational(rate, 1L)).unwrap(),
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
  let song = @song.Song(parts=[
    @song.SongPart::at(
      id=@identity.OccurrenceId::from_string(id),
      start=@pattern.Rational::from_int(0),
      section~,
    ),
  ])
  @scheduler.PlaybackSnapshot::song(song)
}

///|
test "a section's rate is content, its occurrences are arrangement" {
  let (sched, _, left, right) = transport_fixture()
  let tempo = @scheduler.Tempo::from_bpm(120.0).unwrap()
  sched.accept_playback(rated_song("a", 1L), tempo, material_limit=8).unwrap()
  assert_true(sched.render_block(left, right) is None)
  // Playing the section twice as fast continues.
  assert_true(
    sched.accept_playback(rated_song("a", 2L), tempo, material_limit=8) is Ok(_),
  )
  // Another length, or another occurrence, is another arrangement.
  assert_true(
    sched.accept_playback(
      rated_song("a", 2L, length=5L),
      tempo,
      material_limit=8,
    )
    is Err(ArrangementChanged),
  )
  assert_true(
    sched.accept_playback(rated_song("b", 2L), tempo, material_limit=8)
    is Err(ArrangementChanged),
  )
  assert_true(
    sched.prepare_start(rated_song("b", 2L), tempo, material_limit=8) is Ok(_),
  )
}

///|
test "the scheduler reports reaching the accepted song's finite end" {
  let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
  // Half a cycle at 120 BPM is one second, one block at 128 Hz.
  let song = single_span(
    @pattern.Rational::from_int(0),
    @pattern.Rational(1L, 2L),
  )
  sched.accept_playback_snapshot(song)
  assert_true(sched.song_end() is Ahead)
  assert_true(sched.render_block(left, right) is None)
  guard sched.song_end() is Reached(sample, position) else {
    fail("expected the end to be reached")
  }
  assert_eq(sample, 128L)
  assert_eq(position, @pattern.Rational(1L, 2L))
  sched.reset_transport()
  assert_true(sched.render_block(left, right) is None)
  assert_true(sched.song_end() is Ahead)
  // A pattern has no finite end.
  sched.accept_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      @pattern.PatternDoc::pure(
        id=@identity.PatternNodeId::from_string("end:pattern"),
        value=played(@pattern.ControlMap::empty()),
      )
      .lower()
      .looping()
      .unwrap(),
    ),
  )
  assert_true(sched.song_end() is Ahead)
}

///|
test "fit is checked from the snapshot: repetition and finite end" {
  let (sched, _, _, _) = transport_fixture()
  let tempo = @scheduler.Tempo::from_bpm(120.0).unwrap()
  let fast = @scheduler.Tempo::from_bpm(1000.0).unwrap()
  // A 1/750-cycle repetition is one block at 120 BPM and less at 1000.
  let section = @song.Section(
    id=@identity.SectionId::from_string("fit"),
    length_cycles=@pattern.Rational(1L, 750L),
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
  let repeating = @scheduler.PlaybackSnapshot::song(
    @song.Song(parts=[
      @song.SongPart(id=@identity.OccurrenceId::from_string("fit"), section~),
    ]),
    repeat=true,
  )
  assert_true(sched.check_fits(repeating, tempo) is Ok(_))
  assert_true(sched.check_fits(repeating, fast) is Err(RepeatShorterThanBlock))
  sched.accept_playback_snapshot(repeating)
  assert_true(sched.set_tempo(fast) is Err(Unfit(RepeatShorterThanBlock)))
  assert_eq(sched.bpm(), 120.0)
}

///|
test "a block that fails to render is silent and leaves no note sounding" {
  let reached = [false, false]
  @qc.quick_check_fn_error((cycles : UInt32) => {
    let (sched, _, left, right) = transport_fixture()
    let send_left = @moondsp.AudioBuffer::filled(128, init=1.0)
    let send_right = @moondsp.AudioBuffer::filled(128, init=1.0)
    let end_ = (cycles % 2000000000U).to_uint64().reinterpret_as_int64() + 1L
    sched.accept_playback_snapshot(
      single_span(@pattern.Rational::from_int(0), @pattern.Rational(end_, 1L)),
    )
    match sched.render_block_with_send(left, right, send_left, send_right) {
      Some(_) => {
        reached[0] = true
        for buffer in [left, right, send_left, send_right] {
          for i in 0..<128 {
            assert_eq(buffer.get(i), 0.0)
          }
        }
        assert_eq(sched.active_note_count(), 0)
        ignore(sched.render_block(left, right))
        for i in 0..<128 {
          assert_eq(left.get(i), 0.0)
        }
      }
      None => {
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
    let (sched, _, left, right) = transport_fixture(sample_rate=128.0)
    let end_ = @pattern.Rational(
      (num % 64U).to_uint64().reinterpret_as_int64() + 1L,
      (den % 4U).to_uint64().reinterpret_as_int64() + 1L,
    )
    sched.accept_playback_snapshot(
      single_span(@pattern.Rational::from_int(0), end_),
    )
    let mut reached = false
    for step = 0; !reached; step = step + 1 {
      let bpm = if tempos.is_empty() {
        120.0
      } else {
        (60U + tempos[step % tempos.length()] % 941U)
        .reinterpret_as_int()
        .to_double()
      }
      assert_true(
        sched.set_tempo(@scheduler.Tempo::from_bpm(bpm).unwrap()) is Ok(_),
      )
      let expected = sched.sample_at(end_).unwrap()
      assert_true(sched.render_block(left, right) is None)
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
