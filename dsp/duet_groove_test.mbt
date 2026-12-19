// #670. Two listening scores at 120 BPM. Independent sub-beat clocks return
// to the pulse by integration, without resetting either phase on a beat.

///|
const GROOVE_FRAMES : Int32 = 768000

///|
priv struct GrooveClock {
  mut phase : Int32
  mut speed : Int32
  mut cell : Int32
  mut turn : Bool
  mut ticks_left : Int32
}

///|
/// Factors 7, 11 and 13 allow integer speeds for swing and both transitions.
const PULSE_UNIT : Int32 = 48000 * 7 * 11 * 13

///|
fn GrooveClock::GrooveClock() -> GrooveClock {
  { phase: PULSE_UNIT, speed: 0, cell: -1, turn: false, ticks_left: 0, }
}

///|
fn GrooveClock::reset(d : GrooveClock) -> Unit {
  d.phase = PULSE_UNIT
  d.speed = 0
  d.cell = -1
  d.turn = false
  d.ticks_left = 0
}

///|
fn GrooveClock::cross(d : GrooveClock) -> Bool {
  guard d.phase >= PULSE_UNIT else { return false }
  d.phase -= PULSE_UNIT
  d.cell += 1
  true
}

///|
/// Set the rate for the remainder of this cell. Never set the phase.
fn GrooveClock::aim(d : GrooveClock, frames : Int32) -> Unit {
  let left = PULSE_UNIT - d.phase
  guard left > 0 && left % frames == 0 else { panic() }
  d.speed = left / frames
}

///|
fn GrooveClock::due(d : GrooveClock) -> Bool {
  guard d.ticks_left > 0 else { return false }
  d.ticks_left -= 1
  d.ticks_left == 0
}

///|
fn groove_hz(key : Int32) -> Float {
  Float::from_double(440.0 * @math.pow(2.0, (key - 69).to_double() / 12.0))
}

///|
/// Low drum and a shorter pickup. Keep the modulator on the read side.
priv struct DrumHead {
  tone : StraightPM
  body : Burst
  depth : Burst
  sweep : Burst
  mut base : Float
}

///|
fn DrumHead::DrumHead(short : Bool) -> DrumHead {
  {
    tone: StraightPM(),
    body: if short {
      Burst(1260, 3800)
    } else {
      Burst(3350, 11700)
    },
    depth: Burst(740, 3600),
    sweep: Burst(560, 3600),
    base: 0,
  }
}

///|
fn DrumHead::start(
  s : DrumHead,
  hz : Float,
  level : Float,
  edit : Bool,
) -> Unit {
  s.base = hz / 48000.0F
  DrumTone::rewind(s.tone)
  s.body.start(0.72F * level)
  s.depth.start((if edit { 0.72F } else { 0.14F }) * level)
  s.sweep.start(157.0F / 48000.0F * level)
}

///|
fn DrumHead::tick(s : DrumHead) -> Float {
  guard s.body.left > 0 else { return 0.0F }
  let release = (Float::from_int(s.body.left) / 800.0F).min(1.0F)
  let step = s.base + s.sweep.tick()
  DrumTone::sample(s.tone, step, s.depth.tick(), release * s.body.tick())
}

///|
/// Individually ringing, inharmonic bars. Fundamental, octave, twelfth,
/// and short upper modes excited by the mallet.
priv struct Chime {
  modes : FixedArray[MetalMode]
  mut age : Int32
}

///|
fn Chime::Chime(key : Int32, club : Bool) -> Chime {
  let hz = groove_hz(key)
  {
    modes: [
      MetalMode(hz, 0.32, if club { 2150 } else { 3620 }),
      MetalMode(2.003F * hz, 0.14, if club { 1140 } else { 2700 }),
      MetalMode(3.016F * hz, 0.085, 1340),
      MetalMode(4.19F * hz, 0.095, 660),
      MetalMode(5.43F * hz, 0.09, 510),
      MetalMode(7.24F * hz, 0.085, 390),
      MetalMode(9.63F * hz, 0.065, 285),
    ],
    age: 18000,
  }
}

///|
fn Chime::strike(c : Chime, level : Float) -> Unit {
  for mode in c.modes {
    mode.strike(level)
  }
  c.age = if level == 0 { 18000 } else { 0 }
}

///|
fn Chime::tick(c : Chime) -> Float {
  guard c.age < 18000 else { return 0.0F }
  let attack = (Float::from_int(c.age) / 36.0F).min(1.0F)
  let release = (Float::from_int(18000 - c.age) / 3600.0F).min(1.0F)
  let mut y = 0.0F
  for mode in c.modes {
    y += mode.tick()
  }
  c.age += 1
  y * attack * release
}

