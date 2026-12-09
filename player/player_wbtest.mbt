///|
/// `graph` bound to the voice frame, `Note` on `pitch_node`'s `pitch_param`
/// (MIDI to Hz), the gate of every envelope it reaches, and `controls`.
fn note_template(
  graph : @moondsp.AnalyzedGraph,
  pitch_node~ : String,
  pitch_param~ : @moondsp.GraphParam,
  controls~ : Array[@moondsp.ControlBinding[@moondsp.Control]] = [],
  voices~ : Int32,
) -> NoteTemplate {
  let bindings = voice_frame_bindings()
  bindings.push(
    @moondsp.ControlBinding::graph(
      key=Note,
      node=pitch_node,
      param=pitch_param,
      unit=MidiToHz,
    ),
  )
  for node in graph.adsr_nodes() {
    bindings.push(@moondsp.ControlBinding::gate(key=Gate, node~))
  }
  bindings.append(controls)
  { template: bound(graph, bindings), voices, }
}

///|
fn test_drum(drum : @score.Drum) -> @moondsp.BoundTemplate[@moondsp.Control] {
  let freq = match drum {
    Bd => 60.0
    Sd => 180.0
    Hh => 8000.0
    Cp => 1200.0
    Oh => 6000.0
  }
  @moondsp.AnalyzedGraph::analyze(
    try! @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, freq)),
      (
        "env",
        @moondsp.DspNode::adsr(
          attack=0.0005,
          decay=0.06,
          sustain=0.0,
          release=0.04,
        ),
      ),
      (
        "amp",
        @moondsp.DspNode::envelope_gain(input="osc", envelope="env", amount=1.0),
      ),
      ("out", @moondsp.DspNode::output("amp")),
    ]),
  )
  |> bound(
    [
      ..voice_frame_bindings(),
      @moondsp.ControlBinding::gate(key=Gate, node="env"),
    ],
  )
}

///|
fn test_voice(_ : @score.Instrument) -> NoteVoice {
  {
    waveform: Sine,
    attack: 0.01,
    decay: 0.1,
    sustain: 0.7,
    release: 0.3,
    lpf_hz: 8000.0,
    lpf_q: 0.707,
    amount: 1.0,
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
  Player(ctx, {
    drum: test_drum,
    instrument: i => test_voice(i).template(),
    sampler: {
      attack: 0.0,
      decay: 0.0,
      sustain: 1.0,
      release: 0.01,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
  })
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
      @moondsp.AnalyzedGraph::analyze(
        try! @moondsp.GraphDocument::of([
          ("level", @moondsp.DspNode::constant(1.0e308)),
          ("loud", @moondsp.DspNode::gain("level", 1.0)),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.01,
              decay=0.1,
              sustain=0.7,
              release=0.3,
            ),
          ),
          ("shaped", @moondsp.DspNode::mul("loud", "env")),
          ("out", @moondsp.DspNode::output("shaped")),
        ]),
      ),
      pitch_node="loud",
      pitch_param=Amount,
      voices=1,
    )
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let player = Player(ctx, {
    drum: test_drum,
    instrument: _ => instrument(),
    sampler: {
      attack: 0.0,
      decay: 0.0,
      sustain: 1.0,
      release: 0.01,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
  })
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
  ctx : @moondsp.DspContext,
  lpf_hz~ : Double = 18000.0,
  gain~ : Double = 1.0,
  blocks~ : Int32 = 8,
) -> Double raise {
  pool.kill_all()
  let controls : Map[@moondsp.Control, Double] = Map([
    (SampleNumber, 0.0),
    (Lpf, lpf_hz),
    (Gain, gain),
  ])
  assert_true(pool.note_on(controls, @moondsp.NoteStart()) is None)
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  let mut energy = 0.0
  for _ in 0..<blocks {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, output=@moondsp.StereoBuffer(left~, right~))
    for i in 0..<128 {
      energy = energy + left.get(i).to_double() * left.get(i).to_double()
    }
  }
  energy
}

