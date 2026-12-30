///|
test "cue rejects a forked sample layout but accepts a prefix after additions" {
  let buffer = @palette.CatalogBuffer()
  let store = @moondsp.SampleStore(
    max_entries=@palette.SAMPLE_ENTRIES,
    max_frames=FrameCount(8),
    capacity=ScalarCount(8),
  )
  let owner = test_player(catalog=buffer, samples=store)
  fn append(
    base : @palette.Catalog,
    name : String,
    midi : Double,
  ) -> @palette.Catalog {
    try! base.add_sample(name[:], root=try! @moondsp.RootPitch(midi))
  }
  let base = owner.catalog()
  let catalog = append(base, "air", 69)
  let input = @mini.PlaybackInput::text("s(\"air\")", catalog~)
  for other in [base, append(base, "wind", 69), append(base, "air", 69.5)] {
    let player = test_player(catalog=other)
    try {
      ignore(player.compile(input.to_song()))
      fail("accepted a slot with missing or different metadata")
    } catch {
      CompileError::Refused(IncompatibleCatalog) => ()
      e => raise e
    }
    assert_eq(player.state(), Empty)
  }
  fn stage(i : Int32, name : String) -> @palette.LayoutStatus {
    buffer.stage(
      index=i,
      name_codes=Array::makei(name.length(), j => name[j].to_int()),
      root_midi=69,
    )
  }
  assert_true(stage(0, "air") is Accepted)
  assert_true(owner.catalog().find("air") is None)
  try
    ignore(owner.compile(@mini.compile("s(\"air\")", catalog=owner.catalog())))
  catch {
    @mini.SourceProblem::Mistake(_, _)
    | @mini.SourceProblem::Answered(_, _, _) => ()
    error => raise error
  } noraise {
    _ => fail("unpublished samples must be unavailable")
  }
  assert_true(buffer.commit(count=1) is Accepted)
  ignore(owner.compile(@mini.compile("s(\"air\")", catalog=owner.catalog())))
  let first = owner.catalog()
  let cue = owner.compile(input.to_song())
  assert_true(stage(0, "wind") is PrefixMismatch)
  assert_true(buffer.commit(count=1) is BatchRejected)
  assert_true(physical_equal(owner.catalog(), first))
  assert_true(stage(0, "air") is Accepted)
  assert_true(stage(1, "wind") is Accepted)
  assert_true(buffer.commit(count=2) is Accepted)
  assert_true(owner.catalog().find("wind") is Some(_))
  assert_true(first.find("wind") is None)
  let air = first.sample(first.find("air").unwrap()).unwrap()
  try cue.start() catch {
    Sample(Missing(sample)) => assert_eq(sample, air)
    e => raise e
  } noraise {
    _ => fail("a catalog entry alone cannot sound")
  }
  assert_eq(owner.state(), Empty)
  assert_true(
    store.register(
      id=air.sound.slot,
      [0.0, 1.0, 0.0, -1.0],
      layout=Mono,
      root_pitch=air.sound.root,
    )
    is None,
  )
  cue.start()
  assert_eq(owner.state(), Playing)
  ignore(owner.compile(input.to_song()))
  owner.pause()
  store.clear(id=air.sound.slot)
  assert_true(raised(() => owner.play()) is Some(PlayError::MissingSample(_)))
  assert_eq(owner.state(), Paused)
}

///|
fn test_drum(
  drum : @palette.Sound,
) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  let freq = match drum.name() {
    "bd" => 60.0
    "sd" => 180.0
    "hh" => 8000.0
    "cp" => 1200.0
    _ => 6000.0
  }
  @sound_bank.VoicePatch::build(voices=8, b => {
    @sound_bank.shape_voice(
      b,
      b.sine(b.constant(freq)),
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.06, release=0.04),
    )
  })
}

///|
/// The test drums, and `voice` for every other instrument.
fn drums_and(
  voice : (@palette.Sound) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError,
) -> (@palette.Sound) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  i => {
    if i.code() <= @palette.open_hat.code() {
      test_drum(i)
    } else {
      voice(i)
    }
  }
}

///|
let default_test_sampler : @sound_bank.SamplerVoice = {
  envelope: @sound_bank.Envelope(
    attack=0.0,
    decay=0.0,
    sustain=1.0,
    release=0.01,
  ),
  lowpass: @sound_bank.Filter(cutoff_hz=8000.0),
  level: 1.0,
  voices: 4,
}

///|
fn test_voice(_ : @palette.Sound) -> @sound_bank.NoteVoice {
  {
    waveform: Sine,
    envelope: @sound_bank.Envelope(
      attack=0.01,
      decay=0.1,
      sustain=0.7,
      release=0.3,
    ),
    lowpass: @sound_bank.Filter(cutoff_hz=8000.0),
    level: 1.0,
    voices: 12,
  }
}

///|
fn test_player(
  sample_rate~ : Double = 48000.0,
  block_size~ : Int32 = 128,
  catalog~ : &@palette.CatalogReader = @palette.Catalog::standard(),
  samples? : @moondsp.SampleStore,
) -> Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
    samples?,
  )
  let sounds = @sound_bank.Sounds(
    instrument=drums_and(i => test_voice(i).to_patch()),
    sampler=() => default_test_sampler.to_patch(),
  )
  Player(ctx, sounds, catalog~)
}

///|
/// The score `player` compiles from the tracked input a draft of `text`
/// prepares, as the editor sends it.
fn tracked(player : Player, text : String) -> Cue raise {
  guard @mini.Draft(text).prepare_playback() is Ok(input) else {
    fail("expected \{text} to prepare")
  }
  player.compile(input.to_song())
}

///|
fn wet_energy(player : Player) -> Double {
  let mut energy = 0.0
  for i in 0..<player.bus.reverb_wet.left.length() {
    energy += player.bus.reverb_wet.left.get(i).abs().to_double() +
      player.bus.reverb_wet.right.get(i).abs().to_double()
  }
  energy
}

///|
test "offline rendering plays a finite song to its end and keeps its tails" {
  let player = test_player()
  let song = "bpm(240); song(section(\"a\",1,note(\"60 64\")),part(\"a1\",\"a\"))"
  tracked(player, song).start()
  // One cycle at 240 BPM is one second: 375 blocks of 128 frames at 48 kHz.
  let mut blocks = 0
  let mut energy = 0.0
  while player.state() is Playing && blocks < 1000 {
    render_blocks(player, 1)
    energy += output_energy()
    blocks += 1
  }
  assert_eq(player.state(), Ended)
  assert_eq(blocks, 375)
  assert_true(energy > 0.01)
  assert_eq(player.sample_position(), 48000.0)
  // The last note ends with the song; its release still sounds.
  render_blocks(player, 1)
  assert_eq(player.state(), Ended)
  assert_true(output_energy() > 0.0)
}

///|
test "a cutoff above what the sample rate has leaves the sound open" {
  let energy = text => {
    let player = test_player()
    tracked(player, text).start()
    let mut energy = 0.0
    for _ in 0..<64 {
      render_blocks(player, 1)
      energy += output_energy()
    }
    energy
  }
  let open = energy("bpm(240); note(\"60\").lpf(30000)")
  assert_true(open > 0.0)
  assert_eq(open, energy("bpm(240); note(\"60\").lpf(23900)"))
}

