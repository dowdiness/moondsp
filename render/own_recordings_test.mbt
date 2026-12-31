///|
fn solo(file : Bytes) -> @render.Audio raise {
  let bank = @palette.Catalog::standard().add_recording("air", file, root="A4")
  @render.audio(@mini.compile("s(\"air\")", catalog=bank))
}

///|
fn trio(file : Bytes) -> @render.Audio raise {
  let bank = @palette.Catalog::standard().add_recording("air", file, root="A4")
  @render.audio(@mini.compile("s(\"air bd piano_c4\")", catalog=bank))
}

///|
fn live(file : Bytes) -> @render.Audio raise {
  let p = @render.player()
  p.compile(@mini.compile("s(\"bd\")")).start()
  ignore(@render.capture(p, Cycles(1)))
  let catalog = p.catalog().add_recording("air", file, root="A4")
  p.compile(@mini.compile("s(\"air\")", catalog~)).replace()
  @render.capture(p, Cycles(1))
}

///|
fn air(level~ : Double = 0.5) -> Bytes raise {
  @wav.encode(
    format=PcmI16,
    sample_rate=24000,
    channels=1,
    samples=Array::make(2400, level),
  )
}

///|
test "record a WAV of my own at the player's rate" {
  let take = solo(air())
  assert_eq(take.sample_rate, 48000)
  assert_true(take.samples.any(x => x != 0))
  let reference = @wav.encode(
    format=PcmI16,
    sample_rate=48000,
    channels=1,
    samples=Array::make(4800, 0.5),
  )
  assert_eq(take.samples, solo(reference).samples)
}

///|
test "my file, kick and piano each sound in their own third of the cycle" {
  let take = trio(air())
  for start in [0, 64000, 128000] {
    assert_true(
      take.samples[start:start + 4096].iter().any(x => x.abs() > 0.001),
    )
  }
}

///|
test "replace a playing cue with a recording added after playback began" {
  let file = air()
  let take = live(file)
  assert_true(take.samples.any(x => x != 0))
  assert_eq(take.samples, solo(file).samples)
}

///|
test "a cue seeks with the song it was compiled from" {
  let p = @render.player()
  let catalog = p.catalog().add_recording("air", air(), root="A4")
  let song = @mini.compile("s(\"air\")", catalog~)
  let cue = p.compile(song)
  let lead = cue.start_at(2048L, until=4096L)
  assert_eq(lead.frames, 2048L)
  let take = @render.capture(p, Frames(2048L))
  assert_eq(take.samples, @render.audio(song).samples[4096:8192])
  assert_true(p.state() is Ended)
}

///|
test "broken file, taken name, invalid pitch and absent waveform all name the sample" {
  let base = @palette.Catalog::standard()
  try solo(b"not a recording") catch {
    @render.RenderError::Sample(LoadFailed(sample, @pcm.InvalidRecording(_))) =>
      assert_eq(sample.sound.name(), "air")
    error => raise error
  } noraise {
    _ => fail("played a broken file")
  }
  let catalog = base.add_recording("air", air(), root="A4")
  try catalog.add_recording("air", b"", root="A4") catch {
    RejectedName("air", DuplicateName("air")) => ()
    error => raise error
  } noraise {
    _ => fail("took an existing name")
  }
  try base.add_recording("air", b"", root="loud") catch {
    InvalidRoot("air", "loud") => ()
    error => raise error
  } noraise {
    _ => fail("took an invalid root")
  }
  // The host declaration shadows a built-in. It must never borrow its file.
  let external = base.declare_sample("piano_c4", root="A4")
  let song = @mini.compile("s(\"piano_c4\")", catalog=external)
  try @render.audio(song) catch {
    Sample(LoadFailed(sample, @render.MissingRecording)) =>
      assert_eq(sample.sound.name(), "piano_c4")
    error => raise error
  } noraise {
    _ => fail("played a missing file")
  }
}

