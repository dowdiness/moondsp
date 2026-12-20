///|
test "rendering a separate cut leaves the live performance sample-exact" {
  let live = player()
  let control = player()
  for p in [live, control] {
    p.compile("note(\"C4\").room(0.6)").start()
    for _ in 0..<5 {
      assert_eq(p.process(), None)
    }
    p.compile("note(\"D4\")").replace()
  }
  let before = live.sample_position()
  let audio = @render.audio(
    "note(\"C4 E4 G4\")",
    sample_rate=44100,
    length=Frames(257L),
  )
  assert_eq(audio.sample_rate(), 44100)
  assert_eq(audio.frames(), 257)
  assert_true(audio.samples().any(s => s != 0.0))
  assert_eq(live.sample_position(), before)
  assert_true(live.state() is Playing)
  assert_eq(live.process(), None)
  assert_eq(control.process(), None)
  assert_eq(live.output().left(), control.output().left())
  assert_eq(live.output().right(), control.output().right())
}

///|
test "each layer keeps its own evolving controls across sequence and reverse" {
  let up = @mini.parse("note(\"60\").gain(saw)")
  let down = up.rev()
  let left = @score.sequence([up, down])
  let right = @score.sequence([down, up])
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let layered = left + right
  let entries = layered.snapshot().entries()
  assert_eq(entries.length(), 2)
  let a = entries[0].query(arc)
  let b = entries[1].query(arc)
  assert_eq(a.length(), 2)
  assert_eq(b.length(), 2)
  for i in 0..<2 {
    let at = @time.Rational(1L + i.to_int64() * 4L, 8L)
    let first = a[i].controls().trace(Gain).unwrap().value_at(at).get().unwrap()
    let second = b[i]
      .controls()
      .trace(Gain)
      .unwrap()
      .value_at(at)
      .get()
      .unwrap()
    assert_eq(first, if i == 0 { 0.25 } else { 0.75 })
    assert_eq(second, 1.0 - first)
  }
  let twice = @pattern.TimeScale(@time.Rational::from_int(2))
  let first = up.fast(twice).snapshot().query(arc)[0]
  let slower = up.slow(twice).snapshot().query(arc)[0]
  let at = @time.Rational(1L, 4L)
  assert_eq(first.controls().trace(Gain).unwrap().value_at(at).get(), Some(0.5))
  assert_eq(
    slower.controls().trace(Gain).unwrap().value_at(at).get(),
    Some(0.125),
  )
}

///|
test "a sustained note's gain keeps changing after its onset" {
  let source = "note(\"60\").hold(2).gain(saw)"
  let direct = @render.audio(source)
  let composed = @render.audio(@mini.parse(source) + @score.rest())
  for audio in [direct, composed] {
    assert_eq(audio.frames(), 96000)
    let early = energy(audio.samples(), 5000, 10000)
    let late = energy(audio.samples(), 72000, 77000)
    assert_true(early > 0.0 && late > 3.0 * early)
  }
  assert_true(direct.samples() == composed.samples())
}

///|
test "a song defaults to a full pass with rests, even when it repeats" {
  let verse = @song.section(
    "verse",
    @score.note(60.0, instrument=@sound.Instrument::pluck()),
  )
  let bridge = @song.section("bridge", @score.rest(), cycles=2)
  let song = @song.arrange([verse, bridge, verse])
  let pass = @render.audio(song, bpm=480.0)
  let repeat = @render.audio(song.repeat(), bpm=480.0)
  assert_eq(pass.frames(), 96000)
  assert_true(repeat.samples() == pass.samples())
  assert_true(energy(pass.samples(), 0, 1000) > 0.1)
  assert_true(energy(pass.samples(), 72000, 73000) > 0.1)
  let mini = @render.audio(
    "song(bpm(240),section(\"a\",1/2,note(\"60\")),part(\"p\",\"a\")).repeat()",
  )
  assert_eq(mini.frames(), 24000)
}