///|
priv struct Groove {
  a : GrooveClock
  b : GrooveClock
  bass : FixedArray[Float]
  metal : FixedArray[Int32]
  skin : DrumHead
  tap : DrumHead
  bars : FixedArray[Chime]
  heard_a : ControlMeter
  heard_b : ControlMeter
  swing : Int32
  edit : Bool
  forward : Bool
  back : Bool
  mut dry_a : Float
  mut dry_b : Float
}

///|
/// Each row is a 4/4 bar. A uses MIDI keys in pairs. B uses indices into
/// the tuned bars in threes. Zero rests, negative numbers are ghost notes.
fn Groove::Groove(
  club~ : Bool,
  edit~ : Bool,
  forward~ : Bool = true,
  back~ : Bool = true,
) -> Groove {
  let keys : FixedArray[Int32] = if club {
    [
      36, 43, 36, 0, 36, -48, 36, 0, // 1
       36, 43, 36, -46, 36, 0, 36, 43, // 2
       32, 0, 32, 39, 32, 0, 32, -44, // 3
       34, 41, 34, 0, 50, 46, 0, 43, // 4
       36, 43, 36, 0, 36, -48, 36, 0, // 5
       36, 43, 36, -46, 39, 0, 39, 43, // 6
       32, 0, 32, 39, 46, 41, 34, 46, // 7
       36, 43, 36, 0, 36, 0, 0, 0, // 8
    ]
  } else {
    [
      38, 45, 0, 0, 38, 0, 0, -48, // 1
       38, 45, 0, 0, 36, 0, 31, -43, // 2
       34, 41, 0, 0, 34, 0, 0, -45, // 3
       48, 43, 0, 45, 36, 0, 0, 0, // 4
       38, 45, 0, 0, 38, 0, 0, -48, // 5
       41, 48, 0, 0, 41, 0, 36, -43, // 6
       31, 43, 0, -46, 50, 45, 0, 0, // 7
       38, 45, 0, 0, 38, 0, 0, 0, // 8
    ]
  }
  let notes : FixedArray[Int32] = if club {
    [
      0, 3, 5, 7, -4, 0, 0, 3, -2, 6, 0, 0, // 1
       0, 3, 5, 7, 0, -6, 0, 3, 4, 2, -3, 0, // 2
       0, 4, -5, 6, 0, 3, 0, -2, 1, 4, 0, -5, // 3
       0, 2, 3, 5, 0, -4, 0, 3, 4, 0, 0, 0, // 4
       0, 3, 5, 7, -4, 0, 0, 3, -2, 6, 0, 0, // 5
       0, 3, 5, 7, -6, 0, 0, 4, 6, 7, 0, -3, // 6
       0, 4, 5, 6, 0, 3, 0, 2, 3, 5, -6, 7, // 7
       0, 3, 5, 7, 0, 4, 1, 0, 0, 0, 0, 0, // 8
    ]
  } else {
    [
      0, 4, 5, 6, 0, 0, 0, -3, 4, 2, 0, 0, // 1
       0, 4, 5, 6, 0, 3, 0, 2, 0, 1, 0, -3, // 2
       0, 2, 4, 5, 0, 0, 0, -4, 2, 1, 0, 0, // 3
       0, 3, 5, 4, 0, -3, 0, 2, 1, 0, 0, 0, // 4
       0, 4, 5, 6, 0, 0, 0, 7, 6, 5, 0, -2, // 5
       0, 4, 6, 7, 0, 5, 0, -4, 3, 2, 0, 0, // 6
       0, 3, 4, 5, 0, 6, 0, 5, 4, 3, 0, -5, // 7
       0, 4, 5, 6, 0, -4, 1, 0, 0, 0, 0, 0, // 8
    ]
  }
  let scale : FixedArray[Int32] = if club {
    [60, 63, 65, 67, 70, 72, 75]
  } else {
    [62, 65, 67, 69, 72, 74, 77]
  }
  {
    a: GrooveClock(),
    b: GrooveClock(),
    bass: keys.map(k => {
      if k == 0 {
        0.0F
      } else if k < 0 {
        -groove_hz(-k)
      } else {
        groove_hz(k)
      }
    }),
    metal: notes,
    skin: DrumHead(false),
    tap: DrumHead(true),
    bars: scale.map(k => Chime(k, club)),
    heard_a: ControlMeter(48000, 0),
    heard_b: ControlMeter(48000, 0),
    swing: if club {
      720
    } else {
      0
    },
    edit,
    forward,
    back,
    dry_a: 0,
    dry_b: 0,
  }
}

