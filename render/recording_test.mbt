///|
/// Two gains, each of which a score may have. Their product is too large for a
/// number, so no voice takes the note.
fn too_loud() -> String {
  let huge = "1".pad_end(201, '0')
  "gain(\{huge}).gain(\{huge})"
}

///|
test "a song cannot lose a note without reporting it, even on its last frame" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").\{too_loud()})),part(\"1\",\"a\"))"
  let song = @mini.parse_song(source)
  for length in [Some(@render.Frames(95999L)), None, Some(Frames(96001L))] {
    for text in [true, false] {
      try {
        if text {
          @render.audio(@mini.compile(source), length?)
        } else {
          @render.audio(@song.from_timeline(song), length?)
        }
      } catch {
        @render.RenderError::RejectedNotes(1) => ()
        err => raise err
      } noraise {
        _ => fail("the kick hid a refused note")
      }
    }
  }
  let audio = @render.audio(@mini.compile("silence()"))
  assert_true(audio.samples.all(x => x == 0.0))
}

///|
test "a recording reports every refused note within the requested length" {
  let text = "note(\"C4 E4 G4\").\{too_loud()}"
  let phrase = @mini.parse(text)
  for (frames, count) in [(32000L, 1), (32001L, 2), (96000L, 3)] {
    let length = @render.Frames(frames)
    for mini in [true, false] {
      try {
        if mini {
          @render.audio(@mini.compile(text), length~)
        } else {
          @render.audio(@song.from_pattern(phrase), length~)
        }
      } catch {
        @render.RenderError::RejectedNotes(n) => assert_eq(n, count)
        err => raise err
      } noraise {
        _ => fail("missing rejection")
      }
    }
  }
}

///|
test "playing only one occurrence retains the song's tempo" {
  let verse = @timeline.section("verse", @score.note(60))
  let song = @timeline.arrange([verse], bpm=60)
  let isolated = song.solo(song.occurrences()[0].id).unwrap()
  assert_eq(isolated.bpm(), song.bpm())
  let audio = @render.audio(@song.from_timeline(isolated))
  assert_eq(audio.frames(), 192000)
  assert_true(audio.samples == @render.audio(@song.from_timeline(song)).samples)
}

///|
test "successive cycles end at the same samples as one continuous take" {
  let text = "bpm(122); note(\"C4 E4 G4\").pan(tri).room(0.3)"
  let p = @render.player()
  let cue = p.compile(@mini.compile(text))
  cue.start()
  let first = @render.capture(p, Cycles(1))
  let second = @render.capture(p, Cycles(1))
  let whole = @render.audio(@mini.compile(text), length=Cycles(2))
  assert_eq(whole.frames(), 188853)
  assert_eq(first.frames() + second.frames(), whole.frames())
  let cut = first.frames() * 2
  assert_true(first.samples == whole.samples[:cut])
  assert_true(second.samples == whole.samples[cut:])
  assert_eq(p.sample_position(), whole.frames().to_double())
}

///|
test "cycle cuts preserve an arbitrary starting phase near both sides of a downbeat" {
  let p = @render.player(block_size=73)
  let cue = p.compile(@mini.compile("bpm(91); note(\"C4 G4\").pan(tri)"))
  for offset in [126593L, 126594L, 126595L] {
    cue.start()
    ignore(@render.capture(p, Frames(offset)))
    let whole = @render.capture(p, Cycles(2))
    cue.start()
    ignore(@render.capture(p, Frames(offset)))
    let first = @render.capture(p, Cycles(1))
    let second = @render.capture(p, Cycles(1))
    assert_eq(first.frames() + second.frames(), whole.frames())
    let cut = first.frames() * 2
    assert_true(first.samples == whole.samples[:cut])
    assert_true(second.samples == whole.samples[cut:])
  }
}

