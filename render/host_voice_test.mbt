///|
/// Two-partial struck voice (1.0 + 2.76 with short upper decay) for #648.
/// Pitch binds both partials; Gain and Pan stay on the voice mixer once.
fn struck_stone_patch(
  voices~ : Int32 = 8,
) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::build(voices~, p => {
    let freq = p.param(Note, default=440.0, unit=MidiToHz)
    let upper_env = p.adsr(
      gate=p.gate(Gate),
      attack=0.001,
      decay=0.08,
      sustain=0.0,
      release=0.04,
    )
    let fundamental = p.sine(freq)
    let overtone = p
      .sine(freq * p.constant(2.76))
      .shaped_by(upper_env, level=0.35)
    @sound_bank.shape_voice(
      p,
      fundamental + overtone,
      envelope=@sound_bank.Envelope(attack=0.002, decay=0.45, release=0.25),
      lowpass=@sound_bank.Filter(cutoff_hz=6000.0),
      level=0.75,
    )
  })
}

///|
fn audio_peak(audio : @render.Audio) -> Float raise {
  let mut peak : Float = 0.0
  for sample in audio.samples {
    assert_true(sample.is_finite())
    let a = sample.abs()
    if a > peak {
      peak = a
    }
  }
  peak
}

///|
fn audio_max_diff(a : @render.Audio, b : @render.Audio) -> Float raise {
  let sa = a.samples
  let sb = b.samples
  assert_eq(sa.length(), sb.length())
  let mut diff : Float = 0.0
  for i in 0..<sa.length() {
    let d = (sa[i] - sb[i]).abs()
    if d > diff {
      diff = d
    }
  }
  diff
}

///|
test "#648 check 1: own pluck with 2-partial struck voice preserves onsets and changes timbre" {
  let score =
    #|bpm(96);
    #|let lead = note("A5 F5 C5 ~").s("pluck").gain(0.22);
    #|let bed = chord("Bbmaj9 Am7 Dm9 Fmaj9").slow(4).s("pad").gain(0.08);
    #|lead + bed

  let base = @presets.standard()
  let replaced = base.add_instrument("pluck", struck_stone_patch())

  let p1 = @render.player(sounds=base)
  let onsets1 : Array[(Int64, String)] = []
  p1.observe_onsets(
    Some((frame, o) => onsets1.push((frame, "\{o.sound().name()}:\{o.pitch()}"))),
  )
  p1.compile(@mini.compile(score)).start()
  let a1 = @render.capture(p1, Cycles(2))

  let p2 = @render.player(sounds=replaced)
  let onsets2 : Array[(Int64, String)] = []
  p2.observe_onsets(
    Some((frame, o) => onsets2.push((frame, "\{o.sound().name()}:\{o.pitch()}"))),
  )
  p2.compile(@mini.compile(score, catalog=replaced.catalog())).start()
  let a2 = @render.capture(p2, Cycles(2))

  assert_eq(onsets1, onsets2)
  assert_true(onsets1.length() >= 6)
  assert_true(audio_peak(a1) > 0.01)
  assert_true(audio_peak(a2) > 0.01)
  assert_true(audio_max_diff(a1, a2) > 0.01)
}

