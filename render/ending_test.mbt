///|
test "a sample can include the release without the next kick" {
  let source =
    #|song(bpm(120),
    #|  section("a", 1, silence()), section("b", 1, s("bd")),
    #|  part("first", "a"), part("next", "b"))
  let cut = @render.audio(@mini.compile(source), length=Cycles(1))
  let ring = @render.audio(
    @mini.compile(source),
    length=Cycles(1),
    ending=LetRing(Seconds(0.25)),
  )
  let next = @render.audio(
    @mini.compile(source),
    length=Cycles(1),
    ending=KeepPlaying(Seconds(0.25)),
  )
  assert_eq(cut.frames(), 96000)
  assert_eq(ring.frames(), 108000)
  assert_eq(next.frames(), ring.frames())
  assert_true(ring.samples.all(v => v == 0))
  assert_true(next.samples[:192000] == cut.samples)
  assert_true(energy(next.samples, 96000, 108000) > 0.1)
}

///|
test "a rounded onset belongs to its dispatch frame, including block carry" {
  // At 480 BPM these first hits are at frames 125, 126.315... and
  // 127.659... on the musical clock. The last one crosses a block edge.
  for (speed, hit) in [(96, 125), (95, 127), (94, 128)] {
    let phrase = @mini.parse("s(\"~ bd\").fast(\{speed})")
    let full = @render.audio(
      @song.from_pattern(phrase),
      bpm=480,
      length=Frames(256),
    )
    assert_true(energy(full.samples, hit, 256) > 0.1)
    for end_ in [hit - 1, hit, hit + 1] {
      let length : @render.Length = Frames(end_.to_int64())
      let extra : @render.Length = Frames((256 - end_).to_int64())
      let ring = @render.audio(
        @song.from_pattern(phrase),
        bpm=480,
        length~,
        ending=LetRing(extra),
      )
      let next = @render.audio(
        @song.from_pattern(phrase),
        bpm=480,
        length~,
        ending=KeepPlaying(extra),
      )
      assert_true(next.samples == full.samples)
      if end_ > hit {
        assert_true(ring.samples == full.samples)
      } else {
        assert_true(ring.samples.all(v => v == 0))
      }
    }
  }
}

///|
test "a zero length can record silence or the start of the music" {
  let phrase = @score.sound("bd")
  let ring = @render.audio(
    @song.from_pattern(phrase),
    length=Frames(0),
    ending=LetRing(Frames(256)),
  )
  let next = @render.audio(
    @song.from_pattern(phrase),
    length=Frames(0),
    ending=KeepPlaying(Frames(256)),
  )
  assert_eq(ring.frames(), 256)
  assert_true(ring.samples.all(v => v == 0))
  assert_true(energy(next.samples, 0, 256) > 0.1)
  assert_true(
    next.samples ==
    @render.audio(@song.from_pattern(phrase), length=Frames(256)).samples,
  )
}

///|
test "a zero extension is a cut for either ending" {
  let phrase = @score.sound("bd")
  let cut = @render.audio(@song.from_pattern(phrase), length=Frames(125))
  for extra in ([Frames(0), Seconds(0), Cycles(0)] : Array[@render.Length]) {
    for ending in ([LetRing(extra), KeepPlaying(extra)] : Array[@render.Ending]) {
      let sample = @render.audio(
        @song.from_pattern(phrase),
        length=Frames(125),
        ending~,
      )
      assert_true(sample.samples == cut.samples)
    }
  }
}

