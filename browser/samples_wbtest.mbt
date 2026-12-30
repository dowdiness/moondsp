///|
/// Whether sample number `entry` has a waveform.
fn sample_loaded(entry : Int32) -> Bool {
  playback_host.state.store() is Some(store) && store.has(id=entry)
}

///|
/// A rate `SampleRate` refuses or accepts: NaN, infinite, negative, below
/// 1 Hz, or an audio rate.
fn rate_of(raw : Int32) -> Double {
  let n = raw.abs() & 0xffffff
  match n % 5 {
    0 => @double.not_a_number
    1 => @double.infinity
    2 => -n.to_double()
    3 => (n % 1000).to_double() / 1000.0
    _ => (8000 + n % 184000).to_double()
  }
}

///|
test "prop: with no store, sample_store_init makes one at a valid rate, with what loading put in it" {
  let ping = @palette.Catalog::standard().find("ping").unwrap().slot
  @qc.quick_check_fn(
    (input : (Int32, Bool)) => {
      let (raw, load_fails) = input
      let hz = rate_of(raw)
      let refusal = try {
        ignore(@moondsp.SampleRate(hz))
        Option::None
      } catch {
        error => Some("\{error}")
      }
      let valid = refusal is Option::None
      playback_host.state = NoStore
      ignore(fail_playback("stale"))
      let rates = []
      let made = sample_store_init_with(hz, (store, rate) => {
        rates.push(rate.hz)
        guard !load_fails else { fail("load refused") }
        ignore(
          store.register(
            layout=Mono,
            id=ping,
            FixedArray::make(4, Float::from_double(0.5)),
            root_pitch=@moondsp.RootPitch::assume_valid(69.0),
          ),
        )
      })
      made == (valid && !load_fails) &&
      rates == (if valid { [hz] } else { [] }) &&
      (if made {
        playback_host.state is Ready(..)
      } else {
        playback_host.state is NoStore
      }) &&
      sample_loaded(ping) == made &&
      (match refusal {
        Some(message) => playback_host.last_error == message
        None if load_fails => playback_host.last_error.contains("load refused")
        None => playback_host.last_error == ""
      })
    },
    max_success=40,
  )
  fresh_store_for_test()
}

///|
test "prop: once there is a store, sample_store_init is refused, says so, and keeps the store and player" {
  @qc.quick_check_fn(
    (input : (Int32, Bool)) => {
      let (raw, playing) = input
      fresh_store_for_test(capacity=16)
      if playing && !player_init_for_test() {
        return false
      }
      let before = playback_host.state
      let mut loaded = false
      let made = sample_store_init_with(rate_of(raw), (_, _) => loaded = true)
      let kept = match (before, playback_host.state) {
        (Ready(samples=a, ..), Ready(samples=b, ..)) => physical_equal(a, b)
        (Playing(samples=a, player=p, ..), Playing(samples=b, player=q, ..)) =>
          physical_equal(a, b) && physical_equal(p, q)
        _ => false
      }
      !made &&
      !loaded &&
      kept &&
      playback_host.last_error == "Sample store is already initialized"
    },
    max_success=40,
  )
  fresh_store_for_test()
}

///|
test "the sampler is silent until its sample commits" {
  fresh_store_for_test()
  let ping = @palette.Catalog::standard().find("ping").unwrap().slot
  assert_true(!sample_loaded(ping))
  assert_eq(sample_score_energy("s(\"ping\").slow(40)"), 0.0)
  // A noise burst.
  let length = 4800
  let mut state = 12345
  assert_eq(sample_load_begin(ping, length, 1), 0)
  for _ in 0..<length {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    assert_eq(
      sample_load_append(
        Float::from_double(state.to_double() / 1073741824.0 - 1.0),
      ),
      0,
    )
  }
  // Pending, not yet committed: still silence.
  assert_eq(sample_score_energy("s(\"ping\").slow(40)"), 0.0)
  assert_true(sample_load_commit())
  assert_true(sample_loaded(ping))
  assert_true(sample_score_energy("s(\"ping\").slow(40)") > 1.0)
}

///|
test "sample loads report the limit they exceed" {
  fresh_store_for_test()
  // The store has room past the bank, but only bank samples load.
  assert_eq(sample_load_begin(sample_bank_count(), 4, 1), 1)
  assert_eq(sample_load_begin(1, @presets.DEFAULT_SAMPLE_MAX_FRAMES + 1, 1), 2)
  assert_eq(sample_bank_name(0), "ping")
  assert_eq(sample_bank_name(sample_bank_count()), "")
}

