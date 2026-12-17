///|
test "errors identify the invalid argument independently of its unit" {
  let text = "bpm(120); silence()"
  // At 48 kHz and 120 bpm the first three lengths are exactly equal.
  let lengths : Array[@render.Length] = [
    Frames(1073760000L),
    Seconds(22370.0),
    Cycles(11185),
    Cycles(2147483647),
  ]
  for length in lengths {
    try @render.mini(text, length~) catch {
      InvalidLength(value) => assert_eq(value, length)
      e => raise e
    } noraise {
      _ => fail("accepted invalid Mini length")
    }
    try @render.music(@score.rest(), bpm=120, length~) catch {
      InvalidLength(value) => assert_eq(value, length)
      e => raise e
    } noraise {
      _ => fail("accepted invalid music length")
    }
  }
  try @render.music(@score.rest(), bpm=0.001) catch {
    TooLong => ()
    e => raise e
  } noraise {
    _ => fail("one implicit cycle exceeds one stereo array")
  }
}