///|
fn Groove::reset(g : Groove) -> Unit {
  g.a.reset()
  g.b.reset()
  g.heard_a.reset()
  g.heard_b.reset()
  g.skin.start(0, 0, false)
  g.tap.start(0, 0, false)
  for bar in g.bars {
    bar.strike(0)
  }
  g.dry_a = 0
  g.dry_b = 0
}

///|
/// A crosses twice per quarter. The second cell is at 1/2 or 5/6.
fn Groove::drum(g : Groove) -> Unit {
  let a = g.a
  if a.cross() {
    let lead = a.cell % 2 == 0
    if lead {
      a.ticks_left = 200
      a.turn = false
    }
    a.aim(if a.turn { 4000 } else { 12000 })
    let key = g.bass[a.cell % g.bass.length()]
    if key != 0 {
      let s = if lead { g.skin } else { g.tap }
      let level = if key < 0 {
        0.35F
      } else if lead {
        if a.cell % 4 == 0 {
          1.0F
        } else {
          0.86F
        }
      } else {
        0.65F
      }
      s.start(key.abs(), level, g.edit && a.cell == 8)
    }
  }
  g.dry_a = g.skin.tick() + g.tap.tick()
  a.phase += a.speed
}

///|
/// B normally divides the quarter 1:2:1, with a 15 ms swing in Night.
/// The turn gives all three cells the same duration.
fn Groove::chimes(g : Groove) -> Unit {
  let b = g.b
  if b.cross() {
    let pos = b.cell % 3
    if pos == 0 {
      b.ticks_left = 20
      b.turn = false
    }
    b.aim(
      if b.turn {
        8000
      } else if pos == 0 {
        6000 + g.swing
      } else if pos == 1 {
        12000
      } else {
        6000 - g.swing
      },
    )
    let note = g.metal[b.cell % g.metal.length()]
    if note != 0 {
      let level = if note < 0 {
        0.34F
      } else if pos == 2 {
        0.67F
      } else if pos == 0 {
        0.95F
      } else {
        0.88F
      }
      g.bars[note.abs() - 1].strike(level)
    }
  }
  let mut y = 0.0F
  for bar in g.bars {
    y += bar.tick()
  }
  g.dry_b = y
  b.phase += b.speed
}

///|
/// Once per beat, the two dry readouts choose subdivisions. The rates
/// for the sample just rendered were already consumed by both clocks.
fn Groove::tick(g : Groove, reverse~ : Bool = false) -> Unit {
  if reverse {
    g.chimes()
    g.drum()
  } else {
    g.drum()
    g.chimes()
  }
  let ready = if reverse {
    g.heard_b.observe(g.dry_b)
  } else {
    g.heard_a.observe(g.dry_a)
  }
  let other = if reverse {
    g.heard_a.observe(g.dry_a)
  } else {
    g.heard_b.observe(g.dry_b)
  }
  guard ready == other else { panic() }
  if ready {
    // After 20 ms, move the next two metal notes to thirds of a beat.
    if g.b.due() && g.forward && g.heard_a.brightness_hz() > 236 {
      g.b.turn = true
      g.b.aim(8000 - 960)
    }
    // At 200 ms, a still loud answer pushes the bass pickup to 5/6.
    if g.a.due() && g.back && g.heard_b.rms() > 0.102 {
      g.a.turn = true
      g.a.aim(20000 - 9600)
    }
  }
}

///|
priv struct GrooveTake {
  a : FixedArray[Float]
  b : FixedArray[Float]
  heads : FixedArray[Int32]
  bars : FixedArray[Int32]
  hz : FixedArray[Double]
  rms : FixedArray[Double]
}

///|
/// The audio and cue sheet come from the same pass. Store readouts at the
/// two decision points only. No monitor processing on either dry signal.
fn play_groove(g : Groove) -> GrooveTake {
  let take : GrooveTake = {
    a: FixedArray::make(GROOVE_FRAMES, @float.not_a_number),
    b: FixedArray::make(GROOVE_FRAMES, @float.not_a_number),
    heads: FixedArray::make(64, -1),
    bars: FixedArray::make(96, -1),
    hz: FixedArray::make(32, -1.0),
    rms: FixedArray::make(32, -1.0),
  }
  for n in 0..<GROOVE_FRAMES {
    let beat = n / 24000
    let a = g.a.cell
    let b = g.b.cell
    g.tick()
    take.a[n] = g.dry_a
    take.b[n] = g.dry_b
    if g.a.cell != a {
      take.heads[g.a.cell] = n
    }
    if g.b.cell != b {
      take.bars[g.b.cell] = n
    }
    if n % 24000 == 959 {
      take.hz[beat] = g.heard_a.brightness_hz()
    }
    if n % 24000 == 9599 {
      take.rms[beat] = g.heard_b.rms()
    }
  }
  take
}

