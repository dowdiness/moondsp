///|
/// `graph` bound to `bindings`, which the player makes valid for it.
fn bound(
  patch : @moondsp.Patch[Unit],
  bindings : Array[@moondsp.Binding[@moondsp.Control]],
) -> @moondsp.Patch[@moondsp.Control] {
  patch.with_controls(bindings) catch {
    error => abort("the player's bindings are valid: \{error}")
  }
}

///|
/// `graph` bound to the voice frame, `Note` on `pitch_node`'s `pitch_param`
/// (MIDI to Hz), the gate of every envelope it reaches, and `controls`.
fn note_template(
  graph : @moondsp.Patch[Unit],
  pitch_node~ : String,
  pitch_param~ : @moondsp.NodeParam,
  controls~ : Array[@moondsp.Binding[@moondsp.Control]] = [],
  voices~ : Int32,
) -> VoicePatch {
  let bindings = [
    @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.VoiceParam::ReverbSend.binding(@moondsp.Control::Room),
    @moondsp.VoiceParam::DelaySend.binding(@moondsp.Control::Delay),
    @moondsp.VoiceParam::Duck.binding(@moondsp.Control::Duck),
  ]
  bindings.push(
    @moondsp.Binding::param(
      key=Note,
      node=pitch_node,
      param=pitch_param,
      unit=MidiToHz,
    ),
  )
  for node in graph.adsr_nodes() {
    bindings.push(@moondsp.Binding::gate(key=Gate, node~))
  }
  bindings.append(controls)
  try! VoicePatch::new(bound(graph, bindings), voices~)
}

///|
fn test_drum(drum : @sound.Drum) -> VoicePatch raise VoicePatchError {
  let freq = match drum {
    Bd => 60.0
    Sd => 180.0
    Hh => 8000.0
    Cp => 1200.0
    Oh => 6000.0
  }
  VoicePatch::build(voices=8, b => {
    shape_voice_chain(
      b,
      b.sine(b.constant(freq)),
      attack=0.0005,
      decay=0.06,
      release=0.04,
    )
  })
}

///|
let default_test_sampler : SamplerVoice = {
  attack: 0.0,
  decay: 0.0,
  sustain: 1.0,
  release: 0.01,
  lpf_hz: 8000.0,
  lpf_q: 0.707,
  level: 1.0,
  voices: 4,
}

///|
fn test_voice(_ : @sound.Instrument) -> NoteVoice {
  {
    waveform: Sine,
    attack: 0.01,
    decay: 0.1,
    sustain: 0.7,
    release: 0.3,
    lpf_hz: 8000.0,
    lpf_q: 0.707,
    level: 1.0,
    voices: 12,
  }
}

///|
fn test_player(
  sample_rate~ : Double = 48000.0,
  block_size~ : Int32 = 128,
) -> Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  )
  let sounds = Sounds::new(
    drum=test_drum,
    instrument=i => test_voice(i).to_patch(),
    sampler=() => default_test_sampler.to_patch(),
  )
  Player(ctx, sounds)
}

///|
/// The score `player` compiles from the tracked input a draft of `text`
/// prepares, as the editor sends it.
fn tracked(player : Player, text : String) -> Score raise {
  guard @mini.Draft(text).prepare_playback() is Ok(input) else {
    fail("expected \{text} to prepare")
  }
  Score::from_mini(input.playable_within(player.query_window()))
}

///|
fn wet_energy(player : Player) -> Double {
  let mut energy = 0.0
  for i in 0..<player.reverb_wet.left().length() {
    energy += player.reverb_wet.left().get(i).abs().to_double() +
      player.reverb_wet.right().get(i).abs().to_double()
  }
  energy
}