///|
test "notes dropped for an out-of-range value are counted during this Play" {
  // The product of these gains is too large for a number in the first half-cycle,
  // so no voice takes its two notes. The other two play.
  let huge = "1".pad_end(201, '0')
  let gain = "gain(\"\{huge} 1\")"
  let player = test_player()
  let score = tracked(player, "bpm(240); note(\"60 64 67 72\").\{gain}.\{gain}")
  score.start()
  assert_eq(player.rejected_notes(), 0)
  // One cycle at 240 BPM is 375 blocks of 128 frames at 48 kHz.
  render_blocks(player, 375)
  assert_eq(player.rejected_notes(), 2)
  render_blocks(player, 375)
  assert_eq(player.rejected_notes(), 4)
  player.pause()
  assert_eq(player.rejected_notes(), 4)
  score.start()
  assert_eq(player.rejected_notes(), 0)
}

///|
test "source tempo commits at unchanged musical position" {
  let player = test_player()
  let song = fn(bpm : Int32) {
    "song(bpm(\{bpm}),section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  }
  tracked(player, song(120)).start()
  render_blocks(player, 4)
  tracked(player, song(90)).replace()
  assert_eq(player.scheduler.sample_counter(), 512L)
  assert_eq(player.scheduler.bpm(), 90.0)
  render_blocks(player, 1)
  assert_eq(
    player.scheduler.cycle_position(),
    @time.Rational(512L * 120L + 128L * 90L, 11520000L).to_double(),
  )
}

///|
test "shared room tail survives a two-part continue edit and restart clears it" {
  let before = "song(section(\"a\",4,s(\"bd\").slow(8).room(1)),section(\"b\",4,s(\"sd\").slow(8)),part(\"a1\",\"a\",0),part(\"b1\",\"b\",0))"
  let after = "song(section(\"a\",4,s(\"bd\").slow(8).gain(0)),section(\"b\",4,s(\"sd\").slow(8)),part(\"a1\",\"a\",0),part(\"b1\",\"b\",0))"
  let player = test_player()
  tracked(player, before).start()
  render_blocks(player, 30)
  assert_true(wet_energy(player) > 0.0)
  tracked(player, after).replace()
  render_blocks(player, 1)
  assert_true(wet_energy(player) > 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
  assert_true(output_energy() > 0.0)
  tracked(player, after).start()
  render_blocks(player, 1)
  assert_eq(wet_energy(player), 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
}

///|
test "room send leaves dry playback dry and adds one wet return" {
  let dry = test_player()
  tracked(dry, "s(\"bd\").slow(8)").start()
  render_blocks(dry, 30)
  assert_eq(wet_energy(dry), 0.0)
  let dry_output = output_energy()
  let wet = test_player()
  tracked(wet, "s(\"bd\").slow(8).room(1)").start()
  render_blocks(wet, 30)
  assert_true(wet_energy(wet) > 0.0)
  assert_true((output_energy() - dry_output).abs() > 0.000001)
}

///|
test "a player counts the non-finite samples its last block replaced" {
  let player = test_player()
  assert_eq(player.last_sanitized_count(), 0)
  tracked(player, "note(\"60\")").start()
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 0)
  // An infinite gain makes every sample of both channels NaN or infinite.
  player.gain = 1.0 / 0.0
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 256)
  assert_eq(output_energy(), 0.0)
  player.gain = 0.5
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 0)
  player.gain = 1.0 / 0.0
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 256)
  // A paused block renders silence and replaces nothing.
  player.pause()
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 0)
}

///|
/// A player whose notes overflow on every sample while they sound: 1e308
/// times the note's frequency is infinite, and that times the envelope is NaN
/// or infinite. The graph replaces each, so the player's output is silent.
fn overflowing_player() -> Player raise {
  let instrument = () => {
    try! @sound_bank.VoicePatch::build(voices=1, b => {
      let loud = b
        .constant(1.0e308)
        .gain(b.bind(Note, default=1.0, unit=MidiToHz))
      let env = b.adsr(
        attack=0.001,
        decay=0.001,
        sustain=0.7,
        release=0.001,
        gate=b.gate(Gate),
      )
      loud * env
    })
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  Player(
    ctx,
    @sound_bank.Sounds(instrument=drums_and(_ => instrument()), sampler=() => {
      default_test_sampler.to_patch()
    }),
  )
}

///|
test "a player counts the non-finite samples its voices' graphs replaced" {
  // At 1000 BPM a note every 180 samples splits the second and third blocks
  // at an onset.
  let player = overflowing_player()
  tracked(player, "bpm(1000); note(\"60*64\")").start()
  for _ in 0..<3 {
    render_blocks(player, 1)
    assert_eq(output_energy(), 0.0)
    assert_eq(player.last_sanitized_count(), 128)
  }
}

///|
test "a player stops counting a voice's replaced samples once the voice stops" {
  let player = overflowing_player()
  tracked(player, "bpm(120); note(\"60 ~ ~ ~\").gate(0.05)").start()
  render_blocks(player, 1)
  assert_eq(player.last_sanitized_count(), 128)
  // The note lasts 1,200 samples; the next starts at sample 96,000.
  render_blocks(player, 100)
  assert_eq(player.last_sanitized_count(), 0)
}

///|
/// Energy of `blocks` blocks of a sampler note on sample 0 of the context's
/// store, with its low-pass at `lowpass_cutoff_hz` and its voice gain at `gain`. The
/// note's controls are set by key, so the pool is tested without a score.
fn sampler_energy(
  pool : @moondsp.VoicePool[@moondsp.Control],
  _ctx : @moondsp.DspContext,
  lowpass_cutoff_hz~ : Double = 18000.0,
  gain~ : Double = 1.0,
  blocks~ : Int32 = 8,
) -> Double raise {
  pool.silence_all()
  let controls : Map[@moondsp.Control, Double] = Map([
    (SampleNumber, 0.0),
    (LowpassCutoff, lowpass_cutoff_hz),
    (Gain, gain),
  ])
  assert_true(pool.note_on(controls, value=map_control_value).is_started())
  let output = @moondsp.StereoBuffer::filled(128)
  let mut energy = 0.0
  for _ in 0..<blocks {
    output.fill(0.0)
    pool.process(output=output.mut_view())
    for i in 0..<128 {
      let s = output.left.get(i).to_double()
      energy = energy + s * s
    }
  }
  energy
}

///|
test "the sampler pool is silent until its sample loads, then lpf and gain shape it" {
  let samples = try! @moondsp.SampleStore(
    max_entries=4,
    max_frames=FrameCount(48000),
    capacity=ScalarCount(48000),
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples~,
  )
  let sampler = (
    {
      envelope: @sound_bank.Envelope(
        attack=0.0,
        decay=0.0,
        sustain=1.0,
        release=0.01,
      ),
      lowpass: @sound_bank.Filter(cutoff_hz=8000.0),
      level: 1.0,
      voices: 4,
    } : @sound_bank.SamplerVoice).to_patch()
  let sounds = @sound_bank.Sounds::Sounds(
    instrument=drums_and(i => test_voice(i).to_patch()),
    sampler=() => sampler,
  )
  let pool = Player(ctx, sounds).scheduler.voices(0)
  assert_eq(pool.bindings(LowpassCutoff).map(b => b.length()), Some(1))
  // The sample's pitch; the envelope's gate is under `Gate`.
  assert_eq(pool.bindings(Note).map(b => b.length()), Some(1))
  assert_eq(pool.bindings(Gate).map(b => b.length()), Some(1))
  assert_true(!samples.has(id=0))
  assert_eq(sampler_energy(pool, ctx), 0.0)
  // A noise burst, so the low-pass has highs to remove.
  let length = 4800
  let mut state = 12345
  assert_true(
    samples.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(length),
      root_pitch=@moondsp.RootPitch::assume_valid(60.0),
    )
    is None,
  )
  for _ in 0..<length {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    assert_eq(
      samples.append(Float::from_double(state.to_double() / 1073741824.0 - 1.0)),
      None,
    )
  }
  // Pending, not yet committed: still silence.
  assert_eq(sampler_energy(pool, ctx), 0.0)
  assert_true(samples.commit())
  assert_true(samples.has(id=0))
  let open = sampler_energy(pool, ctx)
  let filtered = sampler_energy(pool, ctx, lowpass_cutoff_hz=300.0)
  let quieter = sampler_energy(pool, ctx, gain=0.5)
  assert_true(open > 1.0)
  assert_true(filtered < open * 0.2)
  assert_true((quieter / open - 0.25).abs() < 0.01)
}

