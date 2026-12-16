///|
test "integer draws retain sign and adjacent onsets above 2^53" {
  // Independent arbitrary-precision vectors, masked to 64 bits after each step.
  for
    (seed, num, den, expected) in [
      (42, 0L, 1L, 6421550638679170UL),
      (42, 1L, 1L, 3059944605848126UL),
      (-1, -37L, 120L, 3479437767755327UL),
      (-2147483648, -9223372036854775808L, 1L, 3337495783812264UL),
      (2147483647, 9223372036854775807L, 3L, 7922488443556743UL),
      (0, 9007199254740992L, 1L, 2911164252636987UL),
      (0, 9007199254740993L, 1L, 7910807194490823UL),
      (1, 1L, 9007199254740993L, 8392924330418454UL),
    ] {
    assert_eq(@degrade.draw(seed, num, den), expected)
  }
}
