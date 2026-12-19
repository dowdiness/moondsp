// #670. Two dry taps, no inserted history. All rates are cells per second.
// The host probe compiles this file verbatim alongside the #678 and #679 fixtures.

///|
priv struct DuetLinks {
  base_a : Double
  base_b : Double
  knee_hz : Double
  per_khz : Double
  per_rms : Double
  back : Double
}

///|
fn fixed_duet(a : Double, b : Double) -> DuetLinks {
  { base_a: a, base_b: b, knee_hz: 600, per_khz: 0, per_rms: 0, back: 0, }
}

///|
priv enum DuetRoute {
  Open
  Bright
  BothWays
  ByRms
}

///|
fn duet_links(route : DuetRoute, strong : Bool) -> DuetLinks {
  let base = fixed_duet(8, 6.5)
  let forward = if strong { 14.0 } else { 2.25 }
  match route {
    Open => base
    Bright => { ..base, per_khz: forward, }
    BothWays =>
      { ..base, per_khz: forward, back: if strong { 90.0 } else { 32.0 }, }
    // Match Bright's mean B rate on the unedited 12 s score in each regime.
    ByRms =>
      { ..base, per_rms: if strong { 5.758777316 } else { 0.936922502 }, }
  }
}

///|
/// Three inharmonic, decaying modes. A new strike replaces the previous tail.
priv struct MetalMode {
  osc : @dsp.Oscillator
  step : @dsp.PhaseStep
  amp : Burst
  gain : Float
}

///|
fn MetalMode::MetalMode(hz : Float, gain : Float, tau : Int32) -> MetalMode {
  {
    osc: @dsp.Oscillator(),
    step: @dsp.PhaseStep::from_float_turns(hz / 48000.0F),
    amp: Burst(tau, 8 * tau),
    gain,
  }
}

///|
fn MetalMode::strike(self : MetalMode, v : Float) -> Unit {
  self.osc.reset()
  self.amp.start(self.gain * v)
}

///|
fn MetalMode::tick(self : MetalMode) -> Float {
  if self.amp.left == 0 {
    0.0F
  } else {
    self.amp.tick() * self.osc.tick_sine(step=self.step)
  }
}

///|
priv struct DuetPart {
  score : FixedArray[Float]
  meter : ControlMeter
  base : Double
  mut rate : Double
  mut phase : Double
  mut steps : Int32
  mut cell : Int32
  mut velocity : Float
  mut dry : Float
  mut rms : Double
  mut hz : Double
}

///|
fn DuetPart::DuetPart(score : FixedArray[Float], base : Double) -> DuetPart {
  guard base >= 2.0 && base <= 24.0 else { abort("invalid duet rate") }
  {
    score,
    base,
    meter: ControlMeter(48000, 0),
    rate: base,
    phase: 48000,
    steps: 0,
    cell: -1,
    velocity: 0,
    dry: 0,
    rms: 0,
    hz: 0,
  }
}

///|
fn DuetPart::reset(self : DuetPart) -> Unit {
  self.meter.reset()
  self.rate = self.base
  self.phase = 48000
  self.steps = 0
  self.cell = -1
  self.velocity = 0
  self.dry = 0
  self.rms = 0
  self.hz = 0
}

///|
/// Read before advancing, including cell zero. A rest leaves the tail alone.
fn DuetPart::read(self : DuetPart) -> Unit {
  self.cell = -1
  self.velocity = 0
  if self.phase >= 48000.0 {
    self.phase -= 48000.0
    self.cell = self.steps
    self.velocity = self.score[self.steps % self.score.length()]
    self.steps += 1
  }
}

///|
fn DuetPart::measure(self : DuetPart) -> Bool {
  guard self.meter.observe(self.dry) else { return false }
  self.rms = self.meter.rms()
  self.hz = self.meter.brightness_hz()
  true
}

///|
priv struct Duet {
  a : DuetPart
  b : DuetPart
  drum : PmDrum[StraightPM]
  low : MetalMode
  mid : MetalMode
  high : MetalMode
  links : DuetLinks
  edit : Bool
  mute_a : Bool
  reverse : Bool
  blend : Double
  mut changed : Bool
}

///|
fn Duet::Duet(
  links : DuetLinks,
  edit~ : Bool,
  mute_a~ : Bool = false,
  reverse~ : Bool = false,
) -> Duet {
  {
    a: DuetPart(drum_score(), links.base_a),
    b: DuetPart(
      [0.65, 0, 0.40, 0.95, 0, 0.36, 0, 0.55, 0.86, 0, 0.42, 0.30],
      links.base_b,
    ),
    drum: PmDrum(StraightPM()),
    low: MetalMode(1237, 0.30, 660),
    mid: MetalMode(2179, 0.17, 350),
    high: MetalMode(3293, 0.10, 177),
    links,
    edit,
    mute_a,
    reverse,
    blend: 1.0 - @math.exp(-1.0 / 12.0),
    changed: false,
  }
}

