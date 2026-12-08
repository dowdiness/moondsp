///|
fn new_test_engine() -> @clap_engine.ClapSynthEngine {
  @clap_engine.ClapSynthEngine(
    sample_rate=48000.0,
    max_block_size=128,
    max_voices=8,
  ) catch {
    error => abort("expected CLAP synth engine to initialize: \{error}")
  }
}

///|
fn abs_double(value : Double) -> Double {
  if value < 0.0 {
    -value
  } else {
    value
  }
}

///|
fn rendered_peak(
  engine : @clap_engine.ClapSynthEngine,
  frames : Int32,
) -> Double {
  let processed = engine.process(frames)
  for i in 0..<processed; peak = 0.0 {
    let l = abs_double(engine.left_sample(i))
    let r = abs_double(engine.right_sample(i))
    let next_l = if l > peak { l } else { peak }
    let next_peak = if r > next_l { r } else { next_l }
    continue next_peak
  } nobreak {
    peak
  }
}

///|
test "default synth template has the expected CLAP binding shape" {
  let template = @clap_engine.default_synth_template()
  @debug.assert_eq(template.length(), 6)
  // Each parameter a note starts from binds, so its node accepts it.
  let bindings : Array[@moondsp.ControlBinding[Int32]] = [
    @moondsp.ControlBinding::graph(key=0, node="note", param=Value),
    @moondsp.ControlBinding::graph(key=1, node="filter", param=Cutoff),
    @moondsp.ControlBinding::graph(key=2, node="filter", param=Q),
    @moondsp.ControlBinding::graph(key=3, node="gain", param=Amount),
  ]
  ignore(
    @moondsp.BoundTemplate::of(
      @moondsp.AnalyzedGraph::analyze(template),
      bindings,
    ),
  )
}

///|
test "engine initializes and renders silence before notes" {
  let engine = new_test_engine()
  @debug.assert_eq(engine.process(128), 128)
  @debug.assert_eq(engine.left_sample(0), 0.0)
  @debug.assert_eq(engine.right_sample(0), 0.0)
}

///|
test "engine rejects unsafe tiny sample rates" {
  match
    (Ok(@clap_engine.ClapSynthEngine(sample_rate=1.0)) catch { e => Err(e) }) {
    Err(@clap_engine.ClapEngineError::InvalidSampleRate) => ()
    _ => abort("expected invalid sample rate")
  }
}

///|
test "note on renders non-zero stereo samples and note off removes handle" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=7, key=69, velocity=1.0))
  let peak = rendered_peak(engine, 128)
  assert_true(peak > 0.000001)
  assert_true(engine.note_off(note_id=7, key=69))
  assert_true(!engine.note_off(note_id=7, key=69))
}

///|
test "note off with wildcard note id releases matching key" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=184, key=60, velocity=1.0))
  assert_true(engine.note_off(note_id=-1, key=60))
  assert_true(!engine.note_off(note_id=-1, key=60))
}

///|
test "note off with concrete note id respects specified key" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=7, key=69, velocity=1.0))
  assert_true(!engine.note_off(note_id=7, key=70))
  assert_true(engine.note_off(note_id=7, key=69))
}

///|
test "note off with wildcard note id releases stacked matching key" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=184, key=60, velocity=1.0))
  assert_true(engine.note_on(note_id=185, key=60, velocity=1.0))
  assert_true(engine.note_off(note_id=-1, key=60))
  assert_true(!engine.note_off(note_id=184, key=60))
  assert_true(!engine.note_off(note_id=185, key=60))
}

///|
test "fully wildcard note off releases all active notes" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=1, key=60, velocity=1.0))
  assert_true(engine.note_on(note_id=2, key=64, velocity=1.0))
  assert_true(engine.note_off(note_id=-1, key=-1))
  assert_true(!engine.note_off(note_id=-1, key=-1))
}

///|
test "voice stealing removes stale active note for stolen slot" {
  let engine = @clap_engine.ClapSynthEngine(
    sample_rate=48000.0,
    max_block_size=128,
    max_voices=1,
  ) catch {
    error => abort("expected one-voice engine: \{error}")
  }
  assert_true(engine.note_on(note_id=1, key=60, velocity=1.0))
  assert_true(engine.note_on(note_id=2, key=64, velocity=1.0))
  assert_true(!engine.note_off(note_id=1, key=60))
  assert_true(engine.note_off(note_id=2, key=64))
}