///|
test "a frozen input can start without an editor or retained draft" {
  let player = test_player()
  let input = @mini.PlaybackInput::text("bpm(120);note(\"60 67\")")
  let cue = player.compile(input.to_song())
  cue.start()
  assert_eq(player.score_kind(), Some(Pattern))
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
test "two players compile independently" {
  let a = test_player(block_size=64)
  let b = test_player(block_size=128)
  let input = @mini.PlaybackInput::text("note(\"60\")")
  let cue = a.compile(input.to_song())
  b.compile(input.to_song()).start()
  assert_eq(a.state(), Empty)
  cue.start()
  assert_eq(a.state(), Playing)
}

///|
/// Both channels of `blocks` blocks of `text` played on a player whose
/// instruments all play `instrument`.
fn rendered_with(
  instrument : () -> @sound_bank.VoicePatch,
  text : String,
  blocks~ : Int32 = 200,
) -> Array[Double] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sounds = @sound_bank.Sounds(instrument=drums_and(_ => instrument()), sampler=() => {
    default_test_sampler.to_patch()
  })
  let player = Player(ctx, sounds)
  tracked(player, text).start()
  let samples : Array[Double] = []
  for _ in 0..<blocks {
    render_blocks(player, 1)
    for i in 0..<out_left.length() {
      samples.push(out_left.get(i).to_double())
      samples.push(out_right.get(i).to_double())
    }
  }
  samples
}

///|
test "a custom note template plays through the player with Note on its oscillator" {
  // A square layered with noise, enveloped and clipped: not the NoteVoice
  // layout, with Note on its pitch and the voice frame bound.
  let layered = (seed : UInt32) => {
    try! @sound_bank.VoicePatch::build(voices=4, b => {
      let osc = b.oscillator(
        b.param(Note, default=440.0, unit=MidiToHz),
        waveform=Square,
      )
      let noise = b.noise(seed~).gain(0.2)
      let env = b.adsr(
        attack=0.001,
        decay=0.05,
        sustain=0.5,
        release=0.02,
        gate=b.gate(Gate),
      )
      (osc + noise).shaped_by(env, level=1.0).clip(0.5)
    })
  }
  let low = rendered_with(() => layered(7), "note(\"60\")")
  let high = rendered_with(() => layered(7), "note(\"72\")")
  let reseeded = rendered_with(() => layered(8), "note(\"60\")")
  let muted = rendered_with(() => layered(7), "note(\"60\").gain(0)")
  let energy = (samples : Array[Double]) => {
    samples.fold(init=0.0, (sum, x) => sum + x.abs())
  }
  assert_true(energy(low) > 1.0)
  assert_true(energy(high) > 1.0)
  // The template's own graph plays: only its noise seed differs.
  assert_true(low != reseeded)
  // Note sets the oscillator's pitch; the voice-frame Gain reaches the voice.
  assert_true(low != high)
  assert_eq(energy(muted), 0.0)
}

///|
test "a NoteVoice template renders the layout and bindings note instruments always had" {
  let base_voice = test_voice(@palette.standard_instruments[0])
  let voice : @sound_bank.NoteVoice = {
    ..base_voice,
    waveform: Saw,
    lowpass: { ..base_voice.lowpass, q: 2.0, },
  }
  let spelled = () => {
    try! @sound_bank.VoicePatch::build(voices=12, b => {
      let osc = b.oscillator(
        b.param(Note, default=440.0, unit=MidiToHz),
        waveform=Saw,
      )
      let env = b.adsr(
        attack=b.bind(Attack, default=0.01),
        decay=b.bind(Decay, default=0.1),
        sustain=b.bind(Sustain, default=0.7),
        release=b.bind(Release, default=0.3),
        gate=b.gate(Gate),
      )
      let lpf = osc.filter(
        mode=@moondsp.FilterMode::LowPass,
        cutoff_hz=b.bind(LowpassCutoff, default=8000.0),
        q=b.bind(LowpassResonance, default=2.0),
      )
      let hpf = lpf.filter(
        mode=@moondsp.FilterMode::HighPass,
        cutoff_hz=b.bind(HighpassCutoff, default=20.0),
        q=b.bind(HighpassResonance, default=0.707),
      )
      hpf.shaped_by(env, level=1.0).gain(1.0)
    })
  }
  // Mini's envelope, filter and voice-frame controls all move.
  let text = "note(\"[48,55,60] 62 ~ 67\").attack(0.01).release(0.2).lpf(\"900 3000\", 4).hpf(200, 2).gain(0.7).pan(0.3).room(0.4)"
  let expected = rendered_with(spelled, text, blocks=400)
  assert_true(expected.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  let template = voice.to_patch()
  assert_true(rendered_with(() => template, text, blocks=400) == expected)
}

///|
/// What `Player(ctx, sounds)` raised, if it raised, with the already-parsed `sounds`.
fn setup_error(
  sounds : @sound_bank.Sounds,
  sample_rate~ : Double = 48000.0,
) -> SetupError? raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=128,
  )
  ignore(Player(ctx, sounds) catch { error => return Some(error) })
  None
}

///|
/// What `Sounds` raised, if it raised, with the test drums, `sampler` and `instrument`.
fn sounds_error(
  instrument : (@palette.Sound) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError,
  sampler~ : @sound_bank.SamplerVoice = default_test_sampler,
) -> @sound_bank.SoundsError? {
  ignore(
    @sound_bank.Sounds(instrument=drums_and(instrument), sampler=() => {
      sampler.to_patch()
    }) catch {
      error => return Some(error)
    },
  )
  None
}