///|
test "MoonBit and Mini use the same drum and instrument routing" {
  for drum in @sound.Drum::all() {
    let direct = @render.audio("s(\"\{drum.name()}\")", length=Frames(513L))
    let typed = @render.audio(@score.hit(drum), length=Frames(513L))
    assert_true(typed.samples().any(s => s != 0.0))
    assert_true(typed.samples() == direct.samples())
  }
  for instrument in @sound.Instrument::all() {
    let direct = @render.audio(
      "note(\"C4\").s(\"\{instrument.name()}\")",
      length=Frames(513L),
    )
    let typed = @render.audio(
      @score.note(60.0, instrument~),
      length=Frames(513L),
    )
    assert_true(typed.samples().any(s => s != 0.0))
    assert_true(typed.samples() == direct.samples())
  }
}

///|
test "the same built-in samples sound in Mini and typed compositions" {
  let catalog = @sound.Catalog::standard()
  for name in ["ping", "burst", "piano_c4", "kalimba_g5"] {
    let sample = catalog.resolve(name).unwrap()
    let direct = @render.audio("s(\"\{name}\")", length=Frames(4096L))
    let typed = @render.audio(@score.sample(sample), length=Frames(4096L))
    assert_true(energy(typed.samples(), 0, 4096) > 0.01)
    assert_true(typed.samples() == direct.samples())
  }
  let shifted = @render.audio(
    "note(\"C4\").s(\"mbira_e3\")",
    sample_rate=44100,
    length=Frames(4096L),
  )
  let typed = @render.audio(
    @score.sample("mbira_e3", pitch=60),
    sample_rate=44100,
    length=Frames(4096L),
  )
  assert_true(energy(shifted.samples(), 0, 4096) > 0.01)
  assert_true(typed.samples() == shifted.samples())
  try @score.sample("imaginary") catch {
    UnknownSample("imaginary") => ()
    e => raise e
  } noraise {
    _ => fail("a name outside the standard catalog")
  }
}

///|
test "Mini and MoonBit share the same mix, delay tempo and kick sidechain" {
  let lead = "note(\"C4 E4\").s(\"piano_c4\").delay(0.7).room(0.4).pan(saw)"
  let bass = "note(\"C2 G2\").s(\"bass\").duck(0.95)"
  let direct = @render.audio("bpm(151); s(\"bd sd\") + " + lead + " + " + bass)
  let beat = @score.sequence([@score.hit(Bd), @score.hit(Sd)])
  let music = beat + @mini.parse(lead) + @mini.parse(bass)
  let composed = @render.audio(music, bpm=151)
  assert_true(energy(composed.samples(), 40000, 60000) > 1.0)
  assert_true(composed.samples() == direct.samples())
}

///|
test "a foreign catalog cannot alias a sample already in the same slot" {
  let standard = @sound.Catalog::standard().at(0).unwrap()
  let other = @sound.Catalog::empty()
    .add(
      name=@sound.SampleName::parse("outside").unwrap(),
      root=@moondsp.RootPitch(69.0),
    )
    .unwrap()
    .at(0)
    .unwrap()
  let music = @score.sample(standard) + @score.sample(other)
  try @render.audio(music, length=Frames(128L)) catch {
    @render.RenderError::InvalidSource(_) => ()
    error => raise error
  } noraise {
    _ => fail("a foreign sample must not play the built-in waveform")
  }
}

///|
test "a non-finite pitch cannot trigger a default note or sample" {
  let sample = @sound.Catalog::standard().resolve("ping").unwrap()
  for pitch in [@double.not_a_number, @double.neg_infinity, @double.infinity] {
    for music in [@score.note(pitch), @score.sample(sample, pitch~)] {
      try @render.audio(music, length=Frames(128L)) catch {
        @render.RenderError::InvalidSource(_) => ()
        error => raise error
      } noraise {
        _ => fail("non-finite pitch became a playable event")
      }
    }
  }
  let audio = @render.audio(@score.note(60.5), length=Frames(128L))
  assert_true(audio.samples().any(sample => sample != 0.0))
}