///|
test "offline rendering plays a finite song to its end and keeps its tails" {
  let player = test_player()
  let song = "bpm(240); song(section(\"a\",1,note(\"60 64\")),part(\"a1\",\"a\"))"
  ignore(player.cue(tracked(player, song)).start())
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
test "a bound value outside its parameter's range drops the note" {
  // 30 kHz is above the Nyquist frequency at 48 kHz: the filter refuses
  // the cutoff, so the note does not start.
  let player = test_player()
  ignore(
    player.cue(tracked(player, "bpm(240); note(\"60\").lpf(30000)")).start(),
  )
  let mut energy = 0.0
  for _ in 0..<64 {
    render_blocks(player, 1)
    energy += output_energy()
  }
  assert_eq(energy, 0.0)
  assert_eq(player.scheduler.active_note_count(), 0)
}

///|
test "notes dropped for an out-of-range value are counted during this Play" {
  // At 48 kHz the first half-cycle's 30 kHz cutoff is above the Nyquist
  // frequency, so its two notes are dropped; the other two play.
  let player = test_player()
  let score = tracked(
    player, "bpm(240); note(\"60 64 67 72\").lpf(\"30000 1000\")",
  )
  ignore(player.cue(score).start())
  assert_eq(player.rejected_notes(), 0)
  // One cycle at 240 BPM is 375 blocks of 128 frames at 48 kHz.
  render_blocks(player, 375)
  assert_eq(player.rejected_notes(), 2)
  render_blocks(player, 375)
  assert_eq(player.rejected_notes(), 4)
  player.pause()
  assert_eq(player.rejected_notes(), 4)
  ignore(player.cue(score).start())
  assert_eq(player.rejected_notes(), 0)
}

///|
test "source tempo commits at unchanged musical position" {
  let player = test_player()
  let song = fn(bpm : Int32) {
    "song(bpm(\{bpm}),section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  }
  ignore(player.cue(tracked(player, song(120))).start())
  render_blocks(player, 4)
  player.cue(tracked(player, song(90))).replace()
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
  ignore(player.cue(tracked(player, before)).start())
  render_blocks(player, 30)
  assert_true(wet_energy(player) > 0.0)
  player.cue(tracked(player, after)).replace()
  render_blocks(player, 1)
  assert_true(wet_energy(player) > 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
  assert_true(output_energy() > 0.0)
  ignore(player.cue(tracked(player, after)).start())
  render_blocks(player, 1)
  assert_eq(wet_energy(player), 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
}

///|
test "room send leaves dry playback dry and adds one wet return" {
  let dry = test_player()
  ignore(dry.cue(tracked(dry, "s(\"bd\").slow(8)")).start())
  render_blocks(dry, 30)
  assert_eq(wet_energy(dry), 0.0)
  let dry_output = output_energy()
  let wet = test_player()
  ignore(wet.cue(tracked(wet, "s(\"bd\").slow(8).room(1)")).start())
  render_blocks(wet, 30)
  assert_true(wet_energy(wet) > 0.0)
  assert_true((output_energy() - dry_output).abs() > 0.000001)
}

///|
test "a player counts the non-finite samples its last block replaced" {
  let player = test_player()
  assert_eq(player.last_sanitized_count(), 0)
  ignore(player.cue(tracked(player, "note(\"60\")")).start())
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
test "a player counts the non-finite samples its voices' graphs replaced" {
  // Every sample of the graph overflows: 1e308 times the note's frequency
  // is infinite, and that times the envelope is NaN or infinite. The graph
  // replaces each, so the player's own output is silent. At 1000 BPM a
  // note every 180 samples splits the second and third blocks at an onset.
  let instrument = () => {
    note_template(
      try! @moondsp.Patch([
        ("level", @moondsp.Node::constant(1.0e308)),
        ("loud", @moondsp.Node::gain("level", 1.0)),
        (
          "env",
          @moondsp.Node::adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3),
        ),
        ("shaped", @moondsp.Node::mul("loud", "env")),
        ("out", @moondsp.Node::output("shaped")),
      ]),
      pitch_node="loud",
      pitch_param=Gain,
      voices=1,
    )
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sounds = Sounds::new(drum=test_drum, instrument=_ => instrument(), sampler=() => {
    default_test_sampler.to_patch()
  })
  let player = Player(ctx, sounds)
  ignore(player.cue(tracked(player, "bpm(1000); note(\"60*64\")")).start())
  for _ in 0..<3 {
    render_blocks(player, 1)
    assert_eq(output_energy(), 0.0)
    assert_eq(player.last_sanitized_count(), 128)
  }
}

///|
/// Energy of `blocks` blocks of a sampler note on sample 0 of the context's
/// store, with its low-pass at `lpf_hz` and its voice gain at `gain`. The
/// note's controls are set by key, so the pool is tested without a score.
fn sampler_energy(
  pool : @moondsp.VoicePool,
  _ctx : @moondsp.DspContext,
  lpf_hz~ : Double = 18000.0,
  gain~ : Double = 1.0,
  blocks~ : Int32 = 8,
) -> Double raise {
  pool.silence_all()
  let controls : Map[@moondsp.Control, Double] = Map([
    (SampleNumber, 0.0),
    (Lpf, lpf_hz),
    (Gain, gain),
  ])
  assert_true(pool.note_on(controls, into=@moondsp.StartedNote()) is Applied)
  let output = @moondsp.StereoBuffer::filled(128)
  let mut energy = 0.0
  for _ in 0..<blocks {
    output.fill(0.0)
    pool.process(output=output.mut_view())
    for i in 0..<128 {
      let s = output.left().get(i).to_double()
      energy = energy + s * s
    }
  }
  energy
}

///|
test "the sampler pool is silent until its sample loads, then lpf and gain shape it" {
  let samples = @moondsp.SampleStore(
    max_entries=4,
    max_samples_per_entry=48000,
    total_sample_capacity=48000,
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples~,
  )
  let sampler = (
    {
      attack: 0.0,
      decay: 0.0,
      sustain: 1.0,
      release: 0.01,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      level: 1.0,
      voices: 4,
    } : SamplerVoice).to_patch()
  let pool = @moondsp.VoicePool(sampler.patch, ctx, max_voices=sampler.voices)
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(1))
  // The sample's pitch; the envelope's gate is under `Gate`.
  assert_eq(pool.bindings(Note).map(b => b.length()), Some(1))
  assert_eq(pool.bindings(Gate).map(b => b.length()), Some(1))
  assert_true(!samples.has(id=0))
  assert_eq(sampler_energy(pool, ctx), 0.0)
  // A noise burst, so the low-pass has highs to remove.
  let length = 4800
  let mut state = 12345
  assert_true(samples.begin(id=0, length~, root_pitch=60.0) is None)
  for offset in 0..<length {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    assert_eq(
      samples.write(
        offset~,
        sample=Float::from_double(state.to_double() / 1073741824.0 - 1.0),
      ),
      None,
    )
  }
  // Pending, not yet committed: still silence.
  assert_eq(sampler_energy(pool, ctx), 0.0)
  assert_true(samples.commit())
  assert_true(samples.has(id=0))
  let open = sampler_energy(pool, ctx)
  let filtered = sampler_energy(pool, ctx, lpf_hz=300.0)
  let quieter = sampler_energy(pool, ctx, gain=0.5)
  assert_true(open > 1.0)
  assert_true(filtered < open * 0.2)
  assert_true((quieter / open - 0.25).abs() < 0.01)
}

///|
test "a score with no source text plays and reports no source" {
  let player = test_player()
  let note = (name : String, pitch : Double) => {
    let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch~)
    @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string(name),
      value=@score.ScoreEvent(sound),
      content=sound.content(),
    )
  }
  let doc = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("generated"),
    docs=[note("generated:60", 60.0), note("generated:67", 67.0)],
  )
  ignore(
    player
    .cue(
      Score::pattern(
        doc.lower().looping().unwrap(),
        tempo=@transport.Tempo(120.0),
      ),
    )
    .start(),
  )
  assert_eq(player.mode(), Some(Pattern))
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
test "a score compiled for shorter blocks is refused, and for the same blocks accepted" {
  let short_blocks = test_player(block_size=64)
  let score = Score::from_mini(
    @mini.PlaybackInput::text("note(\"60\")").playable_within(
      short_blocks.query_window(),
    ),
  )
  let long_blocks = test_player(block_size=128)
  guard raised(() => ignore(long_blocks.cue(score).start()))
    is Some(CompiledForShorterBlocks) else {
    fail("expected a score compiled for 64-frame blocks to be refused")
  }
  assert_eq(long_blocks.state(), Empty)
  let same_blocks = test_player(block_size=64)
  ignore(same_blocks.cue(score).start())
  assert_eq(same_blocks.state(), Playing)
}

///|
/// Both channels of `blocks` blocks of `text` played on a player whose
/// instruments all play `instrument`.
fn rendered_with(
  instrument : () -> VoicePatch,
  text : String,
  blocks~ : Int32 = 200,
) -> Array[Double] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sounds = Sounds::new(drum=test_drum, instrument=_ => instrument(), sampler=() => {
    default_test_sampler.to_patch()
  })
  let player = Player(ctx, sounds)
  ignore(player.cue(tracked(player, text)).start())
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
    note_template(
      try! @moondsp.Patch([
        ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Square, 440.0)),
        ("noise", @moondsp.Node::noise(seed)),
        ("noise_gain", @moondsp.Node::gain("noise", 0.2)),
        ("mix", @moondsp.Node::mix("osc", "noise_gain")),
        (
          "env",
          @moondsp.Node::adsr(
            attack=0.001,
            decay=0.05,
            sustain=0.5,
            release=0.02,
          ),
        ),
        (
          "amp",
          @moondsp.Node::envelope_gain(input="mix", envelope="env", level=1.0),
        ),
        ("clip", @moondsp.Node::clip("amp", 0.5)),
        ("out", @moondsp.Node::output("clip")),
      ]),
      pitch_node="osc",
      pitch_param=Frequency,
      voices=4,
    )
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
  let voice : NoteVoice = {
    ..test_voice(@sound.Instrument::all()[0]),
    waveform: Saw,
    lpf_q: 2.0,
  }
  // The layout before templates existed, spelled out by node name.
  let control = (key, node : String, param, unit) => {
    @moondsp.Binding(key~, target=Param(node~, param~, unit~, scale=1.0))
  }
  let spelled = () => {
    note_template(
      try! @moondsp.Patch([
        ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Saw, 440.0)),
        (
          "env",
          @moondsp.Node::adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3),
        ),
        (
          "lpf",
          @moondsp.Node::biquad(
            input="osc",
            mode=@moondsp.BiquadMode::LowPass,
            cutoff_hz=8000.0,
            q=2.0,
          ),
        ),
        (
          "hpf",
          @moondsp.Node::biquad(
            input="lpf",
            mode=@moondsp.BiquadMode::HighPass,
            cutoff_hz=20.0,
            q=0.707,
          ),
        ),
        (
          "amp",
          @moondsp.Node::envelope_gain(input="hpf", envelope="env", level=1.0),
        ),
        ("gain", @moondsp.Node::gain("amp", 1.0)),
        ("out", @moondsp.Node::output("gain")),
      ]),
      pitch_node="osc",
      pitch_param=Frequency,
      controls=[
        control(Attack, "env", @moondsp.NodeParam::Attack, Linear),
        control(Decay, "env", @moondsp.NodeParam::Decay, Linear),
        control(Sustain, "env", @moondsp.NodeParam::Sustain, Linear),
        control(Release, "env", @moondsp.NodeParam::Release, Linear),
        control(Lpf, "lpf", @moondsp.NodeParam::Cutoff, Linear),
        control(LpfResonance, "lpf", @moondsp.NodeParam::Q, Linear),
        control(Hpf, "hpf", @moondsp.NodeParam::Cutoff, Linear),
        control(HpfResonance, "hpf", @moondsp.NodeParam::Q, Linear),
      ],
      voices=12,
    )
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
  sounds : Sounds,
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
/// What `Sounds::new` raised, if it raised, with the test drums, `sampler` and `instrument`.
fn sounds_error(
  instrument : (@sound.Instrument) -> VoicePatch raise VoicePatchError,
  sampler~ : SamplerVoice = default_test_sampler,
) -> SoundsError? {
  ignore(
    Sounds::new(drum=test_drum, instrument~, sampler=() => sampler.to_patch()) catch {
      error => return Some(error)
    },
  )
  None
}