///|
test "the sampler pool is silent until its sample loads, then lpf and gain shape it" {
  let samples = @moondsp.SampleStore(
    entries=4,
    max_length=48000,
    capacity=48000,
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples~,
  )
  let pool = make_sample_pool(
    {
      attack: 0.0,
      decay: 0.0,
      sustain: 1.0,
      release: 0.01,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
    ctx,
  )
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(1))
  // The sample's pitch; the envelope's gate is under `Gate`.
  assert_eq(pool.bindings(Note).map(b => b.length()), Some(1))
  assert_eq(pool.bindings(Gate).map(b => b.length()), Some(1))
  assert_true(!samples.has(0))
  assert_eq(sampler_energy(pool, ctx), 0.0)
  // A noise burst, so the low-pass has highs to remove.
  let length = 4800
  let mut state = 12345
  assert_true(samples.begin(0, length, root_pitch=60.0) is None)
  for offset in 0..<length {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    assert_eq(
      samples.write(
        offset,
        Float::from_double(state.to_double() / 1073741824.0 - 1.0),
      ),
      None,
    )
  }
  // Pending, not yet committed: still silence.
  assert_eq(sampler_energy(pool, ctx), 0.0)
  assert_true(samples.commit())
  assert_true(samples.has(0))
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
    let sound = @score.Sound::Note(@score.Instrument::default(), pitch~)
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
  instrument : () -> NoteTemplate,
  text : String,
  blocks~ : Int32 = 200,
) -> Array[Double] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let player = Player(ctx, {
    drum: test_drum,
    instrument: _ => instrument(),
    sampler: {
      attack: 0.0,
      decay: 0.0,
      sustain: 1.0,
      release: 0.01,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
  })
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
      @moondsp.AnalyzedGraph::analyze(
        try! @moondsp.GraphDocument::of([
          (
            "osc",
            @moondsp.DspNode::oscillator(@moondsp.Waveform::Square, 440.0),
          ),
          ("noise", @moondsp.DspNode::noise(seed)),
          ("noise_gain", @moondsp.DspNode::gain("noise", 0.2)),
          ("mix", @moondsp.DspNode::mix("osc", "noise_gain")),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.001,
              decay=0.05,
              sustain=0.5,
              release=0.02,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input="mix",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("clip", @moondsp.DspNode::clip("amp", 0.5)),
          ("out", @moondsp.DspNode::output("clip")),
        ]),
      ),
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
    ..test_voice(@score.Instrument::all()[0]),
    waveform: Saw,
    lpf_q: 2.0,
  }
  // The layout before templates existed, spelled out by node name.
  let control = (key, node : String, param, unit) => {
    @moondsp.ControlBinding(key~, target=Graph(node~, param~, unit~, scale=1.0))
  }
  let spelled = () => {
    note_template(
      @moondsp.AnalyzedGraph::analyze(
        try! @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Saw, 440.0)),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.01,
              decay=0.1,
              sustain=0.7,
              release=0.3,
            ),
          ),
          (
            "lpf",
            @moondsp.DspNode::biquad(
              input="osc",
              mode=@moondsp.BiquadMode::LowPass,
              cutoff_hz=8000.0,
              q=2.0,
            ),
          ),
          (
            "hpf",
            @moondsp.DspNode::biquad(
              input="lpf",
              mode=@moondsp.BiquadMode::HighPass,
              cutoff_hz=20.0,
              q=0.707,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input="hpf",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("gain", @moondsp.DspNode::gain("amp", 1.0)),
          ("out", @moondsp.DspNode::output("gain")),
        ]),
      ),
      pitch_node="osc",
      pitch_param=Frequency,
      controls=[
        control(Attack, "env", @moondsp.GraphParam::Attack, Linear),
        control(Decay, "env", @moondsp.GraphParam::Decay, Linear),
        control(Sustain, "env", @moondsp.GraphParam::Sustain, Linear),
        control(Release, "env", @moondsp.GraphParam::Release, Linear),
        control(Lpf, "lpf", @moondsp.GraphParam::Cutoff, Linear),
        control(LpfResonance, "lpf", @moondsp.GraphParam::Q, Linear),
        control(Hpf, "hpf", @moondsp.GraphParam::Cutoff, Linear),
        control(HpfResonance, "hpf", @moondsp.GraphParam::Q, Linear),
      ],
      voices=12,
    )
  }
  // Mini's envelope, filter and voice-frame controls all move.
  let text = "note(\"[48,55,60] 62 ~ 67\").attack(0.01).release(0.2).lpf(\"900 3000\", 4).hpf(200, 2).gain(0.7).pan(0.3).room(0.4)"
  let expected = rendered_with(spelled, text, blocks=400)
  assert_true(expected.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  let template = voice.template()
  assert_true(rendered_with(() => template, text, blocks=400) == expected)
}