///|
test "a ringing note keeps its gate, moving controls and effects, without another duck trigger" {
  // The cut falls 64 frames into a block, before the gate closes.
  // The duck from frame 18000 is still recovering when a second silent
  // kick would trigger it again at frame 24000.
  let note = "note(\"C4\").slow(2).gate(0.8).release(0.05).pan(saw).duck(1).delay(0.6).room(0.3)"
  let line = note + " + s(\"~ ~ ~ bd ~ ~ ~ ~\").slow(2).gain(0)"
  let kick = "s(\"~ bd\").slow(2).gain(0)"
  let phrase = @mini.parse(line)
  let full = phrase + @mini.parse(kick)
  let reference = @render.audio(
    @song.from_pattern(phrase),
    bpm=480,
    length=Cycles(2),
  )
  let unducked = @render.audio(
    @song.from_pattern(@mini.parse(note)),
    bpm=480,
    length=Cycles(2),
  )
  let ring = @render.audio(
    @song.from_pattern(full),
    bpm=480,
    ending=LetRing(Cycles(1)),
  )
  let next = @render.audio(
    @song.from_pattern(full),
    bpm=480,
    ending=KeepPlaying(Cycles(1)),
  )
  let text = @render.audio(
    @mini.compile("bpm(480); \{line} + \{kick}"),
    ending=LetRing(Seconds(0.5)),
  )
  assert_eq(ring.frames(), 48000)
  assert_true(ring.samples == reference.samples)
  assert_true(text.samples == reference.samples)
  assert_true(ring.samples[48000:48256] != unducked.samples[48000:48256])
  assert_true(next.samples[:48000] == ring.samples[:48000])
  assert_true(next.samples[48000:] != ring.samples[48000:])
  assert_true(energy(ring.samples, 24000, 38400) > 0.1)
  assert_true(energy(ring.samples, 42000, 48000) > 0.001)
}

///|
test "continuous capture keeps the rounded onset for the next take" {
  let source = "bpm(480); s(\"~ bd\").fast(94)"
  let live = player()
  let mut count = 0
  let mut frame = -1L
  live.observe_onsets(
    Some((at, _) => {
      count += 1
      frame = at
    }),
  )
  live.compile(@mini.compile(source)).start()
  let before = @render.capture(live, Frames(128))
  assert_eq(count, 0)
  let after = @render.capture(live, Frames(128))
  assert_eq(count, 1)
  assert_eq(frame, 128L)
  let next = @render.audio(
    @mini.compile(source),
    length=Frames(128),
    ending=KeepPlaying(Frames(128)),
  )
  assert_true(before.samples == next.samples[:256])
  assert_true(after.samples == next.samples[256:])
}

///|
test "the end of a repeating song is measured once on the tempo grid" {
  let song = @mini.parse_song(
    "song(bpm(122),section(\"a\",1,s(\"bd\")),part(\"p\",\"a\"))",
  )
  let once = @render.audio(@song.from_timeline(song))
  let ring = @render.audio(
    @song.from_timeline(song.repeat().0, repeat=true),
    ending=LetRing(Cycles(1)),
  )
  let next = @render.audio(
    @song.from_timeline(song.repeat().0, repeat=true),
    ending=KeepPlaying(Cycles(1)),
  )
  assert_eq(once.frames(), 94427)
  assert_eq(ring.frames(), 188853)
  assert_eq(next.frames(), ring.frames())
  assert_true(ring.samples[:once.frames() * 2] == once.samples)
  assert_true(
    ring.samples ==
    @render.audio(@song.from_timeline(song), ending=KeepPlaying(Cycles(1))).samples,
  )
  assert_true(
    next.samples ==
    @render.audio(
      @song.from_timeline(song.repeat().0, repeat=true),
      length=Cycles(2),
    ).samples,
  )
  assert_true(energy(next.samples, once.frames(), ring.frames()) > 0.1)
}

///|
test "errors identify the invalid argument independently of its unit" {
  let text = "bpm(120); silence()"
  @cqc.check(
    (c : OversizedLengthCase) => {
      let length : @render.Length = match c.kind {
        TooManyFrames(f) => Frames(f)
        TooManySeconds(s) => Seconds(s)
        TooManyCycles(n) => Cycles(n)
        NearMaxCycles(n) => Cycles(n)
      }
      try @render.audio(@mini.compile(text), length~) catch {
        @render.RenderError::InvalidLength(value) => assert_eq(value, length)
        e => raise e
      } noraise {
        _ => fail("accepted invalid Mini length")
      }
      try
        @render.audio(@song.from_pattern(@score.rest()), bpm=120, length~)
      catch {
        @render.RenderError::InvalidLength(value) => assert_eq(value, length)
        e => raise e
      } noraise {
        _ => fail("accepted invalid music length")
      }
      let ending : @render.Ending = if c.let_ring {
        LetRing(length)
      } else {
        KeepPlaying(length)
      }
      try @render.audio(@mini.compile(text), length=Frames(0), ending~) catch {
        @render.RenderError::InvalidEnding(value) => assert_eq(value, ending)
        e => raise e
      } noraise {
        _ => fail("accepted invalid ending")
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c.kind is TooManyFrames(_), "frames"),
        @cqc.classify(c.kind is TooManySeconds(_), "seconds"),
        @cqc.classify(c.kind is TooManyCycles(_), "cycles"),
        @cqc.classify(c.kind is NearMaxCycles(_), "near-max cycles"),
      ]
    },
    count=40,
  )
  try
    @render.audio(
      @mini.compile(text),
      length=Cycles(11184),
      ending=LetRing(Cycles(1)),
    )
  catch {
    @render.RenderError::TooLong => ()
    e => raise e
  } noraise {
    _ => fail("the sum exceeds one stereo array")
  }
  try @render.audio(@song.from_pattern(@score.rest()), bpm=0.001) catch {
    @render.RenderError::TooLong => ()
    e => raise e
  } noraise {
    _ => fail("one implicit cycle exceeds one stereo array")
  }
}