///|
test "a player names the instrument whose template makes no pool, apart from the format" {
  let bass = @sound.Instrument::all()[1]
  let valid_sounds = Sounds::new(
    drum=test_drum,
    instrument=i => test_voice(i).to_patch(),
    sampler=() => default_test_sampler.to_patch(),
  )
  assert_true(setup_error(valid_sounds) is None)
  // No note would open or close the envelope.
  let ungated = try! @moondsp.Patch::build(b => {
    bind_voice_frame(b)
    let env = b
      .adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3)
      .named("env")
    b.sine(b.constant(440.0)).apply_envelope(env)
  })
  let ungated_sounds = Sounds::new(
    drum=test_drum,
    instrument=i => {
      let template = test_voice(i).to_patch()
      if i == bass {
        VoicePatch::new(ungated, voices=template.voices())
      } else {
        template
      }
    },
    sampler=() => default_test_sampler.to_patch(),
  )
  guard setup_error(ungated_sounds)
    is Some(InvalidInstrument(instrument, UngatedEnvelope("env"))) else {
    fail("an ungated envelope sets up")
  }
  assert_eq(instrument, bass)
  // Valid sounds in a format the scheduler cannot run.
  assert_true(
    setup_error(valid_sounds, sample_rate=768000.0) is Some(UnsupportedFormat),
  )
}

