///|
/// The host has room for burst and no access to the recorded piano.
fn burst_player(
  requests : Array[String],
  during_load~ : () -> Unit raise = () => (),
) -> @player.Player raise {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(14400),
    capacity=ScalarCount(14400),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  @player.Player(ctx, @sounds.standard(), load_sample=sample => {
    requests.push(sample.name())
    if sample.source() is Recorded {
      raise HostOffline
    }
    @sounds.load_generated(store, rate, samples=[sample])
    during_load()
  })
}

///|
test "only instruments selected at note onsets need a waveform" {
  for
    (notes, instruments) in [
      ("C4", "burst piano_c4"),
      ("C4 ~ E4 ~", "burst piano_c4 burst piano_c4"),
      ("C4 E4 G4 B4", "burst(4,4)"),
      ("C4 E4 G4 B4", "burst(5,4,1)"),
    ] {
    let requests = []
    let p = burst_player(requests)
    let source = "bpm(960); let keys = note(\"\{notes}\").s(\"piano_c4\"); keys.s(\"\{instruments}\")"
    let full = p.compile(source)
    let keys = full.solo(full.score().info.solos()[0]).unwrap()
    for cue in [full, keys] {
      assert_eq(cue.samples().map(s => s.name()), ["burst"], msg=source)
      cue.start()
      let take = @render.capture(p, Cycles(1))
      assert_eq(take.samples(), @render.mini(source).samples(), msg=source)
      assert_true(take.samples().any(v => v != 0))
    }
    assert_eq(requests, ["burst"])
  }
}

///|
test "a restart decision precedes any waveform request" {
  let requests = []
  let player = burst_player(requests)
  let initial = player.compile("s(\"bd\")")
  initial.start()
  ignore(@render.capture(player, Frames(256)))
  for paused in [false, true] {
    if paused {
      player.pause()
    }
    for name in ["piano_c4", "burst"] {
      let song = player.compile(
        "song(section(\"a\",1,s(\"\{name}\")),part(\"p\",\"a\"))",
      )
      try song.replace() catch {
        RestartRequired => ()
        error => fail(error.message())
      } noraise {
        _ => fail("a switch to a song requires a restart")
      }
      assert_eq(requests, [])
      assert_eq(player.sample_position(), 256.0)
      assert_eq(player.state() is Paused, paused)
    }
  }
  player.play()
  let tail = @render.capture(player, Frames(256))
  assert_eq(
    tail.samples(),
    @render.mini("s(\"bd\")", length=Frames(512)).samples()[512:],
  )
}

///|
test "a recording budgets only the parts reached before its cut" {
  // The intro ends exactly at frame 128. The next part exceeds the
  // offline work limit for a whole block.
  let song =
    #|song(section("a",1/750,s("bd")),
    #|     section("b",1,s("sd sd sd sd sd sd sd sd").fast(1000000)),
    #|     part("intro","a"),part("verse","b"))
  let parsed = @mini.parse_song(song)
  for source in [song, song + ".repeat()"] {
    // The extra frame reaches the verse without charging for a whole block.
    for frames in [128L, 129L] {
      let clip = @render.mini(source, length=Frames(frames))
      let expected = @render.music(parsed, length=Frames(frames))
      assert_eq(clip.samples(), expected.samples())
    }
    let ringing = @render.mini(
      source,
      length=Frames(128),
      ending=LetRing(Frames(128)),
    )
    assert_eq(ringing.frames(), 256)
    assert_true(
      ringing.samples() ==
      @render.mini("s(\"bd\")", length=Frames(256)).samples(),
    )
    for
      (frames, ending) in (
        [(256L, Cut), (128L, KeepPlaying(Frames(128)))] :
        Array[(Int64, @render.Ending)]) {
      try @render.mini(source, length=Frames(frames), ending~) catch {
        InvalidSource(OverLimit(PatternExpansion(detail))) =>
          assert_eq(detail.section, Some("b"))
        e => raise e
      } noraise {
        _ => fail("the second block must still be checked")
      }
    }
  }
}