///|
test "capture counts only notes refused in that take and the player retains the total" {
  let p = @render.player()
  let huge = "1".pad_end(201, '0')
  let gain = "gain(\"\{huge} 1 \{huge}\")"
  let cue = p.compile(
    @mini.compile(
      "song(section(\"a\",1,note(\"60 62 64\").\{gain}.\{gain}),part(\"p\",\"a\"))",
    ),
  )
  cue.start()
  for segment in 0..<3 {
    try @render.capture(p, Frames(32000)) catch {
      RejectedNotes(1) => assert_true(segment != 1)
      err => raise err
    } noraise {
      audio => {
        assert_eq(segment, 1)
        assert_true(audio.samples.any(v => v != 0.0))
      }
    }
    assert_eq(p.sample_position(), (segment + 1).to_double() * 32000)
  }
  assert_true(p.state() is Ended)
  assert_eq(p.rejected_notes(), 2)
  ignore(@render.capture(p, Frames(128)))
  assert_eq(p.rejected_notes(), 2)
  cue.start()
  assert_eq(p.rejected_notes(), 0)
}

///|
test "only a completed musical take moves the fractional cut" {
  let p = @render.player()
  let cue = p.compile(@mini.compile("bpm(122); s(\"bd\")"))
  cue.start()
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94427)
  assert_eq(@render.capture(p, Cycles(0)).frames(), 0)
  assert_eq(@render.capture(p, Frames(0)).frames(), 0)
  assert_eq(@render.capture(p, Seconds(0)).frames(), 0)
  try @render.capture(p, Cycles(-1)) catch {
    InvalidLength(_) => ()
    err => raise err
  } noraise {
    _ => fail("negative duration")
  }
  p.pause()
  ignore(@render.capture(p, Frames(10)))
  p.play()
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94426)
  cue.start()
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94427)
  assert_eq(p.process(up_to=17), None)
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94427)
  ignore(@render.capture(p, Frames(1)))
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94427)
}

///|
test "two boundaries at the same sample still consume musical time" {
  // At 2 Hz and 1000 BPM ten cycles occupy just 4.8 frames.
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(2),
    block_size=1,
  )
  let silent = @sound_bank.VoicePatch::build(voices=1, b => b.constant(0.0))
  let sounds = @sound_bank.Sounds(instrument=_ => silent, sampler=() => silent)
  let p = @player.Player(ctx, sounds)
  let cue = p.compile(@mini.compile("bpm(1000); silence()"))
  cue.start()
  let whole = @render.capture(p, Cycles(10))
  cue.start()
  let parts = Array::makei(10, _ => @render.capture(p, Cycles(1)).frames())
  assert_eq(parts, [1, 0, 1, 0, 1, 0, 1, 0, 1, 0])
  assert_eq(parts.fold(init=0, (a, b) => a + b), whole.frames())
}

///|
test "a tempo edit applies to the ticks left to the next musical cut" {
  let p = @render.player()
  p.compile(@mini.compile("bpm(122); s(\"bd\")")).start()
  let clock = @transport.Clock::at_start(@meter.Tempo(122), p.sample_rate())
  for index, bpm in [122.0, 60, 151.625, 94, 300.25] {
    let tempo = @meter.Tempo(bpm)
    clock.set_tempo(tempo)
    p.set_tempo(tempo)
    let end_ = @meter.reachable(@time.Rational::from_int(index + 1)).unwrap()
    let expected = clock.sample_at(end_)
    let take = @render.capture(p, Cycles(1))
    assert_eq(take.frames().to_int64(), expected - clock.sample())
    assert_true(clock.advance(take.frames().reinterpret_as_uint()) is Completed)
    assert_eq(p.sample_position(), expected.to_double())
  }
}

///|
#cfg(target="native")
async test "a host error after the last block preserves the completed cut" {
  let p = @render.player()
  p.compile(@mini.compile("bpm(122); s(\"bd\")")).start()
  try
    @render.capture_with_blocks(p, Cycles(1), () => {
      if p.sample_position() == 94427.0 {
        raise Failure::Failure("host stopped")
      }
    })
  catch {
    Failure::Failure("host stopped") => ()
    error => raise error
  } noraise {
    _ => fail("missing host error")
  }
  assert_eq(@render.capture(p, Cycles(1)).frames(), 94426)
}