///|
test "cycle lengths use the same endpoint as playback at a fractional tempo" {
  let bpm = 137.125
  let source = "bpm(137.125); note(\"C4 E4 G4\")"
  let p = player()
  let cue = p.compile(source)
  let expected = p.sample_at(cue.score(), @time.Rational::from_int(2)).unwrap()
  cue.start()
  let captured = @render.capture(p, Cycles(2))
  let direct = @render.audio(source, length=Cycles(2))
  let phrase = @mini.parse("note(\"C4 E4 G4\")")
  let composed = @render.audio(phrase, bpm~, length=Cycles(2))
  assert_eq(captured.frames().to_int64(), expected)
  assert_eq(direct.frames(), captured.frames())
  assert_eq(composed.frames(), captured.frames())
  assert_true(captured.samples() == direct.samples())
  assert_true(composed.samples() == direct.samples())
}

///|
test "seconds round once at the output rate and frames stay exact" {
  let music = @score.note(60.0)
  let seconds = @render.audio(music, sample_rate=44100, length=Seconds(0.002))
  assert_eq(seconds.frames(), 88)
  let frames = @render.audio(music, sample_rate=44100, length=Frames(88))
  assert_true(seconds.samples() == frames.samples())
  let mini = @render.audio(
    "note(\"C4\")",
    sample_rate=44100,
    length=Seconds(0.006),
  )
  assert_eq(mini.frames(), 265)
  let p = player()
  p.compile("note(\"C4\")").start()
  assert_eq(@render.capture(p, Seconds(0.0)).frames(), 0)
  assert_eq(@render.capture(p, Cycles(0)).frames(), 0)
  assert_eq(p.sample_position(), 0.0)
  assert_eq(@render.capture(p, Seconds(0.125)).frames(), 6000)
  p.set_tempo(@transport.Tempo(240.0))
  assert_eq(@render.capture(p, Cycles(1)).frames(), 48000)
}

///|
test "invalid recording lengths leave an active player untouched" {
  let p = player()
  p.compile("note(\"C4\")").start()
  assert_eq(p.process(), None)
  let before = p.sample_position()
  for
    length in [
      @render.Cycles(-1),
      Cycles(2147483647),
      Seconds(-0.0000001),
      Seconds(@double.not_a_number),
      Seconds(@double.infinity),
      Seconds(@double.neg_infinity),
      Seconds(@double.max_value),
      Frames(-1L),
    ] {
    try @render.capture(p, length) catch {
      @render.CaptureError::InvalidLength(_) => ()
      error => raise error
    } noraise {
      _ => fail("invalid capture length")
    }
    try @render.audio(@score.rest(), length~) catch {
      @render.RenderError::InvalidLength(_) => ()
      error => raise error
    } noraise {
      _ => fail("invalid recording length")
    }
    assert_eq(p.sample_position(), before)
    assert_true(p.state() is Playing)
  }
}

///|
test "one-shot render validates sizes and music before rendering" {
  for block_size in [-1, 0, 65537, 2147483647] {
    try @render.player(block_size~) catch {
      @render.RenderError::InvalidBlockSize(count) =>
        assert_eq(count, block_size)
      error => raise error
    } noraise {
      _ => fail("invalid block size")
    }
  }
  for frames in [-1L, 1073741824L, 9223372036854775807L] {
    try @render.audio("note(", length=Frames(frames)) catch {
      @render.RenderError::InvalidLength(Frames(n)) => assert_eq(n, frames)
      error => raise error
    } noraise {
      _ => fail("invalid frame count")
    }
  }
  for sample_rate in [-1, 0, 32000, 36000, 384001] {
    try @render.audio(@score.rest(), sample_rate~) catch {
      @render.RenderError::InvalidSampleRate(rate) =>
        assert_eq(rate, sample_rate)
      error => raise error
    } noraise {
      _ => fail("invalid sample rate")
    }
  }
  assert_eq(
    @render.audio("note(\"60\")", sample_rate=36001, length=Frames(1L)).sample_rate(),
    36001,
  )
  try @render.audio(@score.hit(Bd), bpm=0) catch {
    @render.RenderError::InvalidTempo(_) => ()
    error => raise error
  } noraise {
    _ => fail("invalid tempo")
  }
  try @render.audio("note(", length=Frames(0L)) catch {
    @render.RenderError::InvalidSource(Mistake(_, _)) => ()
    error => raise error
  } noraise {
    _ => fail("a zero-length render must still check the source")
  }
  assert_eq(
    @render.audio("note(\"60\")", length=Frames(0L)).samples().length(),
    0,
  )
  assert_eq(
    @render.audio(@score.rest(), length=Frames(0L)).samples().length(),
    0,
  )
}