///|
test "Sounds::new parses voice parameters and rejects invalid fields or non-positive polyphony up front" {
  let bass = @sound.Instrument::all()[1]
  let only_bass = (change : (NoteVoice) -> NoteVoice) => {
    (i : @sound.Instrument) => {
      let voice = test_voice(i)
      (if i == bass { change(voice) } else { voice }).to_patch()
    }
  }
  let refused = (
    error : VoicePatchError,
    node : String,
    param : @moondsp.NodeParam,
    value : Double,
  ) => {
    error is InvalidPatch(InvalidParamValue(n, p, v)) &&
    n == node &&
    p == param &&
    v == value
  }
  guard sounds_error(only_bass(v => { ..v, sustain: 2.0, }))
    is Some(InvalidInstrumentVoice(instrument, error)) else {
    fail("a sustain above 1 parses")
  }
  assert_true(instrument == bass && refused(error, "env", Sustain, 2.0))
  guard sounds_error(only_bass(v => { ..v, lpf_q: 0.0, }))
    is Some(InvalidInstrumentVoice(instrument, error)) else {
    fail("a low-pass Q of 0 parses")
  }
  assert_true(instrument == bass && refused(error, "lpf", Q, 0.0))
  guard sounds_error(only_bass(v => { ..v, voices: 0, }))
    is Some(InvalidInstrumentVoice(instrument, NonPositiveVoices(0))) else {
    fail("zero voices parses")
  }
  assert_eq(instrument, bass)
  let sampler : SamplerVoice = { ..default_test_sampler, sustain: 2.0, }
  guard sounds_error(i => test_voice(i).to_patch(), sampler~)
    is Some(InvalidSamplerVoice(error)) else {
    fail("a sampler sustain above 1 parses")
  }
  assert_true(refused(error, "env", Sustain, 2.0))
  guard sounds_error(i => test_voice(i).to_patch(), sampler={
      ..sampler,
      sustain: 1.0,
      attack: -1.0,
    })
    is Some(InvalidSamplerVoice(error)) else {
    fail("a negative sampler attack parses")
  }
  assert_true(refused(error, "env", Attack, -1.0))
}

