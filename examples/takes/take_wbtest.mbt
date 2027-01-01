///|
fn take(
  score : Score,
  blocks? : Array[Int32],
  watch? : Watch,
  frames~ : Int32 = 300_000,
) -> Take {
  Take(Cell(rate_hz=8.0), score, frames~, blocks?, watch?)
}

///|
test "a push is heard from the frame after it" {
  // The push makes the step of the clock longer after frame 290,993 has been read.
  let steady = take([])
  let pushed = take([(290_993, Push)])
  let later = take([(290_994, Push)])
  assert_eq(steady.difference(pushed).map(d => d.first), Some(290_994))
  assert_eq(steady.difference(later).map(d => d.first), Some(290_995))
  assert_eq(pushed.difference(later).map(d => d.first), Some(290_994))
  assert_true(pushed.difference(take([(290_993, Push)])) is None)
}

///|
test "a cell starts every 6,000 frames, and sooner after a push" {
  let steady = take([], frames=24_000)
  assert_eq(steady.samples.length(), 24_000)
  assert_eq(steady.hits.length(), 3)
  for i, hit in steady.hits {
    // The clock adds up 1/6,000, which a Double does not hold exactly.
    assert_true((hit - 6_000 * (i + 1)).abs() <= 1)
  }
  // A push is worth 1/6,000 of a cell for each of 1 + 0.9999 + 0.9999² + … frames: after n
  // frames n/6,000 + (1 − 0.9999ⁿ) × 10,000/6,000, which passes 1 in frame 3,236 or so.
  let pushed = take([(0, Push)], frames=24_000)
  let first = pushed.hits[0].to_double()
  let cells = (n : Double) => {
    n / 6_000.0 + (1.0 - @math.pow(0.9999, n)) * 10_000.0 / 6_000.0
  }
  assert_true(cells(first) >= 1.0 && cells(first - 1.0) < 1.0)
}

///|
test "blocks of any length make the same take, and each operation once, in its order" {
  let score : Score = [
    (0, Hurry(4.0)),
    (128, Push),
    (1_000, Hurry(0.0)),
    (1_000, Hurry(2.0)),
    (19_999, Push),
    // Where the take has ended.
    (20_000, Push),
  ]
  let one = take(score, blocks=[1], frames=20_000)
  assert_eq(one.applied.map(each => each.0), [0, 128, 1_000, 1_000, 19_999])
  assert_true(one.applied[2].1 is Hurry(0.0) && one.applied[3].1 is Hurry(2.0))
  for blocks in [[64], [128], [480], [7, 300, 1, 129]] {
    let other = take(score, blocks~, frames=20_000)
    assert_true(one.difference(other) is None)
    assert_eq(other.hits, one.hits)
    assert_eq(
      other.applied.map(each => each.0),
      one.applied.map(each => each.0),
    )
  }
}

///|
test "watching a take does not change it" {
  let score : Score = [(0, Hurry(4.0)), (5_000, Push)]
  let mut seen = 0
  let watched = take(score, watch=(_, _) => seen += 1, frames=20_000)
  assert_eq(seen, 20_000)
  let alone = take(score, frames=20_000)
  assert_true(watched.difference(alone) is None)
  assert_eq(watched.hits, alone.hits)
}

///|
test "a cell that hurries its own clock follows the recurrence" {
  let hurried = take([(0, Hurry(4.0)), (9_000, Push)], frames=20_000)
  let mut bump = 0.0
  let mut clock = 0.0
  let mut power = 0.0
  for at in 0..<20_000 {
    if at == 9_000 {
      bump = 1.0
    }
    let p = clock - clock.floor()
    let x = 0.5 * @math.sin(16.0 * @math.PI * p) * @math.exp(-8.0 * p)
    assert_true((hurried.samples[at].to_double() - x).abs() < 1.0e-6)
    power = power + (x * x - power) / 384.0
    clock = clock + (1.0 + bump + 4.0 * power.sqrt()) / 6_000.0
    bump = bump * 0.9999
  }
  assert_true(hurried.hits[0] < take([], frames=20_000).hits[0])
}