///|
/// What `Player(ctx, sounds)` raised, if it raised, with the test drums,
/// `sampler` and `instrument`'s templates.
fn setup_error(
  instrument : (@score.Instrument) -> NoteTemplate raise @moondsp.GraphDocumentError,
  sampler~ : SamplerVoice = {
    attack: 0.0,
    decay: 0.0,
    sustain: 1.0,
    release: 0.01,
    lpf_hz: 8000.0,
    lpf_q: 0.707,
    amount: 1.0,
    voices: 4,
  },
  sample_rate~ : Double = 48000.0,
) -> SetupError? raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=128,
  )
  ignore(
    Player(ctx, { drum: test_drum, instrument, sampler, }) catch {
      error => return Some(error)
    },
  )
  None
}

///|
test "a player names the instrument whose template makes no pool, apart from the format" {
  let bass = @score.Instrument::all()[1]
  let only_bass = (change : (NoteTemplate) -> NoteTemplate) => {
    (i : @score.Instrument) => {
      let template = test_voice(i).template()
      if i == bass {
        change(template)
      } else {
        template
      }
    }
  }
  assert_true(setup_error(i => test_voice(i).template()) is None)
  // No note would open or close the envelope.
  let ungated = bound(
    @moondsp.AnalyzedGraph::analyze(test_voice(bass).graph()),
    [..voice_frame_bindings()],
  )
  guard setup_error(only_bass(t => { ..t, template: ungated, }))
    is Some(InvalidInstrument(instrument, UngatedEnvelope("env"))) else {
    fail("an ungated envelope sets up")
  }
  assert_eq(instrument, bass)
  // Valid sounds in a format the scheduler cannot run.
  assert_true(
    setup_error(i => test_voice(i).template(), sample_rate=768000.0)
    is Some(UnsupportedFormat),
  )
}

