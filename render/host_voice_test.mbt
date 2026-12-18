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
  let replaced = base.with_voice("pluck", struck_stone_patch())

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
  let sounds = @sounds.standard().with_voice(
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
test "#648 check 2: overlapping chords, release tails, and deterministic voice stealing on host voice" {
  // Intentionally tiny polyphony (2 voices) to exercise voice stealing on a 4-note chord.
  let sounds = @sounds.standard().with_voice(
    "stone",
    struck_stone_patch(voices=2),
  )
  let score =
    #|bpm(120);
    #|chord("C4 E4 G4 B4").s("stone").gain(0.25)

  let a1 = @render.mini(
    score,
    length=Cycles(1),
    ending=LetRing(Seconds(0.3)),
    sounds~,
  )
  let a2 = @render.mini(
    score,
    length=Cycles(1),
    ending=LetRing(Seconds(0.3)),
    sounds~,
  )
  assert_true(audio_peak(a1) > 0.01)
  // Deterministic voice stealing: identical renders produce bit-identical audio
  assert_eq(audio_max_diff(a1, a2), 0.0)
}

///|
test "#648 check 2: name collisions with drums, factory samples, and local samples are rejected" {
  let base = @sounds.standard()
  let patch = struck_stone_patch()

  for bad in ["bd", "sd", "piano_c4", "ping", "", "9stone", "a b"] {
    let mut rejected = false
    try {
      let _ = base.with_voice(bad, patch)
    } catch {
      @player.SoundsError::InvalidVoiceName(_) => rejected = true
      _ => ()
    }
    assert_true(rejected)
  }

  // Local sample collision at Player setup raises SetupError::ConflictingVoiceName
  let sounds = base.with_voice("stone", patch)
  let sample_name = @sound.SampleName::parse("stone").unwrap()
  let local_catalog = @sound.Catalog::standard()
    .add(name=sample_name, root=@mini.sample_root("C4").unwrap())
    .unwrap()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let mut conflicted = false
  try {
    let _ = @player.Player(ctx, sounds, catalog=local_catalog)
  } catch {
    @player.SetupError::ConflictingVoiceName(name) => {
      assert_eq(name, "stone")
      conflicted = true
    }
    _ => ()
  }
  assert_true(conflicted)
}