///|
fn engine_at(sample_rate : Double) -> @clap_engine.ClapSynthEngine {
  @clap_engine.ClapSynthEngine(sample_rate~, max_block_size=64, max_voices=2) catch {
    error => abort("expected CLAP synth engine to initialize: \{error}")
  }
}

///|
fn next_toward(x : Double, up : Bool) -> Double {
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
/// Each of `points` and its two neighbours, zeros, non-finite values, and
/// values spread from one span below `min` to one span above `max`.
fn gen_value_near(
  min : Double,
  max : Double,
  points : Array[Double],
) -> @cqc.Generator[Double] {
  let edges = [0.0, -0.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0]
  for point in points {
    edges.push(point)
    edges.push(next_toward(point, false))
    edges.push(next_toward(point, true))
  }
  let span = max - min
  @cqc.frequency([
    (3, @cqc.elements(edges)),
    (
      2,
      @cqc.int_range(-1000, 2001, inclusive=false).map(n => {
        min + span * n.to_double() / 1000.0
      }),
    ),
  ])
}

///|
/// The parameters `moondsp_clap.c` declares to the host, with their ranges.
let declared_params : Array[
  (Int32, Double, Double, (@clap_engine.ClapSynthEngine) -> Double),
] = [
  (
    @clap_engine.CLAP_PARAM_MASTER_GAIN,
    0.0,
    4.0,
    @clap_engine.ClapSynthEngine::master_gain,
  ),
  (
    @clap_engine.CLAP_PARAM_VOICE_GAIN,
    0.0,
    4.0,
    @clap_engine.ClapSynthEngine::voice_gain,
  ),
  (
    @clap_engine.CLAP_PARAM_CUTOFF_HZ,
    20.0,
    20000.0,
    @clap_engine.ClapSynthEngine::cutoff_hz,
  ),
  (
    @clap_engine.CLAP_PARAM_RESONANCE,
    0.05,
    32.0,
    @clap_engine.ClapSynthEngine::resonance,
  ),
  (@clap_engine.CLAP_PARAM_PAN, -1.0, 1.0, @clap_engine.ClapSynthEngine::pan),
]

///|
test "prop: a parameter takes exactly the values in its declared range below Nyquist" {
  let gen_rate = @cqc.elements([
    8000.0, 22050.0, 39999.0, 40000.0, 44100.0, 48000.0, 96000.0,
  ])
  let gen = gen_rate.flat_map(rate => {
    let gen_step = @cqc.int_range(
      -1,
      declared_params.length() + 1,
      inclusive=false,
    ).flat_map(index => {
      let (min, max) = match declared_params.get(index) {
        Some((_, min, max, _)) => (min, max)
        None => (0.0, 1.0)
      }
      gen_value_near(min, max, [min, max, rate * 0.5]).map(value => {
        (index, value)
      })
    })
    @cqc.int_range(1, 12, inclusive=false)
    .flat_map(n => gen_step.array_with_size(n))
    .map(steps => (rate, steps))
  })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (rate, steps) = t
      let engine = engine_at(rate)
      let expected = declared_params.map(p => (p.3)(engine))
      steps
      .iter()
      .all(step => {
        let (index, value) = step
        let (id, accepted) = match declared_params.get(index) {
          Some((id, min, max, _)) =>
            (
              id,
              value >= min &&
              value <= max &&
              (id != @clap_engine.CLAP_PARAM_CUTOFF_HZ || value < rate * 0.5),
            )
          None => (index, false)
        }
        if accepted {
          expected[index] = value
        }
        engine.set_param(id, value) == accepted &&
        declared_params.map(p => (p.3)(engine).reinterpret_as_int64()) ==
        expected.map(Double::reinterpret_as_int64)
      })
    }),
    max_success=300,
  )
}

