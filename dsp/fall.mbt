///|
/// How far something has to fall to be over, in nepers: 75 dB.
pub const FALL : Double = 8.634694098727671

///|
/// How many times something goes around that keeps `share` of its level each time, until
/// all that is still to come adds up to 75 dB less than it. Infinite from 1 on.
pub fn turns(share : Double) -> Double {
  if share == 0.0 {
    0.0
  } else if share < 1.0 {
    ((FALL - @math.ln(1.0 - share)) / -@math.ln(share)).ceil()
  } else {
    @double.infinity
  }
}
