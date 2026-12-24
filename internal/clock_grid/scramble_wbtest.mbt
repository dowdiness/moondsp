///|
fn golden_slots(
  cycle : Int64,
  threshold : UInt64,
  seed : Int32,
) -> Array[Int64] {
  [
    for k in 0L..<4L => {
      k + scramble_slot_offset(cycle~, slot=k, slots=4L, threshold~, seed~)
    }
  ]
}

///|
test "scramble_slot_offset matches Issue #725 golden table for seed=0" {
  // C=0, E=1, G=2, A=3 across cycles 4..7
  let p25 = @random.u53_threshold(0.25)
  let p50 = @random.u53_threshold(0.5)
  let p100 = @random.u53_threshold(1.0)

  // p = 0.25: c4 C E G A, c5 A E G A, c6 C E G A, c7 C E A A
  assert_eq(golden_slots(4L, p25, 0), [0L, 1L, 2L, 3L])
  assert_eq(golden_slots(5L, p25, 0), [3L, 1L, 2L, 3L])
  assert_eq(golden_slots(6L, p25, 0), [0L, 1L, 2L, 3L])
  assert_eq(golden_slots(7L, p25, 0), [0L, 1L, 3L, 3L])

  // p = 0.5: c4 A G G A, c5 A C E G, c6 C E G E, c7 C E A A
  assert_eq(golden_slots(4L, p50, 0), [3L, 2L, 2L, 3L])
  assert_eq(golden_slots(5L, p50, 0), [3L, 0L, 1L, 2L])
  assert_eq(golden_slots(6L, p50, 0), [0L, 1L, 2L, 1L])
  assert_eq(golden_slots(7L, p50, 0), [0L, 1L, 3L, 3L])

  // p = 1: c4 A G C A, c5 A C E G, c6 C G G E, c7 C C A G
  assert_eq(golden_slots(4L, p100, 0), [3L, 2L, 0L, 3L])
  assert_eq(golden_slots(5L, p100, 0), [3L, 0L, 1L, 2L])
  assert_eq(golden_slots(6L, p100, 0), [0L, 2L, 2L, 1L])
  assert_eq(golden_slots(7L, p100, 0), [0L, 0L, 3L, 2L])
}

///|
test "scramble_slot_offset boundary probabilities and single slot" {
  let zero = @random.u53_threshold(0.0)
  let one = @random.u53_threshold(1.0)
  for c in 0L..<8L {
    for k in 0L..<4L {
      assert_eq(
        scramble_slot_offset(cycle=c, slot=k, slots=4L, threshold=zero, seed=0),
        0L,
      )
    }
    assert_eq(
      scramble_slot_offset(cycle=c, slot=0L, slots=1L, threshold=one, seed=42),
      0L,
    )
  }
}