///|
test "a player names the instrument whose template makes no pool, apart from the format" {
  let bass = @palette.bass
  let valid_sounds = @sound_bank.Sounds(
    instrument=drums_and(i => test_voice(i).to_patch()),
    sampler=() => default_test_sampler.to_patch(),
  )
  assert_true(setup_error(valid_sounds) is None)
  // No note would open or close the envelope.
  let ungated = try! @moondsp.Patch::build(b => {
    let env = b.adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3)
    b.sine(b.constant(440.0)).shaped_by(env)
  })
  let ungated_sounds = @sound_bank.Sounds(
    instrument=drums_and(i => {
      let template = test_voice(i).to_patch()
      if i == bass {
        @sound_bank.VoicePatch(ungated, voices=template.voices())
      } else {
        template
      }
    }),
    sampler=() => default_test_sampler.to_patch(),
  )
  guard setup_error(ungated_sounds)
    is Some(InvalidInstrument(instrument, UngatedEnvelope(_))) else {
    fail("an ungated envelope sets up")
  }
  assert_eq(instrument, bass)
  // Valid sounds in a format the scheduler cannot run.
  assert_true(
    setup_error(valid_sounds, sample_rate=768000.0)
    is Some(Scheduler(UnsupportedSampleRate)),
  )
}

///|
test "a score with a sound that makes no voices is refused before it can be played" {
  let p = test_player()
  let playing = p.compile(@mini.compile("note(\"60\")"))
  playing.start()
  let ungated = @moondsp.Patch::build(b => {
    b
    .sine(b.constant(440.0))
    .shaped_by(b.adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3))
  })
  let sounds = p.sounds
    .add_instrument("good", test_voice(@palette.bass).to_patch())
    .add_instrument("open", @sound_bank.VoicePatch(ungated, voices=2))
  let error = raised(() => {
    ignore(
      p.compile(
        @mini.compile("note(\"60\")", catalog=sounds.catalog()),
        sounds~,
      ),
    )
  })
  guard error is Some(Refused(UnplayableSound(sound, UngatedEnvelope(_)))) else {
    fail("it is a cue")
  }
  assert_eq(sound.name(), "open")
}

///|
test "Sounds parses voice parameters and rejects invalid fields or non-positive polyphony up front" {
  let bass = @palette.bass
  let only_bass = (change : (@sound_bank.NoteVoice) -> @sound_bank.NoteVoice) => {
    (i : @palette.Sound) => {
      let voice = test_voice(i)
      (if i == bass { change(voice) } else { voice }).to_patch()
    }
  }
  let refused = (
    error : @sound_bank.VoicePatchError,
    param : @moondsp.NodeParam,
    value : Double,
  ) => {
    error is InvalidPatch(InvalidParamValue(param=p, value=v, ..)) &&
    p == param &&
    v == value
  }
  guard sounds_error(
      only_bass(v => { ..v, envelope: { ..v.envelope, sustain: 2.0, }, }),
    )
    is Some(InvalidInstrumentVoice(instrument, error)) else {
    fail("a sustain above 1 parses")
  }
  assert_true(instrument == bass && refused(error, Sustain, 2.0))
  guard sounds_error(
      only_bass(v => { ..v, lowpass: { ..v.lowpass, q: 0.0, }, }),
    )
    is Some(InvalidInstrumentVoice(instrument, error)) else {
    fail("a low-pass Q of 0 parses")
  }
  assert_true(instrument == bass && refused(error, Q, 0.0))
  guard sounds_error(only_bass(v => { ..v, voices: 0, }))
    is Some(InvalidInstrumentVoice(instrument, NonPositiveVoices(0))) else {
    fail("zero voices parses")
  }
  assert_eq(instrument, bass)
  let sampler : @sound_bank.SamplerVoice = {
    ..default_test_sampler,
    envelope: { ..default_test_sampler.envelope, sustain: 2.0, },
  }
  guard sounds_error(i => test_voice(i).to_patch(), sampler~)
    is Some(InvalidSamplerVoice(error)) else {
    fail("a sampler sustain above 1 parses")
  }
  assert_true(refused(error, Sustain, 2.0))
  guard sounds_error(i => test_voice(i).to_patch(), sampler={
      ..sampler,
      envelope: { ..sampler.envelope, sustain: 1.0, attack: -1.0, },
    })
    is Some(InvalidSamplerVoice(error)) else {
    fail("a negative sampler attack parses")
  }
  assert_true(refused(error, Attack, -1.0))
}

///|
/// RMS of the left channel from `from_ms` to `to_ms` of one sustained note
/// at MIDI 60 through a voice with the given envelope.
fn sustained_note_rms(
  envelope : (Double, Double),
  from_ms~ : Double,
  to_ms~ : Double,
) -> Double raise {
  let sounds = @sound_bank.Sounds(
    instrument=drums_and(i => {
      let voice = test_voice(i)
      let shaped = {
        ..voice,
        envelope: { ..voice.envelope, decay: envelope.0, sustain: envelope.1, },
      }
      shaped.to_patch()
    }),
    sampler=() => default_test_sampler.to_patch(),
  )
  let player = Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    sounds,
  )
  tracked(player, "bpm(30);note(\"60\")").start()
  let from = (from_ms * 48.0).to_int()
  let to = (to_ms * 48.0).to_int()
  let mut sum = 0.0
  let mut frame = 0
  while frame < to {
    render_blocks(player, 1)
    for i in 0..<out_left.length() {
      if frame + i >= from && frame + i < to {
        sum += out_left.get(i).to_double() * out_left.get(i).to_double()
      }
    }
    frame += out_left.length()
  }
  (sum / (to - from).to_double()).sqrt()
}

///|
test "a note's sustain sets its level after the decay, and its decay how long it falls" {
  // Past a 20 ms decay, the level follows the sustain.
  let quiet = sustained_note_rms((0.02, 0.2), from_ms=300.0, to_ms=500.0)
  let loud = sustained_note_rms((0.02, 0.8), from_ms=300.0, to_ms=500.0)
  assert_true(quiet > 0.0)
  assert_true(loud / quiet > 3.5 && loud / quiet < 4.5)
  // 100-200 ms in, a 400 ms decay is still falling from the peak, while a
  // 20 ms decay has reached the same sustain.
  let fast = sustained_note_rms((0.02, 0.2), from_ms=100.0, to_ms=200.0)
  let slow = sustained_note_rms((0.4, 0.2), from_ms=100.0, to_ms=200.0)
  assert_true(slow > fast * 2.0)
  // Once both decays end, both notes sit at the sustain.
  let fast_after = sustained_note_rms((0.02, 0.2), from_ms=600.0, to_ms=800.0)
  let slow_after = sustained_note_rms((0.4, 0.2), from_ms=600.0, to_ms=800.0)
  assert_true((slow_after / fast_after - 1.0).abs() < 0.02)
}