///|
/// RMS of the left channel from `from_ms` to `to_ms` of one sustained note
/// at MIDI 60 with `controls`, on the test instrument. Mini cannot write
/// `decay` or `sustain`, so the note is built as content.
fn sustained_note_rms(
  controls : @pattern.ControlMap,
  from_ms~ : Double,
  to_ms~ : Double,
) -> Double raise {
  let player = test_player()
  let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch=60.0)
  let event : @score.ScoreEvent = { sound, controls, }
  let doc = @pattern.PatternDoc::atom(
    id=@identity.PatternNodeId::from_string("envelope"),
    value=event,
    content=sound.content(),
  )
  // At 30 BPM the note lasts the whole 8 s cycle.
  ignore(
    player
    .cue(
      Score::pattern(
        doc.lower().looping().unwrap(),
        tempo=@transport.Tempo(30.0),
      ),
    )
    .start(),
  )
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
  let envelope = (decay : Double, sustain : Double) => {
    @pattern.ControlMap::single(Decay, decay).set(Sustain, sustain)
  }
  // Past a 20 ms decay, the level follows the sustain.
  let quiet = sustained_note_rms(
    envelope(0.02, 0.2),
    from_ms=300.0,
    to_ms=500.0,
  )
  let loud = sustained_note_rms(envelope(0.02, 0.8), from_ms=300.0, to_ms=500.0)
  assert_true(quiet > 0.0)
  assert_true(loud / quiet > 3.5 && loud / quiet < 4.5)
  // 100-200 ms in, a 400 ms decay is still falling from the peak, while a
  // 20 ms decay has reached the same sustain.
  let fast = sustained_note_rms(envelope(0.02, 0.2), from_ms=100.0, to_ms=200.0)
  let slow = sustained_note_rms(envelope(0.4, 0.2), from_ms=100.0, to_ms=200.0)
  assert_true(slow > fast * 2.0)
  // Once both decays end, both notes sit at the sustain.
  let fast_after = sustained_note_rms(
    envelope(0.02, 0.2),
    from_ms=600.0,
    to_ms=800.0,
  )
  let slow_after = sustained_note_rms(
    envelope(0.4, 0.2),
    from_ms=600.0,
    to_ms=800.0,
  )
  assert_true((slow_after / fast_after - 1.0).abs() < 0.02)
}

///|
/// A template whose named `sources` feed an envelope at full sustain, with
/// pitch on the first source's frequency (an oscillator) or value (a
/// constant) and `controls` bound beside it.
fn layered_template(
  sources : Array[(String, @moondsp.Node)],
  controls : Array[@moondsp.Binding[@moondsp.Control]],
) -> VoicePatch {
  let (first, source) = sources[0]
  note_template(
    try! @moondsp.Patch(
      [
        ..sources,
        (
          "env",
          @moondsp.Node::adsr(
            attack=0.001,
            decay=0.001,
            sustain=1.0,
            release=0.02,
          ),
        ),
        (
          "amp",
          @moondsp.Node::envelope_gain(
            input=sources[sources.length() - 1].0,
            envelope="env",
            level=0.4,
          ),
        ),
        ("out", @moondsp.Node::output("amp")),
      ],
    ),
    pitch_node=first,
    pitch_param=if source.kind() is Constant { Value } else { Frequency },
    controls~,
    voices=4,
  )
}

///|
/// `Note` on oscillator `node`'s frequency at `scale`.
fn note_on_oscillator(
  node : String,
  scale : Double,
) -> @moondsp.Binding[@moondsp.Control] {
  @moondsp.Binding(
    key=Note,
    target=Param(node~, param=Frequency, unit=MidiToHz, scale~),
  )
}

///|
/// Whether `a` and `b` hold the same samples within `tolerance`.
fn close(a : Array[Double], b : Array[Double], tolerance : Double) -> Bool {
  a.length() == b.length() &&
  a.iter().zip(b.iter()).all(pair => (pair.0 - pair.1).abs() <= tolerance)
}

