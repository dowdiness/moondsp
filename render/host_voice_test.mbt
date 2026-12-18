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
    @player.shape_voice_chain(
      p,
      fundamental + overtone,
      attack=0.002,
      decay=0.45,
      sustain=0.0,
      release=0.25,
      lowpass_cutoff_hz=6000.0,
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
  let rendered = @render.mini(score, length=Cycles(2), sounds~)
  assert_true(audio_peak(rendered) > 0.01)

  // Typed score path: retrieve the host instrument handle directly from Sounds
  let stone = sounds.resolve_instrument("stone").unwrap()
  let direct = @render.music(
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
  let a1 = @render.mini(
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a2 = @render.mini(
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_2,
  )
  let a4 = @render.mini(
    score_4,
    length=Frames(body_frames.to_int64()),
    ending=LetRing(Seconds(0.3)),
    sounds=sounds_4,
  )
  let last2 = @render.mini(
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
  let stone = bank_a.resolve_instrument("stone").unwrap()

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
    let _ = @render.music(
      @score.note(69.0, instrument=stone),
      length=Frames(4096),
      sounds=bank_b,
    )
  } catch {
    @render.RenderError::RejectedNotes(n) => {
      assert_eq(n, 1)
      rejected_bank_b = true
    }
    _ => ()
  }
  assert_true(rejected_bank_b)

  // Offline render with default standard sounds (no slot 5) rejects cleanly instead of OOB panic
  let mut rejected_standard = false
  try {
    let _ = @render.music(
      @score.note(69.0, instrument=stone),
      length=Frames(4096),
    )
  } catch {
    @render.RenderError::RejectedNotes(n) => {
      assert_eq(n, 1)
      rejected_standard = true
    }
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
    check : (@sound.InstrumentNameError) -> Bool,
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
  expect_name_err(base, "pluck", e => e is DuplicateName("pluck"))
  expect_name_err(base, "9stone", e => e is InvalidIdentifier("9stone"))
  expect_name_err(base, "", e => e is InvalidIdentifier(""))

  let sounds = base.add_instrument("stone", patch)
  expect_name_err(sounds, "stone", e => e is DuplicateName("stone"))

  // Local sample collision when deriving catalog raises ConflictingVoiceName
  let sample_name = @sound.SampleName::parse("stone").unwrap()
  let local_catalog = @sound.Catalog::standard()
    .add(name=sample_name, root=@mini.sample_root("C4").unwrap())
    .unwrap()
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
  assert_true(buffer.stage(0, stone_codes, 60.0) is DuplicateName)
  let player = @player.Player(ctx, sounds, catalog=buffer)
  assert_true(player.catalog().resolve_instrument("stone") is Some(_))
}
