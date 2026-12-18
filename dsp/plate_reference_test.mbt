// #394 / #649. Only the three plate modes come from rattle-B.mmm.
// These experiments share arithmetic, never a mutable mode or detector.

///|
#derive(Eq, Debug)
priv enum PlatePrecision {
  Reference
  AllFloat
  FloatIO
  RoundedCS
}

///|
fn plate_f32(x : Double) -> Double {
  Float::from_double(x).to_double()
}

///|
/// Widen Float signals losslessly for the common traces and edge history.
fn PlatePrecision::signal(self : PlatePrecision, x : Double) -> Double {
  match self {
    Reference => x
    AllFloat | FloatIO | RoundedCS => plate_f32(x)
  }
}

///|
fn PlatePrecision::mix(self : PlatePrecision, a : Double, b : Double) -> Double {
  match self {
    Reference => a + b
    AllFloat | FloatIO | RoundedCS =>
      (Float::from_double(a) + Float::from_double(b)).to_double()
  }
}

///|
#derive(Eq, Debug)
priv struct PlateMode[T] {
  c : T
  s : T
  weight : T
  mut u : T
  mut v : T
}

///|
/// Scale the original Double pair before any narrowing. Conversion functions
/// run only at construction, and allow rounding c,s independently of weights.
fn[T] plate_modes(
  decay : Double,
  pair : (Double) -> T,
  value : (Double) -> T,
) -> FixedArray[PlateMode[T]] {
  fn mode(c : Double, s : Double, weight : Double) -> PlateMode[T] {
    let scale = @math.pow(@math.hypot(c, s), 1.0 / decay - 1.0)
    {
      c: pair(c * scale),
      s: pair(s * scale),
      weight: value(weight),
      u: value(0.0),
      v: value(0.0),
    }
  }
  [
    mode(0.9996721207938687, 0.0119085297394783, 0.3400000000000000),
    mode(0.9992619899883827, 0.0310102811584266, 0.1700000000000000),
    mode(0.9982397163154870, 0.0548053915545113, 0.1133333333333333),
  ]
}

///|
#derive(Eq, Debug)
priv enum Plate {
  Wide(FixedArray[PlateMode[Double]])
  Narrow(FixedArray[PlateMode[Float]])
}

///|
fn Plate::Plate(decay : Double, precision : PlatePrecision) -> Plate {
  match precision {
    Reference | FloatIO => Wide(plate_modes(decay, x => x, x => x))
    RoundedCS => Wide(plate_modes(decay, plate_f32, x => x))
    AllFloat =>
      Narrow(plate_modes(decay, Float::from_double, Float::from_double))
  }
}

///|
/// Both components read the old pair. Output observes the new v.
fn[T : Add + Sub + Mul] PlateMode::tick(self : PlateMode[T], x : T) -> T {
  let { c, s, u, v, .. } = self
  self.u = c * u - s * v + x
  self.v = s * u + c * v
  self.weight * self.v
}

///|
fn[T : Add + Sub + Mul] plate_sum(modes : FixedArray[PlateMode[T]], x : T) -> T {
  modes[0].tick(x) + modes[1].tick(x) + modes[2].tick(x)
}

///|
fn Plate::tick(self : Plate, x : Double) -> Double {
  match self {
    Wide(modes) => plate_sum(modes, x)
    Narrow(modes) => plate_sum(modes, Float::from_double(x)).to_double()
  }
}

///|
fn Plate::reset(self : Plate) -> Unit {
  match self {
    Wide(modes) =>
      for m in modes {
        m.u = 0.0
        m.v = 0.0
      }
    Narrow(modes) =>
      for m in modes {
        m.u = 0.0F
        m.v = 0.0F
      }
  }
}

///|
#derive(Eq, Debug)
priv struct Contact {
  mut previous : Double
}

///|
fn Contact::Contact() -> Contact {
  { previous: 0.0, }
}

///|
fn Contact::tick(self : Contact, current : Double, threshold : Double) -> Int32 {
  let crossed = self.previous <= threshold && current > threshold
  self.previous = current
  if crossed {
    1
  } else {
    0
  }
}