///|
test "songs carry the written tempo into a recording, even after edits" {
  let body = "section(\"a\",1,note(\"C4 E4 G4\")),part(\"intro\",\"a\")"
  for text in ["song(bpm(60)," + body + ")", "bpm(60); song(" + body + ")"] {
    let song = @mini.parse_song(text)
    let once = @render.audio(song)
    assert_eq(once.frames(), 192000)
    assert_true(once.samples() == @render.audio(text).samples())
    let edited = song.map(music => music.rev())
    assert_eq(edited.bpm(), Some(60.0))
    assert_eq(@render.audio(edited.repeat()).frames(), 192000)
    assert_eq(@render.audio(song, bpm=120).frames(), 96000)
    assert_eq(@render.audio(song).frames(), 192000)
  }
}

///|
test "typing the phrase or writing Mini produces the same sound" {
  let phrase = @score.note(60).gain(0.5).fast(2).room(0.3)
  let audio = @render.audio(phrase)
  let text = "note(\"C4\").gain(0.5).fast(2).room(0.3)"
  assert_true(audio.samples() == @render.audio(text).samples())
  let lead = @mini.parse("note(\"C4 E4\").gain(saw).pan(-1)")
  let backing = @score.hit(Bd)
  let band = (lead + backing).pan(0.4).gain(0.5).duck(0.7).delay(0.25).slow(2)
  let layer = "stack(note(\"C4 E4\").gain(saw).pan(-1),s(\"bd\"))"
  let mix = layer + ".pan(0.4).gain(0.5).duck(0.7).delay(0.25).slow(2)"
  let mixed = @render.audio(band)
  assert_true(mixed.samples() == @render.audio(mix).samples())
  let voices = (lead + lead).gain(0.25)
  let entries = voices.snapshot().pat().entries()
  assert_true(entries[0].entry_key() != entries[1].entry_key())
  let control = @render.audio(lead.gain(0.25) + lead.gain(0.25))
  assert_true(@render.audio(voices).samples() == control.samples())
}

///|
test "exact fractional speeds and invalid adjustments" {
  let hit = @score.hit(Sd)
  let twice = hit.fast(2)
  let ratio = @time.Rational(3L, 2L)
  let equivalent = hit.fast(3).slow(ratio)
  assert_true(
    @render.audio(twice).samples() == @render.audio(equivalent).samples(),
  )
  try hit.slow(0) catch {
    InvalidTimeScale(_) => ()
  } noraise {
    _ => fail("stopped time")
  }
  try hit.room(1.5) catch {
    InvalidControl(ReverbSend, _) => ()
    e => raise e
  } noraise {
    _ => fail("room send above one")
  }
  try hit.pan(@double.not_a_number) catch {
    InvalidControl(Pan, _) => ()
    e => raise e
  } noraise {
    _ => fail("non-finite pan")
  }
}

///|
test "recorded and generated samples follow a standard player across cues" {
  let p = @render.player(sample_rate=44100)
  for name in ["ping", "piano_c4", "burst", "piano_c4"] {
    let text = "note(\"C4\").s(\"\{name}\")"
    let cue = p.compile(text)
    cue.start()
    let audio = @render.capture(p, Frames(4096))
    let expected = @render.audio(text, sample_rate=44100, length=Frames(4096))
    assert_true(energy(audio.samples(), 0, 4096) > 0.01)
    assert_true(audio.samples() == expected.samples())
    assert_true(
      audio.samples() ==
      @render.audio(
        @score.sample(name, pitch=60),
        sample_rate=44100,
        length=Frames(4096),
      ).samples(),
    )
  }
}

