///|
/// Each drum's test patch routed through the shared voice channel strip.
fn test_drum(
  drum : @sound.Sound,
) -> @player.VoicePatch raise @player.VoicePatchError {
  let freq = match drum.name() {
    "bd" => 60.0
    "sd" => 180.0
    "hh" => 8000.0
    "cp" => 1200.0
    _ => 6000.0
  }
  @player.VoicePatch::build(voices=8, b => {
    @player.shape_voice(
      b,
      b.sine(b.constant(freq)),
      envelope=@player.Envelope(attack=0.0005, decay=0.06, release=0.04),
      lowpass=@player.Filter(cutoff_hz=8000.0),
    )
  })
}

///|
/// The test drums, and `voice` for every other instrument, except those that the
/// standard catalog says take a shape.
fn drums_and(
  voice : (@sound.Sound) -> @player.VoicePatch raise @player.VoicePatchError,
) -> (@sound.Sound) -> @player.VoicePatch raise @player.VoicePatchError {
  let drums = [
    @sound.kick, @sound.snare, @sound.clap, @sound.closed_hat, @sound.open_hat,
  ]
  let standard = @sounds.standard()
  i => {
    if drums.contains(i) {
      test_drum(i)
    } else if standard.catalog().shaping(i) is Whole {
      try! standard.instrument(i)
    } else {
      voice(i)
    }
  }
}

///|
fn test_voice(_ : @sound.Sound) -> @player.NoteVoice {
  {
    waveform: Sine,
    envelope: @player.Envelope(attack=0.01, decay=0.1, sustain=0.7, release=0.3),
    lowpass: @player.Filter(cutoff_hz=8000.0),
    level: 1.0,
    voices: 12,
  }
}

///|
let test_sampler : @player.SamplerVoice = {
  envelope: @player.Envelope(attack=0.0, decay=0.0, sustain=1.0, release=0.01),
  lowpass: @player.Filter(cutoff_hz=8000.0),
  level: 1.0,
  voices: 4,
}

///|
let test_sounds : @player.Sounds = try! Sounds(
  instrument=drums_and(i => test_voice(i).to_patch()),
  sampler=() => test_sampler.to_patch(),
)

///|
fn fresh_store_for_test(
  capacity~ : Int32 = 2 * @sample_bank.MAX_FRAMES,
  hz~ : Double = 48000.0,
) -> Unit {
  playback_host.state = Ready(
    layout=@sound.CatalogBuffer(),
    samples=try! @moondsp.SampleStore(
      max_entries=SAMPLE_ENTRIES,
      max_frames=FrameCount(@sample_bank.MAX_FRAMES),
      capacity=ScalarCount(capacity),
    ),
    rate=@moondsp.SampleRate(hz) catch { _ => panic() },
  )
}

///|
fn player_init_for_test(
  block_size~ : Int32 = 128,
  sounds~ : @player.Sounds = test_sounds,
) -> Bool {
  if playback_host.state is NoStore {
    fresh_store_for_test()
  }
  player_init_with_sounds(block_size, sounds)
}

///|
test "the player refuses at init any block size its scheduler cannot run" {
  for block_size in [0, -1, 65537] {
    assert_false(player_init_for_test(block_size~))
  }
  assert_true(player_init_for_test())
}

///|
test "the player refuses at init a store rate its scheduler cannot run" {
  for hz in [44100.5, 768000.0] {
    fresh_store_for_test(capacity=16, hz~)
    assert_false(player_init_for_test())
  }
  fresh_store_for_test()
}

///|
fn submit_for_test(text : String, restart~ : Bool = true) -> Int32 {
  let wire : Json = { "schema": 2, "text": Json(text) }
  submit_wire_for_test(wire.stringify(), restart~)
}

///|
fn render_for_test(count : Int32) -> Unit raise {
  for _ in 0..<count {
    assert_true(player_process())
  }
}

///|
fn output_energy() -> Double {
  let mut energy = 0.0
  for i in 0..<128 {
    energy = energy + player_left_sample(i).abs()
  }
  energy
}

///|
fn rendered_synth_energy(text : String) -> Double raise {
  assert_true(player_init_for_test())
  assert_eq(submit_for_test(text), 0)
  let mut energy = 0.0
  for _ in 0..<48 {
    render_for_test(1)
    energy = energy + output_energy()
  }
  energy
}

