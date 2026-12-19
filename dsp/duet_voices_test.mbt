// Tuned drum heads and ringing bars shared by both #670 listening studies.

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