///|
test "a FLAC attached to a new name sounds like the same file at its root" {
  let file = @recordings.file("mbira_b4").unwrap()
  let catalog = @palette.Catalog::standard().add_recording(
    "own_mbira",
    file,
    root="B4",
  )
  let take = @render.audio(
    @mini.compile("s(\"own_mbira\")", catalog~),
    sample_rate=44100,
  )
  let expected = @render.audio(
    @mini.compile("s(\"mbira_b4\")"),
    sample_rate=44100,
  )
  assert_true(take.samples.any(x => x != 0))
  assert_eq(take.samples, expected.samples)
}

///|
test "a live player's slots survive extensions and reject changed files or policies" {
  let player = @render.player()
  let base = player.catalog()
  let file = air()
  let catalog = base.add_recording("air", file, root="A4")
  let first = player.compile(@mini.compile("s(\"air\")", catalog~))
  first.start()
  let heard = @render.capture(player, Frames(256))
  let same = base.add_recording("air", air(), root="69")
  assert_eq(catalog, same)
  ignore(player.compile(@mini.compile("s(\"air\")", catalog=same)))
  let more = player.catalog().add_recording("water", air(level=-0.5), root="A4")
  let next = player.compile(@mini.compile("s(\"water\")", catalog=more))
  next.replace()
  assert_eq(player.sample_position(), 256.0)
  // Restart to compare the attacks at the same phase.
  next.start()
  let water = @render.capture(player, Frames(256))
  assert_true(water.samples != heard.samples)
  for
    fork in [
      base.add_recording("air", air(level=-0.5), root="A4"),
      base.add_recording("air", file, root="A4", channels=Mono),
      base.add_recording("air", file, root="C4"),
      base.add_recording("wind", file, root="A4"),
    ] {
    assert_false(more.extends_layout(fork))
    let song = @mini.compile("s(\"bd\")", catalog=fork)
    try player.compile(song) catch {
      Refused(IncompatibleCatalog) => ()
      error => raise error
    } noraise {
      _ => fail("accepted a forked slot")
    }
  }
  assert_eq(player.sample_position(), 256.0)
  assert_eq(player.catalog(), more)
  first.start()
  assert_eq(@render.capture(player, Frames(256)).samples, heard.samples)
}

///|
test "an unused broken file is never decoded and a failed replace leaves playback alone" {
  let p = @render.player()
  let catalog = p.catalog().add_recording("broken", b"bad", root="A4")
  let song = @mini.compile("s(\"bd\")", catalog~)
  p.compile(song).start()
  ignore(@render.capture(p, Frames(512)))
  let broken = p.compile(@mini.compile("s(\"broken\")", catalog~))
  try broken.replace() catch {
    Sample(LoadFailed(sample, @pcm.InvalidRecording(_))) =>
      assert_eq(sample.sound.name(), "broken")
    error => raise error
  } noraise {
    _ => fail("a broken sample replaced a playing score")
  }
  try broken.start_at(2048L) catch {
    Sample(LoadFailed(sample, @pcm.InvalidRecording(_))) =>
      assert_eq(sample.sound.name(), "broken")
    error => raise error
  } noraise {
    _ => fail("sought a broken sample")
  }
  assert_eq(p.sample_position(), 512.0)
  let tail = @render.capture(p, Frames(512))
  assert_eq(
    tail.samples,
    @render.audio(song, length=Frames(1024)).samples[1024:],
  )
}

///|
test "a recording of your own can take the name of a built-in one" {
  let own = @palette.Catalog::standard().add_recording("bd", air(), root="A4")
  let audio = @render.audio(@mini.compile("s(\"bd\")", catalog=own))
  assert_true(
    audio.samples != @render.audio(@mini.compile("s(\"bd\")")).samples,
  )
  assert_eq(audio.samples, solo(air()).samples)
}

///|
/// A name of a control is one of an instrument, whatever a score plays by that name.
test "a recording with the name of an instrument leaves its controls alone" {
  let sampler = @presets.standard().sampler()
  let patch = struck_plate_patch()
  let sounds = @sound_bank.Sounds(instrument=_ => patch, sampler=() => sampler)
  let player = @render.player(sounds~)
  ignore(player.control(instrument="pluck", name="damping"))
  let catalog = player.catalog().add_recording("pluck", air(), root="A4")
  ignore(player.compile(@mini.compile("s(\"pluck\")", catalog~)))
  ignore(player.control(instrument="pluck", name="damping"))
}