///|
test "#648 check 2: host voice coexists with built-in pluck, pad, and samples via render::mini and Player" {
  let sounds = @presets.standard().add_instrument(
    "stone",
    struck_stone_patch(),
    description="two-partial struck stone",
  )

  let score =
    #|bpm(96);
    #|let custom = note("A5 ~ C5 ~").s("stone").gain(0.24).pan(-0.3);
    #|let builtin = note("~ F5 ~ E5").s("pluck").gain(0.22).pan(0.3);
    #|let bed = chord("Bbmaj9 Am7").slow(2).s("pad").gain(0.08);
    #|let ping = s("ping ~ ~ ~").gain(0.18);
    #|custom + builtin + bed + ping

  // One-shot offline render with custom sounds
  let rendered = @render.audio(
    @mini.compile(score, catalog=sounds.catalog()),
    length=Cycles(2),
    sounds~,
  )
  assert_true(audio_peak(rendered) > 0.01)

  // Typed score path: retrieve the host instrument handle directly from Sounds
  let stone = sounds.catalog().find("stone").unwrap()
  let direct = @render.audio(
    @song.from_pattern(@score.play(stone, pitch=69.0), catalog=sounds.catalog()),
    length=Cycles(1),
    sounds~,
  )
  assert_true(audio_peak(direct) > 0.01)

  // Live Player path: onsets report stone, pluck, pad, and ping distinctly
  let player = @render.player(sounds~)
  let vocab = @mini.vocabulary(catalog=player.catalog())
  assert_true(vocab.sounds.iter().any(term => term.name == "stone"))

  let seen : Array[String] = []
  player.observe_onsets(
    Some((_, o) => seen.push("\{o.sound().name()}:\{o.pitch()}")),
  )
  player.compile(@mini.compile(score, catalog=sounds.catalog())).start()
  let captured = @render.capture(player, Cycles(2))
  assert_true(audio_peak(captured) > 0.01)
  assert_true(seen.any(s => s.has_prefix("stone:")))
  assert_true(seen.any(s => s.has_prefix("pluck:")))
  assert_true(seen.any(s => s.has_prefix("pad:")))
  assert_true(seen.any(s => s.has_prefix("ping:")))

  // Typo gives a source diagnostic and preserves the last playable version
  let mut saw_source_error = false
  try {
    let _ = player.compile(
      @mini.compile("note(\"A5\").s(\"stnoe\")", catalog=sounds.catalog()),
    )
  } catch {
    @mini.SourceProblem::Answered(_, _, _)
    | @mini.SourceProblem::Mistake(_, _) => saw_source_error = true
    _ => ()
  }
  assert_true(saw_source_error)
  let continued = @render.capture(player, Cycles(1))
  assert_true(audio_peak(continued) > 0.01)

  // Editing notes and ordinary controls replaces cleanly without rebuilding voices
  let edited =
    #|bpm(96);
    #|note("C5 E5 G5 B5").s("stone").lpf(2400).gain(0.25)
  player.compile(@mini.compile(edited, catalog=sounds.catalog())).replace()
  let after_edit = @render.capture(player, Cycles(1))
  assert_true(audio_peak(after_edit) > 0.01)
}

///|
fn audio_window_peak(
  audio : @render.Audio,
  start_frame : Int32,
  end_frame : Int32,
) -> Float raise {
  let samples = audio.samples
  let start_idx = start_frame * 2
  let end_idx = end_frame * 2
  assert_true(start_idx >= 0 && end_idx <= samples.length())
  let mut peak : Float = 0.0
  for i in start_idx..<end_idx {
    assert_true(samples[i].is_finite())
    let a = samples[i].abs()
    if a > peak {
      peak = a
    }
  }
  peak
}

