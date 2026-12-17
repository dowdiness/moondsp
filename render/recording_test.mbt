///|
test "a song cannot lose a note without reporting it, even on its last frame" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").lpf(30000))),part(\"1\",\"a\"))"
  let song = @mini.parse_song(source)
  for length in [Some(@render.Frames(95999L)), None, Some(Frames(96001L))] {
    for text in [true, false] {
      try {
        if text {
          @render.mini(source, length?)
        } else {
          @render.music(song, length?)
        }
      } catch {
        RejectedNotes(1) => ()
        err => raise err
      } noraise {
        _ => fail("the kick hid a refused note")
      }
    }
  }
  let audio = @render.mini("silence()")
  assert_true(audio.samples().all(x => x == 0.0))
}

///|
test "a recording reports every refused note within the requested length" {
  let text = "note(\"C4 E4 G4\").lpf(30000)"
  let phrase = @mini.parse(text)
  for (frames, count) in [(32000L, 1), (32001L, 2), (96000L, 3)] {
    let length = @render.Frames(frames)
    for mini in [true, false] {
      try {
        if mini {
          @render.mini(text, length~)
        } else {
          @render.music(phrase, length~)
        }
      } catch {
        RejectedNotes(n) => assert_eq(n, count)
        err => raise err
      } noraise {
        _ => fail("missing rejection")
      }
    }
  }
}

///|
test "playing only one occurrence retains the song's tempo" {
  let verse = @song.section("verse", @score.note(60))
  let song = @song.arrange([verse], bpm=60)
  let isolated = song.solo(song.occurrences()[0].id()).unwrap()
  assert_eq(isolated.bpm(), song.bpm())
  let audio = @render.music(isolated)
  assert_eq(audio.frames(), 192000)
  assert_true(audio.samples() == @render.music(song).samples())
}

///|
test "two boundaries at the same sample still consume musical time" {
  // At 2 Hz and 1000 BPM ten cycles occupy just 4.8 frames.
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(2),
    block_size=1,
  )
  let silent = @player.VoicePatch::build(voices=1, b => b.constant(0.0))
  let sounds = @player.Sounds(drum=_ => silent, instrument=_ => silent, sampler=() =>
    silent)
  let p = @player.Player(ctx, sounds)
  let cue = p.compile("bpm(1000); silence()")
  cue.start()
  let whole = @render.capture(p, Cycles(10))
  cue.start()
  let parts = Array::makei(10, _ => @render.capture(p, Cycles(1)).frames())
  assert_eq(parts, [1, 0, 1, 0, 1, 0, 1, 0, 1, 0])
  assert_eq(parts.fold(init=0, (a, b) => a + b), whole.frames())
}