///|
test "instrument choices follow the notes through time and layered assignments" {
  let p = @render.player()
  for
    (phrase, expected) in [
      ("note(\"C4\").fast(2).s(\"ping burst\")", ["ping", "burst"]),
      ("note(\"C4\").s(\"ping burst\").fast(2)", ["ping"]),
      ("note(\"C4 E4\").s(\"ping piano_c4\").s(\"~ burst\")", ["ping", "burst"]),
      ("note(\"C4 E4\").s(\"ping burst\").s(\"bass ~\")", ["burst"]),
      ("note(\"C4 ~\").rev().s(\"piano_c4 burst\")", ["burst"]),
      ("note(\"C4@3 E4\").s(\"ping piano_c4 ~ burst\")", ["ping", "burst"]),
      ("chord(\"Cmaj7\").s(\"burst piano_c4\")", ["burst"]),
      ("note(\"C4\").s(\"ping\").s(\"burst(0,4)\")", ["ping"]),
      ("note(\"C4\").s(\"burst ~,~ piano_c4\")", ["burst"]),
      ("note(\"C4\").s(\"ping burst\").s(\"~\").s(\"~ piano_c4\")", ["ping"]),
      ("note(\"C4\").s(\"ping\").s(\"burst?\")", ["ping", "burst"]),
      ("note(\"C4\").iter(2).s(\"ping burst\")", ["ping", "burst"]),
      ("note(\"C4\").slow(2).s(\"ping piano_c4\")", ["ping"]),
      ("s(\"[ping burst]/2\").every(2,gate(0))", ["burst"]),
      ("s(\"[ping burst]/2\").iter(2)", ["ping"]),
      ("s(\"ping\").slow(2).every(2,rev())", []),
      ("note(\"C4\").slow(2).every(2,rev()).s(\"ping piano_c4\")", []),
      (
        "note(\"C4\").s(\"burst\").iter(2).s(\"[ping piano_c4 burst ~]/2\")",
        ["burst", "ping"],
      ),
      (
        "note(\"~ E4\").s(\"burst\").every(1,fast(2)).s(\"ping bass ~ piano_c4\")",
        ["piano_c4"],
      ),
      (
        "note(\"C4\").slow(2).every(2,fast(2)).s(\"[ping piano_c4]/2\")",
        ["ping"],
      ),
      ("note(\"C4 E4\").slow(2).s(\"ping piano_c4\")", ["ping"]),
      ("note(\"C4\").s(\"[ping burst]/2\")", ["ping", "burst"]),
      (
        "note(\"C4\").iter(2).s(\"ping piano_c4 burst piano_c4\")",
        ["ping", "burst"],
      ),
    ] {
    let source = "bpm(960); " + phrase
    let cue = p.compile(source)
    assert_eq(cue.samples().map(s => s.name()), expected, msg=phrase)
    cue.start()
    let actual = @render.capture(p, Cycles(2))
    assert_eq(
      actual.samples(),
      @render.mini(source, length=Cycles(2)).samples(),
      msg=phrase,
    )
  }
}

///|
test "the occurrence of a shared phrase selects its own instrument pattern" {
  let p = @render.player()
  let source =
    #|let motif = note("C4");
    #|let left = motif.s("burst piano_c4");
    #|let right = motif.fast(2).s("ping burst");
    #|right + left
  let cue = p.compile(source)
  guard cue.score().info.solos() is [motif, left, right] else {
    fail("missing the three referenced phrases")
  }
  for
    (play, samples) in [
      (cue, ["burst", "ping"]),
      (cue.solo(motif).unwrap(), ["burst", "ping"]),
      (cue.solo(left).unwrap(), ["burst"]),
      (cue.solo(right).unwrap(), ["ping", "burst"]),
    ] {
    assert_eq(play.samples().map(s => s.name()), samples)
  }
}