///|
test "live synth applies gain, cutoff, and independent filter resonance" {
  let baseline = rendered_synth_energy("note(\"69\").slow(40)")
  let quieter = rendered_synth_energy("note(\"69\").slow(40).gain(0.25)")
  let low_passed = rendered_synth_energy("note(\"69\").slow(40).lpf(100)")
  let high_passed = rendered_synth_energy("note(\"69\").slow(40).hpf(4000)")
  let low_q_lpf = rendered_synth_energy("note(\"69\").slow(40).lpf(440, 0.5)")
  let resonant_lpf = rendered_synth_energy("note(\"69\").slow(40).lpf(440, 4)")
  let low_q_hpf = rendered_synth_energy("note(\"69\").slow(40).hpf(440, 0.5)")
  let resonant_hpf = rendered_synth_energy("note(\"69\").slow(40).hpf(440, 4)")
  assert_true(baseline > 0.0)
  assert_true(quieter > 0.0 && quieter < baseline * 0.35)
  assert_true(low_passed > 0.0 && low_passed < baseline * 0.35)
  assert_true(high_passed > 0.0 && high_passed < baseline * 0.35)
  assert_true(resonant_lpf > low_q_lpf * 2.0)
  assert_true(resonant_hpf > low_q_hpf * 2.0)
}

///|
fn assert_position(position : Int32) -> Unit raise {
  assert_eq(player_sample_position(), position.to_double())
}

///|
test "live edits preserve the sounding envelope" {
  fn render(edit : Bool) -> Array[Double] raise {
    assert_true(player_init_for_test())
    assert_eq(
      submit_for_test("note(\"60\").slow(40).hold(0.1).release(0.2)"),
      0,
    )
    let samples : Array[Double] = []
    for block in 0..<120 {
      // Edit just before the original note enters its release.
      if edit && block == 41 {
        assert_eq(
          submit_for_test(
            "note(\"60\").slow(40).hold(0).release(0)",
            restart=false,
          ),
          0,
        )
      }
      render_for_test(1)
      for i in 0..<128 {
        samples.push(player_left_sample(i))
      }
    }
    samples
  }
  let uninterrupted = render(false)
  assert_eq(render(true), uninterrupted)
  // The release is audible at 0.2s and has finished by the end of the render.
  assert_true(
    uninterrupted[9600:9728]
    .to_owned()
    .any(fn(sample) { sample.abs() > 0.0001 }),
  )
  assert_false(
    uninterrupted[uninterrupted.length() - 128:]
    .to_owned()
    .any(fn(sample) { sample != 0.0 }),
  )
}

///|
test "envelope controls on a mixed stack shape drum voices too" {
  fn render(text : String) -> Array[Double] raise {
    assert_true(player_init_for_test())
    assert_eq(submit_for_test(text), 0)
    let samples : Array[Double] = []
    for _ in 0..<80 {
      render_for_test(1)
      for i in 0..<128 {
        samples.push(player_left_sample(i))
        samples.push(player_right_sample(i))
      }
    }
    samples
  }

  let drums = render("s(\"bd\").slow(8)")
  assert_true(drums.any(fn(sample) { sample.abs() > 0.01 }))
  assert_not_eq(render("s(\"bd\").slow(8).hold(0)"), drums)
  assert_not_eq(render("s(\"bd\").slow(8).attack(0.05)"), drums)
  assert_eq(
    render(
      "stack(note(\"60\"), s(\"bd\")).attack(0.01).hold(0.02).release(0.03)",
    ),
    render(
      "stack(note(\"60\").attack(0.01).hold(0.02).release(0.03), s(\"bd\").attack(0.01).hold(0.02).release(0.03))",
    ),
  )
}

///|
test "drums apply gain through the voice frame" {
  let baseline = rendered_synth_energy("s(\"hh*8\")")
  let quieter = rendered_synth_energy("s(\"hh*8\").gain(0.1)")
  assert_true(baseline > 0.0)
  assert_true(quieter > baseline * 0.09 && quieter < baseline * 0.11)
}

///|
test ".s plays each note on its instrument's pool" {
  // Each instrument's voice is louder by its position in `all()`.
  fn energy(text : String) -> Double raise {
    assert_true(
      player_init_for_test(
        sounds=Sounds(
          instrument=drums_and(i => {
            let index = @sound.standard_instruments.search(i).unwrap()
            { ..test_voice(i), level: (1 << index).to_double() / 16.0, }.to_patch()
          }),
          sampler=() => test_sampler.to_patch(),
        ),
      ),
    )
    assert_eq(submit_for_test(text), 0)
    let mut energy = 0.0
    for _ in 0..<48 {
      render_for_test(1)
      energy = energy + output_energy()
    }
    energy
  }

  let default = energy("note(\"48\").slow(40)")
  assert_true(default > 0.0)
  let bass = energy("note(\"48\").slow(40).s(\"bass\")")
  let pad = energy("note(\"48\").slow(40).s(\"pad\")")
  assert_true((bass / default - 2.0).abs() < 1.0e-9)
  assert_true((pad / default - 4.0).abs() < 1.0e-9)
}