///|
test "a missing waveform cannot interrupt a performance or start a silent one" {
  let p = player()
  p.compile("note(\"C4\")").start()
  ignore(p.process())
  let missing = p.compile("s(\"ping\")")
  let position = p.sample_position()
  assert_true(
    raised(() => missing.replace())
    is Some(@player.ReplaceError::Sample(Missing(_))),
  )
  assert_true(
    raised(() => missing.start())
    is Some(@player.StartError::Sample(Missing(_))),
  )
  assert_true(
    raised(() => {
      ignore(missing.start_skipping_leading_silence(max_skip_frames=128U))
    })
    is Some(@player.StartError::Sample(Missing(_))),
  )
  assert_eq(p.sample_position(), position)
  assert_true(p.state() is Playing)
  assert_true(@render.capture(p, Frames(128)).samples().any(v => v != 0.0))
}

///|
priv suberror HostOffline

///|
test "a host can load the needed samples once, outside audio processing" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let requested = []
  let p = @player.Player(ctx, @sounds.standard(), load_sample=sample => {
    requested.push(sample.name())
    if sample.source() is Recorded {
      raise HostOffline
    }
    @sounds.load_generated(store, rate, samples=[sample])
  })
  let cue = p.compile("s(\"ping ping\")")
  ignore(p.compile("s(\"ping\")"))
  assert_eq(requested, [])
  cue.start()
  cue.start()
  ignore(@render.capture(p, Frames(256)))
  assert_eq(requested, ["ping"])
  let burst = @sound.Catalog::standard().resolve("burst").unwrap()
  assert_false(store.has(id=burst.number()))
  let missing = p.compile("s(\"piano_c4\")")
  try missing.replace() catch {
    Sample(LoadFailed(sample, HostOffline)) =>
      assert_eq(sample.name(), "piano_c4")
    e => raise e
  } noraise {
    _ => fail("a host loader failure must be reported")
  }
  assert_eq(p.sample_position(), 256.0)
  assert_true(p.state() is Playing)
  assert_eq(requested, ["ping", "piano_c4"])
}

///|
test "a loader that skips the requested waveform fails before playback" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let p = @player.Player(ctx, @sounds.standard(), load_sample=_ => ())
  let cue = p.compile("s(\"ping\")")
  try cue.start() catch {
    Sample(NotInstalled(sample)) => assert_eq(sample.name(), "ping")
    e => raise e
  } noraise {
    _ => fail("expected an error from the uncommitted load")
  }
  assert_true(p.state() is Empty)
}

///|
test "a preview stops before the next onset, even inside a block" {
  let music = @score.sequence([@score.hit(Bd), @score.hit(Sd)]).fast(100)
  let preview = @render.audio(music, length=Frames(480))
  let kick_only = @render.audio(@score.hit(Bd), length=Frames(480))
  assert_eq(preview.samples(), kick_only.samples())
  let ringing = @render.audio(
    music,
    length=Frames(480),
    ending=LetRing(Frames(128)),
  )
  assert_eq(ringing.samples()[:960], preview.samples())
  let kick_rest = @score.sequence([@score.hit(Bd), @score.rest()]).fast(100)
  assert_eq(
    ringing.samples(),
    @render.audio(kick_rest, length=Frames(480), ending=LetRing(Frames(128))).samples(),
  )
  let continued = @render.audio(
    music,
    length=Frames(480),
    ending=KeepPlaying(Frames(128)),
  )
  assert_false(continued.samples() == ringing.samples())
}