///|
test "Note drives a second oscillator at its binding's scale" {
  let saw = (freq : Double) => {
    @moondsp.Node::oscillator(@moondsp.Waveform::Saw, freq)
  }
  // Two saws on one Note sound as one saw at twice the level.
  let unison = rendered_with(
    () => {
      layered_template(
        [
          ("osc1", saw(440.0)),
          ("osc2", saw(440.0)),
          ("mix", @moondsp.Node::mix("osc1", "osc2")),
        ],
        [note_on_oscillator("osc2", 1.0)],
      )
    },
    "note(\"60\")",
  )
  let doubled = rendered_with(
    () => {
      layered_template(
        [("osc", saw(440.0)), ("gain", @moondsp.Node::gain("osc", 2.0))],
        [],
      )
    },
    "note(\"60\")",
  )
  assert_true(doubled.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  assert_true(close(unison, doubled, 1.0e-9))
  // The scale multiplies the pitch in Hz: the second saw an octave above
  // note 60 sounds as the second saw an octave below note 72.
  let octave = (scale : Double) => {
    () => {
      layered_template(
        [
          ("osc1", saw(440.0)),
          ("osc2", saw(440.0)),
          ("mix", @moondsp.Node::mix("osc1", "osc2")),
        ],
        [note_on_oscillator("osc2", scale)],
      )
    }
  }
  // The pitch param is Note's first, primary target, whatever `controls` add.
  let targets = octave(2.0)().patch.bindings().bindings(Note).unwrap()
  assert_eq(targets.length(), 2)
  for index, scale in [1.0, 2.0] {
    guard targets[index] is Param(param, unit=MidiToHz, scale=bound) &&
      bound == scale &&
      param.node() == (if index == 0 { "osc1" } else { "osc2" }) &&
      param.param() is Frequency else {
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
  let sine = (freq : Double) => {
    @moondsp.Node::oscillator(@moondsp.Waveform::Sine, freq)
  }
  // At note 69 a second sine at 442/440 beats at 2 Hz: the pair cancels at
  // 0.25 s and adds again at 0.5 s.
  let samples = rendered_with(
    () => {
      layered_template(
        [
          ("osc1", sine(440.0)),
          ("osc2", sine(440.0)),
          ("mix", @moondsp.Node::mix("osc1", "osc2")),
        ],
        [note_on_oscillator("osc2", 442.0 / 440.0)],
      )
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
      layered_template(
        [
          ("carrier", @moondsp.Node::constant(440.0)),
          ("mod", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 880.0)),
          ("depth", @moondsp.Node::gain("mod", 0.0)),
          ("sum", @moondsp.Node::mix("carrier", "depth")),
          ("fm", @moondsp.Node::oscillator_from("sum", @moondsp.Waveform::Sine)),
        ],
        [
          note_on_oscillator("mod", 2.0),
          ..if index == 0.0 {
            []
          } else {
            [
              @moondsp.Binding(
                key=@moondsp.Control::Note,
                target=Param(
                  node="depth",
                  param=Gain,
                  unit=MidiToHz,
                  scale=2.0 * index,
                ),
              ),
            ]
          },
        ],
      )
    }
  }
  let plain = rendered_with(
    () => {
      layered_template(
        [
          ("carrier", @moondsp.Node::constant(440.0)),
          (
            "fm",
            @moondsp.Node::oscillator_from("carrier", @moondsp.Waveform::Sine),
          ),
        ],
        [],
      )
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
      layered_template(
        [
          ("carrier", @moondsp.Node::constant(440.0)),
          ("mod", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 880.0)),
          ("depth", @moondsp.Node::gain("mod", 880.0)),
          ("sum", @moondsp.Node::mix("carrier", "depth")),
          ("fm", @moondsp.Node::oscillator_from("sum", @moondsp.Waveform::Sine)),
        ],
        [],
      )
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
    note_template(
      try! @moondsp.Patch([
        ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
        ("level", @moondsp.Node::constant(level)),
        ("tone", @moondsp.Node::mul("level", "osc")),
        (
          "env",
          @moondsp.Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.02),
        ),
        (
          "amp",
          @moondsp.Node::envelope_gain(input="tone", envelope="env", level=1.0),
        ),
        ("out", @moondsp.Node::output("amp")),
      ]),
      pitch_node="osc",
      pitch_param=Frequency,
      voices=1,
    )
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
      let score = Score::from_mini(
        @mini.PlaybackInput::text("bpm(\{bpm});\n\{body}").playable_within(
          player.query_window(),
        ),
      )
      assert_eq(score.bpm(), bpm.to_double())
      assert_eq(score.kind(), if as_song { Song } else { Pattern })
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
  ignore(unity.cue(tracked(unity, text)).start())
  ignore(player.cue(tracked(player, text)).start())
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
      let left = unity.left_sample(i) * gain
      let right = unity.right_sample(i) * gain
      if player.left_sample(i).reinterpret_as_int() != left.reinterpret_as_int() ||
        player.right_sample(i).reinterpret_as_int() !=
        right.reinterpret_as_int() {
        return false
      }
      energy += unity.left_sample(i).abs()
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
  let playable = try input.playable_within(player.query_window()) catch {
    @mini.SourceProblem::OverLimit(_) => return true
    _ => return false
  } noraise {
    playable => playable
  }
  let score = Score::from_mini(playable)
  let cue = try player.cue(score) catch {
    _ => return true
  } noraise {
    cue => cue
  }
  let perf = cue.start()
  // 48 kHz / 128 frames at 120 BPM is 750 blocks per cycle.
  let max_blocks = match score.end() {
    Some(end_) => (end_.to_double() * 750.0).ceil().to_int() + 16
    None => return false
  }
  for _ in 0..<max_blocks {
    if perf.process() is Some(_) {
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
    ignore(input_41.playable_within(player.query_window()))
    false
  } catch {
    @mini.SourceProblem::OverLimit(ArrangementExpansion(_)) => true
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
    ignore(input_37.playable_within(player.query_window()))
    false
  } catch {
    @mini.SourceProblem::OverLimit(ArrangementExpansion(_)) => true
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
  for i in 0..<player.delay_wet.left().length() {
    energy += player.delay_wet.left().get(i).abs().to_double() +
      player.delay_wet.right().get(i).abs().to_double()
  }
  energy
}

///|
test "delay send leaves dry playback dry and adds tempo-synced stereo wet return" {
  // At 48000 Hz, 128-sample blocks, 120 BPM:
  // left dotted-eighth = 0.375 s = 18000 samples (block 140..141),
  // right quarter-note = 0.500 s = 24000 samples (block 187..188).
  let dry = test_player()
  ignore(dry.cue(tracked(dry, "s(\"bd\").slow(8)")).start())
  render_blocks(dry, 160)
  assert_eq(delay_wet_energy(dry), 0.0)

  let wet = test_player()
  ignore(wet.cue(tracked(wet, "s(\"bd\").slow(8).delay(1)")).start())
  // Before 18000 samples (e.g. first 100 blocks = 12800 samples), delay wet is silent.
  render_blocks(wet, 100)
  assert_eq(delay_wet_energy(wet), 0.0)
  // By block 150 (19200 samples), left dotted-eighth echo has arrived while right quarter-note has not.
  render_blocks(wet, 50)
  let mut left_e = 0.0
  let mut right_e = 0.0
  for i in 0..<wet.context.block_size() {
    let l = wet.delay_wet.left().get(i).to_double()
    let r = wet.delay_wet.right().get(i).to_double()
    left_e += l * l
    right_e += r * r
  }
  assert_true(left_e > 0.0)
  assert_eq(right_e, 0.0)
  // By block 195 (24960 samples), right quarter-note echo has arrived too.
  render_blocks(wet, 45)
  let mut right_e2 = 0.0
  for i in 0..<wet.context.block_size() {
    let r = wet.delay_wet.right().get(i).to_double()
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
  ignore(player.cue(tracked(player, song)).start())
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
  player.cue(tracked(player, edited)).replace()
  render_blocks(player, 1)
  assert_true(delay_wet_energy(player) > 0.0)

  // Restart clears the delay state completely.
  ignore(player.cue(tracked(player, edited)).start())
  render_blocks(player, 1)
  assert_eq(delay_wet_energy(player), 0.0)
}

///|
test "shared delay retimes when player tempo changes" {
  let player = test_player()
  ignore(
    player.cue(tracked(player, "bpm(120); note(\"60\").delay(0.5)")).start(),
  )
  assert_eq(player.delay.bpm(), 120.0)
  player.set_tempo(@transport.Tempo(180.0))
  assert_eq(player.delay.bpm(), 180.0)
  // At 180 BPM (1/3 s per beat) and 48000 Hz: left = 0.75 * 16000 = 12000 samples.
  assert_true((player.delay.left_delay_samples() - 12000.0).abs() < 1.0e-5)
}

///|
test "delay works across notes, chords, drums, and combined with room" {
  for
    source in [
      "note(\"C4\").slow(8).delay(0.8)", "chord(\"Am\").s(\"pluck\").slow(8).delay(0.8)",
      "s(\"bd\").slow(8).delay(0.8)", "note(\"C4\").slow(8).room(0.5).delay(0.8)",
    ] {
    let player = test_player()
    ignore(player.cue(tracked(player, source)).start())
    render_blocks(player, 150)
    assert_true(delay_wet_energy(player) > 0.0, msg=source)
  }
}

///|
test "delay() declaration configures shared bus across begin, live replace, and play" {
  let player = test_player()
  ignore(
    player
    .cue(
      tracked(
        player, "bpm(120); delay(0.5, 0.75, 0.7, 0.25); note(\"60\").slow(8).delay(0.8)",
      ),
    )
    .start(),
  )
  assert_eq(player.delay.left_beats(), 0.5)
  assert_true((player.delay.right_beats() - 0.75).abs() < 1.0e-9)
  assert_true((player.delay.feedback() - 0.7).abs() < 1.0e-9)
  assert_true((player.delay.damping() - 0.25).abs() < 1.0e-9)

  // Render enough blocks for the delay tail to start ringing.
  render_blocks(player, 150)
  assert_true(delay_wet_energy(player) > 0.0)

  // Live edit updates delay bus config without clearing the ringing tail.
  player
  .cue(
    tracked(player, "bpm(120); delay(0.25); note(\"60\").slow(8).delay(0.8)"),
  )
  .replace()
  assert_true((player.delay.left_beats() - 0.25).abs() < 1.0e-9)
  assert_true((player.delay.right_beats() - 0.25).abs() < 1.0e-9)
  assert_eq(player.delay.feedback(), 0.42)
  assert_eq(player.delay.damping(), 0.35)
  render_blocks(player, 1)
  assert_true(delay_wet_energy(player) > 0.0)

  // Removing delay() on live edit restores defaults cleanly.
  player
  .cue(tracked(player, "bpm(120); note(\"60\").slow(8).delay(0.8)"))
  .replace()
  assert_eq(player.delay.left_beats(), 0.75)
  assert_eq(player.delay.right_beats(), 1.0)
  assert_eq(player.delay.feedback(), 0.42)
  assert_eq(player.delay.damping(), 0.35)

  // Top-level delay() before song() applies on cue -> play from Ready.
  let song_player = test_player()
  song_player
  .cue(
    tracked(
      song_player, "delay(0.5, 1.0, 0.65, 0.4); song(bpm(108), section(\"a\", 1, s(\"bd\").delay(0.5)), part(\"a1\", \"a\"))",
    ),
  )
  .replace()
  song_player.play()
  assert_eq(song_player.delay.bpm(), 108.0)
  assert_eq(song_player.delay.left_beats(), 0.5)
  assert_eq(song_player.delay.right_beats(), 1.0)
  assert_true((song_player.delay.feedback() - 0.65).abs() < 1.0e-9)
  assert_true((song_player.delay.damping() - 0.4).abs() < 1.0e-9)
}

///|
test "master() default is bit-identical to transparent and live edits reconfigure dynamics" {
  let dry_player = test_player()
  let explicit_zero = test_player()
  let processed_player = test_player()
  let pattern = "stack(s(\"bd\"), note(\"C3 E3 G3 B3\"))"
  ignore(dry_player.cue(tracked(dry_player, pattern)).start())
  ignore(
    explicit_zero
    .cue(tracked(explicit_zero, "master(0, 0); \{pattern}"))
    .start(),
  )
  ignore(
    processed_player
    .cue(tracked(processed_player, "master(0.5, 0.6); \{pattern}"))
    .start(),
  )
  assert_true(dry_player.dynamics.config().is_transparent())
  assert_true(explicit_zero.dynamics.config().is_transparent())
  assert_true(!processed_player.dynamics.config().is_transparent())

  let mut diff_energy = 0.0
  for _ in 0..<8 {
    assert_true(dry_player.process() is None)
    assert_true(explicit_zero.process() is None)
    assert_true(processed_player.process() is None)
    let n = dry_player.block_size()
    for i in 0..<n {
      // Omitted master() and master(0, 0) are bit-identical.
      assert_eq(dry_player.left_sample(i), explicit_zero.left_sample(i))
      assert_eq(dry_player.right_sample(i), explicit_zero.right_sample(i))
      // Active master(0.5, 0.6) stays finite and bounded under 1.0.
      let pl = processed_player.left_sample(i)
      let pr = processed_player.right_sample(i)
      assert_true(!pl.is_nan() && !pl.is_inf() && pl.abs() < 1.0)
      assert_true(!pr.is_nan() && !pr.is_inf() && pr.abs() < 1.0)
      let dl = (pl - dry_player.left_sample(i)).to_double()
      diff_energy += dl * dl
    }
  }
  assert_true(diff_energy > 0.0)

  // Live edit removing master() restores transparent bypass cleanly.
  processed_player.cue(tracked(processed_player, pattern)).replace()
  assert_true(processed_player.dynamics.config().is_transparent())
}

///|
test ".duck() attenuates voices on kick onset, recovers smoothly, and leaves unducked scores bit-identical" {
  let unducked = test_player()
  let zero_duck = test_player()
  let ducked = test_player()
  let base_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8))"
  let zero_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0))"
  let ducked_score = "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0.85))"
  ignore(unducked.cue(tracked(unducked, base_score)).start())
  ignore(zero_duck.cue(tracked(zero_duck, zero_score)).start())
  ignore(ducked.cue(tracked(ducked, ducked_score)).start())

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
        unducked.left_sample(sample_index),
        zero_duck.left_sample(sample_index),
      )
      assert_eq(
        unducked.right_sample(sample_index),
        zero_duck.right_sample(sample_index),
      )
      let ul = unducked.left_sample(sample_index).to_double()
      let dl = ducked.left_sample(sample_index).to_double()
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
  ignore(
    stack_ducked
    .cue(
      tracked(
        stack_ducked, "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8)).duck(0.85)",
      ),
    )
    .start(),
  )
  ignore(
    pad_only_ducked
    .cue(
      tracked(
        pad_only_ducked, "bpm(120); stack(s(\"bd\"), note(\"C3\").s(\"pad\").gain(0.8).duck(0.85))",
      ),
    )
    .start(),
  )
  for _ in 0..<32 {
    assert_true(stack_ducked.process() is None)
    assert_true(pad_only_ducked.process() is None)
    let block_size = stack_ducked.block_size()
    for sample_index in 0..<block_size {
      assert_eq(
        stack_ducked.left_sample(sample_index),
        pad_only_ducked.left_sample(sample_index),
      )
      assert_eq(
        stack_ducked.right_sample(sample_index),
        pad_only_ducked.right_sample(sample_index),
      )
    }
  }
}