///|
/// A voice patch whose signal feeds a full-sustain envelope at level 0.4.
fn enveloped_voice(
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> @sound_bank.VoicePatch {
  try! @sound_bank.VoicePatch::build(voices=4, b => {
    let source = build(b)
    let env = b.adsr(
      attack=0.001,
      decay=0.001,
      sustain=1.0,
      release=0.02,
      gate=b.gate(Gate),
    )
    source.shaped_by(env, level=0.4)
  })
}

///|
/// Whether `a` and `b` hold the same samples within `tolerance`.
fn close(a : Array[Double], b : Array[Double], tolerance : Double) -> Bool {
  a.length() == b.length() &&
  a.iter().zip(b.iter()).all(pair => (pair.0 - pair.1).abs() <= tolerance)
}

///|
test "Note drives a second oscillator at its binding's scale" {
  // Two saws on one Note sound as one saw at twice the level.
  let unison = rendered_with(
    () => {
      enveloped_voice(b => {
        let osc1 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz),
          waveform=Saw,
        )
        let osc2 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz),
          waveform=Saw,
        )
        osc1 + osc2
      })
    },
    "note(\"60\")",
  )
  let doubled = rendered_with(
    () => {
      enveloped_voice(b => {
        b
        .oscillator(b.param(Note, default=440.0, unit=MidiToHz), waveform=Saw)
        .gain(2.0)
      })
    },
    "note(\"60\")",
  )
  assert_true(doubled.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  assert_true(close(unison, doubled, 1.0e-9))
  // The scale multiplies the pitch in Hz: the second saw an octave above
  // note 60 sounds as the second saw an octave below note 72.
  let octave = (scale : Double) => {
    () => {
      enveloped_voice(b => {
        let osc1 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz),
          waveform=Saw,
        )
        let osc2 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz, scale~),
          waveform=Saw,
        )
        osc1 + osc2
      })
    }
  }
  let targets = octave(2.0)().patch().bindings().bindings(Note).unwrap()
  assert_eq(targets.length(), 2)
  for index, scale in [1.0, 2.0] {
    guard targets[index] is Param(param, unit=MidiToHz, scale=bound) &&
      bound == scale &&
      param.param() is Value else {
      fail("expected Note on oscillator \{index} at scale \{scale}")
    }
  }
  let above = rendered_with(octave(2.0), "note(\"60\")")
  let below = rendered_with(octave(0.5), "note(\"72\")")
  assert_true(close(above, below, 1.0e-6))
  assert_true(!close(above, unison, 1.0e-3))
}

///|
test "a detuned oscillator beats against its pair at the scale's frequency" {
  // At note 69 a second sine at 442/440 beats at 2 Hz: the pair cancels at
  // 0.25 s and adds again at 0.5 s.
  let samples = rendered_with(
    () => {
      enveloped_voice(b => {
        let osc1 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz),
          waveform=Sine,
        )
        let osc2 = b.oscillator(
          b.param(Note, default=440.0, unit=MidiToHz, scale=442.0 / 440.0),
          waveform=Sine,
        )
        osc1 + osc2
      })
    },
    "note(\"69\").slow(4)",
    blocks=250,
  )
  // RMS of the left channel over 20 ms around `seconds`.
  let rms = (seconds : Double) => {
    let middle = (seconds * 48000.0).to_int()
    let mut sum = 0.0
    for frame in (middle - 480)..<(middle + 480) {
      sum += samples[frame * 2] * samples[frame * 2]
    }
    (sum / 960.0).sqrt()
  }
  assert_true(rms(0.5) > 0.1)
  assert_true(rms(0.25) < rms(0.5) * 0.1)
  assert_true(rms(0.125) > rms(0.25) * 3.0 && rms(0.125) < rms(0.5))
}