///|
test "a solo needs only its own waveforms across start, replacement and resume" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let player = @player.Player(ctx, @sounds.standard())
  let full = player.compile("let kick = s(\"bd\"); stack(kick, s(\"ping\"))")
  let solo = full.solo(full.score().info.solos()[0]).unwrap()
  solo.start()
  let kick = @render.capture(player, Frames(4096))
  assert_eq(
    kick.samples(),
    @render.audio("s(\"bd\")", length=Frames(4096)).samples(),
  )
  player.pause()
  player.play()
  solo.replace()
  assert_true(
    raised(() => full.replace())
    is Some(@player.ReplaceError::Sample(Missing(_))),
  )
  assert_true(player.state() is Playing)
  assert_eq(player.sample_position(), 4096.0)
}

///|
test "the selected use of a shared phrase determines which sample to load" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let requested = []
  let player = @player.Player(ctx, @sounds.standard(), load_sample=sample => {
    requested.push(sample.name())
    if sample.source() is Recorded {
      raise HostOffline
    }
    @sounds.load_generated(store, rate, samples=[sample])
  })
  let source =
    #|let motif = note("C4 E4");
    #|let keys = motif.s("ping");
    #|song(section("a",1,keys + s("piano_c4")),
    #|     section("b",1,motif.s("burst") + s("mbira_e3")),
    #|     part("intro","a"),part("verse","b")).repeat()
  let full = player.compile(source)
  let score = full.score()
  guard score.info.solos() is [motif, keys, inline] else {
    fail("expected two definitions and an inline layer")
  }
  let intro = score.info.outline()[0].id
  let verse = score.info.outline()[1].id
  fn names(cue : @player.Cue) -> Array[String] {
    cue.samples().map(sample => sample.name())
  }
  let solo = full.solo(motif, part=(intro, 1L)).unwrap()
  assert_true(physical_equal(solo.score(), score))
  assert_eq(names(solo), ["ping"])
  assert_eq(names(full.solo(motif).unwrap()), ["ping", "burst"])
  assert_eq(names(full.solo(keys).unwrap()), ["ping"])
  assert_eq(names(full.solo(motif, part=(verse, 2L)).unwrap()), ["burst"])
  assert_eq(names(full.solo(inline, part=(intro, 1L)).unwrap()), ["piano_c4"])
  assert_eq(names(full.solo(inline, part=(verse, 1L)).unwrap()), ["mbira_e3"])
  assert_eq(requested, [])
  solo.start()
  let take = @render.capture(player, Frames(1024))
  assert_true(take.samples().any(v => v != 0.0))
  assert_eq(requested, ["ping"])
  try full.start() catch {
    Sample(LoadFailed(sample, HostOffline)) =>
      assert_eq(sample.name(), "piano_c4")
    error => raise error
  } noraise {
    _ => fail("the full mix still needs the piano")
  }
  assert_eq(player.sample_position(), 1024.0)
  assert_true(player.state() is Playing)
}

///|
test "a recording uses the score's own tempo, stereo delay and master effects" {
  let source =
    #|bpm(157); delay(0.125,0.25,0.35,0.2); master(0.35,0.45);
    #|song(section("a",1/8,s("bd").room(0.2).delay(0.7)),part("x","a")).repeat()
  let player = @render.player()
  player.compile(source).start()
  let expected = @render.capture(player, Frames(23107))
  let actual = @render.audio(source, length=Frames(23107))
  assert_true(actual.samples().any(v => v != 0.0))
  assert_true(actual.samples() == expected.samples())
}

///|
test "an instrument chosen at a use replaces the phrase's own instrument" {
  let source = "let tune = note(\"C4\").s(\"piano_c4\"); tune.s(\"ping\")"
  let p = @render.player()
  let full = p.compile(source)
  let solo = full.solo(full.score().info.solos()[0]).unwrap()
  for cue in [full, solo] {
    cue.start()
    let take = @render.capture(p, Frames(1024))
    assert_true(
      take.samples() ==
      @render.audio("note(\"C4\").s(\"ping\")", length=Frames(1024)).samples(),
    )
    assert_eq(cue.samples().map(s => s.name()), ["ping"])
  }
}