///|
fn held_note(note_id : Int32, key : Int32) -> @clap_engine.ClapSynthEngine {
  let engine = engine_at(48000.0)
  guard engine.note_on(note_id~, key~, velocity=0.5) else {
    abort("expected the held note to start")
  }
  guard engine.process(32) == 32 else { abort("expected a 32-frame block") }
  engine
}

///|
fn renders_same(
  engine : @clap_engine.ClapSynthEngine,
  other : @clap_engine.ClapSynthEngine,
  frames : Int32,
) -> Bool {
  let rendered = engine.process(frames)
  guard rendered == other.process(frames) else { return false }
  for i in 0..<rendered {
    if engine.left_sample(i).reinterpret_as_int64() !=
      other.left_sample(i).reinterpret_as_int64() ||
      engine.right_sample(i).reinterpret_as_int64() !=
      other.right_sample(i).reinterpret_as_int64() {
      return false
    }
  }
  true
}

///|
test "prop: a note-on outside velocity [0, 1] starts nothing and keeps the key's note" {
  let gen = gen_value_near(0.0, 1.0, [0.0, 1.0])
    .zip(@cqc.int_range(0, 128, inclusive=false))
    .zip(@cqc.elements([-1, 5]))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let ((velocity, key), note_id) = t
      let engine = held_note(note_id, key)
      let untouched = held_note(note_id, key)
      let accepted = velocity >= 0.0 && velocity <= 1.0
      engine.note_on(note_id~, key~, velocity~) == accepted &&
      (
        accepted ||
        (renders_same(engine, untouched, 64) && engine.note_off(note_id~, key~))
      )
    }),
    max_success=200,
  )
}

///|
fn reads_silence(engine : @clap_engine.ClapSynthEngine, frames : Int32) -> Bool {
  for i in -1..<=frames {
    if engine.left_sample(i) != 0.0 || engine.right_sample(i) != 0.0 {
      return false
    }
  }
  true
}

///|
test "prop: process renders nothing for a frame count outside 1..max_block_size" {
  let max = 64
  let gen_count = @cqc.frequency([
    (2, @cqc.elements([0, -1, 1, max, max + 1, 2147483647, -2147483648])),
    (3, @cqc.int_range(-2 * max, 3 * max, inclusive=false)),
  ])
  @qc.quick_check(
    @qc.forall(gen_count.zip(@cqc.int_range(1, max + 1, inclusive=false)), t => {
      let (count, next) = t
      let engine = held_note(1, 69)
      let untouched = held_note(1, 69)
      let rendered = engine.process(count)
      if count >= 1 && count <= max {
        rendered == count &&
        untouched.process(count) == count &&
        renders_same(engine, untouched, next)
      } else {
        rendered == 0 &&
        reads_silence(engine, max) &&
        renders_same(engine, untouched, next)
      }
    }),
    max_success=200,
  )
}

///|
test "voice gain automation preserves held-note velocity" {
  let quiet = new_test_engine()
  assert_true(quiet.note_on(note_id=1, key=69, velocity=0.25))
  assert_true(quiet.set_voice_gain(1.0))
  let quiet_peak = rendered_peak(quiet, 128)
  let full = new_test_engine()
  assert_true(full.note_on(note_id=1, key=69, velocity=1.0))
  assert_true(full.set_voice_gain(1.0))
  let full_peak = rendered_peak(full, 128)
  assert_true(quiet_peak > 0.000001)
  assert_true(full_peak > 0.000001)
  assert_true(quiet_peak < full_peak * 0.5)
}

///|
test "host automation reaches a voice in its release tail" {
  let engine = new_test_engine()
  assert_true(engine.note_on(note_id=1, key=69, velocity=1.0))
  ignore(engine.process(128))
  assert_true(engine.note_off(note_id=1, key=69))
  assert_true(engine.set_pan(1.0))
  let frames = engine.process(128)
  let mut left = 0.0
  let mut right = 0.0
  for i in 0..<frames {
    let l = abs_double(engine.left_sample(i))
    let r = abs_double(engine.right_sample(i))
    if l > left {
      left = l
    }
    if r > right {
      right = r
    }
  }
  // Hard right: the releasing voice still sounds, and only on the right.
  assert_true(right > 0.000001)
  assert_true(left < right * 0.000001)
}