///|
test "stereo reservation and atomic transfer count frames but append scalars" {
  fresh_store_for_test(capacity=4)
  let slot = @palette.Catalog::standard().find("piano_c2").unwrap().slot
  assert_eq(sample_reserve(slot, 2, 0), 2)
  assert_eq(sample_reserve(slot, 3, 2), 3)
  assert_eq(sample_reserve(slot, 2, 2), 0)
  for width in [0, 3, -1] {
    assert_eq(sample_load_begin(slot, 1, 2), 0)
    assert_eq(sample_load_append(1), 0)
    assert_eq(sample_load_append(-1), 0)
    assert_eq(sample_load_begin(slot, 1, width), 2)
    assert_false(sample_load_commit())
  }
  assert_eq(sample_load_begin(slot, 1, 1), 0)
  assert_eq(sample_load_append(1), 0)
  assert_eq(sample_load_begin(-1, 1, 1), 1)
  assert_false(sample_load_commit())
  assert_eq(sample_load_begin(slot, 2, 2), 0)
  assert_eq(sample_load_append(1), 0)
  assert_eq(sample_load_append(-1), 0)
  assert_eq(sample_load_append(0.5), 0)
  assert_false(sample_load_commit())
  assert_false(sample_loaded(slot))
  assert_eq(sample_load_append(-0.5), 0)
  assert_true(sample_load_commit())
  assert_true(sample_loaded(slot))
  fresh_store_for_test()
}

///|
test "refused appends report the reason and cancel the load" {
  playback_host.state = NoStore
  assert_eq(sample_load_append(0.5), 4)
  fresh_store_for_test()
  let ping = @palette.Catalog::standard().find("ping").unwrap().slot
  assert_eq(sample_load_append(0.5), 1)
  assert_eq(sample_load_begin(ping, 1, 1), 0)
  assert_eq(sample_load_append(0.5), 0)
  assert_eq(sample_load_append(0.5), 2)
  assert_false(sample_load_commit())
  for invalid in [@double.not_a_number, @double.infinity] {
    assert_eq(sample_load_begin(ping, 1, 1), 0)
    assert_eq(sample_load_append(Float::from_double(invalid)), 3)
    assert_eq(sample_load_append(0.5), 1)
    assert_false(sample_load_commit())
  }
  assert_false(sample_loaded(ping))
  fresh_store_for_test()
}

///|
/// Load a one-second 440 Hz sine, the bank's `ping` at its root of A4, into
/// sample number `entry`.
fn load_sine_for_test(entry : Int32) -> Unit raise {
  assert_eq(sample_load_begin(entry, 48000, 1), 0)
  for i in 0..<48000 {
    assert_eq(
      sample_load_append(
        Float::from_double(
          @math.sin(2.0 * @math.PI * 440.0 * i.to_double() / 48000.0),
        ),
      ),
      0,
    )
  }
  assert_true(sample_load_commit())
}

///|
/// Energy of the score `text` over 48 blocks, on a player whose pools read
/// the browser's sample store.
fn sample_score_energy(text : String) -> Double raise {
  rendered_synth_energy(text)
}

///|
test "scores play bank samples through s and .s, shaped by lpf and gain" {
  fresh_store_for_test()
  // Nothing has loaded `burst` yet: its notes start and play silence.
  assert_true(
    !sample_loaded(@palette.Catalog::standard().find("burst").unwrap().slot),
  )
  assert_eq(sample_score_energy("s(\"burst\").slow(40)"), 0.0)
  load_sine_for_test(@palette.Catalog::standard().find("ping").unwrap().slot)
  let one_shot = sample_score_energy("s(\"ping\").slow(40)")
  let pitched = sample_score_energy("note(\"69\").slow(40).s(\"ping\")")
  let quieter = sample_score_energy("s(\"ping\").slow(40).gain(0.25)")
  let low_passed = sample_score_energy("s(\"ping\").slow(40).lpf(100)")
  assert_true(one_shot > 10.0)
  // `s("ping")` plays at the root, 69, so the two scores render alike.
  assert_true((pitched / one_shot - 1.0).abs() < 0.01)
  assert_true((quieter / one_shot - 0.25).abs() < 0.01)
  assert_true(low_passed < one_shot * 0.1)
  // An octave below the root reads the waveform at half speed: 220 Hz,
  // which a 300 Hz low-pass keeps and which passes it less than 440 Hz.
  let low = sample_score_energy("note(\"57\").slow(40).s(\"ping\").lpf(300)")
  let root = sample_score_energy("note(\"69\").slow(40).s(\"ping\").lpf(300)")
  assert_true(low > root * 2.0)
}