///|
test "FM: Note sets the carrier, the modulator and the depth at their ratios" {
  // Carrier, modulator, depth, carrier-plus-modulation, driven oscillator.
  let fm = (index : Double) => {
    () => {
      enveloped_voice(b => {
        let carrier = b.param(Note, default=440.0, unit=MidiToHz)
        let modulator = b.oscillator(
          b.param(Note, default=880.0, unit=MidiToHz, scale=2.0),
          waveform=Sine,
        )
        let depth = if index == 0.0 {
          modulator.gain(0.0)
        } else {
          modulator.gain(
            b.bind(Note, default=0.0, unit=MidiToHz, scale=2.0 * index),
          )
        }
        b.oscillator(carrier + depth, waveform=Sine)
      })
    }
  }
  let plain = rendered_with(
    () => {
      enveloped_voice(b => {
        let carrier = b.param(Note, default=440.0, unit=MidiToHz)
        b.oscillator(carrier + b.constant(0.0), waveform=Sine)
      })
    },
    "note(\"60\")",
  )
  assert_true(plain.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  // At depth 0 the carrier alone sounds, at the note's pitch.
  assert_true(close(rendered_with(fm(0.0), "note(\"60\")"), plain, 1.0e-9))
  // At note 69 (440 Hz) the bindings give what a fixed graph spells out: a
  // modulator at 880 Hz, 880 Hz deep.
  let fixed = rendered_with(
    () => {
      enveloped_voice(b => {
        let carrier = b.param(Note, default=440.0, unit=MidiToHz)
        let modulator = b.oscillator(b.constant(880.0), waveform=Sine)
        let depth = modulator.gain(880.0)
        b.oscillator(carrier + depth, waveform=Sine)
      })
    },
    "note(\"69\")",
  )
  assert_true(!close(fixed, rendered_with(fm(0.0), "note(\"69\")"), 1.0e-3))
  assert_true(close(rendered_with(fm(1.0), "note(\"69\")"), fixed, 1.0e-9))
}

///|
/// A note on a sine scaled by a level up to the largest double,
/// with and without room: whatever the dry and wet sum to, every sample the
/// player hands back is finite.
fn player_output_is_finite(seed : Int32) -> Bool raise {
  let levels = [0.5, 1.0e307, 1.0e308, 1.7976931348623157e308]
  let rooms = ["", ".room(0.5)", ".room(1)"]
  let pans = ["", ".pan(-1)", ".pan(1)"]
  let pick = (bound : Int32, shift : Int32) => {
    ((seed.reinterpret_as_uint() >> shift) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
  let level = levels[pick(levels.length(), 0)]
  let room = rooms[pick(rooms.length(), 4)]
  let pan = pans[pick(pans.length(), 8)]
  let instrument = () => {
    try! @sound_bank.VoicePatch::build(voices=1, b => {
      let osc = b.oscillator(
        b.param(Note, default=440.0, unit=MidiToHz),
        waveform=Sine,
      )
      let tone = b.constant(level) * osc
      let env = b.adsr(
        attack=0.0,
        decay=0.0,
        sustain=1.0,
        release=0.02,
        gate=b.gate(Gate),
      )
      tone.shaped_by(env, level=1.0)
    })
  }
  let samples = rendered_with(
    instrument,
    "note(\"60\")\{pan}\{room}",
    blocks=20,
  )
  samples.iter().all(sample => !sample.is_nan() && !sample.is_inf())
}

///|
test "prop: a player hands back only finite samples" {
  @qc.quick_check_fn(
    seed => player_output_is_finite(seed) catch { _ => false },
    max_success=60,
  )
}

///|
test "prop: a compiled score reads back its kind and the tempo its source declares" {
  let player = test_player()
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let bpm = (seed % 200U).reinterpret_as_int() + 30
      let as_song = seed / 200U % 2U == 1U
      let body = if as_song {
        "song(section(\"a\",1,note(\"60\")),part(\"p\",\"a\"))"
      } else {
        "note(\"60\")"
      }
      let score = player.compile(@mini.compile("bpm(\{bpm});\n\{body}"))
      assert_eq(score.score().bpm(), bpm.to_double())
      assert_eq(score.score().kind(), if as_song { Song } else { Pattern })
      true
    },
    max_success=100,
  )
}

///|
fn neighbour(x : Double, up : Bool) -> Double {
  if x == 0.0 {
    let tiny = 1L.reinterpret_as_double()
    return if up { tiny } else { -tiny }
  }
  let bits = x.reinterpret_as_int64()
  if (x > 0.0) == up {
    (bits + 1L).reinterpret_as_double()
  } else {
    (bits - 1L).reinterpret_as_double()
  }
}

///|
/// Gains at and beside 0 and 1, both zeros, non-finite values, and values
/// spread from -1 to 2.
fn gen_gain() -> @cqc.Generator[Double] {
  let edges = [-0.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0]
  for point in [0.0, 1.0] {
    edges.push(point)
    edges.push(neighbour(point, false))
    edges.push(neighbour(point, true))
  }
  @cqc.frequency([
    (3, @cqc.elements(edges)),
    (
      2,
      @cqc.int_range(-1000, 2001, inclusive=false).map(n => {
        n.to_double() / 1000.0
      }),
    ),
  ])
}

///|
/// Each of `gains` set before a block: an accepted gain scales the block a
/// unity-gain player renders by exactly that gain, and a refused one leaves
/// the block bit-identical to one at the gain the player had.
fn gain_steps_hold(gains : Array[Double]) -> Bool raise {
  let text = "note(\"60 64\")"
  let unity = test_player()
  let player = test_player()
  guard unity.set_gain(1.0) && player.set_gain(0.25) else { return false }
  tracked(unity, text).start()
  tracked(player, text).start()
  let mut kept = 0.25
  let mut energy : Float = 0.0
  for gain in gains {
    let accepted = gain >= 0.0 && gain <= 1.0
    if player.set_gain(gain) != accepted {
      return false
    }
    if accepted {
      kept = gain
    }
    guard unity.process() is None && player.process() is None else {
      return false
    }
    for i in 0..<player.block_size() {
      let gain = Float::from_double(kept)
      let left = unity.output().left[i] * gain
      let right = unity.output().right[i] * gain
      if player.output().left[i].reinterpret_as_int() !=
        left.reinterpret_as_int() ||
        player.output().right[i].reinterpret_as_int() !=
        right.reinterpret_as_int() {
        return false
      }
      energy += unity.output().left[i].abs()
    }
  }
  energy > 0.0
}

///|
test "prop: set_gain takes exactly the gains in 0..1 and otherwise keeps the gain it had" {
  let gen = @cqc.int_range(1, 9, inclusive=false).flat_map(n => {
    gen_gain().array_with_size(n)
  })
  @qc.quick_check(
    @qc.forall(gen, gains => gain_steps_hold(gains) catch { _ => false }),
    max_success=100,
  )
}

///|
fn coprime_song_text(
  lengths : Array[(Int32, Int32)],
  body~ : String = "s(\"bd\")",
) -> String {
  let sections = lengths.mapi((i, pair) => {
    let (num, den) = pair
    if den == 1 {
      "section(\"s\{i}\",\{num},\{body})"
    } else {
      "section(\"s\{i}\",\{num}/\{den},\{body})"
    }
  })
  let parts = lengths.mapi((i, _) => "part(\"p\{i}\",\"s\{i}\")")
  "song(" + sections.join(",") + "," + parts.join(",") + ")"
}

///|
fn play_admitted_song_to_end(text : String) -> Bool raise {
  let player = test_player(sample_rate=48000.0, block_size=128)
  let input = @mini.PlaybackInput::text(text) catch { _ => return false }
  let cue = try player.compile(input.to_song()) catch {
    CompileError::Source(OverLimit(_)) | CompileError::Refused(_) => return true
    _ => return false
  } noraise {
    playable => playable
  }
  cue.start()
  // 48 kHz / 128 frames at 120 BPM is 750 blocks per cycle.
  let max_blocks = match cue.score().end() {
    Some(end_) => (end_.to_double() * 750.0).ceil().to_int() + 16
    None => return false
  }
  for _ in 0..<max_blocks {
    if player.process() is Some(_) {
      return false
    }
    if player.state() == Ended {
      return true
    }
  }
  player.state() == Ended
}

///|
test "issue 433: 12 coprime sections (1/3..1/37 and 1/3..1/41) never fault after admission" {
  let player = test_player(sample_rate=48000.0, block_size=128)
  // 12 sections starting at 1/3: 1/3, 1/5, ..., 1/41 (end = 169941130770676/152125131763605)
  let twelve_primes : Array[(Int32, Int32)] = [
    (1, 3),
    (1, 5),
    (1, 7),
    (1, 11),
    (1, 13),
    (1, 17),
    (1, 19),
    (1, 23),
    (1, 29),
    (1, 31),
    (1, 37),
    (1, 41),
  ]
  let text_41 = coprime_song_text(twelve_primes)
  let input_41 = @mini.PlaybackInput::text(text_41)
  let rejected_41 = try {
    ignore(player.compile(input_41.to_song()))
    false
  } catch {
    CompileError::Source(OverLimit(Budget(_))) => true
    _ => false
  }
  assert_true(rejected_41)
  // 12 sections ending at 1/37: 1/2, 1/3, ..., 1/37
  let twelve_to_37 : Array[(Int32, Int32)] = [
    (1, 2),
    (1, 3),
    (1, 5),
    (1, 7),
    (1, 11),
    (1, 13),
    (1, 17),
    (1, 19),
    (1, 23),
    (1, 29),
    (1, 31),
    (1, 37),
  ]
  let text_37 = coprime_song_text(twelve_to_37)
  let input_37 = @mini.PlaybackInput::text(text_37)
  let rejected_37 = try {
    ignore(player.compile(input_37.to_song()))
    false
  } catch {
    CompileError::Source(OverLimit(Budget(_))) => true
    _ => false
  }
  assert_true(rejected_37)
  // Admitted coprime sections play cleanly to Ended at 48 kHz / 128 frames.
  let six_primes : Array[(Int32, Int32)] = [
    (1, 3),
    (1, 5),
    (1, 7),
    (1, 11),
    (1, 13),
    (1, 17),
  ]
  assert_true(play_admitted_song_to_end(coprime_song_text(six_primes)))
}

///|
test "prop: every admitted song with random coprime section lengths plays to end without fault" {
  let dens = [1, 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53]
  let bodies = ["s(\"bd\")", "note(\"60 64\")", "note(\"60 64 67\").fast(2)"]
  let gen_len = @cqc.int_range(1, 3, inclusive=false).zip(@cqc.elements(dens))
  let gen_song = @cqc.int_range(1, 15, inclusive=false).flat_map(count => {
    gen_len.array_with_size(count).zip(@cqc.elements(bodies))
  })
  @qc.quick_check(
    @qc.forall(gen_song, pair => {
      let (lengths, body) = pair
      play_admitted_song_to_end(coprime_song_text(lengths, body~)) catch {
        _ => false
      }
    }),
    max_success=60,
  )
}

///|
fn delay_wet_energy(player : Player) -> Double {
  let mut energy = 0.0
  for i in 0..<player.bus.delay_wet.left.length() {
    energy += player.bus.delay_wet.left.get(i).abs().to_double() +
      player.bus.delay_wet.right.get(i).abs().to_double()
  }
  energy
}

///|
test "delay send leaves dry playback dry and adds tempo-synced stereo wet return" {
  // At 48000 Hz, 128-sample blocks, 120 BPM:
  // left dotted-eighth = 0.375 s = 18000 samples (block 140..141),
  // right quarter-note = 0.500 s = 24000 samples (block 187..188).
  let dry = test_player()
  tracked(dry, "s(\"bd\").slow(8)").start()
  render_blocks(dry, 160)
  assert_eq(delay_wet_energy(dry), 0.0)

  let wet = test_player()
  tracked(wet, "s(\"bd\").slow(8).delay(1)").start()
  // Before 18000 samples (e.g. first 100 blocks = 12800 samples), delay wet is silent.
  render_blocks(wet, 100)
  assert_eq(delay_wet_energy(wet), 0.0)
  // By block 150 (19200 samples), left dotted-eighth echo has arrived while right quarter-note has not.
  render_blocks(wet, 50)
  let mut left_e = 0.0
  let mut right_e = 0.0
  for i in 0..<wet.context.block_size {
    let l = wet.bus.delay_wet.left.get(i).to_double()
    let r = wet.bus.delay_wet.right.get(i).to_double()
    left_e += l * l
    right_e += r * r
  }
  assert_true(left_e > 0.0)
  assert_eq(right_e, 0.0)
  // By block 195 (24960 samples), right quarter-note echo has arrived too.
  render_blocks(wet, 45)
  let mut right_e2 = 0.0
  for i in 0..<wet.context.block_size {
    let r = wet.bus.delay_wet.right.get(i).to_double()
    right_e2 += r * r
  }
  assert_true(right_e2 > 0.0)
}

///|
test "shared delay tail survives section transitions, silence, pause/resume, and continue edit; restart clears it" {
  // Two-section song: section a triggers a note with delay(1), section b is silence().
  // At 120 BPM, 1/4 cycle = 0.5 s = 24000 samples = 187.5 blocks.
  let song = "song(section(\"a\",1/4,s(\"bd\").delay(1)),section(\"b\",1/2,silence()),part(\"a1\",\"a\"),part(\"b1\",\"b\"))"
  let player = test_player()
  tracked(player, song).start()
  // Render into section b (after 190 blocks = 24320 samples > 24000 samples):
  // section b is silence(), yet the delay tail from section a is still ringing.
  render_blocks(player, 195)
  assert_true(delay_wet_energy(player) > 0.0)

  // Pause freezes delay tail (renders silence without clearing it); play resumes it.
  player.pause()
  render_blocks(player, 10)
  assert_eq(output_energy(), 0.0)
  player.play()
  render_blocks(player, 1)
  assert_true(delay_wet_energy(player) > 0.0)

  // Live edit (replace) preserves the ringing delay tail.
  let edited = "song(section(\"a\",1/4,s(\"bd\").gain(0)),section(\"b\",1/2,silence()),part(\"a1\",\"a\"),part(\"b1\",\"b\"))"
  tracked(player, edited).replace()
  render_blocks(player, 1)
  assert_true(delay_wet_energy(player) > 0.0)

  // Restart clears the delay state completely.
  tracked(player, edited).start()
  render_blocks(player, 1)
  assert_eq(delay_wet_energy(player), 0.0)
}

///|
test "shared delay retimes when player tempo changes" {
  let player = test_player()
  tracked(player, "bpm(120); note(\"60\").delay(0.5)").start()
  assert_eq(player.bus.delay.bpm(), 120.0)
  player.set_tempo(@meter.Tempo(180.0))
  assert_eq(player.bus.delay.bpm(), 180.0)
  // At 180 BPM (1/3 s per beat) and 48000 Hz: left = 0.75 * 16000 = 12000 samples.
  assert_true((player.bus.delay.left_delay_samples() - 12000.0).abs() < 1.0e-5)
}

///|
test "delay works across notes, chords, drums, and combined with room" {
  for
    source in [
      "note(\"C4\").slow(8).delay(0.8)", "chord(\"Am\").s(\"pluck\").slow(8).delay(0.8)",
      "s(\"bd\").slow(8).delay(0.8)", "note(\"C4\").slow(8).room(0.5).delay(0.8)",
    ] {
    let player = test_player()
    tracked(player, source).start()
    render_blocks(player, 150)
    assert_true(delay_wet_energy(player) > 0.0, msg=source)
  }
}

///|
test "delay() declaration configures shared bus across begin, live replace, and play" {
  let player = test_player()
  tracked(
    player, "bpm(120); delay(0.5, 0.75, 0.7, 0.25); note(\"60\").slow(8).delay(0.8)",
  ).start()
  assert_eq(player.bus.delay.left_beats(), 0.5)
  assert_true((player.bus.delay.right_beats() - 0.75).abs() < 1.0e-9)
  assert_true((player.bus.delay.feedback() - 0.7).abs() < 1.0e-9)
  assert_true((player.bus.delay.damping() - 0.25).abs() < 1.0e-9)

  // Render enough blocks for the delay tail to start ringing.
  render_blocks(player, 150)
  assert_true(delay_wet_energy(player) > 0.0)

  // Live edit updates delay bus config without clearing the ringing tail.
  tracked(player, "bpm(120); delay(0.25); note(\"60\").slow(8).delay(0.8)").replace()
  assert_true((player.bus.delay.left_beats() - 0.25).abs() < 1.0e-9)
  assert_true((player.bus.delay.right_beats() - 0.25).abs() < 1.0e-9)
  assert_eq(player.bus.delay.feedback(), 0.42)
  assert_eq(player.bus.delay.damping(), 0.35)
  render_blocks(player, 1)
  assert_true(delay_wet_energy(player) > 0.0)

  // Removing delay() on live edit restores defaults cleanly.
  tracked(player, "bpm(120); note(\"60\").slow(8).delay(0.8)").replace()
  assert_eq(player.bus.delay.left_beats(), 0.75)
  assert_eq(player.bus.delay.right_beats(), 1.0)
  assert_eq(player.bus.delay.feedback(), 0.42)
  assert_eq(player.bus.delay.damping(), 0.35)

  // Top-level delay() before song() applies on cue -> play from Ready.
  let song_player = test_player()
  tracked(
    song_player, "delay(0.5, 1.0, 0.65, 0.4); song(bpm(108), section(\"a\", 1, s(\"bd\").delay(0.5)), part(\"a1\", \"a\"))",
  ).replace()
  song_player.play()
  assert_eq(song_player.bus.delay.bpm(), 108.0)
  assert_eq(song_player.bus.delay.left_beats(), 0.5)
  assert_eq(song_player.bus.delay.right_beats(), 1.0)
  assert_true((song_player.bus.delay.feedback() - 0.65).abs() < 1.0e-9)
  assert_true((song_player.bus.delay.damping() - 0.4).abs() < 1.0e-9)
}

///|
test "master() default is bit-identical to transparent and live edits reconfigure dynamics" {
  let dry_player = test_player()
  let explicit_zero = test_player()
  let processed_player = test_player()
  let pattern = "stack(s(\"bd\"), note(\"C3 E3 G3 B3\"))"
  tracked(dry_player, pattern).start()
  tracked(explicit_zero, "master(0, 0); \{pattern}").start()
  tracked(processed_player, "master(0.5, 0.6); \{pattern}").start()
  assert_true(dry_player.bus.dynamics.config().is_transparent())
  assert_true(explicit_zero.bus.dynamics.config().is_transparent())
  assert_true(!processed_player.bus.dynamics.config().is_transparent())

  let mut diff_energy = 0.0
  for _ in 0..<8 {
    assert_true(dry_player.process() is None)
    assert_true(explicit_zero.process() is None)
    assert_true(processed_player.process() is None)
    let n = dry_player.block_size()
    for i in 0..<n {
      // Omitted master() and master(0, 0) are bit-identical.
      assert_eq(dry_player.output().left[i], explicit_zero.output().left[i])
      assert_eq(dry_player.output().right[i], explicit_zero.output().right[i])
      // Active master(0.5, 0.6) stays finite and bounded under 1.0.
      let pl = processed_player.output().left[i]
      let pr = processed_player.output().right[i]
      assert_true(!pl.is_nan() && !pl.is_inf() && pl.abs() < 1.0)
      assert_true(!pr.is_nan() && !pr.is_inf() && pr.abs() < 1.0)
      let dl = (pl - dry_player.output().left[i]).to_double()
      diff_energy += dl * dl
    }
  }
  assert_true(diff_energy > 0.0)

  // Live edit removing master() restores transparent bypass cleanly.
  tracked(processed_player, pattern).replace()
  assert_true(processed_player.bus.dynamics.config().is_transparent())
}

///|
test ".duck() attenuates voices on kick onset, recovers smoothly, and leaves unducked scores bit-identical" {
  let unducked = test_player()
  let zero_duck = test_player()
  let ducked = test_player()
  let base_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8))"
  let zero_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0))"
  let ducked_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0.85))"
  tracked(unducked, base_score).start()
  tracked(zero_duck, zero_score).start()
  tracked(ducked, ducked_score).start()

  let mut early_unducked_energy = 0.0
  let mut early_ducked_energy = 0.0
  let mut late_unducked_energy = 0.0
  let mut late_ducked_energy = 0.0

  // 200 blocks at 128 samples / 48 kHz ≈ 533 ms (past one 160 ms decay constant).
  for block_index in 0..<200 {
    assert_true(unducked.process() is None)
    assert_true(zero_duck.process() is None)
    assert_true(ducked.process() is None)
    let block_size = unducked.block_size()
    let mut unducked_block_energy = 0.0
    let mut ducked_block_energy = 0.0
    for sample_index in 0..<block_size {
      // Omitted .duck() and .duck(0) are bit-identical.
      assert_eq(
        unducked.output().left[sample_index],
        zero_duck.output().left[sample_index],
      )
      assert_eq(
        unducked.output().right[sample_index],
        zero_duck.output().right[sample_index],
      )
      let ul = unducked.output().left[sample_index].to_double()
      let dl = ducked.output().left[sample_index].to_double()
      assert_true(!dl.is_nan() && !dl.is_inf())
      unducked_block_energy += ul * ul
      ducked_block_energy += dl * dl
    }
    // Compare after the short kick transient fades (blocks 15..55 ≈ 40..145 ms)
    // vs later after the ducking envelope recovers (blocks 150..190 ≈ 400..505 ms).
    if block_index >= 15 && block_index < 55 {
      early_unducked_energy += unducked_block_energy
      early_ducked_energy += ducked_block_energy
    } else if block_index >= 150 && block_index < 190 {
      late_unducked_energy += unducked_block_energy
      late_ducked_energy += ducked_block_energy
    }
  }
  assert_true(early_unducked_energy > 0.0)
  assert_true(late_unducked_energy > 0.0)
  let early_ratio = early_ducked_energy / early_unducked_energy
  let late_ratio = late_ducked_energy / late_unducked_energy
  // Early window is strongly attenuated by the kick-triggered ducking envelope.
  assert_true(early_ratio < 0.65)
  // Late window has recovered substantially toward unity.
  assert_true(late_ratio > early_ratio + 0.2)
}

