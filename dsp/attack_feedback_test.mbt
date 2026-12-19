// #670. Two voices with independent clocks. Only measured dry sound crosses
// between them. The score and the applied changes are visible to the recorder.

///|
priv enum ReplyRoute {
  NoReply
  FollowRms
  Pulse
  Interval
  Hybrid
  Colour
}

///|
priv struct ReplyScore {
  bass : FixedArray[Float]
  bars : FixedArray[Int32]
  a : FixedArray[Float]
  b : FixedArray[Float]
  keys : FixedArray[Int32]
}

///|
/// One bar for measurement. The downbeat at cell 16 in the second bar
/// changes velocity. The notes and rests never depend on the route.
fn reply_pattern() -> ReplyScore {
  {
    bass: [groove_hz(36), groove_hz(43), groove_hz(39), groove_hz(46)],
    bars: [0, 0, 0, 1, 0, 2, 1, 0, 0, 3, 0, 1, 0, 0, 0, 2],
    a: [1, 0, 0.55, 0, 0.83, 0, 0, 0.41, 1, 0, 0.6, 0, 0.92, 0.38, 0, 0],
    b: [0, 0.9, 0, 0.6, 0, 0.85, 0.38, 0, 0, 0.9, 0, 0.6, 0, 0.8, 0, 0.46],
    keys: [60, 63, 67, 70],
  }
}

///|
priv struct ReplyLane {
  part : DuetPart
  ear : AttackDetector
  mut pulse : Bool
  mut offset : Int32
}

///|
fn ReplyLane::ReplyLane(
  score : FixedArray[Float],
  rule : AttackRule,
) -> ReplyLane {
  {
    part: DuetPart(score, 8),
    ear: AttackDetector(rule),
    pulse: false,
    offset: 0,
  }
}

///|
fn ReplyLane::reset(s : ReplyLane) -> Unit {
  s.part.reset()
  s.ear.reset()
  s.pulse = false
  s.offset = 0
}

///|
fn ReplyLane::listen(s : ReplyLane) -> Bool {
  let ready = s.part.measure()
  s.pulse = ready && s.ear.read(s.part.rms)
  ready
}

///|
/// Target displacement in thousandths of a cell. Negative means late.
/// An accepted pulse has a finite life. Only the interval route remembers
/// the last pair of attacks through the space between them.
fn reply_bend(
  route : ReplyRoute,
  rms : Double,
  hz : Double,
  age : Int32,
  gap : Int32,
  to_b~ : Bool,
) -> Int32 {
  let level = (rms * (if to_b { 1400.0 } else { 2500.0 })).to_int().min(480)
  let live = if to_b { 190 } else { 100 }
  let push = if age >= 0 && age < live { 384 } else { 0 }
  match route {
    NoReply => 0
    FollowRms => -level
    Pulse => -push
    Interval =>
      if gap == 0 {
        0
      } else {
        ((250 - gap) * 2).clamp(min=-400, max=400)
      }
    Hybrid => -(push + level) / 2
    Colour =>
      if !to_b {
        -level
      } else if rms < 0.01 {
        0
      } else {
        -(hz * 0.8).to_int().min(480)
      }
  }
}

///|
/// At 48 kHz, one extra cell/s for a millisecond advances 48 phase units,
/// exactly one thousandth of a cell. Pay back any offset at a bounded
/// rate. With an anchor, the last 100 ms are enough even at the limit.
fn ReplyLane::steer(s : ReplyLane, goal : Int32) -> Unit {
  s.offset += s.part.rate.to_int() - 8
  let change = (goal - s.offset).clamp(min=-6, max=6)
  s.part.rate = (8 + change).to_double()
}

///|
priv struct ReplyTrack {
  audio : DuetTrack
  pulse : FixedArray[Bool]
  interval : FixedArray[Int32]
}

///|
fn ReplyTrack::ReplyTrack(n : Int32) -> ReplyTrack {
  {
    audio: DuetTrack(n),
    pulse: FixedArray::make(n / 48, false),
    interval: FixedArray::make(n / 48, -1),
  }
}

///|
fn ReplyTrack::put(
  t : ReplyTrack,
  n : Int32,
  s : ReplyLane,
  ready : Bool,
) -> Unit {
  let k = t.audio.ticks
  t.audio.put(n, s.part, ready)
  if ready {
    t.pulse[k] = s.pulse
    t.interval[k] = s.ear.interval_ms
  }
}

///|
priv struct ReplyTrace {
  a : ReplyTrack
  b : ReplyTrack
}

