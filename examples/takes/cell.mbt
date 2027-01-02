///|
/// What a player does to a `Cell`.
enum Operation {
  /// Run the clock at twice its rate, and fall back: a third of it is left after 11,000 frames.
  Push
  /// How far the loudness of the cell hurries its own clock.
  Hurry(Double)
}

///|
/// A struck sound that is a formula of a clock, and the clock, in cells.
struct Cell {
  rate_hz : Double
  mut clock : Double
  mut bump : Double
  mut hurry : Double
  /// The mean square of the last 384 samples or so.
  mut power : Double
}

///|
fn Cell::Cell(rate_hz~ : Double) -> Cell {
  { rate_hz, clock: 0.0, bump: 0.0, hurry: 0.0, power: 0.0, }
}

///|
fn Cell::operate(self : Cell, operation : Operation) -> Unit {
  match operation {
    Push => self.bump = 1.0
    Hurry(amount) => self.hurry = amount
  }
}

///|
/// The sample at the clock, which then goes on by one frame.
fn Cell::tick(self : Cell) -> Double {
  let p = self.clock - self.clock.floor()
  let sample = 0.5 * @math.sin(2.0 * @math.PI * 8.0 * p) * @math.exp(-8.0 * p)
  self.power += (sample * sample - self.power) / 384.0
  let rate = 1.0 + self.bump + self.hurry * self.power.sqrt()
  self.clock += self.rate_hz * rate / SAMPLE_RATE.to_double()
  self.bump *= 0.9999
  sample
}
