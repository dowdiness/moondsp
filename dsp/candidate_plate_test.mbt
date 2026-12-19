// #395. The Double displacement is also needed by C. A detector adds its
// impulse to a preallocated port and passes the same displacement through.

///|
priv struct HitPort {
  detector : Contact
  threshold : Double
  counts : FixedArray[Int32]
}

///|
fn HitPort::HitPort(detector : Contact, counts : FixedArray[Int32]) -> HitPort {
  { detector, threshold: 0.20, counts, }
}

///|
fn HitPort::record(self : HitPort, d : Double, n : Int32) -> Double {
  self.counts[n] += self.detector.tick(d, self.threshold)
  d
}

///|
priv trait PlatePath {
  fn send(Self, Double, Int32) -> Double
}

///|
priv struct DirectPlate {
  plate : Plate
  port : HitPort
}

///|
impl PlatePath for DirectPlate with fn send(self, x, n) {
  let d = self.plate.tick(x)
  self.port.record(d, n)
}

///|
impl PlatePath for Plate with fn send(self, x, _n) {
  self.tick(x)
}

///|
impl PlatePath for HitPort with fn send(self, d, n) {
  self.record(d, n)
}

///|
impl[A : PlatePath, B : PlatePath] PlatePath for Chain[A, B] with fn send(
  self,
  x,
  n,
) {
  self.second.send(self.first.send(x, n), n)
}

///|
priv struct PlateCall {
  run : (Double, Int32) -> Double
}

///|
impl PlatePath for PlateCall with fn send(self, x, n) {
  (self.run)(x, n)
}

///|
fn[T : PlatePath] check_plate_wiring(
  wire : (Plate, HitPort) -> T,
) -> Unit raise {
  fn play(
    frames : Int32,
    strikes : Array[Int32],
    decay : Double,
    sizes : Array[Int32],
    clear_b : Int32?,
  ) -> PlateTake {
    let state = PlateState(strikes.length(), decay, Reference)
    let t = PlateTake(frames, state)
    let independent = FixedArray::makei(strikes.length(), i => {
      wire(state.voices[i], HitPort(state.a[i], t.a))
    })
    let shared = wire(state.shared, HitPort(state.b, t.b))
    let after_sum = HitPort(state.c, t.c)
    for block = 0; t.frame < frames; block = (block + 1) % sizes.length() {
      let end = (t.frame + sizes[block]).min(frames)
      for n in t.frame..<end {
        if clear_b is Some(at) && n == at {
          state.shared.reset()
        }
        t.a[n] = 0
        t.b[n] = 0
        t.c[n] = 0
        let mut input = 0.0
        let mut sum = 0.0
        for i, voice in independent {
          let x = if i == t.next && strikes[i] == n {
            t.next += 1
            0.33
          } else {
            0.0
          }
          input += x
          sum += voice.send(x, n)
        }
        t.shared[n] = shared.send(input, n)
        t.summed[n] = after_sum.record(sum, n)
      }
      t.frame = end
    }
    t
  }

  // Force B and C apart so miswiring either detector is observable.
  let strikes = [0, 0]
  let expected = PlateTake(24, PlateState(2, 1.0, Reference))
  expected.block(strikes, 23)
  expected.state.shared.reset()
  expected.block(strikes, 24)
  let split = play(24, strikes, 1.0, [23, 0, 1], Some(23))
  check_plate_take(
    expected, split, "two strikes at 0, B reset at 23, blocks [23,0,1]",
  )
  assert_eq(contact_frames(split.b), [])
  assert_eq(contact_frames(split.c), [23])
  assert_eq(split.shared[23], 0.0)
  assert_true(split.summed[23] > 0.20)

  let take = check_plate_partitions(4.0, Reference, render=(
    frames,
    strikes,
    decay,
    precision,
    sizes,
  ) => {
    assert_eq(precision, Reference)
    play(frames, strikes, decay, sizes, None)
  })
  let hits = [22696, 27972, 28448, 28998, 30043, 30621, 31653, 34301]
  assert_eq(contact_frames(take.a), [])
  assert_eq(contact_frames(take.b), hits)
  assert_eq(contact_frames(take.c), hits)

  // Reuse the very same wiring after a reset. Both the plate and its
  // detector belong to the state, including when captured by a function.
  let state = PlateState(1, 1.0, Reference)
  let counts = FixedArray::make(48, 0)
  let route = wire(state.voices[0], HitPort(state.a[0], counts))
  let dry = FixedArray::make(48, @double.not_a_number)
  for n in 0..<48 {
    if n == 24 {
      state.reset()
    }
    dry[n] = route.send(if n % 24 == 0 { 0.66 } else { 0.0 }, n)
  }
  assert_eq(contact_frames(counts), [23, 47])
  for n in 0..<24 {
    assert_eq(
      dry[n].reinterpret_as_uint64(),
      dry[n + 24].reinterpret_as_uint64(),
    )
  }
}

///|
test "contact before or after summation uses one plate read per input in each candidate" {
  check_plate_wiring((plate, port) => DirectPlate::{ plate, port, })
  check_plate_wiring((plate, port) => Chain(plate, port))
  check_plate_wiring((plate, port) => PlateCall::{
    run: (x, n) => port.record(plate.tick(x), n),
  })
}
