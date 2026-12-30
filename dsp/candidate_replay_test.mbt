// #395. Reference calculations do not use TrialStage, Chain or Callbacks.

///|
fn[T : TrialStage] play_branches(p : BranchProbe, left : T, right : T) -> Unit {
  let mut cursor = 0
  let mut mode = Play
  let mut start = 0
  for i, size in p.blocks {
    let end = (start + size).min(p.x.length())
    for n in start..<end {
      while cursor < p.ops.length() && p.ops[cursor].0 == n {
        match p.ops[cursor].1 {
          Reset => left.reset()
          Set(m) => mode = m
        }
        cursor += 1
      }
      if p.right_first {
        p.right[n] = right.tick(p.y[n])
      }
      let dry = if mode is Freeze { 0.0F } else { left.tick(p.x[n]) }
      if !p.right_first {
        p.right[n] = right.tick(p.y[n])
      }
      let out = if mode is Mute { 0.0F } else { dry }
      p.left[n] = out
      if p.recording.length() > 0 {
        p.recording[n] = out
      }
    }
    p.consumed[i] = cursor
    start = end
  }
}

///|
fn[T : TrialStage] check_branches(make : () -> T) -> Unit raise {
  let streams = composition_inputs()
  let scores : Array[Array[(Int32, BranchOp)]] = [
    [],
    [(0, Set(Mute)), (1, Reset), (3, Set(Play))],
    [(1, Set(Freeze)), (2, Reset), (3, Set(Play))],
    [(1, Set(Mute)), (2, Set(Freeze)), (3, Set(Play))],
    [(1, Set(Freeze)), (1, Set(Mute)), (3, Set(Play)), (7, Reset)],
  ]
  for k, x in streams {
    let y = streams[63 - k]
    for ops in scores {
      for blocks in [[7], [1, 1, 1, 1, 1, 1, 1], [0, 1, 0, 2, 0, 3, 4]] {
        for right_first in [true, false] {
          for record in [false, true] {
            let p = BranchProbe(x, y, ops, blocks, right_first~, record~)
            p.check(render=probe => play_branches(probe, make(), make()))
          }
        }
      }
    }
  }
  // Constructing twice above is essential. Aliasing consumes two ticks.
  let both = make()
  let p = BranchProbe([1.0], [1.0], [], [1])
  play_branches(p, both, both)
  assert_eq(p.left[0], 0.0F)
  assert_eq(p.right[0], 1.0F)
  assert_eq(both.tick(0.0F), 1.5F)
}

///|
test "candidate branches share one value and reset only the addressed instance" {
  check_branches(() => DirectEcho::{ tap: Tap(), level: Level(1.0), })
  check_branches(() => Chain(Tap(), Level(1.0)))
  check_branches(() => Callbacks(Tap()).then(Callbacks(Level(1.0))))
  check_branches(() => Callbacks(Chain(Tap(), Level(1.0))))
}

///|
const TRIAL_RESET : Int32 = 317

///|
fn[T : TrialStage] replay_stage(
  stage : T,
  name : String,
  x : FixedArray[Float],
  expected : FixedArray[Float],
) -> Unit raise {
  let y = FixedArray::make(x.length(), @float.not_a_number)
  for
    i, blocks in [
      [1],
      [64],
      [128],
      [256],
      [0, 31, 512, 79, 1, 131],
      [317, 0, 1, 4],
    ] {
    if i > 0 {
      stage.reset()
    }
    y.fill(@float.not_a_number)
    let mut start = 0
    for j = 0; start < x.length(); j = (j + 1) % blocks.length() {
      let end = (start + blocks[j]).min(x.length())
      if start <= TRIAL_RESET && TRIAL_RESET < end {
        trial_block(stage, x, y, start, TRIAL_RESET)
        stage.reset()
        start = TRIAL_RESET
      }
      trial_block(stage, x, y, start, end)
      start = end
    }
    check_clock_audio(
      expected[:],
      y[:],
      "\{name}, trial_input(\{x.length()}), reset \{TRIAL_RESET}, blocks \{repr(blocks)}",
    )
  }
}