///|
fn Duet::reset(self : Duet) -> Unit {
  self.a.reset()
  self.b.reset()
  self.drum.strike(0)
  self.low.strike(0)
  self.mid.strike(0)
  self.high.strike(0)
  self.changed = false
}

///|
fn Duet::bass(self : Duet) -> Unit {
  let a = self.a
  a.read()
  self.changed = false
  if a.velocity > 0 {
    self.drum.strike(a.velocity)
    if self.edit && a.cell == 16 {
      self.drum.index.start(1.35F * a.velocity)
      self.changed = true
    }
  }
  a.dry = self.drum.tick()
  a.phase += a.rate
}

///|
fn Duet::metal(self : Duet) -> Unit {
  let b = self.b
  b.read()
  if b.velocity > 0 {
    self.low.strike(b.velocity)
    self.mid.strike(b.velocity)
    self.high.strike(b.velocity)
  }
  b.dry = self.low.tick() + self.mid.tick() + self.high.tick()
  b.phase += b.rate
}

///|
fn Duet::tick(self : Duet, n : Int32, log : DuetLog?) -> Float {
  if self.reverse {
    self.metal()
    self.bass()
  } else {
    self.bass()
    self.metal()
  }
  let a = self.a
  let b = self.b
  let ready = if self.reverse { b.measure() } else { a.measure() }
  let other = if self.reverse { a.measure() } else { b.measure() }
  // These readouts must coincide. Even the trap avoids lazy Wasm strings.
  guard ready == other else { panic() }
  if log is Some(t) {
    t.a.put(n, a, ready)
    t.b.put(n, b, ready)
    if self.changed {
      t.edit_at = n
      t.edits += 1
    }
  }
  if ready {
    // Ignore the residual brightness of the tail without an RMS gate.
    let k = self.links
    let khz = (a.hz - k.knee_hz).max(0.0) / 1000.0
    let to_a = k.base_a + k.back * b.rms
    let to_b = k.base_b + k.per_khz * khz + k.per_rms * a.rms
    a.rate += self.blend * (to_a.clamp(min=2.0, max=24.0) - a.rate)
    b.rate += self.blend * (to_b.clamp(min=2.0, max=24.0) - b.rate)
  }
  0.70F * (if self.mute_a { b.dry } else { a.dry + b.dry })
}

///|
fn Duet::block(
  self : Duet,
  output : FixedArray[Float],
  start : Int32,
  end : Int32,
  log : DuetLog?,
  reset_at~ : Int32 = -1,
) -> Unit {
  for n in start..<end {
    if n == reset_at {
      self.reset()
    }
    output[n] = self.tick(n, log)
  }
}

///|
/// Caller-owned traces. Each entry is a value already used by the render.
/// A step of -1 means no crossing. A zero-velocity crossing records a rest.
priv struct DuetTrack {
  dry : FixedArray[Float]
  phase : FixedArray[Double]
  rate : FixedArray[Double]
  cell : FixedArray[Int32]
  velocity : FixedArray[Float]
  at : FixedArray[Int32]
  rms : FixedArray[Double]
  hz : FixedArray[Double]
  mut ticks : Int32
}

///|
fn DuetTrack::DuetTrack(n : Int32) -> DuetTrack {
  {
    dry: FixedArray::make(n, @float.not_a_number),
    phase: FixedArray::make(n, -1.0),
    rate: FixedArray::make(n, -1.0),
    cell: FixedArray::make(n, -2),
    velocity: FixedArray::make(n, @float.not_a_number),
    at: FixedArray::make(n / 48, -1),
    rms: FixedArray::make(n / 48, -1.0),
    hz: FixedArray::make(n / 48, -1.0),
    ticks: 0,
  }
}

///|
fn DuetTrack::put(
  self : DuetTrack,
  n : Int32,
  p : DuetPart,
  ready : Bool,
) -> Unit {
  self.dry[n] = p.dry
  self.phase[n] = p.phase
  self.rate[n] = p.rate
  self.cell[n] = p.cell
  self.velocity[n] = p.velocity
  if ready {
    let j = self.ticks
    self.at[j] = n
    self.rms[j] = p.rms
    self.hz[j] = p.hz
    self.ticks += 1
  }
}

///|
priv struct DuetLog {
  a : DuetTrack
  b : DuetTrack
  mut edit_at : Int32
  mut edits : Int32
}

///|
fn DuetLog::DuetLog(n : Int32) -> DuetLog {
  { a: DuetTrack(n), b: DuetTrack(n), edit_at: -1, edits: 0, }
}
