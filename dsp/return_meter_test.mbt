// RETURN 64. Only the channel energies meet. The mono send of a room
// effect is a different operation, upstream of this observer.

///|
priv struct StereoMeter {
  fs : Int32
  window : Double
  mut left : Double
  mut right : Double
  mut power : Double
  mut difference : Double
  mut remainder : Int32
}

///|
fn StereoMeter::StereoMeter(fs : Int32) -> StereoMeter {
  guard fs == 44100 || fs == 48000 else { abort("invalid return rate") }
  {
    fs,
    window: 0.014 * fs.to_double(),
    left: 0,
    right: 0,
    power: 0,
    difference: 0,
    remainder: 0,
  }
}

///|
fn StereoMeter::reset(m : StereoMeter) -> Unit {
  m.left = 0
  m.right = 0
  m.power = 0
  m.difference = 0
  m.remainder = 0
}

///|
fn StereoMeter::observe(m : StereoMeter, l : Float, r : Float) -> Bool {
  let x = l.to_double()
  let y = r.to_double()
  let dx = x - m.left
  let dy = y - m.right
  m.left = x
  m.right = y
  m.power += (0.5 * (x * x + y * y) - m.power) / m.window
  m.difference += (0.5 * (dx * dx + dy * dy) - m.difference) / m.window
  m.remainder += 1000
  guard m.remainder >= m.fs else { return false }
  m.remainder -= m.fs
  true
}

///|
fn StereoMeter::rms(m : StereoMeter) -> Double {
  m.power.sqrt()
}

///|
fn StereoMeter::brightness_hz(m : StereoMeter) -> Double {
  energy_brightness(m.fs, m.power, m.difference)
}