///|
test "begin, end and speed slice and pace a sample from the score" {
  fresh_store_for_test()
  load_sine_for_test(@palette.Catalog::standard().find("ping").unwrap().slot)
  // The window is 48 blocks, 6,144 samples, of the one-second sine.
  let whole = sample_score_energy("s(\"ping\").slow(40)")
  // `end(0.05)` stops after 2,400 samples; `begin(0.98)` plays the last 960.
  let ended = sample_score_energy("s(\"ping\").slow(40).end(0.05)")
  let begun = sample_score_energy("s(\"ping\").slow(40).begin(0.98)")
  assert_true((ended / whole - 2400.0 / 6144.0).abs() < 0.02)
  assert_true((begun / whole - 960.0 / 6144.0).abs() < 0.02)
  // Backwards from the end fills the window as forwards does.
  let backwards = sample_score_energy("s(\"ping\").slow(40).speed(-1)")
  assert_true((backwards / whole - 1.0).abs() < 0.02)
  // Twice as fast reads 440 Hz as 880 Hz: still a full window of sine.
  let fast = sample_score_energy("s(\"ping\").slow(40).speed(2)")
  assert_true((fast / whole - 1.0).abs() < 0.02)
  // Within `end(0.05)`, speed 2 reads its 2,400 samples in 1,200 and speed
  // 0.5 in 4,800, so speed reaches the sampler voice.
  let ended_fast = sample_score_energy(
    "s(\"ping\").slow(40).end(0.05).speed(2)",
  )
  let ended_slow = sample_score_energy(
    "s(\"ping\").slow(40).end(0.05).speed(0.5)",
  )
  assert_true((ended_fast / ended - 0.5).abs() < 0.02)
  assert_true((ended_slow / ended - 2.0).abs() < 0.04)
  assert_eq(
    sample_score_energy("s(\"ping\").slow(40).begin(0.5).end(0.25)"),
    0.0,
  )
}

///|
test "ready and playing share one published layout across graph resets" {
  fresh_store_for_test()
  let slot = sample_bank_count()
  sample_push_char('a'.to_int())
  assert_true(sample_layout_stage(0, 69))
  sample_push_char('b'.to_int())
  sample_push_char(0x10000)
  assert_false(sample_layout_stage(1, 69))
  assert_false(sample_layout_commit(1))
  assert_eq(sample_load_begin(slot, 1, 1), 1)
  sample_push_char('a'.to_int())
  assert_true(sample_layout_stage(0, 69))
  assert_true(sample_layout_commit(1))
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("s(\"a\")"), Accepted)
  sample_push_char('a'.to_int())
  assert_true(sample_layout_stage(0, 69))
  sample_push_char('b'.to_int())
  assert_true(sample_layout_stage(1, 60))
  assert_true(sample_layout_commit(2))
  assert_eq(submit_for_test("s(\"b\")"), Accepted)
  player_reset()
  assert_eq(sample_load_begin(slot + 1, 1, 1), 0)
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("s(\"a b\")"), Accepted)
  fresh_store_for_test()
}

///|
test "local samples are scoped to the store, and release keeps its own PCM" {
  fresh_store_for_test(capacity=96000)
  assert_true(player_init_for_test())
  let stage = (index : Int32, name : String) => {
    sample_clear_name()
    for i in 0..<name.length() {
      sample_push_char(name[i].to_int())
    }
    sample_layout_stage(index, 69.0)
  }
  let slot = sample_bank_count()
  assert_true(stage(0, "breath"))
  assert_false(stage(1, "breath"))
  assert_false(sample_layout_commit(1))
  assert_eq(sample_load_begin(slot, 10, 1), 1)
  assert_eq(submit_for_test("s(\"breath\")"), Problem)
  assert_true(stage(0, "breath"))
  assert_true(sample_layout_commit(1))
  assert_true(stage(0, "breath"))
  assert_false(stage(1, "breath"))
  assert_false(stage(0, "air"))
  assert_eq(submit_for_test("s(\"breath\")"), Accepted)
  render_for_test(4)
  assert_eq(output_energy(), 0.0)
  load_sine_for_test(slot)
  assert_eq(submit_for_test("s(\"breath\").gate(0.01).release(0.2)"), Accepted)
  render_for_test(12)
  assert_true(output_energy() > 0.0)
  assert_true(stage(0, "breath"))
  assert_true(stage(1, "air"))
  assert_true(sample_layout_commit(2))
  assert_eq(sample_load_begin(slot, 48000, 1), 0)
  for _ in 0..<48000 {
    ignore(sample_load_append(0.0))
  }
  assert_true(sample_load_commit())
  render_for_test(4)
  assert_true(output_energy() > 0.0)
  assert_eq(sample_load_begin(slot, 48000, 1), 3)
  render_for_test(400)
  assert_eq(sample_score_energy("s(\"breath\")"), 0.0)
  // Silence is still a real waveform held by the newly started voice.
  render_for_test(400)
  for _ in 0..<10 {
    load_sine_for_test(slot)
  }
  fresh_store_for_test()
  assert_true(player_init_for_test())
  assert_eq(submit_for_test("s(\"breath\")"), Problem)
}

