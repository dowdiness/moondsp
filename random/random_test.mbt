///|
test "draw_pair_u53 matches former internal/degrade::draw vectors bit-for-bit" {
  // Independent arbitrary-precision vectors, masked to 64 bits after each step.
  for
    (seed, first, second, expected) in [
      (42, 0L, 1L, 6421550638679170UL),
      (42, 1L, 1L, 3059944605848126UL),
      (-1, -37L, 120L, 3479437767755327UL),
      (-2147483648, -9223372036854775808L, 1L, 3337495783812264UL),
      (2147483647, 9223372036854775807L, 3L, 7922488443556743UL),
      (0, 9007199254740992L, 1L, 2911164252636987UL),
      (0, 9007199254740993L, 1L, 7910807194490823UL),
      (1, 1L, 9007199254740993L, 8392924330418454UL),
    ] {
    assert_eq(@random.draw_pair_u53(seed~, first~, second~), expected)
  }
}

///|
test "RandomStream determinism, seed/channel builders, and independence" {
  let s0 = @random.RandomStream()
  assert_eq(s0.seed, 0)
  assert_eq(s0.channel, 0)

  let s1 = s0.with_seed(42).with_channel(3)
  assert_eq(s1, @random.RandomStream(seed=42, channel=3))
  assert_eq(s1.u53(10L), s1.u53(10L))

  // Distinct channels and distinct seeds produce different outputs
  let other_ch = s1.with_channel(4)
  let other_seed = s1.with_seed(43)
  assert_true(s1.u53(10L) != other_ch.u53(10L))
  assert_true(s1.u53(10L) != other_seed.u53(10L))
}

///|
test "unit and bipolar distributions stay in range and centered" {
  let stream = @random.RandomStream(seed=12345, channel=2)
  let n = 4096
  let mut sum_d = 0.0
  let mut sum_bd = 0.0
  let mut sum_f = 0.0
  let mut sum_bf = 0.0
  let limit_u53 = 1UL << 53
  for i in 0..<n {
    let pos = i.to_int64()
    let u = stream.u53(pos)
    assert_true(u < limit_u53)

    let ud = stream.unit_double(pos)
    assert_true(ud >= 0.0 && ud < 1.0)
    sum_d += ud

    let bd = stream.bipolar_double(pos)
    assert_true(bd >= -1.0 && bd < 1.0)
    sum_bd += bd

    let uf = stream.unit_float(pos)
    assert_true(uf >= 0.0F && uf < 1.0F)
    sum_f += uf.to_double()

    let bf = stream.bipolar_float(pos)
    assert_true(bf >= -1.0F && bf < 1.0F)
    sum_bf += bf.to_double()
  }
  let mean_d = sum_d / n.to_double()
  let mean_bd = sum_bd / n.to_double()
  let mean_f = sum_f / n.to_double()
  let mean_bf = sum_bf / n.to_double()
  assert_true(mean_d > 0.45 && mean_d < 0.55)
  assert_true(mean_bd > -0.1 && mean_bd < 0.1)
  assert_true(mean_f > 0.45 && mean_f < 0.55)
  assert_true(mean_bf > -0.1 && mean_bf < 0.1)
}

///|
test "passes handles boundary probabilities, NaN, and empirical rates" {
  let stream = @random.RandomStream(seed=99, channel=0)
  let nan = 0.0 / 0.0
  for i in 0..<64 {
    let pos = i.to_int64()
    assert_eq(stream.passes(pos, probability=0.0), false)
    assert_eq(stream.passes(pos, probability=-0.25), false)
    assert_eq(stream.passes(pos, probability=nan), false)
    assert_eq(stream.passes(pos, probability=1.0), true)
    assert_eq(stream.passes(pos, probability=1.5), true)
  }

  let n = 4096
  let mut count_25 = 0
  let mut count_75 = 0
  for i in 0..<n {
    let pos = i.to_int64()
    let p25 = stream.passes(pos, probability=0.25)
    let p75 = stream.passes(pos, probability=0.75)
    // Monotonicity: any position that passes at 0.25 also passes at 0.75
    if p25 {
      assert_true(p75)
      count_25 += 1
    }
    if p75 {
      count_75 += 1
    }
  }
  let r25 = count_25.to_double() / n.to_double()
  let r75 = count_75.to_double() / n.to_double()
  assert_true(r25 > 0.20 && r25 < 0.30)
  assert_true(r75 > 0.70 && r75 < 0.80)
}

///|
test "RandomStream::u53 pinned golden vectors lock (seed, channel, position) hash order" {
  // Independent SplitMix64 vectors locking the exact (seed, channel, position)
  // input order so saved patterns reproduce identically across versions.
  for
    (seed, channel, position, expected) in [
      (0, 0, 0L, 1249383295688599UL),
      (42, 0, 1L, 6421550638679170UL),
      (42, 1, 1L, 3059944605848126UL),
      (42, 3, 10L, 4285353459268054UL),
      (42, 2, -1L, 1398732121285507UL),
      (-1, -37, 120L, 3479437767755327UL),
    ] {
    let stream = @random.RandomStream(seed~, channel~)
    let got = stream.u53(position)
    assert_eq(got, expected)
    // Verify channel-first order matches draw_pair_u53(seed~, first=channel, second=position)
    assert_eq(
      got,
      @random.draw_pair_u53(seed~, first=channel.to_int64(), second=position),
    )
  }
}