///|
fn host_holds(
  store : (@moondsp.SampleStore, Double)?,
  player : @player.Player?,
) -> Bool {
  match (playback_host.state, store, player) {
    (NoStore, None, None) => true
    (Ready(samples~, rate~, ..), Some((store, hz)), None) =>
      physical_equal(samples, store) && rate.hz() == hz
    (Playing(samples~, rate~, player=p, ..), Some((store, hz)), Some(q)) =>
      physical_equal(samples, store) &&
      rate.hz() == hz &&
      physical_equal(p, q) &&
      plays_at(p, hz)
    _ => false
  }
}

///|
fn plays_at(player : @player.Player, hz : Double) -> Bool {
  let reference = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(hz),
      block_size=player.block_size(),
    ),
    test_sounds,
  ) catch {
    _ => return false
  }
  let score = reference.compile(@mini.PlaybackInput::text("s(\"bd\")")) catch {
    _ => return false
  }
  let cycle = @time.Rational::from_int(7)
  player.sample_at(score.score(), cycle) ==
  reference.sample_at(score.score(), cycle)
}

///|
fn host_matches_model(ops : Array[Int32]) -> Bool {
  playback_host.state = NoStore
  let ping = @sound.Catalog::standard().find("ping").unwrap().slot
  let mut store : (@moondsp.SampleStore, Double)? = None
  let mut player : @player.Player? = None
  for op in ops[:ops.length().min(16)] {
    let answered = match (op % 7 + 7) % 7 {
      0 => {
        let had_store = store is Some(_)
        let hz = [22050.0, 44100.0, 48000.0, 96000.0][(op / 7).abs() % 4]
        let made = sample_store_init_with(hz, (_, _) => ())
        if made && playback_host.state is Ready(samples~, ..) {
          store = Some((samples, hz))
        }
        made == !had_store &&
        (made || playback_host.last_error.contains("already"))
      }
      1 =>
        !sample_store_init_with(@double.not_a_number, (_, _) => ()) &&
        playback_host.last_error != ""
      2 => {
        let made = player_init_with_sounds(128, test_sounds)
        if made && playback_host.state is Playing(player=made_player, ..) {
          player = Some(made_player)
        }
        made == (store is Some(_))
      }
      3 => {
        player = None
        !player_init_with_sounds(0, test_sounds)
      }
      4 => {
        player_reset()
        player = None
        true
      }
      5 => {
        let begun = sample_load_begin(ping, 4, 1)
        let expected = if store is Some(_) { 0 } else { 4 }
        let mut written = true
        for _ in 0..<4 {
          written = sample_load_append(0.5) == expected && written
        }
        let committed = sample_load_commit()
        begun == expected &&
        written &&
        committed == (store is Some(_)) &&
        sample_loaded(ping) == (store is Some(_))
      }
      _ => player_process() == (player is Some(_))
    }
    guard answered && host_holds(store, player) else { return false }
  }
  true
}

///|
test "prop: the host makes one store, players only over it at its rate, and answers sample calls by it" {
  @qc.quick_check_fn(host_matches_model)
  fresh_store_for_test()
}

///|
fn fail_submission(message : String) -> Int32 {
  playback_host.last_error = message
  1
}

///|
/// The tests run the two sides of the score channel synchronously. A fresh
/// host starts without a base. Successive submissions use real grants, as
/// older slots can still be serving active voices.
let test_arena : @build.ArenaWords = @build.arena_words(
  @build.HEADER_WORDS + @build.SLOTS * @build.SLOT_WORDS,
)

///|
let previous_program : Ref[@build.Program?] = Ref(None)

///|
#cfg(target="native")
fn connect_test_memory(words : FixedArray[Int32]) -> Unit {
  connect_scores(words)
}

///|
#cfg(not(target="native"))
fn connect_test_memory(words : FixedArray[Int32]) -> Unit {
  connect_scores(i => words[i])
}