///|
test "loading scans the sampler pool for the waveform a sounding voice plays" {
  // A store with room for two one-second waveforms, so a third load needs a
  // replaced waveform's memory.
  fresh_store_for_test(capacity=96000)
  let ping = @palette.Catalog::standard().find("ping").unwrap().slot
  let load = () => {
    let result = sample_load_begin(ping, 48000, 1)
    if result == 0 {
      for _ in 0..<48000 {
        ignore(sample_load_append(0.5))
      }
      ignore(sample_load_commit())
    }
    result
  }
  assert_true(player_init_for_test())
  assert_eq(load(), 0)
  assert_eq(submit_for_test("s(\"ping\").slow(40)"), Accepted)
  render_for_test(4)
  // The voice plays the first waveform: the second load fits beside it,
  // and a third finds no free memory (3, the store's memory).
  assert_eq(load(), 0)
  assert_eq(load(), 3)
  // Without the scheduler graph no voice plays it, and the load fits.
  player_reset()
  assert_eq(load(), 0)
}

///|
test "loopAt scales sample playback to cycle duration and slice retriggers slices" {
  fresh_store_for_test()
  load_sine_for_test(@palette.Catalog::standard().find("ping").unwrap().slot)
  // Default tempo is 120 BPM (1 cycle = 2.0 s = 96,000 samples).
  // `ping` is a 1.0 s (48,000-sample) sine.
  // `loopAt(0.25)` targets 0.25 cycles = 0.5 s = 24,000 samples -> 2x playback rate.
  // So `end(0.1)` (4,800 waveform samples) finishes in 2,400 output samples with loopAt(0.25),
  // vs 4,800 output samples without loopAt.
  let plain_end = sample_score_energy("s(\"ping\").slow(40).end(0.1)")
  let looped_end = sample_score_energy("s(\"ping\").loopAt(0.25).end(0.1)")
  assert_true(plain_end > 10.0)
  assert_true((looped_end / plain_end - 0.5).abs() < 0.05)

  // `.slice(4, "0 2")` renders audible audio
  let sliced = sample_score_energy("s(\"ping\").slice(4, \"0 2\")")
  assert_true(sliced > 10.0)
}

///|
test "staging preserves fractional/endpoint roots and rejects invalid roots without mutating previous recordings" {
  fresh_store_for_test()
  let slot = sample_bank_count()
  let stage_row = (index : Int32, name : String, root : Double) => {
    sample_clear_name()
    for i in 0..<name.length() {
      sample_push_char(name[i].to_int())
    }
    sample_layout_stage(index, root)
  }
  assert_true(stage_row(0, "low_end", 0.0))
  assert_true(stage_row(1, "tuned", 60.25))
  assert_true(stage_row(2, "high_end", 127.0))
  assert_true(sample_layout_commit(3))
  assert_eq(sample_load_begin(slot + 1, 2, 1), 0)
  assert_eq(sample_load_append(0.5), 0)
  assert_eq(sample_load_append(0.25), 0)
  assert_true(sample_load_commit())

  for bad in [-0.01, 127.01, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_true(stage_row(0, "low_end", 0.0))
    assert_true(stage_row(1, "tuned", 60.25))
    assert_true(stage_row(2, "high_end", 127.0))
    assert_false(stage_row(3, "bad_root", bad))
    assert_false(sample_layout_commit(4))
    assert_false(sample_layout_commit(3))
  }
  // Previously committed recording and its slot remain loaded and playable.
  assert_true(sample_loaded(slot + 1))
  assert_eq(sample_load_begin(slot + 3, 1, 1), 1)
  fresh_store_for_test()
}