///|
test "a zero gate silences nested gates while a hold still plays the sample" {
  let p = @render.player()
  let prefix = "let track = s(\"piano_c4\").gate(0); "
  for
    (body, expected) in [
      ("track + s(\"bd\")", []),
      ("track.hold(0.1)", ["piano_c4"]),
      ("track.gate(1)", []),
      ("track.jux(hold(0.2))", ["piano_c4"]),
      ("track.every(2, gate(1))", []),
      ("track.every(2, hold(0.2))", ["piano_c4"]),
    ] {
    let cue = p.compile(prefix + body)
    assert_eq(cue.samples().map(s => s.name()), expected)
    guard cue.score().info.solos() is [first, ..] else { fail("missing track") }
    let solo = cue.solo(first).unwrap()
    assert_eq(solo.samples().map(s => s.name()), expected)
    solo.start()
    let take = @render.capture(p, Frames(1024))
    assert_eq(take.samples().any(x => x != 0), !expected.is_empty(), msg=body)
  }
}

///|
test "a gap in an instrument pattern still needs the previous instrument" {
  let player = @render.player()
  let score = "let part = note(\"C4 E4\").s(\"ping\"); part.s(\"~ burst\")"
  let cue = player.compile(score)
  assert_eq(cue.samples().map(sample => sample.name()), ["ping", "burst"])
  let first = @render.audio("note(\"C4 E4\").s(\"ping\")", length=Frames(1024))
  cue.start()
  assert_eq(@render.capture(player, Frames(1024)).samples(), first.samples())
}

///|
test "an empty rhythm never asks the host for a waveform" {
  let p = @render.player()
  for
    source in [
      "note(\"~\").s(\"piano_c4\")", "note(\"C4(0,8)\").s(\"piano_c4\")", "s(\"piano_c4(0,8)\")",
      "s(\"piano_c4\").degradeBy(1)",
    ] {
    let cue = p.compile(source)
    cue.start()
    let take = @render.capture(p, Frames(512))
    assert_true(take.samples().all(x => x == 0), msg=source)
    assert_true(cue.samples().is_empty(), msg=source)
  }
  let mixed = p.compile("s(\"ping(0,4) burst\")")
  assert_eq(mixed.samples().map(sample => sample.name()), ["burst"])
}

///|
test "simultaneous chord exceeding voice limit is invariant to export length" {
  let chord = @mini.parse(
    "stack(note(\"C3\"),note(\"D3\"),note(\"E3\"),note(\"F3\"),note(\"G3\"),note(\"A3\"),note(\"B3\"),note(\"C4\"),note(\"D4\"),note(\"E4\"),note(\"F4\"),note(\"G4\"),note(\"A4\")).s(\"pluck\")",
  )
  let short_take = @render.audio(chord, length=Frames(64L))
  let long_take = @render.audio(chord, length=Frames(256L))
  assert_eq(short_take.samples(), long_take.samples()[:128].to_owned())
}

///|
test "render.audio matches bit-for-bit across Mini text, @mini.parse, and @score" {
  let text = "note(\"C4 E4 G4\")"
  let from_text = @render.audio(text, length=Frames(4096L), bpm=120.0)
  let from_parse = @render.audio(
    @mini.parse(text),
    length=Frames(4096L),
    bpm=120.0,
  )
  let from_score = @render.audio(
    @score.sequence([@score.note(60), @score.note(64), @score.note(67)]),
    length=Frames(4096L),
    bpm=120.0,
  )
  assert_eq(from_text.samples(), from_parse.samples())
  assert_eq(from_text.samples(), from_score.samples())
  assert_true(from_text.samples().any(s => s != 0))
}