///|
fn submit_wire_for_test(wire : String, restart~ : Bool) -> Int32 {
  guard playback_host.state is Playing(player=owner, scores=channel, ..) else {
    return fail_submission("Player is not initialized")
  }
  let input = match
    @mini.PlaybackInput::decode_wire(wire, catalog=owner.catalog()) {
    Err(message) => return fail_submission(message)
    Ok(input) => input
  }
  let words = @build.view_words(test_arena)
  if channel is None {
    previous_program.val = None
    connect_test_memory(words)
  }
  let stream = scores()
  let pools = ReadOnlyArray::from_array(
    [
      for i in 0..<stream.pools() => {
        let mask = stream.key_mask(i)
        let keys = ReadOnlyArray::from_array(
          [
            for j, key in @moondsp.Control::all() if (mask & (1U << j)) != 0U =>
              key
          ],
        )
        @compiled.PoolProfile(keys~, max_voices=stream.pool_voices(i))
      }
    ],
  )
  let (output, _, _) = @mini.PreparedScore::from_input(input).compile(
    @compiled.Request(
      window=owner.query_window(),
      hz=owner.sample_rate().hz().to_int(),
      pools~,
    ),
  ) catch {
    problem => return fail_submission(problem.to_string())
  }
  let (program, _) = @compiled.unpack(output)
  let slot = if stream.base() == 0 { 1 } else { stream.grant() }
  words[@build.BASE] = stream.base()
  let base : @build.Program? = if restart {
    Option::None
  } else {
    previous_program.val
  }
  @build.write_score(test_arena, slot, program, base?)
  match player_decide(slot, false, restart) {
    Accepted => {
      previous_program.val = Some(program)
      clear_playback_error()
      0
    }
    RestartRequired => 2
    _ => fail_submission("playback refused")
  }
}

///|
/// What makes a note of `sound` go on for seconds after its step. The struck ones do
/// by themselves, and refuse a hold.
fn long_note(sound : String) -> String {
  if sound is ("bell" | "glass" | "boom") {
    ""
  } else {
    ".hold(60)"
  }
}

///|
test "notes of more scores than the arena holds keep sounding" {
  assert_true(player_init_for_test(sounds=@sounds.standard()))
  // All the notes that these can sound at once, and they go on for seconds.
  let voices = [
    ("triangle", 24),
    ("bass", 12),
    ("pad", 12),
    ("pluck", 12),
    ("sawtooth", 12),
    ("bd", 8),
    ("sd", 8),
    ("cp", 8),
    ("hh", 8),
    ("oh", 8),
    ("bell", 12),
    ("glass", 12),
    ("boom", 12),
  ]
  let mut edits = 0
  for voice in voices {
    let (sound, count) = voice
    for _ in 0..<count {
      // One note in a block, with a gain that moves, from a score of its own.
      let text = "bpm(1000); note(\"\{40 + edits % 40}\").s(\"\{sound}\").fast(90)\{long_note(sound)}.gain(saw.range(0.1, 0.2))"
      assert_eq(submit_for_test(text, restart=edits == 0), 0)
      render_for_test(1)
      edits += 1
    }
  }
  assert_true(edits > @build.SLOTS)
  render_for_test(1)
  let mut energy = 0.0
  for i in 0..<128 {
    let sample = player_left_sample(i)
    assert_true(!sample.is_nan() && !sample.is_inf())
    energy += sample.abs()
  }
  assert_true(energy > 0.0)
}

///|
test "a note whose score made room keeps the last value of its signal" {
  assert_true(player_init_for_test(sounds=@sounds.standard()))
  fn peak() -> Double raise {
    let mut peak = 0.0
    for _ in 0..<4 {
      render_for_test(1)
      for i in 0..<128 {
        peak = peak.max(player_left_sample(i).abs())
      }
    }
    peak
  }

  fn spread(peaks : Array[Double]) -> Double {
    peaks.iter().maximum().unwrap() - peaks.iter().minimum().unwrap()
  }

  // Only the first note is heard. The others hold their scores without a sound.
  let play = (sound, gain, first) => {
    let text = "bpm(1000); note(\"60\").s(\"\{sound}\").fast(90)\{long_note(sound)}.gain(\{gain})"
    assert_eq(submit_for_test(text, restart=first), 0)
    render_for_test(1)
  }
  play("triangle", "saw.range(0.2, 1)", true)
  play("sd", "saw.range(0, 0)", false)
  let moving = Array::makei(10, _ => peak())
  assert_true(spread(moving) > 0.05)
  let mut edits = 2
  for
    voice in [
      ("bass", 12),
      ("pad", 12),
      ("sawtooth", 12),
      ("pluck", 12),
      ("bd", 8),
      ("cp", 8),
      ("hh", 8),
      ("oh", 8),
      ("bell", 12),
      ("glass", 12),
      ("boom", 12),
      ("strings", 12),
      ("lead", 12),
      ("organ", 12),
    ] {
    for _ in 0..<voice.1 {
      play(voice.0, "saw.range(0, 0)", false)
      edits += 1
    }
  }
  assert_true(edits > @build.SLOTS)
  let held = Array::makei(10, _ => peak())
  assert_true(held[0] > 0.01)
  assert_true(spread(held) < 0.001)
}
