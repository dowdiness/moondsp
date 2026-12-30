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
  @player.Player(
    ctx,
    @presets.standard(),
    missing_samples=Loaded(sample => {
      requests.push(sample.sound.name())
      if sample.waveform is Recorded {
        raise HostOffline
      }
      @presets.load_generated(store, rate, samples=[sample])
      during_load()
    }),
  )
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
    let cue = p.compile(@mini.compile(source))
    assert_eq(cue.samples().map(s => s.sound.name()), ["burst"], msg=source)
    cue.start()
    let take = @render.capture(p, Cycles(1))
    assert_eq(
      take.samples,
      @render.audio(@mini.compile(source)).samples,
      msg=source,
    )
    assert_true(take.samples.any(v => v != 0))
    assert_eq(requests, ["burst"])
  }
}

///|
test "a restart decision precedes any waveform request" {
  let requests = []
  let player = burst_player(requests)
  let initial = player.compile(@mini.compile("s(\"bd\")"))
  initial.start()
  ignore(@render.capture(player, Frames(256)))
  for paused in [false, true] {
    if paused {
      player.pause()
    }
    for name in ["piano_c4", "burst"] {
      let song = player.compile(
        @mini.compile("song(section(\"a\",1,s(\"\{name}\")),part(\"p\",\"a\"))"),
      )
      try song.replace() catch {
        RestartRequired => ()
        error => fail("\{error}")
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
    tail.samples,
    @render.audio(@mini.compile("s(\"bd\")"), length=Frames(512)).samples[512:],
  )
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
    let cue = p.compile(@mini.compile(source))
    assert_eq(cue.samples().map(s => s.sound.name()), expected, msg=phrase)
    cue.start()
    let actual = @render.capture(p, Cycles(2))
    assert_eq(
      actual.samples,
      @render.audio(@mini.compile(source), length=Cycles(2)).samples,
      msg=phrase,
    )
  }
}

///|
test "each use of a shared phrase keeps its own instrument pattern" {
  let p = @render.player()
  let source =
    #|let motif = note("C4");
    #|let left = motif.s("burst piano_c4");
    #|let right = motif.fast(2).s("ping burst");
    #|right + left
  for
    (body, samples) in [
      (source, ["burst", "ping"]),
      (source.replace(old="right + left", new="left"), ["burst"]),
      (source.replace(old="right + left", new="right"), ["ping", "burst"]),
    ] {
    assert_eq(
      p.compile(@mini.compile(body)).samples().map(s => s.sound.name()),
      samples,
    )
  }
}

///|
test "a replacement cannot overwrite a performance started by the sample loader" {
  let source = "s(\"sd\")"
  let expected = @render.audio(@mini.compile(source), length=Frames(256))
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
    during_load = Some(p.compile(@mini.compile(source)))
    let pending = p.compile(@mini.compile("s(\"burst piano_c4\")"))
    try pending.replace() catch {
      PlaybackChanged => ()
      error => raise error
    } noraise {
      _ => fail("another cue took over during loading")
    }
    assert_eq(requests, ["burst"])
    assert_true(p.state() is Playing)
    assert_eq(@render.capture(p, Frames(256)).samples, expected.samples)
  }
  check(p => assert_true(p.state() is Empty))
  check(p => {
    p.compile(@mini.compile("s(\"bd\")")).replace()
    assert_true(p.state() is Ready)
  })
  check(p => p.compile(@mini.compile("s(\"bd\")")).start())
  check(p => {
    p.compile(@mini.compile("s(\"bd\")")).start()
    p.pause()
    assert_true(p.state() is Paused)
  })
  check(p => {
    p
    .compile(
      @mini.compile("song(section(\"a\",1/750,s(\"bd\")),part(\"p\",\"a\"))"),
    )
    .start()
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
          player.set_tempo(@meter.Tempo(90))
        }
      }
    })
    p.compile(@mini.compile("bpm(120); s(\"bd\")")).start()
    active = Some(p)
    let pending = p.compile(@mini.compile("s(\"burst\")"))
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
  p.compile(@mini.compile(source)).start()
  ignore(@render.capture(p, Frames(128)))
  playing = Some(p)
  let pending = p.compile(@mini.compile("s(\"burst\")"))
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
    @render.capture(p, Frames(128)).samples,
    @render.audio(@mini.compile(source), length=Frames(256)).samples[256:],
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
  let left = "note(\"C4 ~\").s(\"burst\")"
  let right = "note(\"~ E4\").s(\"ping\")"
  for
    (layer, expected, score) in [
      ("both", ["burst", "ping"], "stack(\{left}, \{right})"),
      ("first", ["burst"], left),
      ("second", ["ping"], right),
    ] {
    let cue = p.compile(
      @mini.compile(source.replace(old="both.s", new=layer + ".s")),
    )
    assert_eq(cue.samples().map(s => s.sound.name()), expected)
    cue.start()
    assert_eq(
      @render.capture(p, Cycles(1)).samples,
      @render.audio(@mini.compile("bpm(960); " + score)).samples,
    )
  }
}
