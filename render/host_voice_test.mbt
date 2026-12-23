///|
/// Two-partial struck voice (1.0 + 2.76 with short upper decay) for #648.
/// Pitch binds both partials; Gain and Pan stay on the voice mixer once.
fn struck_stone_patch(
  voices~ : Int32 = 8,
) -> @player.VoicePatch raise @player.VoicePatchError {
  @player.VoicePatch::build(voices~, p => {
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
    @player.shape_voice(
      p,
      fundamental + overtone,
      envelope=@player.Envelope(attack=0.002, decay=0.45, release=0.25),
      lowpass=@player.Filter(cutoff_hz=6000.0),
      level=0.75,
    )
  })
}

///|
fn audio_peak(audio : @render.Audio) -> Float raise {
  let mut peak : Float = 0.0
  for sample in audio.samples() {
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
  let sa = a.samples()
  let sb = b.samples()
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
test "#648 check 1: replace pluck with 2-partial struck voice preserves onsets and changes timbre" {
  let score =
    #|bpm(96);
    #|let lead = note("A5 F5 C5 ~").s("pluck").gain(0.22);
    #|let bed = chord("Bbmaj9 Am7 Dm9 Fmaj9").slow(4).s("pad").gain(0.08);
    #|lead + bed

  let base = @sounds.standard()
  let replaced = base.replace_instrument(
    @sound.Instrument::pluck(),
    struck_stone_patch(),
  )

  let p1 = @render.player(sounds=base)
  let onsets1 : Array[(Int64, String)] = []
  p1.observe_onsets(
    Some((frame, o) => onsets1.push((frame, o.sound().content()))),
  )
  p1.compile(score).start()
  let a1 = @render.capture(p1, Cycles(2))

  let p2 = @render.player(sounds=replaced)
  let onsets2 : Array[(Int64, String)] = []
  p2.observe_onsets(
    Some((frame, o) => onsets2.push((frame, o.sound().content()))),
  )
  p2.compile(score).start()
  let a2 = @render.capture(p2, Cycles(2))

  assert_eq(onsets1, onsets2)
  assert_true(onsets1.length() >= 6)
  assert_true(audio_peak(a1) > 0.01)
  assert_true(audio_peak(a2) > 0.01)
  assert_true(audio_max_diff(a1, a2) > 0.01)
}

///|
test "#648 check 2: host voice coexists with built-in pluck, pad, and samples via render::mini and Player" {
  let sounds = @sounds.standard().add_instrument(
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
  let rendered = @render.audio(score, length=Cycles(2), sounds~)
  assert_true(audio_peak(rendered) > 0.01)

  // Typed score path: retrieve the host instrument handle directly from Sounds
  let stone = sounds.find_instrument("stone").unwrap()
  let direct = @render.audio(
    @score.note(69.0, instrument=stone),
    length=Cycles(1),
    sounds~,
  )
  assert_true(audio_peak(direct) > 0.01)

  // Live Player path: onsets report stone, pluck, pad, and ping distinctly
  let player = @render.player(sounds~)
  let vocab = @mini.vocabulary(catalog=player.catalog())
  assert_true(vocab.instruments.others.any(term => term.name == "stone"))

  let seen : Array[String] = []
  player.observe_onsets(Some((_, o) => seen.push(o.sound().content())))
  player.compile(score).start()
  let captured = @render.capture(player, Cycles(2))
  assert_true(audio_peak(captured) > 0.01)
  assert_true(seen.any(s => s.has_prefix("note:stone:")))
  assert_true(seen.any(s => s.has_prefix("note:pluck:")))
  assert_true(seen.any(s => s.has_prefix("note:pad:")))
  assert_true(seen.any(s => s.has_prefix("play:ping:")))

  // Typo gives a source diagnostic and preserves the last playable version
  let mut saw_source_error = false
  try {
    let _ = player.compile("note(\"A5\").s(\"stnoe\")")
  } catch {
    @player.CompileError::Source(_) => saw_source_error = true
    _ => ()
  }
  assert_true(saw_source_error)
  let continued = @render.capture(player, Cycles(1))
  assert_true(audio_peak(continued) > 0.01)

  // Editing notes and ordinary controls replaces cleanly without rebuilding voices
  let edited =
    #|bpm(96);
    #|note("C5 E5 G5 B5").s("stone").lpf(2400).gain(0.25)
  player.compile(edited).replace()
  let after_edit = @render.capture(player, Cycles(1))
  assert_true(audio_peak(after_edit) > 0.01)
}

///|
fn audio_window_peak(
  audio : @render.Audio,
  start_frame : Int32,
  end_frame : Int32,
) -> Float raise {
  let samples = audio.samples()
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
  let sounds_2 = @sounds.standard().add_instrument(
    "stone",
    struck_stone_patch(voices=2),
  )
  let sounds_4 = @sounds.standard().add_instrument(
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
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a2 = @render.audio(
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a4 = @render.audio(
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_4,
  )
  let last2 = @render.audio(
    score_last2,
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
  let bank_a = @sounds.standard().add_instrument("stone", struck_stone_patch())
  let bank_b = @sounds.standard().add_instrument(
    "glass",
    @sounds.standard().instrument(@sound.Instrument::pad()),
  )
  let stone = bank_a.find_instrument("stone").unwrap()

  // Sounds::instrument rejects foreign instrument at the same slot
  let mut rejected_lookup = false
  try {
    let _ = bank_b.instrument(stone)
  } catch {
    @player.SoundsError::UnknownInstrument(inst) => {
      assert_eq(inst, stone)
      rejected_lookup = true
    }
    _ => ()
  }
  assert_true(rejected_lookup)

  // Offline render with Bank B (same slot 5, different name "glass") rejects the note instead of playing glass
  let mut rejected_bank_b = false
  try {
    let _ = @render.audio(
      @score.note(69.0, instrument=stone),
      length=Frames(4096),
      sounds=bank_b,
    )
  } catch {
    @render.RenderError::InvalidSource(_) => rejected_bank_b = true
    _ => ()
  }
  assert_true(rejected_bank_b)

  // Offline render with default standard sounds (no slot 5) rejects cleanly instead of OOB panic
  let mut rejected_standard = false
  try {
    let _ = @render.audio(
      @score.note(69.0, instrument=stone),
      length=Frames(4096),
    )
  } catch {
    @render.RenderError::InvalidSource(_) => rejected_standard = true
    _ => ()
  }
  assert_true(rejected_standard)
}

///|
test "#648 check 2: add_instrument never silently overwrites; collisions and mismatched catalogs fail closed" {
  let base = @sounds.standard()
  let patch = struck_stone_patch()

  fn expect_name_err(
    sounds : @player.Sounds,
    name : String,
    check : (@sound.SoundNameError) -> Bool,
  ) -> Unit raise {
    let mut matched = false
    try {
      let _ = sounds.add_instrument(name, patch)
    } catch {
      @player.SoundsError::InvalidInstrumentName(err) => matched = check(err)
      _ => ()
    }
    assert_true(matched)
  }

  expect_name_err(base, "bd", e => e is ReservedName("bd"))
  expect_name_err(base, "piano_c4", e => e is ReservedName("piano_c4"))
  expect_name_err(base, "pluck", e => e is ReservedName("pluck"))
  expect_name_err(base, "9stone", e => e is InvalidIdentifier("9stone"))
  expect_name_err(base, "", e => e is InvalidIdentifier(""))

  let sounds = base.add_instrument("stone", patch)
  expect_name_err(sounds, "stone", e => e is DuplicateName("stone"))

  // Local sample collision when deriving catalog raises ConflictingVoiceName
  let local_catalog = @sound.Catalog::standard().add_sample(
    "stone",
    root=@mini.sample_root("C4").unwrap(),
  )
  let mut conflicted = false
  try {
    let _ = sounds.catalog(base=local_catalog)
  } catch {
    @player.SetupError::ConflictingVoiceName(name) => {
      assert_eq(name, "stone")
      conflicted = true
    }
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
    let _ = @player.Player(ctx, sounds, catalog=@sound.Catalog::standard())
  } catch {
    @player.SetupError::IncompatibleCatalog => incompatible = true
    _ => ()
  }
  assert_true(incompatible)

  // Live CatalogBuffer derived from Sounds enforces the shared namespace at stage()
  let buffer = sounds.catalog_buffer()
  let stone_codes = Array::makei(5, i => "stone"[i].to_int())
  assert_true(
    buffer.stage(index=0, name_codes=stone_codes, root_midi=60.0)
    is DuplicateName,
  )
  let player = @player.Player(ctx, sounds, catalog=buffer)
  assert_true(player.catalog().instrument("stone") is Some(_))
}

///|
/// Noise with a decay, loud by `level` and deaf to the pitch of its notes.
fn tick_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  @player.VoicePatch::instrument(voices=4, voice=(b, inst) => {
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
  let sounds = @sounds.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("stone", struck_stone_patch())
  assert_false(sounds.find_instrument("tick").unwrap().is_pitched())
  assert_true(sounds.find_instrument("stone").unwrap().is_pitched())
  let play = (score : String) => @render.audio(score, length=Cycles(1), sounds~)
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
  // Its controls take values as on notes, and drums beside it ignore them.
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
test "param after s is for the sounds that declare the control" {
  let sounds = @sounds.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("stone", struck_stone_patch())
  let play = (score : String) => @render.audio(score, length=Cycles(1), sounds~)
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
    found.problem().to_string()
  }
  inspect(
    refusal("s(\"bd tick\").param(\"lvel\", 0.9)"),
    content="position 20: instrument 'bd' has no control named 'lvel'",
  )
  inspect(
    refusal("stack(s(\"bd\"), s(\"hh\")).param(\"level\", 0.9)"),
    content="position 31: instrument 'bd' has no control named 'level'",
  )
  // Notes are strict: each must play an instrument that has it.
  inspect(
    refusal("stack(note(\"c4\"), s(\"tick\")).param(\"level\", 0.9)"),
    content="position 36: instrument 'triangle' has no control named 'level'",
  )
  inspect(
    refusal("s(\"ping\").param(\"level\", 0.9)"),
    content="position 17: param(\"level\", ...) requires an instrument; samples and silence have no instrument controls",
  )
}

///|
test "a replaced instrument is pitched as its new patch is" {
  let sounds = @sounds.standard().add_instrument("tick", tick_patch())
  let tick = sounds.find_instrument("tick").unwrap()
  let struck = sounds.replace_instrument(tick, struck_stone_patch())
  assert_true(struck.find_instrument("tick").unwrap().is_pitched())
  // A score read without this bank still plays the same bass.
  let bass = @sound.Instrument::bass()
  let noisy = @player.VoicePatch::build(voices=1, b => {
    b.noise().shaped_by(b.adsr(gate=b.gate(Gate)), level=0.5)
  })
  let replaced = sounds.replace_instrument(bass, noisy)
  assert_eq(replaced.find_instrument("bass"), Some(bass))
  assert_false(replaced.find_instrument("bass").unwrap().is_pitched())
  let audio = @render.audio(
    @mini.parse("note(\"c2\").s(\"bass\")"),
    length=Cycles(1),
    sounds=replaced,
  )
  assert_true(audio_peak(audio) > 0.01)
}

///|
test "a catalog built by hand plays when it matches, and the refusal says what to do" {
  let sounds = @sounds.standard().add_instrument("tick", tick_patch())
  let play = (catalog : @sound.Catalog) => {
    let score = @mini.PlaybackInput::text("note(\"c4\").s(\"tick\")", catalog~)
    let cue = @render.player(sounds~).compile(score) catch {
      error => return "\{error}"
    }
    cue.start()
    "plays"
  }
  let standard = @sound.Catalog::standard()
  assert_eq(play(sounds.catalog()), "plays")
  // It need not know that tick has no pitch.
  let controls = sounds.find_instrument("tick").unwrap().controls()
  assert_eq(play(standard.add_instrument("tick", controls~)), "plays")
  inspect(
    play(standard.add_instrument("reed").add_instrument("tick")),
    content="the score was read with a catalog that does not match this player's sounds; read it with player.catalog()",
  )
}

///|
test "a patch that reads the pitch only in its body follows it" {
  let ringing = @player.VoicePatch::instrument(
    voices=1,
    voice=(b, inst) => {
      ignore(inst)
      b.noise().shaped_by(b.adsr(gate=b.gate(Gate)), level=0.2)
    },
    body=(b, body) => {
      let pitch = b.param(Note, default=440.0, unit=MidiToHz)
      ignore(body)
      b.stereo_input().shaped_by(pitch, level=0.001)
    },
  )
  let sounds = @sounds.standard().add_instrument("ring", ringing)
  assert_true(sounds.find_instrument("ring").unwrap().is_pitched())
}

///|
/// The pitches the first four onsets report.
fn[S : @player.Source] onset_pitches(
  sounds : @player.Sounds,
  score : S,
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
  seen.map(pitch => if pitch.is_nan() { "none" } else { "\{pitch}" }).join(" ")
}

///|
test "an onset reports the pitch the score wrote, also where the sound ignores it" {
  let sounds = @sounds.standard()
    .add_instrument("tick", tick_patch())
    .add_instrument("reed", struck_stone_patch(), root=@moondsp.RootPitch(48.0))
  let text = (score : String) => {
    @mini.PlaybackInput::text(score, catalog=sounds.catalog())
  }
  inspect(
    onset_pitches(sounds, text("s(\"bd tick bass reed\")")),
    content="none none 36 48",
  )
  inspect(
    onset_pitches(
      sounds,
      text("note(\"c4 c5 c3 c4\").s(\"bd tick bass reed\")"),
    ),
    content="60 72 48 60",
  )
  // A catalog written by hand does not know which patches follow the pitch.
  let by_hand = @sound.Catalog::standard()
    .add_instrument(
      "tick",
      controls=sounds.find_instrument("tick").unwrap().controls(),
    )
    .add_instrument("reed", root=@moondsp.RootPitch(48.0))
  inspect(
    onset_pitches(
      sounds,
      @mini.PlaybackInput::text("s(\"tick*4\")", catalog=by_hand),
    ),
    content="none none none none",
  )
}

///|
test "sound plays what s plays, at the pitch it is given" {
  let sounds = @sounds.standard().add_instrument("tick", tick_patch())
  let tick = sounds.find_instrument("tick").unwrap()
  let same = (written : @score.Pattern, text : String) => {
    let written = @render.audio(written, length=Cycles(1), sounds~)
    let read = @render.audio(text, length=Cycles(1), sounds~)
    assert_true(audio_peak(read) > 0.01)
    assert_eq(audio_max_diff(written, read), 0.0)
  }
  same(
    @score.sound("bd") + @score.sound(tick).fast(8),
    "s(\"bd\") + s(\"tick\").fast(8)",
  )
  same(@score.sound("bass"), "s(\"bass\")")
  same(@score.sound("bass", pitch=43), "note(\"g2\").s(\"bass\")")
  same(@score.sound("ping"), "s(\"ping\")")
  // Another voice takes the pitch it was written at.
  let revoiced = @score.PatternExpr(
    Instruments(
      @score.PatternExpr(Hit(@sound.Instrument::kick())),
      Leaf(Instrument(@sound.Instrument::bass())),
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
test "a draft and its vocabulary follow a replaced patch" {
  let standard = @sounds.standard()
  let kick = standard.instrument(@sound.Instrument::kick())
  let bass = standard.replace_instrument(@sound.Instrument::bass(), kick)
  let draft = @mini.Draft("s(\"bass\").transpose(2)")
  assert_true(draft.state().diagnostic() is None)
  guard draft.extend_catalog(bass.catalog()) is Ok(state) &&
    state.diagnostic() is Some(found) else {
    fail("bass has no pitch to shift")
  }
  inspect(
    found.problem(),
    content="position 10: transpose() cannot shift unpitched sound \"bass\"",
  )
  // The default instrument is listed once, whatever it plays.
  let replaced = standard
    .replace_instrument(@sound.Instrument::default(), kick)
    .add_instrument("low", kick, root=@moondsp.RootPitch(48.0))
    .add_instrument(
      "deep",
      struck_stone_patch(),
      root=@moondsp.RootPitch(0.0000001),
    )
    .add_instrument("odd", struck_stone_patch(), root=@moondsp.RootPitch(60.25))
  let words = @mini.vocabulary(catalog=replaced.catalog())
  inspect(
    words.drums.map(drum => drum.name).join(" "),
    content="bd sd cp hh oh low",
  )
  assert_eq(words.instruments.default.name, "triangle")
  let others = words.instruments.others.map(other => {
    "\{other.name}:\{other.preview.pitch}"
  })
  inspect(
    others.join(" "),
    content="bass:C2 pad:C4 pluck:C4 sawtooth:C4 deep:C-1 odd:60.250",
  )
  for other in words.instruments.others {
    ignore(@mini.parse("note(\"\{other.preview.pitch}\")"))
  }
}