///|
test ".duck() applied to a stack does not self-duck the kick trigger" {
  let stack_ducked = test_player()
  let pad_only_ducked = test_player()
  tracked(
    stack_ducked, "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8)).duck(0.85)",
  ).start()
  tracked(
    pad_only_ducked, "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0.85))",
  ).start()
  for _ in 0..<32 {
    assert_true(stack_ducked.process() is None)
    assert_true(pad_only_ducked.process() is None)
    let block_size = stack_ducked.block_size()
    for sample_index in 0..<block_size {
      assert_eq(
        stack_ducked.output().left[sample_index],
        pad_only_ducked.output().left[sample_index],
      )
      assert_eq(
        stack_ducked.output().right[sample_index],
        pad_only_ducked.output().right[sample_index],
      )
    }
  }
}

///|
/// The left output of `text`, with the samples `bd` and `tone` added.
fn play_with_own_bd(text : String) -> Array[Float] raise {
  let root = @moondsp.RootPitch(60.0)
  let catalog = @palette.Catalog::standard()
    .add_sample("bd", root~)
    .add_sample("tone", root~)
  let store = @moondsp.SampleStore(
    max_entries=@palette.SAMPLE_ENTRIES,
    max_frames=FrameCount(8192),
    capacity=ScalarCount(16384),
  )
  for name in ["bd", "tone"] {
    let id = catalog.find(name).unwrap().slot
    let wave : FixedArray[Float] = FixedArray::make(8192, 0.5)
    assert_true(store.register(id~, wave, layout=Mono, root_pitch=root) is None)
  }
  let player = test_player(catalog~, samples=store)
  player.compile(@mini.compile(text, catalog~)).start()
  let heard = []
  for _ in 0..<40 {
    assert_true(player.process() is None)
    for i in 0..<player.block_size() {
      heard.push(player.output().left[i])
    }
  }
  heard
}