///|
test "a replacement cannot overwrite a performance started by the sample loader" {
  let source = "s(\"sd\")"
  let expected = @render.mini(source, length=Frames(256))
  fn check(setup : (@player.Player) -> Unit raise) -> Unit raise {
    let requests = []
    let mut during_load : @player.Cue? = None
    let p = burst_player(requests, during_load=() => {
      if during_load is Some(cue) {
        during_load = None
        cue.start()
      }
    })
    setup(p)
    during_load = Some(p.compile(source))
    let pending = p.compile("s(\"burst piano_c4\")")
    try pending.replace() catch {
      PlaybackChanged => ()
      error => raise error
    } noraise {
      _ => fail("another cue took over during loading")
    }
    assert_eq(requests, ["burst"])
    assert_true(p.state() is Playing)
    assert_eq(@render.capture(p, Frames(256)).samples(), expected.samples())
  }
  check(p => assert_true(p.state() is Empty))
  check(p => {
    p.compile("s(\"bd\")").replace()
    assert_true(p.state() is Ready)
  })
  check(p => p.compile("s(\"bd\")").start())
  check(p => {
    p.compile("s(\"bd\")").start()
    p.pause()
    assert_true(p.state() is Paused)
  })
  check(p => {
    p.compile("song(section(\"a\",1/750,s(\"bd\")),part(\"p\",\"a\"))").start()
    ignore(@render.capture(p, Frames(256)))
    assert_true(p.state() is Ended)
  })
}

///|
test "a load cannot replace voices admitted at a different clock position" {
  for advance in [true, false] {
    let mut active : @player.Player? = None
    let p = burst_player([], during_load=() => {
      if active is Some(player) {
        active = None
        if advance {
          assert_true(player.process() is None)
        } else {
          player.set_tempo(@transport.Tempo(90))
        }
      }
    })
    p.compile("bpm(120); s(\"bd\")").start()
    active = Some(p)
    let pending = p.compile("s(\"burst\")")
    try pending.replace() catch {
      PlaybackChanged => ()
      error => raise error
    } noraise {
      _ => fail("replacement should check the clock after loading")
    }
    assert_eq(p.bpm(), if advance { 120.0 } else { 90.0 })
    assert_eq(p.sample_position(), if advance { 128.0 } else { 0.0 })
  }
}

///|
test "starting a cue respects a pause during loading" {
  let mut playing : @player.Player? = None
  let p = burst_player([], during_load=() => {
    if playing is Some(player) {
      playing = None
      player.pause()
    }
  })
  let source = "s(\"bd\")"
  p.compile(source).start()
  ignore(@render.capture(p, Frames(128)))
  playing = Some(p)
  let pending = p.compile("s(\"burst\")")
  try pending.start() catch {
    PlaybackChanged => ()
    error => raise error
  } noraise {
    _ => fail("a pause should cancel the pending start")
  }
  assert_true(p.state() is Paused)
  assert_eq(p.sample_position(), 128.0)
  p.play()
  assert_eq(
    @render.capture(p, Frames(128)).samples(),
    @render.mini(source, length=Frames(256)).samples()[256:],
  )
}

///|
test "each layer chooses its own instrument from the same pattern" {
  let p = @render.player()
  let source =
    #|bpm(960);
    #|let first = note("C4 ~");
    #|let second = note("~ E4");
    #|let both = first + second;
    #|both.s("burst piano_c4 ping piano_c4")
  let all = p.compile(source)
  guard all.score().info.solos() is [first, second, both] else {
    fail("missing an instrument layer")
  }
  let left = "bpm(960); note(\"C4 ~\").s(\"burst\")"
  let right = "bpm(960); note(\"~ E4\").s(\"ping\")"
  for
    (cue, expected, score) in [
      (all, ["burst", "ping"], source),
      (all.solo(first).unwrap(), ["burst"], left),
      (all.solo(second).unwrap(), ["ping"], right),
      (all.solo(both).unwrap(), ["burst", "ping"], source),
    ] {
    assert_eq(cue.samples().map(s => s.name()), expected)
    cue.start()
    assert_eq(
      @render.capture(p, Cycles(1)).samples(),
      @render.mini(score).samples(),
    )
  }
}