///|
fn ReplyTrace::ReplyTrace(n : Int32) -> ReplyTrace {
  { a: ReplyTrack(n), b: ReplyTrack(n), }
}

///|
priv struct Reply {
  a : ReplyLane
  b : ReplyLane
  bass : FixedArray[Float]
  bars : FixedArray[Int32]
  skin : DrumHead
  tap : DrumHead
  chimes : FixedArray[Chime]
  route : ReplyRoute
  edit : Bool
  back : Bool
  anchor : Bool
  reverse : Bool
  monitor : Float
  mut elapsed : Int32
}

///|
fn Reply::Reply(
  score : ReplyScore,
  route : ReplyRoute,
  edit~ : Bool,
  back~ : Bool = true,
  anchor~ : Bool = false,
  accents~ : Bool = false,
  ring~ : Bool = false,
  reverse~ : Bool = false,
  monitor~ : Float = 1.0,
) -> Reply {
  // Keep the soft bass note audible even when it does not open the gate.
  let a = AttackRule(
    past=1.5,
    low=0.003,
    high=if accents { 0.19 } else { 0.055 },
    gap_ms=50,
  )
  let b = if accents {
    AttackRule(past=1.5, low=0.003, high=0.105, gap_ms=50)
  } else {
    relative_rise()
  }
  {
    a: ReplyLane(score.a, a),
    b: ReplyLane(score.b, b),
    bass: score.bass,
    bars: score.bars,
    skin: DrumHead(false),
    tap: DrumHead(true),
    chimes: score.keys.map(key => Chime(key, !ring)),
    route,
    edit,
    back,
    anchor,
    reverse,
    monitor,
    elapsed: 0,
  }
}

///|
fn Reply::reset(d : Reply) -> Unit {
  d.a.reset()
  d.b.reset()
  d.skin.start(0, 0, false)
  d.tap.start(0, 0, false)
  for c in d.chimes {
    c.strike(0)
  }
  d.elapsed = 0
}

///|
fn Reply::drum(d : Reply) -> Unit {
  let a = d.a.part
  a.read()
  if a.velocity > 0 {
    if a.cell == 16 {
      a.velocity = if d.edit { 1.0F } else { 0.10F }
    }
    let head = if a.cell % 4 == 0 { d.skin } else { d.tap }
    head.start(d.bass[a.cell % d.bass.length()], a.velocity, false)
  }
  a.dry = d.skin.tick() + d.tap.tick()
  a.phase += a.rate
}

///|
fn Reply::metal(d : Reply) -> Unit {
  let b = d.b.part
  b.read()
  if b.velocity > 0 {
    d.chimes[d.bars[b.cell % d.bars.length()]].strike(b.velocity)
  }
  let mut y = 0.0F
  for c in d.chimes {
    y += c.tick()
  }
  b.dry = y
  b.phase += b.rate
}

///|
fn Reply::tick(d : Reply, n : Int32, log : ReplyTrace?) -> Float {
  if d.reverse {
    d.metal()
    d.drum()
  } else {
    d.drum()
    d.metal()
  }
  let first = if d.reverse { d.b } else { d.a }
  let last = if d.reverse { d.a } else { d.b }
  let ready = first.listen()
  guard last.listen() == ready else { panic() }
  if log is Some(t) {
    t.a.put(n, d.a, ready)
    t.b.put(n, d.b, ready)
  }
  if ready {
    d.elapsed = (d.elapsed + 1) % 500
    let home = d.anchor && d.elapsed >= 400
    let to_b = if home {
      0
    } else {
      reply_bend(
        d.route,
        d.a.part.rms,
        d.a.part.hz,
        d.a.ear.age_ms,
        d.a.ear.interval_ms,
        to_b=true,
      )
    }
    let to_a = if home || !d.back {
      0
    } else {
      reply_bend(
        d.route,
        d.b.part.rms,
        d.b.part.hz,
        d.b.ear.age_ms,
        d.b.ear.interval_ms,
        to_b=false,
      )
    }
    d.b.steer(to_b)
    d.a.steer(to_a)
  }
  0.62F * (d.monitor * d.a.part.dry + d.b.part.dry)
}

///|
fn Reply::block(
  d : Reply,
  output : FixedArray[Float],
  start : Int32,
  end : Int32,
  log : ReplyTrace?,
  reset_at~ : Int32 = -1,
) -> Unit {
  for n in start..<end {
    if n == reset_at {
      d.reset()
    }
    output[n] = d.tick(n, log)
  }
}