///|
#cfg(target="native")
async test "block observation keeps the same cuts and reports the take's rejections" {
  let p = @render.player()
  p.compile(@mini.compile("bpm(122); note(\"60\").\{too_loud()}")).start()
  let mut calls = 0
  try @render.capture_with_blocks(p, Cycles(1), () => calls += 1) catch {
    @render.CaptureError::RejectedNotes(1) => ()
    err => raise err
  } noraise {
    _ => fail("missing refusal")
  }
  assert_eq(calls, (94427 + 127) / 128)
  assert_eq(p.sample_position(), 94427.0)
  try @render.capture(p, Cycles(1)) catch {
    RejectedNotes(1) => ()
    err => raise err
  } noraise {
    _ => fail("missing refusal")
  }
  assert_eq(p.sample_position(), 188853.0)
}

///|
/// A take of one cycle that may ring for half a second.
fn ringing_take(
  cue : @player.Cue,
  song : @song.Song,
  from~ : Int64,
) -> @render.Take raise {
  let (take, _) = @render.Take::start(
    cue,
    song,
    from~,
    @render.Window(frames=120000L, onsets_until=96000L),
  )
  take
}

///|
fn finished(take : @render.Take) -> Array[Float] raise {
  while take.next_block() {
    ()
  }
  assert_eq(take.written(), 120000)
  take.finish().to_owned()
}

///|
test "a take by blocks is the recording that one call makes" {
  let song = @mini.compile("note(\"60 64\").s(\"pluck\").room(0.4)")
  let whole = @render.audio(song, ending=LetRing(Seconds(0.5)), bpm=120)
  let player = @render.player()
  let cue = player.compile(song)
  let take = finished(ringing_take(cue, song, from=0L))
  assert_true(take == whole.samples.to_owned())
  assert_true(take.iter().any(x => x != 0.0))
}

///|
test "a take starts the cue again, whatever the player was doing" {
  let song = @mini.compile("note(\"60 64\").s(\"pluck\")")
  let player = @render.player()
  let cue = player.compile(song)
  let fresh = finished(ringing_take(cue, song, from=0L))
  cue.start()
  for _ in 0..<100 {
    assert_true(player.process() is None)
  }
  assert_true(finished(ringing_take(cue, song, from=0L)) == fresh)
}

///|
test "a take does not end the score of another performance" {
  let song = @mini.compile("note(\"60*8\").s(\"pluck\")")
  let player = @render.player()
  let cue = player.compile(song)
  let again : Array[() -> Unit raise] = [
    () => cue.start(),
    () => player.compile(song).replace(),
  ]
  for change in again {
    let (take, _) = @render.Take::start(
      cue,
      song,
      from=0L,
      @render.Window(frames=48000L, onsets_until=0L),
    )
    change()
    try take.next_block() catch {
      PlaybackChanged => ()
      error => fail("another reason: \{Repr(error)}")
    } noraise {
      _ => fail("the take went on")
    }
    try take.finish() catch {
      PlaybackChanged => ()
      error => fail("another reason: \{Repr(error)}")
    } noraise {
      _ => fail("the take gave its sound")
    }
    // The score of the caller still plays its notes.
    let mut notes = 0
    player.observe_onsets(Some((_, _) => notes += 1))
    for _ in 0..<750 {
      assert_true(player.process() is None)
    }
    player.observe_onsets(None)
    assert_true(notes >= 7)
  }
}

///|
test "a take gives what it has so far" {
  let song = @mini.compile("note(\"60\").s(\"pluck\")")
  let player = @render.player()
  let take = ringing_take(player.compile(song), song, from=0L)
  assert_eq(take.finish().length(), 0)
  assert_true(take.next_block())
  assert_eq(take.finish().length(), take.written() * 2)
  assert_eq(take.finish(frames=5).length(), 10)
}
