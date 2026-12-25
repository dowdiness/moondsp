///|
/// Whether the editor accepts `source`, and whether the player compiles it.
fn admission_and_playback(source : String) -> (Bool, Bool) raise {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let admitted = @mini.Draft(source).check_playback_within(window) is Ok(_)
  let prepared = @mini.PreparedScore::from_input(
    @mini.PlaybackInput::text(source),
  )
  let plays = try {
    let _ = prepared.compile(@compiled.Request(hz=48000, window~, pools=[]))
    true
  } catch {
    _ => false
  }
  (admitted, plays)
}

///|
test "R1 the editor accepts a transformed stack whose layers each loop" {
  let layers = "stack(s(\"bd\").slow(33), s(\"hh\").slow(37))"
  let refused = []
  for
    call in [
      "", ".slow(2)", ".rev()", ".iter(4)", ".ply(2)", ".degradeBy(0.3)", ".scramble(4, 0.5)",
    ] {
    if admission_and_playback(layers + call) != (true, true) {
      refused.push(call)
    }
  }
  assert_eq(refused, [])
}

///|
test "R2 the editor and the player agree about a long silent layer" {
  let (admitted, plays) = admission_and_playback(
    "stack(s(\"bd\"), s(\"~ ~\").slow(1025))",
  )
  assert_eq(admitted, plays)
}

///|
test "R3 stack() around one pattern adds no playback cost" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 8L)).unwrap()
  let layer = "stack(note(\"C4 E4\").lpf(sine.range(200, 900)))"
  let source = "stack(\{Array::make(84, layer).join(", ")})"
  assert_true(@mini.Draft(source).check_playback_within(window) is Ok(_))
}