///|
#derive(Eq, Debug)
priv struct PlateState {
  precision : PlatePrecision
  voices : FixedArray[Plate]
  shared : Plate
  a : FixedArray[Contact]
  b : Contact
  c : Contact
}

///|
fn PlateState::PlateState(
  strikes : Int32,
  decay : Double,
  precision : PlatePrecision,
) -> PlateState {
  {
    precision,
    voices: FixedArray::makei(strikes, _ => Plate(decay, precision)),
    shared: Plate(decay, precision),
    a: FixedArray::makei(strikes, _ => Contact()),
    b: Contact(),
    c: Contact(),
  }
}

///|
fn PlateState::reset(self : PlateState) -> Unit {
  for i in 0..<self.voices.length() {
    self.voices[i].reset()
    self.a[i].previous = 0.0
  }
  self.shared.reset()
  self.b.previous = 0.0
  self.c.previous = 0.0
}

///|
/// One slot per frame, including A's multiplicity for simultaneous contacts.
priv struct PlateTake {
  state : PlateState
  input : FixedArray[Double]
  shared : FixedArray[Double]
  summed : FixedArray[Double]
  a : FixedArray[Int32]
  b : FixedArray[Int32]
  c : FixedArray[Int32]
  mut frame : Int32
  mut next : Int32
}

///|
fn PlateTake::PlateTake(frames : Int32, state : PlateState) -> PlateTake {
  {
    state,
    input: FixedArray::make(state.voices.length(), 0.0),
    shared: FixedArray::make(frames, @double.not_a_number),
    summed: FixedArray::make(frames, @double.not_a_number),
    a: FixedArray::make(frames, -1),
    b: FixedArray::make(frames, -1),
    c: FixedArray::make(frames, -1),
    frame: 0,
    next: 0,
  }
}

///|
fn PlateTake::write_sample(self : PlateTake) -> Unit {
  let state = self.state
  let precision = state.precision
  let threshold = precision.signal(0.20)
  let mut excitation = 0.0
  let mut sum = 0.0
  let mut contacts = 0
  for i in 0..<self.input.length() {
    let x = self.input[i]
    excitation = precision.mix(excitation, x)
    let d = precision.signal(state.voices[i].tick(x))
    contacts += state.a[i].tick(d, threshold)
    sum = precision.mix(sum, d)
  }
  let shared = precision.signal(state.shared.tick(excitation))
  let n = self.frame
  self.shared[n] = shared
  self.summed[n] = sum
  self.a[n] = contacts
  self.b[n] = state.b.tick(shared, threshold)
  self.c[n] = state.c.tick(sum, threshold)
  self.frame += 1
}

///|
/// Absolute-frame oracle. Neither a block cursor nor a split point is needed.
fn reference_plate(
  frames : Int32,
  strikes : Array[Int32],
  decay : Double,
  precision : PlatePrecision,
) -> PlateTake {
  let take = PlateTake(frames, PlateState(strikes.length(), decay, precision))
  let impulse = precision.signal(0.33)
  for n in 0..<frames {
    for i in 0..<strikes.length() {
      take.input[i] = if strikes[i] == n { impulse } else { 0.0 }
    }
    take.write_sample()
  }
  take
}

///|
/// [frame, end). Group coincident strikes into one advance, then clear only
/// the impulses. Ringing and detector histories survive every block boundary.
fn PlateTake::block(
  self : PlateTake,
  strikes : Array[Int32],
  end : Int32,
) -> Unit {
  while self.next < strikes.length() && strikes[self.next] < end {
    let at = strikes[self.next]
    while self.frame < at {
      self.write_sample()
    }
    let first = self.next
    while self.next < strikes.length() && strikes[self.next] == at {
      self.input[self.next] = self.state.precision.signal(0.33)
      self.next += 1
    }
    self.write_sample()
    for i in first..<self.next {
      self.input[i] = 0.0
    }
  }
  while self.frame < end {
    self.write_sample()
  }
}
