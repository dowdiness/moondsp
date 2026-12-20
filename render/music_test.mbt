///|
test "a MoonBit phrase plays, changes live, and renders without routing code" {
  let notes = [@score.note(60.0), @score.rest(), @score.note(67.0)]
  let melody = @score.sequence(notes)
  notes.clear()
  let drums = @score.hit(Bd)
  let music : @score.Pattern = melody + drums
  let audio = @render.music(music, length=Frames(257L))
  assert_eq(audio.sample_rate(), 48000)
  assert_eq(audio.frames(), 257)
  assert_eq(audio.samples().length(), 514)
  assert_true(energy(audio.samples(), 0, 257) > 0.1)
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  renderer.play(music)
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  for i in 0..<128 {
    assert_eq(audio.samples()[i * 2], block.left().get(i) * 0.5)
    assert_eq(audio.samples()[i * 2 + 1], block.right().get(i) * 0.5)
  }
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.sample_counter(), 256L)
  assert_eq(renderer.rejected_note_count(), 0)
}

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
  let audio = @render.mini(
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
  let direct = @render.mini(source)
  let composed = @render.music(@mini.parse(source) + @score.rest())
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
  let pass = @render.music(song, bpm=480.0)
  let repeat = @render.music(song.repeat(), bpm=480.0)
  assert_eq(pass.frames(), 96000)
  assert_true(repeat.samples() == pass.samples())
  assert_true(energy(pass.samples(), 0, 1000) > 0.1)
  assert_true(energy(pass.samples(), 72000, 73000) > 0.1)
  let mini = @render.mini(
    "song(bpm(240),section(\"a\",1/2,note(\"60\")),part(\"p\",\"a\")).repeat()",
  )
  assert_eq(mini.frames(), 24000)
}

