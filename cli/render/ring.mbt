///|
/// The longest a delay holds a sound before it is heard again.
const LONGEST_ECHO : Int32 = 2 * RATE

///|
/// Finds where the sound ends once the score has stopped. A pause is the end
/// only when no voice is left to sound and no echo can still be on its way.
priv struct Ring {
  body : Int32
  mut peak : Double
  /// The frame after the last audible one.
  mut audible_until : Int32
  /// Where the last voice stopped.
  mut voices_until : Int32
  /// Whether a voice or an effect of the text sounded in the block being rendered.
  mut sounding : Bool
}

///|
fn Ring::Ring(body : Int32) -> Ring {
  { body, peak: 0.0, audible_until: body, voices_until: body, sounding: false, }
}

///|
fn Ring::hear(self : Ring, start : Int32, block : @moondsp.StereoView) -> Unit {
  let left = block.left
  let right = block.right
  let tail = start >= self.body
  for i in 0..<block.length() {
    let level = left[i].to_double().abs().max(right[i].to_double().abs())
    self.peak = self.peak.max(level)
    if tail && level > self.peak * inaudible {
      self.audible_until = start + i + 1
    }
  }
  if tail && self.sounding {
    self.voices_until = start + block.length()
  }
  self.sounding = false
}

///|
fn Ring::is_over(self : Ring, written : Int32) -> Bool {
  written - self.audible_until.max(self.voices_until) >= LONGEST_ECHO
}