///|
test "#648 check 2: 4-note simultaneous chord exercises release tail and deterministic 2-voice stealing" {
  // Intentionally tiny polyphony (2 voices) vs 4 voices on a 4-note simultaneous chord.
  let sounds_2 = @presets.standard().add_instrument(
    "stone",
    struck_stone_patch(voices=2),
  )
  let sounds_4 = @presets.standard().add_instrument(
    "stone",
    struck_stone_patch(voices=4),
  )
  let score_4 =
    #|bpm(120);
    #|chord("{C4,E4,G4,B4}").s("stone").gain(0.25).fast(16)
  let score_last2 =
    #|bpm(120);
    #|chord("{G4,B4}").s("stone").gain(0.25).fast(16)

  let body_frames = 6000
  let a1 = @render.audio(
    @mini.compile(score_4, catalog=sounds_2.catalog()),
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a2 = @render.audio(
    @mini.compile(score_4, catalog=sounds_2.catalog()),
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a4 = @render.audio(
    @mini.compile(score_4, catalog=sounds_4.catalog()),
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_4,
  )
  let last2 = @render.audio(
    @mini.compile(score_last2, catalog=sounds_2.catalog()),
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )

  // Release tail is audible right after body cut (10..50 ms) and decays to silence by 280..300 ms
  let tail_early = audio_window_peak(a1, body_frames + 480, body_frames + 2400)
  let tail_late = audio_window_peak(
    a1,
    body_frames + 13440,
    body_frames + 14400,
  )
  assert_true(tail_early > 0.01)
  assert_eq(tail_late, 0.0)

  // 2-voice stealing differs from 4-voice polyphony and deterministically retains the last 2 voices
  assert_true(audio_max_diff(a1, a4) > 0.01)
  assert_eq(audio_max_diff(a1, last2), 0.0)
  assert_eq(audio_max_diff(a1, a2), 0.0)
}

///|
test "#648 regression: foreign-bank instrument at the same slot is rejected, never misrouted or OOB" {
  let bank_a = @presets.standard().add_instrument("stone", struck_stone_patch())
  let bank_b = @presets.standard().add_instrument(
    "crystal",
    @presets.standard().instrument(@palette.pad),
  )
  let stone = bank_a.catalog().find("stone").unwrap()

  // Sounds::instrument rejects foreign instrument at the same slot
  let mut rejected_lookup = false
  try {
    let _ = bank_b.instrument(stone)
  } catch {
    @sound_bank.SoundsError::UnknownInstrument(inst) => {
      assert_eq(inst, stone)
      rejected_lookup = true
    }
    _ => ()
  }
  assert_true(rejected_lookup)

  // Offline render with Bank B (same slot 5, different name "crystal") rejects the note instead of playing crystal
  let mut rejected_bank_b = false
  try {
    let _ = @render.audio(
      @song.from_pattern(
        @score.play(stone, pitch=69.0),
        catalog=bank_b.catalog(),
      ),
      length=Frames(4096),
      sounds=bank_b,
    )
  } catch {
    @song.SongProblem::Invalid(_) | @render.RenderError::InvalidSource(_) =>
      rejected_bank_b = true
    _ => ()
  }
  assert_true(rejected_bank_b)

  // Offline render with default standard sounds (no slot 5) rejects cleanly instead of OOB panic
  let mut rejected_standard = false
  try {
    let _ = @render.audio(
      @song.from_pattern(@score.play(stone, pitch=69.0)),
      length=Frames(4096),
    )
  } catch {
    @song.SongProblem::Invalid(_) | @render.RenderError::InvalidSource(_) =>
      rejected_standard = true
    _ => ()
  }
  assert_true(rejected_standard)
}

///|
test "#648 check 2: add_instrument needs a name that no other added sound has; collisions and mismatched catalogs fail closed" {
  let base = @presets.standard()
  let patch = struck_stone_patch()

  fn expect_name_err(
    sounds : @sound_bank.Sounds,
    name : String,
    check : (@palette.SoundNameError) -> Bool,
  ) -> Unit raise {
    let mut matched = false
    try {
      let _ = sounds.add_instrument(name, patch)
    } catch {
      @sound_bank.SoundsError::InvalidInstrumentName(err) =>
        matched = check(err)
      _ => ()
    }
    assert_true(matched)
  }

  expect_name_err(base, "9stone", e => e is InvalidIdentifier("9stone"))
  expect_name_err(base, "", e => e is InvalidIdentifier(""))

  let sounds = base.add_instrument("stone", patch)
  expect_name_err(sounds, "stone", e => e is DuplicateName("stone"))

  // A local sample cannot take the name of a host instrument.
  let mut conflicted = false
  try {
    let _ = sounds
      .catalog()
      .add_sample("stone", root=@pitch.RootPitch::parse("C4").unwrap())
  } catch {
    @palette.DuplicateName("stone") => conflicted = true
    _ => ()
  }
  assert_true(conflicted)

  // Passing an unmerged catalog directly to Player fails closed with IncompatibleCatalog
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let mut incompatible = false
  try {
    let _ = @player.Player(ctx, sounds, catalog=@palette.Catalog::standard())
  } catch {
    @player.SetupError::IncompatibleCatalog => incompatible = true
    _ => ()
  }
  assert_true(incompatible)

  // So does one that differs only in a declared control.
  let declared = base.add_instrument("tick", tick_patch())
  let undeclared = @palette.Catalog::standard().add_instrument("tick")
  assert_eq(declared.catalog().find("tick"), undeclared.find("tick"))
  incompatible = false
  try {
    let _ = @player.Player(ctx, declared, catalog=undeclared)
  } catch {
    @player.SetupError::IncompatibleCatalog => incompatible = true
    _ => ()
  }
  assert_true(incompatible)

  // A live CatalogBuffer of this bank enforces the shared namespace at stage()
  let buffer = @palette.CatalogBuffer(catalog=sounds.catalog())
  let stone_codes = Array::makei(5, i => "stone"[i].to_int())
  assert_true(
    buffer.stage(index=0, name_codes=stone_codes, root_midi=60.0)
    is DuplicateName,
  )
  let player = @player.Player(ctx, sounds, catalog=buffer)
  assert_true(player.catalog().find("stone") is Some(_))
}

///|
/// Noise with a decay, loud by `level` and deaf to the pitch of its notes.
fn tick_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(voices=4, voice=(b, inst) => {
    let level = inst.onset("level", default=0.3)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.001,
      decay=0.03,
      sustain=0.0,
      release=0.01,
    )
    (b.noise() * level.signal()).shaped_by(env, level=1.0)
  })
}