///|
/// An absolute-time score, independent of the rate arithmetic. Two higher
/// tom calls are part of the composition even without the cell 8 edit.
fn check_groove(
  club : Bool,
  edit : Bool,
  forward~ : Bool = true,
  back~ : Bool = true,
) -> GrooveTake raise {
  let g = Groove(club~, edit~, forward~, back~)
  let t = play_groove(g)
  let swing = if club { 720 } else { 0 }
  for i in 0..<32 {
    let n = 24000 * i
    let bright = (edit && i == 4) ||
      i == 26 ||
      i == (if club { 14 } else { 12 })
    let turn = bright && forward
    assert_true(t.hz[i].is_finite() && t.rms[i].is_finite())
    assert_eq(t.hz[i] > 236, bright)
    assert_eq(t.rms[i] > 0.102, turn)
    assert_eq(t.heads[2 * i], n)
    assert_eq(t.bars[3 * i], n)
    assert_eq(
      t.heads[2 * i + 1],
      n + (if turn && back { 20000 } else { 12000 }),
    )
    assert_eq(t.bars[3 * i + 1], n + (if turn { 8000 } else { 6000 + swing }))
    assert_eq(t.bars[3 * i + 2], n + (if turn { 16000 } else { 18000 + swing }))
  }
  // All four notes of the answer must sound. A rest still crosses a cell.
  assert_true(g.bass[8] > 0 && g.bass[9] > 0)
  assert_true(g.metal[13] > 0 && g.metal[14] > 0)
  assert_eq(g.a.phase, PULSE_UNIT)
  assert_eq(g.b.phase, PULSE_UNIT)
  t
}

///|
test "a PM edit swaps the last two strikes, then both clocks land on the pulse" {
  for club in [false, true] {
    let x = check_groove(club, false)
    let y = check_groove(club, true)
    let first = if club { 102721 } else { 102001 }
    check_clock_audio(x.a[:], y.a[:], "A depth", first=96001)
    check_clock_audio(x.b[:], y.b[:], "B reply", first~)
    check_clock_audio(x.a[120000:], y.a[120000:], "A next beat")
    check_clock_audio(x.b[132000:], y.b[132000:], "B after the ringing tails")
    let one = check_groove(club, true, back=false)
    check_clock_audio(y.b[:], one.b[:], "B still answers")
    check_clock_audio(y.a[:], one.a[:], "A needs B's return", first=108001)
    let open = check_groove(club, true, forward=false)
    check_clock_audio(one.a[:], open.a[:], "A straight")
    check_clock_audio(one.b[:], open.b[:], "B needs A's brightness", first~)
  }
}

///|
test "the two choices change the following phase advance and expire at the beat" {
  let plain = Groove(club=false, edit=false)
  let edit = Groove(club=false, edit=true)
  let mut first_a = -1
  let mut first_b = -1
  for n in 0..<120000 {
    plain.tick()
    edit.tick()
    if plain.b.phase != edit.b.phase && first_b < 0 {
      first_b = n
    }
    if plain.a.phase != edit.a.phase && first_a < 0 {
      first_a = n
    }
  }
  assert_eq(first_b, 96000 + 960)
  assert_eq(first_a, 96000 + 9600)
  assert_eq(plain.a.phase, edit.a.phase)
  assert_eq(plain.b.phase, edit.b.phase)
}

///|
test "reset during the reply, reverse order and render without the cue sheet" {
  let g = Groove(club=true, edit=true)
  let score = play_groove(g)
  g.reset()
  for _ in 0..<107317 {
    g.tick()
  }
  g.reset()
  let bass = FixedArray::make(GROOVE_FRAMES, @float.not_a_number)
  let bars = FixedArray::make(GROOVE_FRAMES, @float.not_a_number)
  for n in 0..<GROOVE_FRAMES {
    g.tick(reverse=true)
    bass[n] = g.dry_a
    bars[n] = g.dry_b
  }
  check_clock_audio(score.a[:], bass[:], "reset A")
  check_clock_audio(score.b[:], bars[:], "reset B")
}