///|
test "a sample called bd ducks another sample, and not itself" {
  let plain = play_with_own_bd("stack(s(\"bd\"), s(\"tone\"))")
  for depth in ["0.85", "saw.range(0.5, 1)"] {
    let one = play_with_own_bd("stack(s(\"bd\"), s(\"tone\").duck(\{depth}))")
    let both = play_with_own_bd("stack(s(\"bd\"), s(\"tone\")).duck(\{depth})")
    assert_true(one != plain)
    assert_true(one == both)
  }
  let alone = play_with_own_bd("s(\"tone\")")
  assert_true(alone == play_with_own_bd("s(\"tone\").duck(0.85)"))
}

///|
fn map_control_value(
  controls : Map[@moondsp.Control, Double],
  key : @moondsp.Control,
) -> @moondsp.ControlValue {
  match controls.get(key) {
    Some(v) => @moondsp.ControlValue(v)
    None => @moondsp.ControlValue::absent()
  }
}

///|
test "unsafe time growth cannot reach a playing session" {
  let p = test_player()
  let mut hits = 0
  p.observe_onsets(Some((_, _) => hits += 1))
  tracked(p, "note(\"60\")").start()
  assert_eq(p.process(), None)
  assert_eq(hits, 1)
  let input = @mini.PlaybackInput::text(
    "stack(note(\"60\"),note(\"62\").fast(0.9999997).fast(2))",
  )
  let result = Ok(p.compile(input.to_song())) catch { e => Err(e) }
  assert_true(result is Err(Source(OverLimit(_))))
  assert_eq(p.state(), Playing)
  assert_eq(p.process(), None)
  assert_eq(p.sample_position(), 256.0)
  assert_eq(hits, 1)
}