///|
test "a player raises which voice has a field its graph refuses" {
  let bass = @score.Instrument::all()[1]
  let only_bass = (change : (NoteVoice) -> NoteVoice) => {
    (i : @score.Instrument) => {
      let voice = test_voice(i)
      (if i == bass { change(voice) } else { voice }).template()
    }
  }
  let refused = (
    error : @moondsp.GraphDocumentError,
    node : String,
    param : @moondsp.GraphParam,
    value : Double,
  ) => {
    error is InvalidParamValue(n, p, v) && n == node && p == param && v == value
  }
  guard setup_error(only_bass(v => { ..v, sustain: 2.0, }))
    is Some(InvalidInstrumentGraph(instrument, error)) else {
    fail("a sustain above 1 sets up")
  }
  assert_true(instrument == bass && refused(error, "env", Sustain, 2.0))
  guard setup_error(only_bass(v => { ..v, lpf_q: 0.0, }))
    is Some(InvalidInstrumentGraph(instrument, error)) else {
    fail("a low-pass Q of 0 sets up")
  }
  assert_true(instrument == bass && refused(error, "lpf", Q, 0.0))
  let sampler : SamplerVoice = {
    attack: 0.0,
    decay: 0.0,
    sustain: 2.0,
    release: 0.01,
    lpf_hz: 8000.0,
    lpf_q: 0.707,
    amount: 1.0,
    voices: 4,
  }
  guard setup_error(i => test_voice(i).template(), sampler~)
    is Some(InvalidSamplerGraph(error)) else {
    fail("a sampler sustain above 1 sets up")
  }
  assert_true(refused(error, "env", Sustain, 2.0))
  guard setup_error(i => test_voice(i).template(), sampler={
      ..sampler,
      sustain: 1.0,
      attack: -1.0,
    })
    is Some(InvalidSamplerGraph(error)) else {
    fail("a negative sampler attack sets up")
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
  let sound = @score.Sound::Note(@score.Instrument::default(), pitch=60.0)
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
  sources : Array[(String, @moondsp.DspNode)],
  controls : Array[@moondsp.ControlBinding[@moondsp.Control]],
) -> NoteTemplate {
  let (first, source) = sources[0]
  note_template(
    @moondsp.AnalyzedGraph::analyze(
      try! @moondsp.GraphDocument::of(
        [
          ..sources,
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.001,
              decay=0.001,
              sustain=1.0,
              release=0.02,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input=sources[sources.length() - 1].0,
              envelope="env",
              amount=0.4,
            ),
          ),
          ("out", @moondsp.DspNode::output("amp")),
        ],
      ),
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
) -> @moondsp.ControlBinding[@moondsp.Control] {
  @moondsp.ControlBinding(
    key=Note,
    target=Graph(node~, param=Frequency, unit=MidiToHz, scale~),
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
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Saw, freq)
  }
  // Two saws on one Note sound as one saw at twice the level.
  let unison = rendered_with(
    () => {
      layered_template(
        [
          ("osc1", saw(440.0)),
          ("osc2", saw(440.0)),
          ("mix", @moondsp.DspNode::mix("osc1", "osc2")),
        ],
        [note_on_oscillator("osc2", 1.0)],
      )
    },
    "note(\"60\")",
  )
  let doubled = rendered_with(
    () => {
      layered_template(
        [("osc", saw(440.0)), ("gain", @moondsp.DspNode::gain("osc", 2.0))],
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
          ("mix", @moondsp.DspNode::mix("osc1", "osc2")),
        ],
        [note_on_oscillator("osc2", scale)],
      )
    }
  }
  // The pitch param is Note's first, primary target, whatever `controls` add.
  let targets = octave(2.0)().template.bindings().bindings(Note).unwrap()
  assert_eq(targets.length(), 2)
  for index, scale in [1.0, 2.0] {
    guard targets[index] is Graph(param, unit=MidiToHz, scale=bound) &&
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
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, freq)
  }
  // At note 69 a second sine at 442/440 beats at 2 Hz: the pair cancels at
  // 0.25 s and adds again at 0.5 s.
  let samples = rendered_with(
    () => {
      layered_template(
        [
          ("osc1", sine(440.0)),
          ("osc2", sine(440.0)),
          ("mix", @moondsp.DspNode::mix("osc1", "osc2")),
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
          ("carrier", @moondsp.DspNode::constant(440.0)),
          ("mod", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0)),
          ("depth", @moondsp.DspNode::gain("mod", 0.0)),
          ("sum", @moondsp.DspNode::mix("carrier", "depth")),
          (
            "fm",
            @moondsp.DspNode::oscillator_from("sum", @moondsp.Waveform::Sine),
          ),
        ],
        [
          note_on_oscillator("mod", 2.0),
          ..if index == 0.0 {
            []
          } else {
            [
              @moondsp.ControlBinding(
                key=@moondsp.Control::Note,
                target=Graph(
                  node="depth",
                  param=Amount,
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
          ("carrier", @moondsp.DspNode::constant(440.0)),
          (
            "fm",
            @moondsp.DspNode::oscillator_from(
              "carrier",
              @moondsp.Waveform::Sine,
            ),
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
          ("carrier", @moondsp.DspNode::constant(440.0)),
          ("mod", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0)),
          ("depth", @moondsp.DspNode::gain("mod", 880.0)),
          ("sum", @moondsp.DspNode::mix("carrier", "depth")),
          (
            "fm",
            @moondsp.DspNode::oscillator_from("sum", @moondsp.Waveform::Sine),
          ),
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
      @moondsp.AnalyzedGraph::analyze(
        try! @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
          ("level", @moondsp.DspNode::constant(level)),
          ("tone", @moondsp.DspNode::mul("level", "osc")),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.0,
              decay=0.0,
              sustain=1.0,
              release=0.02,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input="tone",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("out", @moondsp.DspNode::output("amp")),
        ]),
      ),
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
  samples.iter().all(sample => @moondsp.is_finite(sample))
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
fn first_nonzero_delay_sample(player : Player, max_blocks : Int32) -> Int32? {
  let block_size = player.block_size()
  for block in 0..<max_blocks {
    ignore(player.process())
    for i in 0..<block_size {
      if player.delay_wet.left().get(i).abs().to_double() > 1.0e-5 ||
        player.delay_wet.right().get(i).abs().to_double() > 1.0e-5 {
        return Some(block * block_size + i)
      }
    }
  }
  None
}

///|
test "delay produces audible echo at exact tempo-synced sample offset" {
  // 20000 Hz, 120 BPM => 240 / 120 = 2.0 s/cycle = 40000 samples/cycle.
  // Default delay time is 0.25 cycles => 10000 samples.
  let player = test_player(sample_rate=20000.0, block_size=100)
  let score = tracked(player, "bpm(120); s(\"bd ~ ~ ~\").delay(0.8)")
  ignore(player.cue(score).start())
  let first_echo = first_nonzero_delay_sample(player, 150)
  guard first_echo is Some(sample) else { fail("expected audible delay echo") }
  assert_true(
    sample >= 10000 && sample <= 10005,
    msg="expected echo near sample 10000, got \{sample}",
  )
}

///|
test "BPM change shifts delay echo timing automatically" {
  // 20000 Hz, 60 BPM => 4.0 s/cycle; 0.0625 cycles = 5000 samples.
  // At 120 BPM => 2.0 s/cycle; 0.0625 cycles = 2500 samples.
  let slow_player = test_player(sample_rate=20000.0, block_size=100)
  let slow_score = tracked(
    slow_player, "bpm(60); s(\"bd ~ ~ ~\").delay(0.8, 0.0625, 0.4)",
  )
  ignore(slow_player.cue(slow_score).start())
  let slow_echo = first_nonzero_delay_sample(slow_player, 100).unwrap()

  let fast_player = test_player(sample_rate=20000.0, block_size=100)
  let fast_score = tracked(
    fast_player, "bpm(60); s(\"bd ~ ~ ~\").delay(0.8, 0.0625, 0.4)",
  )
  ignore(fast_player.cue(fast_score).start())
  fast_player.set_tempo(@transport.Tempo(120.0))
  let fast_echo = first_nonzero_delay_sample(fast_player, 100).unwrap()

  assert_true(
    slow_echo >= 5000 && slow_echo <= 5005,
    msg="expected 60 BPM echo near 5000, got \{slow_echo}",
  )
  assert_true(
    fast_echo >= 2500 && fast_echo <= 2505,
    msg="expected 120 BPM echo near 2500, got \{fast_echo}",
  )
}

///|
test "delay feedback controls repeat decay" {
  // 20000 Hz, 120 BPM => 40000 samples/cycle; 0.05 cycles = 2000 samples (20 blocks).
  let low_fb = test_player(sample_rate=20000.0, block_size=100)
  let high_fb = test_player(sample_rate=20000.0, block_size=100)
  ignore(
    low_fb
    .cue(tracked(low_fb, "bpm(120); s(\"bd ~ ~ ~\").delay(0.8, 0.05, 0.1)"))
    .start(),
  )
  ignore(
    high_fb
    .cue(tracked(high_fb, "bpm(120); s(\"bd ~ ~ ~\").delay(0.8, 0.05, 0.8)"))
    .start(),
  )
  // Measure energy around the 3rd repeat (~6000..7000 samples, blocks 60..70).
  let mut low_energy = 0.0
  let mut high_energy = 0.0
  for block in 0..<75 {
    ignore(low_fb.process())
    ignore(high_fb.process())
    if block >= 60 && block < 70 {
      low_energy += delay_wet_energy(low_fb)
      high_energy += delay_wet_energy(high_fb)
    }
  }
  assert_true(
    high_energy > low_energy * 5.0,
    msg="expected higher feedback energy (\{high_energy}) >> lower (\{low_energy})",
  )
}

///|
test "delay tail survives live edit and clears on restart" {
  let player = test_player(sample_rate=20000.0, block_size=100)
  let wet_score = tracked(
    player, "bpm(120); s(\"bd ~ ~ ~\").delay(0.8, 0.05, 0.7)",
  )
  let silent_score = tracked(player, "bpm(120); silence()")
  ignore(player.cue(wet_score).start())
  // Render 30 blocks (3000 samples) so the drum has hit and fed the delay line.
  for _ in 0..<30 {
    ignore(player.process())
  }
  // Live-edit to silence: delay tail must continue ringing.
  player.cue(silent_score).replace()
  let mut tail_after_edit = 0.0
  for _ in 0..<40 {
    ignore(player.process())
    tail_after_edit += delay_wet_energy(player)
  }
  assert_true(
    tail_after_edit > 0.01,
    msg="expected delay tail to survive live edit, got \{tail_after_edit}",
  )
  // Restarting clears the delay state and resets delay params.
  ignore(player.cue(silent_score).start())
  let mut tail_after_restart = 0.0
  for _ in 0..<40 {
    ignore(player.process())
    tail_after_restart += delay_wet_energy(player)
  }
  assert_eq(tail_after_restart, 0.0)
  assert_true(player.scheduler.delay_time_cycles().is_absent())
  assert_true(player.scheduler.delay_feedback().is_absent())
}

///|
test "zero delay send produces zero delay wet output" {
  let player = test_player(sample_rate=20000.0, block_size=100)
  let dry_score = tracked(player, "bpm(120); s(\"bd sd\").delay(0, 0.05, 0.7)")
  ignore(player.cue(dry_score).start())
  let mut energy = 0.0
  for _ in 0..<60 {
    ignore(player.process())
    energy += delay_wet_energy(player)
  }
  assert_eq(energy, 0.0)
}

///|
test "mid-block delay time and feedback changes render identically across block sizes" {
  // At 20000 Hz and 120 BPM, 1 cycle = 40000 samples.
  // "bd*200" places onsets every 200 samples (0, 200, 400, ...).
  // Delay time alternates 0.001 cycles (40 samples) and 0.004 cycles (160 samples),
  // so block_size=400 contains a mid-block delay change at sample 200 while
  // block_size=100 aligns with every onset boundary.
  let source = "bpm(120); s(\"bd*200\").delay(1, \"0.001 0.004\", \"0.7 0.2\")"
  let p_small = test_player(sample_rate=20000.0, block_size=100)
  let p_large = test_player(sample_rate=20000.0, block_size=400)
  ignore(p_small.cue(tracked(p_small, source)).start())
  ignore(p_large.cue(tracked(p_large, source)).start())
  let total_samples = 1600
  let small_l : Array[Float] = []
  let small_r : Array[Float] = []
  let small_wet_l : Array[Float] = []
  for _ in 0..<(total_samples / 100) {
    assert_eq(p_small.process(), None)
    for i in 0..<100 {
      small_l.push(p_small.output.left().get(i))
      small_r.push(p_small.output.right().get(i))
      small_wet_l.push(p_small.delay_wet.left().get(i))
    }
  }
  let large_l : Array[Float] = []
  let large_r : Array[Float] = []
  let large_wet_l : Array[Float] = []
  for _ in 0..<(total_samples / 400) {
    assert_eq(p_large.process(), None)
    for i in 0..<400 {
      large_l.push(p_large.output.left().get(i))
      large_r.push(p_large.output.right().get(i))
      large_wet_l.push(p_large.delay_wet.left().get(i))
    }
  }
  // Confirm the 40-sample echo before the mid-block change at sample 200 is present.
  let mut early_wet_energy = 0.0
  for i in 40..<200 {
    let s = large_wet_l[i].to_double()
    early_wet_energy += s * s
  }
  assert_true(early_wet_energy > 1.0e-6)
  for i in 0..<total_samples {
    assert_eq(small_l[i], large_l[i])
    assert_eq(small_r[i], large_r[i])
    assert_eq(small_wet_l[i], large_wet_l[i])
  }
}