///|
test "a score plays an instrument of the host by its name alone" {
  let sounds = @presets.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("stone", struck_stone_patch())
  let play = (score : String) => {
    @render.audio(
      @mini.compile(score, catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
  }
  let plain = play("s(\"tick*8\")")
  assert_true(audio_peak(plain) > 0.01)
  assert_eq(audio_max_diff(plain, play("note(\"c4*8\").s(\"tick\")")), 0.0)
  assert_eq(audio_max_diff(plain, play("note(\"c6*8\").s(\"tick\")")), 0.0)
  assert_eq(
    audio_max_diff(
      play("s(\"stone bass\")"),
      play("note(\"c4 c2\").s(\"stone bass\")"),
    ),
    0.0,
  )
  // Its controls take values as on notes, and sounds beside it ignore them.
  let loud = play("s(\"bd tick*2\").param(\"level\", 0.9)")
  assert_eq(
    audio_max_diff(
      loud,
      play(
        "stack(s(\"bd ~\"), note(\"~ c4*2\").s(\"tick\").param(\"level\", 0.9))",
      ),
    ),
    0.0,
  )
  assert_true(audio_max_diff(loud, play("s(\"bd tick*2\")")) > 0.01)
}

///|
test "param is for the sounds that declare the control, and one of them must" {
  let sounds = @presets.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("stone", struck_stone_patch())
  let play = (score : String) => {
    @render.audio(
      @mini.compile(score, catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
  }
  let mixed = play("s(\"ping tick stone bd\").param(\"level\", 0.9)")
  let apart = play(
    "stack(s(\"ping ~ stone bd\"), s(\"~ tick ~ ~\").param(\"level\", 0.9))",
  )
  assert_eq(audio_max_diff(mixed, apart), 0.0)
  // A layer without the control stays as it is, named or not.
  for
    layers in [
      "stack(s(\"bd\"), s(\"tick\"), silence())", "let a = stack(s(\"bd\"), s(\"tick\"), silence()); a",
      "stack(stack(s(\"bd\")), s(\"tick\"))",
    ] {
    assert_eq(
      audio_max_diff(
        play("\{layers}.param(\"level\", 0.9)"),
        play("stack(s(\"bd\"), s(\"tick\").param(\"level\", 0.9))"),
      ),
      0.0,
    )
  }
  let refusal = (score : String) => {
    guard @mini.Draft(score, catalog=sounds.catalog()).state().diagnostic()
      is Some(found) else {
      fail("expected \{score} to be refused")
    }
    found.problem.to_string()
  }
  inspect(
    refusal("s(\"bd tick\").param(\"lvel\", 0.9)"),
    content=(
      #|position 20: no control named 'lvel' on 'bd' or 'tick'
    ),
  )
  inspect(
    refusal("stack(s(\"bd\"), s(\"hh\")).param(\"level\", 0.9)"),
    content=(
      #|position 31: no control named 'level' on 'bd' or 'hh'
    ),
  )
  // However the sounds were chosen.
  assert_eq(
    audio_max_diff(
      play("stack(note(\"c4\"), s(\"tick\")).param(\"level\", 0.9)"),
      play("stack(note(\"c4\"), s(\"tick\").param(\"level\", 0.9))"),
    ),
    0.0,
  )
  inspect(
    refusal("s(\"ping\").param(\"level\", 0.9)"),
    content=(
      #|position 17: no control named 'level' on 'ping'
    ),
  )
  inspect(
    refusal("silence().param(\"level\", 0.9)"),
    content=(
      #|position 17: 'level' follows a pattern that plays no sound
    ),
  )
}

///|
test "a score keeps the built-in sound it was read with" {
  let sounds = @presets.standard()
  let own = sounds.add_instrument("bass", struck_stone_patch())
  let play = (score, sounds) => @render.audio(score, length=Cycles(1), sounds~)
  let before = @mini.parse("note(\"c2\").s(\"bass\")")
  assert_eq(
    audio_max_diff(
      play(@song.from_pattern(before), sounds),
      play(@song.from_pattern(before), own),
    ),
    0.0,
  )
  let named = @mini.parse("note(\"c2\").s(\"bass\")", catalog=own.catalog())
  assert_true(
    audio_max_diff(
      play(@song.from_pattern(before), own),
      play(@song.from_pattern(named, catalog=own.catalog()), own),
    ) >
    0.01,
  )
}

///|
test "an instrument called bd ducks others and not itself, also once it replaces the built-in one" {
  let sounds = @presets.standard().add_instrument("bd", struck_stone_patch())
  let play = (first : @mini.PlaybackInput, text : String) => {
    let player = @render.player(sounds~)
    player.compile(first.to_song()).start()
    ignore(@render.capture(player, Cycles(1)))
    player
    .compile(
      @mini.PlaybackInput::text(text, catalog=sounds.catalog()).to_song(),
    )
    .replace()
    @render.capture(player, Cycles(1))
  }
  let built_in = @mini.PlaybackInput::text("s(\"bd*4\")")
  let kick = "s(\"bd*4\")"
  let pad = "note(\"c3\").s(\"pad\")"
  let plain = play(built_in, "stack(\{kick}, \{pad})")
  let one = play(built_in, "stack(\{kick}, \{pad}.duck(0.9))")
  let both = play(built_in, "stack(\{kick}, \{pad}).duck(0.9)")
  assert_true(audio_max_diff(plain, one) > 0.01)
  assert_eq(audio_max_diff(one, both), 0.0)
}

///|
test "a description can change without touching scores or patches" {
  let plain = @presets.standard().add_instrument("tick", tick_patch())
  let described = @presets.standard().add_instrument(
    "tick",
    tick_patch(),
    description="a tick",
  )
  let tick = plain.catalog().find("tick").unwrap()
  let play = (sounds : @sound_bank.Sounds) => {
    @render.audio(
      @song.from_pattern(@score.play(tick), catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
  }
  assert_eq(audio_max_diff(play(plain), play(described)), 0.0)
  let read = @mini.PlaybackInput::text("s(\"tick\")", catalog=plain.catalog())
  @render.player(sounds=described).compile(read.to_song()).start()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  @player.Player(ctx, described, catalog=plain.catalog())
  .compile(read.to_song())
  .start()
}

///|
test "a sample has no patch" {
  let ping = @palette.Catalog::standard().find("ping").unwrap()
  let result = Ok(@presets.standard().instrument(ping)) catch {
    error => Err(error)
  }
  guard result is Err(@sound_bank.SoundsError::UnknownInstrument(sound)) else {
    fail("a sample is not an instrument")
  }
  assert_eq(sound, ping)
}

///|
test "a catalog built by hand plays when it matches, and the refusal says what to do" {
  let sounds = @presets.standard().add_instrument("tick", tick_patch())
  let play = (catalog : @palette.Catalog) => {
    let score = @mini.PlaybackInput::text("note(\"c4\").s(\"tick\")", catalog~)
    let cue = @render.player(sounds~).compile(score.to_song()) catch {
      error => return "\{error}"
    }
    cue.start()
    "plays"
  }
  let standard = @palette.Catalog::standard()
  assert_eq(play(sounds.catalog()), "plays")
  let tick = sounds.catalog().find("tick").unwrap()
  let controls = sounds.catalog().instrument(tick).unwrap().controls
  assert_eq(play(standard.add_instrument("tick", controls~)), "plays")
  for
    other in [
      standard.add_instrument("reed").add_instrument("tick"),
      // The same sounds, but `tick` declares nothing.
      standard.add_instrument("tick"),
    ] {
    inspect(
      play(other),
      content="the score was read with a catalog that does not match this player's sounds; read it with player.catalog()",
    )
  }
}

///|
/// The pitches the first four onsets report.
fn onset_pitches(
  sounds : @sound_bank.Sounds,
  score : @song.Song,
) -> String raise {
  let seen : Array[Double] = []
  let player = @render.player(sounds~)
  player.observe_onsets(Some((_, onset) => seen.push(onset.pitch())))
  player.compile(score).start()
  for _ in 0..<800 {
    assert_true(player.process() is None)
    if seen.length() >= 4 {
      break
    }
  }
  seen.map(pitch => "\{pitch}").join(" ")
}

///|
test "an onset reports the pitch the score wrote, also where the sound ignores it" {
  let sounds = @presets.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("reed", struck_stone_patch(), root=@moondsp.RootPitch(48.0))
  let text = (score : String) => {
    @mini.PlaybackInput::text(score, catalog=sounds.catalog())
  }
  inspect(
    onset_pitches(sounds, text("s(\"bd tick bass reed\")").to_song()),
    content="60 60 36 48",
  )
  inspect(
    onset_pitches(
      sounds,
      text("note(\"c4 c5 c3 c4\").s(\"bd tick bass reed\")").to_song(),
    ),
    content="60 72 48 60",
  )
}

///|
test "sound plays what s plays, at the pitch it is given" {
  let sounds = @presets.standard().add_instrument("tick", tick_patch())
  let tick = sounds.catalog().find("tick").unwrap()
  let same = (written : @score.Pattern, text : String) => {
    let written = @render.audio(
      @song.from_pattern(written, catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
    let read = @render.audio(
      @mini.compile(text, catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
    assert_true(audio_peak(read) > 0.01)
    assert_eq(audio_max_diff(written, read), 0.0)
  }
  same(
    @score.sound("bd") + @score.play(tick).fast(8),
    "s(\"bd\") + s(\"tick\").fast(8)",
  )
  same(@score.sound("bass"), "s(\"bass\")")
  same(@score.sound("bass", pitch=43), "note(\"g2\").s(\"bass\")")
  same(@score.sound("ping"), "s(\"ping\")")
  // Another voice takes the pitch it was written at.
  let revoiced = @score.PatternExpr(
    Instruments(
      @score.PatternExpr(Play(@palette.Note(@palette.kick))),
      Leaf(@palette.bass),
    ),
  )
  same(@score.Pattern::from_expr(revoiced), "note(\"c4\").s(\"bass\")")
  let refusal = try @score.sound("tick") catch {
    error => "\{error}"
  } noraise {
    _ => "plays"
  }
  inspect(refusal, content="no sound named 'tick' in the standard sound bank")
}

///|
test "one param on a stack costs no more than the instruments it sets" {
  let mut sounds = @presets.standard()
  let count = @palette.INSTRUMENT_ENTRIES -
    @palette.standard_instruments.length()
  for i in 0..<count {
    sounds = sounds.add_instrument("a\{i}", tick_patch())
  }
  let layers = Array::makei(count, i => "s(\"a\{i}*2\")")
  let play = (score : String) => {
    @render.audio(
      @mini.compile(score, catalog=sounds.catalog()),
      length=Cycles(1),
      sounds~,
    )
  }
  for value in ["0.9", "\"0.2 0.9\"", "sine.range(0.2, 0.9)"] {
    let param = ".param(\"level\", \{value})"
    let whole = play("stack(\{layers.join(",")})\{param}")
    assert_true(audio_peak(whole) > 0.01)
    let each = play("stack(\{layers.map(layer => layer + param).join(",")})")
    assert_eq(audio_max_diff(whole, each), 0.0)
  }
  // Also for several steps, which each instrument reads one by one.
  let steps = ".param(\"level\", 0.9)".repeat(4)
  let some = play("stack(\{layers[:24].iter().join(",")})\{steps}")
  assert_true(audio_peak(some) > 0.01)
}