///|
test "MoonBit and Mini use the same drum and instrument routing" {
  for drum in @sound.Drum::all() {
    let direct = @render.mini("s(\"\{drum.name()}\")", length=Frames(513L))
    let typed = @render.music(@score.hit(drum), length=Frames(513L))
    assert_true(typed.samples().any(s => s != 0.0))
    assert_true(typed.samples() == direct.samples())
  }
  for instrument in @sound.Instrument::all() {
    let direct = @render.mini(
      "note(\"C4\").s(\"\{instrument.name()}\")",
      length=Frames(513L),
    )
    let typed = @render.music(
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
    let direct = @render.mini("s(\"\{name}\")", length=Frames(4096L))
    let typed = @render.music(@score.sample(sample), length=Frames(4096L))
    assert_true(energy(typed.samples(), 0, 4096) > 0.01)
    assert_true(typed.samples() == direct.samples())
  }
  let shifted = @render.mini(
    "note(\"C4\").s(\"mbira_e3\")",
    sample_rate=44100,
    length=Frames(4096L),
  )
  let typed = @render.music(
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
  let direct = @render.mini("bpm(151); s(\"bd sd\") + " + lead + " + " + bass)
  let beat = @score.sequence([@score.hit(Bd), @score.hit(Sd)])
  let music = beat + @mini.parse(lead) + @mini.parse(bass)
  let composed = @render.music(music, bpm=151)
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
  try @render.music(music, length=Frames(128L)) catch {
    @render.RenderError::Sample(ForeignCatalog(sample)) =>
      assert_eq(sample, other)
    error => raise error
  } noraise {
    _ => fail("a foreign sample must not play the built-in waveform")
  }
  // An onset at 47.5 frames belongs to the next block at frame 48.
  let upcoming = @score.sequence([@score.hit(Bd), @score.sample(other)]).fast(
    @time.Rational(96000, 95),
  )
  assert_eq(@render.music(upcoming, length=Frames(48)).frames(), 48)
  try @render.music(upcoming, length=Frames(49)) catch {
    Sample(ForeignCatalog(sample)) => assert_eq(sample, other)
    e => raise e
  } noraise {
    _ => fail("the carried onset must check its waveform")
  }
}

///|
test "a non-finite pitch cannot trigger a default note or sample" {
  let sample = @sound.Catalog::standard().resolve("ping").unwrap()
  for pitch in [@double.not_a_number, @double.neg_infinity, @double.infinity] {
    for music in [@score.note(pitch), @score.sample(sample, pitch~)] {
      try @render.music(music, length=Frames(128L)) catch {
        @render.RenderError::RejectedNotes(1) => ()
        error => raise error
      } noraise {
        _ => fail("non-finite pitch became a playable event")
      }
    }
  }
  let audio = @render.music(@score.note(60.5), length=Frames(128L))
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
  let direct = @render.mini(source, length=Cycles(2))
  let phrase = @mini.parse("note(\"C4 E4 G4\")")
  let composed = @render.music(phrase, bpm~, length=Cycles(2))
  assert_eq(captured.frames().to_int64(), expected)
  assert_eq(direct.frames(), captured.frames())
  assert_eq(composed.frames(), captured.frames())
  assert_true(captured.samples() == direct.samples())
  assert_true(composed.samples() == direct.samples())
}

///|
test "seconds round once at the output rate and frames stay exact" {
  let music = @score.note(60.0)
  let seconds = @render.music(music, sample_rate=44100, length=Seconds(0.002))
  assert_eq(seconds.frames(), 88)
  let frames = @render.music(music, sample_rate=44100, length=Frames(88))
  assert_true(seconds.samples() == frames.samples())
  let mini = @render.mini(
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
    try @render.music(@score.rest(), length~) catch {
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
    try @render.mini("note(", length=Frames(frames)) catch {
      @render.RenderError::InvalidLength(Frames(n)) => assert_eq(n, frames)
      error => raise error
    } noraise {
      _ => fail("invalid frame count")
    }
  }
  for sample_rate in [-1, 0, 32000, 36000, 384001] {
    try @render.music(@score.rest(), sample_rate~) catch {
      @render.RenderError::InvalidSampleRate(rate) =>
        assert_eq(rate, sample_rate)
      error => raise error
    } noraise {
      _ => fail("invalid sample rate")
    }
  }
  assert_eq(
    @render.mini("note(\"60\")", sample_rate=36001, length=Frames(1L)).sample_rate(),
    36001,
  )
  try @render.music(@score.hit(Bd), bpm=0) catch {
    @render.RenderError::InvalidTempo(_) => ()
    error => raise error
  } noraise {
    _ => fail("invalid tempo")
  }
  try @render.mini("note(", length=Frames(0L)) catch {
    @render.RenderError::InvalidSource(Mistake(_, _)) => ()
    error => raise error
  } noraise {
    _ => fail("a zero-length render must still check the source")
  }
  assert_eq(
    @render.mini("note(\"60\")", length=Frames(0L)).samples().length(),
    0,
  )
  assert_eq(
    @render.music(@score.rest(), length=Frames(0L)).samples().length(),
    0,
  )
}

///|
test "songs carry the written tempo into a recording, even after edits" {
  let body = "section(\"a\",1,note(\"C4 E4 G4\")),part(\"intro\",\"a\")"
  for text in ["song(bpm(60)," + body + ")", "bpm(60); song(" + body + ")"] {
    let song = @mini.parse_song(text)
    let once = @render.music(song)
    assert_eq(once.frames(), 192000)
    assert_true(once.samples() == @render.mini(text).samples())
    let edited = song.map(music => music.rev())
    assert_eq(edited.bpm(), Some(60.0))
    assert_eq(@render.music(edited.repeat()).frames(), 192000)
    assert_eq(@render.music(song, bpm=120).frames(), 96000)
    assert_eq(@render.music(song).frames(), 192000)
  }
}

///|
test "MoonBit songs bring their tempo to the offline renderer" {
  let verse = @song.section("verse", @score.note(60))
  let tune = @song.arrange([verse], bpm=80)
  let snapshot = @scheduler.PlaybackSnapshot(tune.repeat())
  assert_eq(snapshot.bpm(), Some(80.0))
  assert_eq(@render.music(snapshot).frames(), 144000)
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let renderer = @sounds.standard().offline_renderer(ctx)
  renderer.play(snapshot)
  assert_eq(renderer.bpm(), 80.0)
  renderer.play(tune, tempo=@transport.Tempo(70))
  assert_eq(renderer.bpm(), 70.0)
  renderer.play(tune)
  assert_eq(renderer.bpm(), 80.0)
  let too_fast = @song.arrange([verse], bpm=1100)
  try renderer.play(too_fast) catch {
    InvalidTempo(1100.0) => ()
    e => raise e
  } noraise {
    _ => fail("played an unsupported tempo")
  }
  assert_eq(renderer.bpm(), 80.0)
  assert_eq(@render.music(too_fast, bpm=120).frames(), 96000)
  renderer.play(@song.arrange([verse]))
  assert_eq(renderer.bpm(), 80.0)
}

///|
test "typing the phrase or writing Mini produces the same sound" {
  let phrase = @score.note(60).gain(0.5).fast(2).room(0.3)
  let audio = @render.music(phrase)
  let text = "note(\"C4\").gain(0.5).fast(2).room(0.3)"
  assert_true(audio.samples() == @render.mini(text).samples())
  let lead = @mini.parse("note(\"C4 E4\").gain(saw).pan(-1)")
  let backing = @score.hit(Bd)
  let band = (lead + backing).pan(0.4).gain(0.5).duck(0.7).delay(0.25).slow(2)
  let layer = "stack(note(\"C4 E4\").gain(saw).pan(-1),s(\"bd\"))"
  let mix = layer + ".pan(0.4).gain(0.5).duck(0.7).delay(0.25).slow(2)"
  let mixed = @render.music(band)
  assert_true(mixed.samples() == @render.mini(mix).samples())
  let voices = (lead + lead).gain(0.25)
  let entries = voices.snapshot().pat().entries()
  assert_true(entries[0].entry_key() != entries[1].entry_key())
  let control = @render.music(lead.gain(0.25) + lead.gain(0.25))
  assert_true(@render.music(voices).samples() == control.samples())
}

///|
test "exact fractional speeds and invalid adjustments" {
  let hit = @score.hit(Sd)
  let twice = hit.fast(2)
  let ratio = @time.Rational(3L, 2L)
  let equivalent = hit.fast(3).slow(ratio)
  assert_true(
    @render.music(twice).samples() == @render.music(equivalent).samples(),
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
    let expected = @render.mini(text, sample_rate=44100, length=Frames(4096))
    assert_true(energy(audio.samples(), 0, 4096) > 0.01)
    assert_true(audio.samples() == expected.samples())
    assert_true(
      audio.samples() ==
      @render.music(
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
test "a missing sample leaves the offline block and its pending edit available to retry" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let p = @sounds.standard().offline_renderer(ctx)
  let reference = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  let expected = ctx.make_stereo_buffer()
  // First onset at frame 0 (synth), second onset at frame 192 (missing waveform "ping").
  let phrase = @mini.parse("note(\"C4\").pan(saw)") +
    @score.sequence([@score.rest(), @score.sample("ping")]).fast(250)
  for renderer in [p, reference] {
    renderer.play(phrase)
    assert_true(renderer.render(output=block.mut_view(end=80)) is Completed)
  }
  let voices = p.active_note_count()
  assert_true(voices > 0)
  try p.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    e => raise e
  } noraise {
    _ => fail("the block needs a waveform")
  }
  assert_eq(p.sample_counter(), 80L)
  assert_eq(p.active_note_count(), voices)
  assert_true(block.view().left().all(v => v == 0.0))
  assert_true(block.view().right().all(v => v == 0.0))
  @sounds.load_generated(store, rate)
  for _ in 0..<4 {
    assert_true(reference.render(output=expected.mut_view()) is Completed)
    assert_true(p.render(output=block.mut_view()) is Completed)
    assert_eq(block.view().left(), expected.view().left())
    assert_eq(block.view().right(), expected.view().right())
  }
}

///|
test "short offline reads preserve scheduled control changes and simultaneous onsets" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  let melody = @mini.parse(
    "note(\"C4 G4\").pan(saw).gain(sine).lpf(saw.range(320,6500))",
  )
  let rhythm = @mini.parse("s(\"bd hh sd hh\").fast(56)")
  // At 120 BPM, 375 repetitions of the two notes put an onset on
  // every control update. Other rates put them between updates.
  for music in [melody, melody.fast(375), melody.fast(150) + rhythm] {
    renderer.play(music)
    let expected = @render.music(music, length=Frames(12800)).samples()
    let mut position = 0
    while position < 12800 {
      let n = (position % 128 + 17).min(128).min(12800 - position)
      assert_true(renderer.render(output=block.mut_view(end=n)) is Completed)
      for i in 0..<n {
        let offset = (position + i) * 2
        assert_eq(block.left().get(i) * 0.5, expected[offset])
        assert_eq(block.right().get(i) * 0.5, expected[offset + 1])
      }
      position += n
      assert_eq(renderer.sample_counter(), position.to_int64())
    }
  }
}

///|
test "a preview stops before the next onset, even inside a block" {
  let music = @score.sequence([
    @score.hit(Bd),
    @score.note(@double.not_a_number),
  ]).fast(1000)
  let preview = @render.music(music, length=Frames(48))
  assert_true(preview.samples().any(v => v != 0.0))
  let ringing = @render.music(
    music,
    length=Frames(48),
    ending=LetRing(Frames(128)),
  )
  assert_true(ringing.samples()[:96] == preview.samples())
  for
    (frames, ending) in (
      [(49L, Cut), (48L, KeepPlaying(Frames(1)))] :
      Array[(Int64, @render.Ending)]) {
    try @render.music(music, length=Frames(frames), ending~) catch {
      RejectedNotes(1) => ()
      e => raise e
    } noraise {
      _ => fail("the next frame includes an invalid onset")
    }
  }
}

///|
test "a finite recording needs the requested interval, even for a long phrase" {
  let phrase = @score.note(60).slow(1025)
  let song = @song.arrange([@song.section("intro", phrase)])
  let expected = @render.music(song, length=Frames(128))
  assert_true(expected.samples().any(x => x != 0.0))
  let clip = @render.music(phrase, length=Frames(128))
  assert_eq(clip.samples(), expected.samples())
  let mini = @render.mini("note(\"C4\").slow(1025)", length=Frames(128))
  assert_eq(mini.samples(), expected.samples())
  // Individually short phrases can have a very long common period.
  let phrase = @score.sequence([
    @score.note(60).slow(31),
    @score.note(65).slow(37),
  ])
  let clip = @render.music(phrase)
  assert_eq(clip.frames(), 96000)
  assert_true(clip.samples().any(x => x != 0.0))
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
    @render.mini("s(\"bd\")", length=Frames(4096)).samples(),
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
test "a skipped gate never requests a sample and hold can still play it" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  renderer.play(@mini.parse("s(\"bd\") + s(\"ping\").gate(0)"))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_true(block.view().left().any(x => x != 0.0))
  renderer.play(@mini.parse("s(\"ping\").gate(0).hold(0.5)"))
  try renderer.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    e => raise e
  } noraise {
    _ => fail("an explicit hold still plays the sample")
  }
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
test "a silent sample in another catalog is never resolved for the recording" {
  let catalog = @sound.Catalog::empty()
    .add(
      name=@sound.SampleName::parse("outside").unwrap(),
      root=@moondsp.RootPitch(69),
    )
    .unwrap()
  let beat = @mini.parse("s(\"bd\") + s(\"outside\").gate(0)", catalog~)
  let actual = @render.music(beat, length=Frames(128))
  let expected = @render.music(@score.hit(Bd), length=Frames(128))
  assert_eq(actual.samples(), expected.samples())
  // This sample would dispatch on frame 128, rounded from 127.66.
  let later = @mini.parse("s(\"~ outside\").fast(94)", catalog~)
  let ring = @render.music(
    later,
    bpm=480,
    length=Frames(128),
    ending=LetRing(Frames(128)),
  )
  assert_true(ring.samples().all(s => s == 0))
  try
    @render.music(
      later,
      bpm=480,
      length=Frames(128),
      ending=KeepPlaying(Frames(1)),
    )
  catch {
    Sample(error) => assert_eq(error.sample().name(), "outside")
    error => raise error
  } noraise {
    _ => fail("the next frame should need the foreign sample")
  }
}

///|
test "a recording evaluates the actual tempo without reserving live-edit headroom" {
  let phrase = "s(\"bd\").fast(30000)"
  let player = @render.player()
  assert_true(
    raised(() => ignore(player.compile(phrase)))
    is Some(@player.CompileError::Source(OverLimit(_))),
  )
  let expected = @render.music(@mini.parse(phrase), length=Frames(128))
  let audio = @render.mini(phrase, length=Frames(128))
  assert_eq(audio.samples(), expected.samples())
}

///|
test "a recording can span more parts than a live performance" {
  fn arrangement(count : Int32) -> String {
    let parts = [ for i in 0..<count => "part(\"p\{i}\",\"a\")" ].join(",")
    "song(section(\"a\",1/1500,s(\"bd\")),\{parts})"
  }

  let player = @render.player()
  ignore(player.compile(arrangement(128)))
  let song = arrangement(129)
  try player.compile(song) catch {
    Source(OverLimit(Occurrences)) => ()
    error => fail(error.message())
  } noraise {
    _ => fail("expected the live arrangement limit")
  }
  let audio = @render.mini(song)
  assert_eq(audio.frames(), 129 * 64)
  assert_eq(audio.samples(), @render.music(@mini.parse_song(song)).samples())
}

///|
test "shared phrases use the offline work budget through lowering" {
  fn layered(depth : Int32) -> String {
    let source = StringBuilder()
    source <+ "let a0=s(\"~ bd\");"
    for i in 1..<=depth {
      source <+ "let a\{i}=a\{i - 1}+a\{i - 1};"
    }
    source <+ "a\{depth} + s(\"sd\")"
    source.to_string()
  }

  // All the shared kicks rest during this take.
  let source = layered(6)
  let audio = @render.mini(source, length=Frames(128))
  assert_eq(
    audio.samples(),
    @render.mini("s(\"sd\")", length=Frames(128)).samples(),
  )
  assert_eq(
    audio.samples(),
    @render.music(@mini.parse(source), length=Frames(128)).samples(),
  )
  assert_true(
    raised(() => ignore(@render.mini(layered(10), length=Frames(128))))
    is Some(@render.RenderError::InvalidSource(OverLimit(PatternExpansion(_)))),
  )
}

///|
test "a song can repeat inside one recording block" {
  let source = "song(section(\"a\",1/1500,s(\"bd\")),part(\"intro\",\"a\"))"
  let song = @mini.parse_song(source)
  let text = source + ".repeat()"
  // One pass is 64 frames at 48 kHz. A recording may include many passes.
  let player = @render.player()
  assert_true(
    raised(() => ignore(player.compile(text)))
    is Some(@player.CompileError::Refused(Unfit(RepeatShorterThanBlock))),
  )
  let once = @render.mini(text)
  assert_eq(once.frames(), 64)
  assert_eq(once.samples(), @render.music(song).samples())
  let repeated = @render.mini(text, length=Frames(257))
  let composed = @render.music(song.repeat(), length=Frames(257))
  assert_eq(repeated.samples(), composed.samples())
  let single = @render.music(song, length=Frames(257))
  assert_false(single.samples() == repeated.samples())
}

///|
test "a recording uses the score's own tempo, stereo delay and master effects" {
  let source =
    #|bpm(157); delay(0.125,0.25,0.35,0.2); master(0.35,0.45);
    #|song(section("a",1/8,s("bd").room(0.2).delay(0.7)),part("x","a")).repeat()
  let player = @render.player()
  player.compile(source).start()
  let expected = @render.capture(player, Frames(23107))
  let actual = @render.mini(source, length=Frames(23107))
  assert_true(actual.samples().any(v => v != 0.0))
  assert_true(actual.samples() == expected.samples())
}

///|
test "a repeated song must advance at least one frame per pass" {
  let source = "song(section(\"a\",1/192000,s(\"bd\")),part(\"intro\",\"a\"))"
  let repeat = @mini.parse_song(source).repeat()
  assert_eq(@render.music(repeat, length=Frames(0)).frames(), 0)
  try @render.music(repeat, length=Frames(8)) catch {
    InvalidMusic(RepeatShorterThanFrame) => ()
    error => raise error
  } noraise {
    _ => fail("a sub-sample loop would allow unbounded repetitions per frame")
  }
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
      @render.mini("note(\"C4\").s(\"ping\")", length=Frames(1024)).samples(),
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
  let first = @render.mini("note(\"C4 E4\").s(\"ping\")", length=Frames(1024))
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
test "a carried sample is checked in its dispatch block and survives a retry" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  // The first attack is at frame 48000 / 376, rounded up to 128.
  renderer.play(
    @score.sequence([@score.rest(), @score.sample("ping")]).fast(376),
  )
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_true(block.view().left().all(s => s == 0))
  renderer.set_tempo(@transport.Tempo(60))
  try renderer.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    error => raise error
  } noraise {
    _ => fail("the earlier attack must still be dispatched")
  }
  assert_eq(renderer.sample_counter(), 128L)
  assert_eq(renderer.active_note_count(), 0)
  @sounds.load_generated(store, rate)
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(block.view().left().any(s => s != 0))
}

///|
test "a short take need not reach the end of an exceptionally long arrangement" {
  let phrase = @score.note(60)
  let song = @song.arrange([@song.section("verse", phrase, cycles=200000000)])
  let sample = @render.music(song, length=Frames(128))
  assert_eq(
    sample.samples(),
    @render.music(phrase, length=Frames(128)).samples(),
  )
  try @render.music(song) catch {
    TooLong => ()
    e => raise e
  } noraise {
    _ => fail("the whole song would not fit in a recording")
  }
}

///|
test "simultaneous chord exceeding voice limit is invariant to export length" {
  let chord = @mini.parse(
    "stack(note(\"C3\"),note(\"D3\"),note(\"E3\"),note(\"F3\"),note(\"G3\"),note(\"A3\"),note(\"B3\"),note(\"C4\"),note(\"D4\"),note(\"E4\"),note(\"F4\"),note(\"G4\"),note(\"A4\")).s(\"pluck\")",
  )
  let short_take = @render.music(chord, length=Frames(64L))
  let long_take = @render.music(chord, length=Frames(256L))
  assert_eq(short_take.samples(), long_take.samples()[:128].to_owned())
}

///|
test "render.audio renders Mini text consistently with render.mini" {
  let via_audio = @render.audio("note(\"C4 E4 G4\").s(\"pluck\")")
  let via_mini = @render.mini("note(\"C4 E4 G4\").s(\"pluck\")")
  assert_eq(via_audio.sample_rate(), via_mini.sample_rate())
  assert_eq(via_audio.frames(), via_mini.frames())
  assert_true(via_audio.samples().any(s => s != 0))
  let with_tail = @render.audio(
    "note(\"C4\").s(\"pluck\")",
    ending=LetRing(Seconds(0.25)),
    bpm=120.0,
  )
  assert_true(with_tail.frames() > via_audio.frames() / 2)
}

///|
test "render.audio renders @score.Pattern directly via @player.Source" {
  let pattern = @score.sequence([
    @score.note(60),
    @score.note(64),
    @score.note(67),
  ])
  let via_audio = @render.audio(pattern, length=Cycles(1), bpm=120.0)
  let via_music = @render.music(pattern, length=Cycles(1), bpm=120.0)
  assert_eq(via_audio.sample_rate(), via_music.sample_rate())
  assert_eq(via_audio.frames(), via_music.frames())
  assert_true(via_audio.samples().any(s => s != 0))
}

///|
test "render.audio renders @song.Song[@score.Pattern] directly via @player.Source" {
  let verse = @song.section("verse", @score.note(60), cycles=2)
  let chorus = @song.section("chorus", @score.note(67), cycles=1)
  let arrangement = @song.arrange([verse, chorus], bpm=120.0)
  let via_audio = @render.audio(arrangement)
  let via_music = @render.music(arrangement)
  assert_eq(via_audio.sample_rate(), via_music.sample_rate())
  assert_eq(via_audio.frames(), via_music.frames())
  assert_true(via_audio.samples().any(s => s != 0))
}