///|
test "reject bad endings and oversized totals before allocating PCM" {
  for
    extra in (
      [
        Frames(-1),
        Cycles(-1),
        Seconds(-0.000001),
        Seconds(@double.infinity),
        Frames(@render.MAX_FRAMES + 1L),
        Cycles(2147483647),
      ] : Array[@render.Length]) {
    for ending in ([LetRing(extra), KeepPlaying(extra)] : Array[@render.Ending]) {
      try @render.audio(@mini.compile("silence()"), ending~) catch {
        @render.RenderError::InvalidEnding(request) =>
          assert_eq(request, ending)
        e => raise e
      } noraise {
        _ => fail("accepted an invalid extension")
      }
    }
  }
  try
    @render.audio(
      @song.from_pattern(@score.rest()),
      ending=LetRing(Seconds(@double.not_a_number)),
    )
  catch {
    @render.RenderError::InvalidEnding(LetRing(Seconds(s))) =>
      assert_true(s.is_nan())
    e => raise e
  } noraise {
    _ => fail("accepted NaN")
  }
  try
    @render.audio(
      @song.from_pattern(@score.rest()),
      length=Frames(@render.MAX_FRAMES),
      ending=KeepPlaying(Frames(1)),
    )
  catch {
    @render.RenderError::TooLong => ()
    e => raise e
  } noraise {
    _ => fail("the last frame would exceed one stereo array")
  }
}

///|
#derive(Debug)
priv enum OversizedLengthKind {
  TooManyFrames(Int64)
  TooManySeconds(Double)
  TooManyCycles(Int32)
  NearMaxCycles(Int32)
}

///|
impl @cqc.Arbitrary for OversizedLengthKind with fn arbitrary(size, rs) {
  @cqc.frequency([
    (
      1,
      @cqc.int_range(0, 100000, inclusive=false).map(d => {
        OversizedLengthKind::TooManyFrames(1073760000L + d.to_int64())
      }),
    ),
    (
      1,
      @cqc.int_range(0, 100000, inclusive=false).map(d => {
        OversizedLengthKind::TooManySeconds(22370.0 + d.to_double())
      }),
    ),
    (
      1,
      @cqc.int_range(0, 100000, inclusive=false).map(d => {
        OversizedLengthKind::TooManyCycles(11185 + d)
      }),
    ),
    (
      1,
      @cqc.int_range(0, 1000, inclusive=false).map(d => {
        OversizedLengthKind::NearMaxCycles(2147483647 - d)
      }),
    ),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for OversizedLengthKind with fn shrink(self) {
  match self {
    TooManyFrames(f) =>
      @cqc.Shrink::shrink(f - 1073760000L)
      .filter(d => d >= 0L)
      .map(d => TooManyFrames(1073760000L + d))
    TooManySeconds(s) =>
      @cqc.Shrink::shrink(s - 22370.0)
      .filter(d => d >= 0.0)
      .map(d => TooManySeconds(22370.0 + d))
    TooManyCycles(n) =>
      @cqc.Shrink::shrink(n - 11185)
      .filter(d => d >= 0)
      .map(d => TooManyCycles(11185 + d))
    NearMaxCycles(n) =>
      @cqc.Shrink::shrink(2147483647 - n)
      .filter(d => d >= 0)
      .map(d => NearMaxCycles(2147483647 - d))
  }
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OversizedLengthCase {
  kind : OversizedLengthKind
  let_ring : Bool
}