///|
test "short feedback and one-pole candidates follow scalar recurrences through reset and continuation" {
  let x = trial_input(4099)
  let echo = echo_trace(x, ops=[(TRIAL_RESET, Reset)])
  let filter = FixedArray::make(x.length(), 0.0F)
  let g = Float::from_double(@math.exp(-1.0 / 240.0))
  for n, input in x {
    echo[n] *= 0.75F
    let prev = if n == 0 || n == TRIAL_RESET { 0.0F } else { filter[n - 1] }
    filter[n] = g * prev + (1.0F - g) * (0.75F * input)
  }
  let level = Level(0.75)
  replay_stage(DirectEcho::{ tap: Tap(), level, }, "direct echo", x, echo)
  replay_stage(Chain(Tap(), level), "generic echo", x, echo)
  replay_stage(Callbacks(Chain(Tap(), level)), "wrapped echo", x, echo)
  replay_stage(
    Callbacks(Tap()).then(Callbacks(level)),
    "function echo",
    x,
    echo,
  )
  replay_stage(
    DirectFilter::{ level, pole: Pole(0.005), },
    "direct pole",
    x,
    filter,
  )
  replay_stage(Chain(level, Pole(0.005)), "generic pole", x, filter)
  replay_stage(Callbacks(Chain(level, Pole(0.005))), "wrapped pole", x, filter)
  replay_stage(
    Callbacks(level).then(Callbacks(Pole(0.005))),
    "function pole",
    x,
    filter,
  )
}

///|
/// In this fixture all offsets lie in [-1/4, 1/4]. Convert through Double
/// and index the *unmodulated* phase by age, without a mutable accumulator.
fn trial_phase(age : Int32, hz : Double, offset : Float) -> UInt32 {
  let units = (4294967296.0 * hz / 48000.0).to_int().reinterpret_as_uint()
  let shift = (4294967296.0 * offset.to_double()).to_int().reinterpret_as_uint()
  age.reinterpret_as_uint() * units + shift
}

///|
test "candidate phasor and two-operator PM read offsets without accumulating them" {
  let x = trial_input(4099)
  let ramp = FixedArray::make(x.length(), 0.0F)
  let pm = FixedArray::make(x.length(), 0.0F)
  for n, input in x {
    let age = if n < TRIAL_RESET { n } else { n - TRIAL_RESET }
    let phase = trial_phase(age, 220.0, 0.125F * input)
    let folded = if phase < 0x80000000U { phase } else { 0U - phase }
    ramp[n] = Float::from_double(folded.to_double() / 1073741824.0 - 1.0)
    let m = @trig.sine_of_q32(trial_phase(age, 660.0, input))
    pm[n] = @trig.sine_of_q32(trial_phase(age, 220.0, 0.1875F * m))
  }
  let depth = Level(0.125)
  let triangle = () => PhaseRead(Triangle, 220.0)
  replay_stage(
    DirectPhasor::{ depth, ramp: triangle(), },
    "direct phasor",
    x,
    ramp,
  )
  replay_stage(Chain(depth, triangle()), "generic phasor", x, ramp)
  replay_stage(Callbacks(Chain(depth, triangle())), "wrapped phasor", x, ramp)
  replay_stage(
    Callbacks(depth).then(Callbacks(triangle())),
    "function phasor",
    x,
    ramp,
  )
  let index = Level(0.1875)
  let modulator = () => PhaseRead(Sine, 660.0)
  let carrier = () => PhaseRead(Sine, 220.0)
  replay_stage(
    DirectPM::{ modulator: modulator(), index, carrier: carrier(), },
    "direct PM",
    x,
    pm,
  )
  replay_stage(Chain(Chain(modulator(), index), carrier()), "generic PM", x, pm)
  replay_stage(
    Callbacks(Chain(Chain(modulator(), index), carrier())),
    "wrapped PM",
    x,
    pm,
  )
  replay_stage(
    Callbacks(modulator()).then(Callbacks(index)).then(Callbacks(carrier())),
    "function PM",
    x,
    pm,
  )
}
