///|
fn test_drum(drum : @score.Drum) -> @moondsp.AnalyzedGraph {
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
          attack_ms=0.5,
          decay_ms=60.0,
          sustain=0.0,
          release_ms=40.0,
        ),
      ),
      (
        "amp",
        @moondsp.DspNode::envelope_gain(input="osc", envelope="env", amount=1.0),
      ),
      ("out", @moondsp.DspNode::output("amp")),
    ]),
  )
}

///|
fn test_voice(_ : @score.Instrument) -> NoteVoice {
  {
    waveform: Sine,
    attack_ms: 10.0,
    decay_ms: 100.0,
    sustain: 0.7,
    release_ms: 300.0,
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
      attack_ms: 0.0,
      decay_ms: 0.0,
      sustain: 1.0,
      release_ms: 10.0,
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
  player.compile(input)
}

///|
fn wet_energy(player : Player) -> Double {
  let mut energy = 0.0
  for i in 0..<player.wet_left.length() {
    energy += player.wet_left.get(i).abs() + player.wet_right.get(i).abs()
  }
  energy
}

///|
test "offline rendering plays a finite song to its end and keeps its tails" {
  let player = test_player()
  let song = "bpm(240); song(section(\"a\",1,note(\"60 64\")),part(\"a1\",\"a\"))"
  player.restart(tracked(player, song))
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
test "a bound value outside its parameter's range plays at the nearest one" {
  // 30 kHz is above the Nyquist frequency at 48 kHz: the filter takes the
  // highest cutoff it accepts instead of the note being dropped.
  let player = test_player()
  player.restart(tracked(player, "bpm(240); note(\"60\").lpf(30000)"))
  let mut energy = 0.0
  for _ in 0..<64 {
    render_blocks(player, 1)
    energy += output_energy()
  }
  assert_true(energy > 0.0)
}

///|
test "source tempo commits at unchanged musical position" {
  let player = test_player()
  let song = fn(bpm : Int32) {
    "song(bpm(\{bpm}),section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  }
  player.restart(tracked(player, song(120)))
  render_blocks(player, 4)
  player.update(tracked(player, song(90)))
  assert_eq(player.scheduler.sample_counter(), 512L)
  assert_eq(player.scheduler.bpm(), 90.0)
  render_blocks(player, 1)
  assert_eq(
    player.scheduler.current_block().unwrap().logical_arc.begin,
    @pattern.Rational(512L * 120L + 128L * 90L, 11520000L),
  )
}

///|
test "shared room tail survives a two-part continue edit and restart clears it" {
  let before = "song(section(\"a\",4,s(\"bd\").slow(8).room(1)),section(\"b\",4,s(\"sd\").slow(8)),part(\"a1\",\"a\",0),part(\"b1\",\"b\",0))"
  let after = "song(section(\"a\",4,s(\"bd\").slow(8).gain(0)),section(\"b\",4,s(\"sd\").slow(8)),part(\"a1\",\"a\",0),part(\"b1\",\"b\",0))"
  let player = test_player()
  player.restart(tracked(player, before))
  render_blocks(player, 30)
  assert_true(wet_energy(player) > 0.0)
  player.update(tracked(player, after))
  render_blocks(player, 1)
  assert_true(wet_energy(player) > 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
  assert_true(output_energy() > 0.0)
  player.restart(tracked(player, after))
  render_blocks(player, 1)
  assert_eq(wet_energy(player), 0.0)
  assert_true(player.scheduler.active_note_count() > 0)
}

///|
test "room send leaves dry playback dry and adds one wet return" {
  let dry = test_player()
  dry.restart(tracked(dry, "s(\"bd\").slow(8)"))
  render_blocks(dry, 30)
  assert_eq(wet_energy(dry), 0.0)
  let dry_output = output_energy()
  let wet = test_player()
  wet.restart(tracked(wet, "s(\"bd\").slow(8).room(1)"))
  render_blocks(wet, 30)
  assert_true(wet_energy(wet) > 0.0)
  assert_true((output_energy() - dry_output).abs() > 0.000001)
}

///|
/// Energy of `blocks` blocks of a sampler note on sample 0 of the context's
/// store, with its low-pass at `lpf_hz` and its voice gain at `gain`. The
/// note's controls are set as graph params, so the pool is tested without a
/// score.
fn sampler_energy(
  pool : @moondsp.BoundVoicePool,
  ctx : @moondsp.DspContext,
  lpf_hz~ : Double = 18000.0,
  gain~ : Double = 1.0,
  blocks~ : Int32 = 8,
) -> Double raise {
  pool.kill_all()
  let handle = pool
    .note_on_graph_controls([
      @moondsp.GraphControl::set_param(
        "sample",
        @moondsp.GraphParamSlot::Value0,
        0.0,
      ),
      @moondsp.GraphControl::set_param(
        "lpf",
        @moondsp.GraphParamSlot::Value0,
        lpf_hz,
      ),
    ])
    .unwrap()
  assert_true(pool.set_voice_gain_result(handle, gain) is Ok(_))
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  let mut energy = 0.0
  for _ in 0..<blocks {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
    for i in 0..<128 {
      energy = energy + left.get(i) * left.get(i)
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
      attack_ms: 0.0,
      decay_ms: 0.0,
      sustain: 1.0,
      release_ms: 10.0,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
    ctx,
  )
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(1))
  assert_eq(pool.bindings(Note).map(b => b.length()), Some(1))
  assert_true(!samples.has(0))
  assert_eq(sampler_energy(pool, ctx), 0.0)
  // A noise burst, so the low-pass has highs to remove.
  let length = 4800
  let mut state = 12345
  assert_true(samples.begin(0, length, root_pitch=60.0) is None)
  for offset in 0..<length {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    samples.write(
      offset,
      Float::from_double(state.to_double() / 1073741824.0 - 1.0),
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
  player.restart(Score::pattern(doc.lower().playback(), tempo=Tempo(120.0)))
  assert_eq(player.mode(), Some(Pattern))
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
test "process refuses buffers that do not hold one block" {
  let player = test_player()
  player.restart(tracked(player, "note(\"60\")"))
  let short = @moondsp.AudioBuffer::filled(64)
  guard player.process(short, out_right)
    is Some(BufferSizeMismatch(expected=128, actual=64)) else {
    fail("expected a buffer size mismatch")
  }
  assert_eq(player.scheduler.sample_counter(), 0L)
}

///|
test "a score compiled for shorter blocks is refused, and for the same blocks accepted" {
  let short_blocks = test_player(block_size=64)
  let score = short_blocks.compile(@mini.PlaybackInput::text("note(\"60\")"))
  let long_blocks = test_player(block_size=128)
  guard raised(() => long_blocks.restart(score))
    is Some(CompiledForShorterBlocks) else {
    fail("expected a score compiled for 64-frame blocks to be refused")
  }
  assert_eq(long_blocks.state(), Empty)
  let same_blocks = test_player(block_size=64)
  same_blocks.restart(score)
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
      attack_ms: 0.0,
      decay_ms: 0.0,
      sustain: 1.0,
      release_ms: 10.0,
      lpf_hz: 8000.0,
      lpf_q: 0.707,
      amount: 1.0,
      voices: 4,
    },
  })
  player.restart(tracked(player, text))
  let samples = []
  for _ in 0..<blocks {
    render_blocks(player, 1)
    for i in 0..<out_left.length() {
      samples.push(out_left.get(i))
      samples.push(out_right.get(i))
    }
  }
  samples
}

///|
test "a custom note template plays through the player with Note on its oscillator" {
  // A square layered with noise, enveloped and clipped: not the NoteVoice
  // layout. The player binds Note to its pitch and the voice frame.
  let layered = (seed : UInt32) => {
    graph: @moondsp.AnalyzedGraph::analyze(
      try! @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Square, 440.0)),
        ("noise", @moondsp.DspNode::noise(seed)),
        ("noise_gain", @moondsp.DspNode::gain("noise", 0.2)),
        ("mix", @moondsp.DspNode::mix("osc", "noise_gain")),
        (
          "env",
          @moondsp.DspNode::adsr(
            attack_ms=1.0,
            decay_ms=50.0,
            sustain=0.5,
            release_ms=20.0,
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
    pitch_node: "osc",
    pitch_slot: Value0,
    controls: [],
    voices: 4,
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
  let control = (key, node : String, slot, unit) => {
    @moondsp.ControlBinding(key~, target=Graph(node~, slot~, unit~, scale=1.0))
  }
  let spelled = () => {
    graph: @moondsp.AnalyzedGraph::analyze(
      try! @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Saw, 440.0)),
        (
          "env",
          @moondsp.DspNode::adsr(
            attack_ms=10.0,
            decay_ms=100.0,
            sustain=0.7,
            release_ms=300.0,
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
    pitch_node: "osc",
    pitch_slot: Value0,
    controls: [
      control(Attack, "env", @moondsp.GraphParamSlot::Value0, SecondsToMs),
      control(Decay, "env", @moondsp.GraphParamSlot::Value1, Linear),
      control(Sustain, "env", @moondsp.GraphParamSlot::Value2, Linear),
      control(Release, "env", @moondsp.GraphParamSlot::Value3, SecondsToMs),
      control(Lpf, "lpf", @moondsp.GraphParamSlot::Value0, Linear),
      control(LpfResonance, "lpf", @moondsp.GraphParamSlot::Value1, Linear),
      control(Hpf, "hpf", @moondsp.GraphParamSlot::Value0, Linear),
      control(HpfResonance, "hpf", @moondsp.GraphParamSlot::Value1, Linear),
    ],
    voices: 12,
  }
  // Mini's envelope, filter and voice-frame controls all move.
  let text = "note(\"[48,55,60] 62 ~ 67\").attack(0.01).release(0.2).lpf(\"900 3000\", 4).hpf(200, 2).gain(0.7).pan(0.3).room(0.4)"
  let expected = rendered_with(spelled, text, blocks=400)
  assert_true(expected.fold(init=0.0, (sum, x) => sum + x.abs()) > 1.0)
  assert_true(
    rendered_with(() => voice.template(), text, blocks=400) == expected,
  )
}

///|
/// What `Player(ctx, sounds)` raised, if it raised, with the test drums and
/// sampler and `instrument`'s templates.
fn setup_error(
  instrument : (@score.Instrument) -> NoteTemplate,
  sample_rate~ : Double = 48000.0,
) -> SetupError? raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size=128,
  )
  ignore(
    Player(ctx, {
      drum: test_drum,
      instrument,
      sampler: {
        attack_ms: 0.0,
        decay_ms: 0.0,
        sustain: 1.0,
        release_ms: 10.0,
        lpf_hz: 8000.0,
        lpf_q: 0.707,
        amount: 1.0,
        voices: 4,
      },
    }) catch {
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
  assert_eq(setup_error(i => test_voice(i).template()), None)
  // The pitch's node is not in the graph.
  assert_eq(
    setup_error(only_bass(t => { ..t, pitch_node: "missing", })),
    Some(InvalidInstrument(bass, Binding(UnknownNode("missing")))),
  )
  // The player binds Note's pitch slot and the voice frame; a template
  // cannot bind the same target again.
  assert_eq(
    setup_error(
      only_bass(t => {
        ..t,
        controls: [@moondsp.ControlBinding(key=Gain, target=Voice(Gain))],
      }),
    ),
    Some(InvalidInstrument(bass, Binding(DuplicateVoiceBinding(Gain, Gain)))),
  )
  // Valid sounds in a format the scheduler cannot run.
  assert_eq(
    setup_error(i => test_voice(i).template(), sample_rate=768000.0),
    Some(UnsupportedFormat),
  )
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
  player.restart(Score::pattern(doc.lower().playback(), tempo=Tempo(30.0)))
  let from = (from_ms * 48.0).to_int()
  let to = (to_ms * 48.0).to_int()
  let mut sum = 0.0
  let mut frame = 0
  while frame < to {
    render_blocks(player, 1)
    for i in 0..<out_left.length() {
      if frame + i >= from && frame + i < to {
        sum += out_left.get(i) * out_left.get(i)
      }
    }
    frame += out_left.length()
  }
  (sum / (to - from).to_double()).sqrt()
}

///|
test "a note's sustain sets its level after the decay, and its decay in ms how long it falls" {
  let envelope = (decay_ms : Double, sustain : Double) => {
    @pattern.ControlMap::single(Decay, decay_ms).set(Sustain, sustain)
  }
  // Past a 20 ms decay, the level follows the sustain.
  let quiet = sustained_note_rms(
    envelope(20.0, 0.2),
    from_ms=300.0,
    to_ms=500.0,
  )
  let loud = sustained_note_rms(envelope(20.0, 0.8), from_ms=300.0, to_ms=500.0)
  assert_true(quiet > 0.0)
  assert_true(loud / quiet > 3.5 && loud / quiet < 4.5)
  // 100-200 ms in, a 400 ms decay is still falling from the peak, while a
  // 20 ms decay has reached the same sustain.
  let fast = sustained_note_rms(envelope(20.0, 0.2), from_ms=100.0, to_ms=200.0)
  let slow = sustained_note_rms(
    envelope(400.0, 0.2),
    from_ms=100.0,
    to_ms=200.0,
  )
  assert_true(slow > fast * 2.0)
  // Once both decays end, both notes sit at the sustain.
  let fast_after = sustained_note_rms(
    envelope(20.0, 0.2),
    from_ms=600.0,
    to_ms=800.0,
  )
  let slow_after = sustained_note_rms(
    envelope(400.0, 0.2),
    from_ms=600.0,
    to_ms=800.0,
  )
  assert_true((slow_after / fast_after - 1.0).abs() < 0.02)
}

///|
/// A template whose named `sources` feed an envelope at full sustain, with
/// pitch on the first source's Value0 and `controls` bound beside it.
fn layered_template(
  sources : Array[(String, @moondsp.DspNode)],
  controls : Array[@moondsp.ControlBinding[@moondsp.Control]],
) -> NoteTemplate {
  let first = sources[0].0
  {
    graph: @moondsp.AnalyzedGraph::analyze(
      try! @moondsp.GraphDocument::of(
        [
          ..sources,
          (
            "env",
            @moondsp.DspNode::adsr(
              attack_ms=1.0,
              decay_ms=1.0,
              sustain=1.0,
              release_ms=20.0,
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
    pitch_node: first,
    pitch_slot: Value0,
    controls,
    voices: 4,
  }
}

///|
/// `Note` on oscillator `node`'s frequency at `scale`.
fn note_on_oscillator(
  node : String,
  scale : Double,
) -> @moondsp.ControlBinding[@moondsp.Control] {
  @moondsp.ControlBinding(
    key=Note,
    target=Graph(node~, slot=Value0, unit=MidiToHz, scale~),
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
  // The pitch slot is Note's first, primary target, whatever `controls` add.
  let pool = make_note_pool(
    octave(2.0)(),
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
  )
  let targets = pool.bindings(Note).unwrap()
  assert_eq(targets.length(), 2)
  for index, scale in [1.0, 2.0] {
    guard targets[index] is Graph(param, unit=MidiToHz, scale=bound) &&
      bound == scale &&
      param.node() == (if index == 0 { "osc1" } else { "osc2" }) &&
      param.slot() is Value0 else {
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
                  slot=Value0,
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