///|
test "parse_song preserves range modifiers, let-bound modifiers, and parenthesized sums" {
  let cases = [
    (
      #|song(section("a",1,chord("C").range("C2 B2")), part("p","a"))
    ),
    (
      #|let keys = chord("C");
      #|song(section("a",1,keys.range("C2 B2")), part("p","a"))
    ),
    (
      #|song(section("a",1,s("bd") + (s("hh"))), part("p","a"))
    ),
    (
      #|let keys = chord("C");
      #|song(section("a",1,keys.range("C2 B2").gain(0.5)), part("p","a"))
    ),
  ]
  for text in cases {
    let from_text = @render.audio(text, length=Frames(4096L))
    let from_song = @render.audio(@mini.parse_song(text), length=Frames(4096L))
    assert_eq(from_text.samples(), from_song.samples())
  }
  // Confirm range("C2 B2") actually changed the rendered audio vs un-ranged chord("C").
  let ranged = @render.audio(
    @mini.parse_song(
      (
        #|song(section("a",1,chord("C").range("C2 B2")), part("p","a"))
      ),
    ),
    length=Frames(4096L),
  )
  let plain = @render.audio(
    @mini.parse_song(
      (
        #|song(section("a",1,chord("C")), part("p","a"))
      ),
    ),
    length=Frames(4096L),
  )
  assert_true(ranged.samples() != plain.samples())
}

///|
test "parsed Mini pattern rejects foreign catalog sample with same name and slot but different root pitch" {
  let name = @sound.SampleName::parse("reviewclip").unwrap()
  let foreign_catalog = @sound.Catalog::standard()
    .add(name~, root=@pitch.RootPitch(12.0))
    .unwrap()
  let playback_catalog = @sound.Catalog::standard()
    .add(name~, root=@pitch.RootPitch(60.0))
    .unwrap()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let p = @player.Player(
    ctx,
    @sounds.standard(),
    catalog=(playback_catalog : &@sound.CatalogReader),
  )
  let foreign_sample = foreign_catalog.resolve("reviewclip").unwrap()
  let from_score_pat = @score.sample(foreign_sample)
  let from_score : Result[@player.Cue, @player.CompileError] = Ok(
    p.compile(from_score_pat),
  ) catch {
    error => Err(error)
  }
  assert_true(from_score is Err(Source(_)))
  let from_mini_pat = @mini.parse("s(\"reviewclip\")", catalog=foreign_catalog)
  let from_mini : Result[@player.Cue, @player.CompileError] = Ok(
    p.compile(from_mini_pat),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini is Err(Source(_)))
  let from_mini_voice_pat = @mini.parse(
    "note(\"60\").s(\"reviewclip\")",
    catalog=foreign_catalog,
  )
  let from_mini_voice : Result[@player.Cue, @player.CompileError] = Ok(
    p.compile(from_mini_voice_pat),
  ) catch {
    error => Err(error)
  }
  assert_true(from_mini_voice is Err(Source(_)))
}

///|
test "render.audio supports offline exports beyond live playback admission limits" {
  // 1. 129-part song (> 128 live occurrence limit).
  let section = @song.section("s", @score.note(60), cycles=1)
  let many = @song.arrange(Array::make(129, section), bpm=120.0)
  let many_audio = @render.audio(many, length=Frames(128L))
  assert_eq(many_audio.frames(), 128)
  // 2. Pattern with period > 1024 cycles (.slow(1025)) exported for 128 frames.
  let slow_audio = @render.audio("note(\"60\").slow(1025)", length=Frames(128L))
  assert_eq(slow_audio.frames(), 128)
  // 3. Repeating song shorter than 128 frames (64 frames at 48 kHz, 120 BPM = 1/1500 cycle).
  let short_song =
    #|song(section("tiny", 1/1500, s("bd")), part("p", "tiny")).repeat()
  let short_audio = @render.audio(short_song, length=Frames(256L))
  assert_eq(short_audio.frames(), 256)
  // 4. Song with a dense second half exported for intro only.
  let dense_song =
    #|song(
    #|  section("intro", 1, note("60")),
    #|  section("dense", 1, s("bd*1024")),
    #|  part("a", "intro"),
    #|  part("b", "dense")
    #|)
  let intro_audio = @render.audio(dense_song, length=Frames(256L))
  assert_eq(intro_audio.frames(), 256)
}
