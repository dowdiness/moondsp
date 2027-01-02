///|
let entry_period_divisors : Array[Int64] = [
  1, 2, 3, 5, 7, 11, 32, 33, 64, 1024, 1025,
]

///|
fn entry_period_gcd(a : Int64, b : Int64) -> Int64 {
  if b == 0L {
    a
  } else {
    entry_period_gcd(b, a % b)
  }
}

///|
fn entry_period_score(ops : Array[Int32]) -> (String, Bool) {
  let codes = ops[:ops.length().min(4)].map(raw => raw & 0x7fffffff)
  let divisors = codes.map(code => {
    entry_period_divisors[code / 3 % entry_period_divisors.length()]
  })
  let divisors = if divisors.is_empty() { [1L] } else { divisors }
  let max = @pattern.MAX_PERIOD
  let steps = divisors.map(d => "bd/\{d}").join(" ")
  let sequence = "s(\"\{steps}\")"
  let lcm = divisors.fold(init=1L, (l, d) => l / entry_period_gcd(l, d) * d)
  match codes.get(0).unwrap_or(0) % 3 {
    0 => (sequence, lcm <= max)
    1 => {
      let layers = divisors.map(d => "s(\"bd\").slow(\{d})").join(", ")
      ("stack(\{layers})", divisors.iter().all(d => d <= max))
    }
    _ => ("song(section(\"a\", 4, \{sequence}), part(\"p\", \"a\"))", true)
  }
}

///|
test "the editor refuses what cannot loop, while inspection still works" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let (source, loops) = entry_period_score(ops)
      let edited = match @mini.Draft(source).check_playback_within(window) {
        Ok(_) => None
        Err(diagnostic) => Some(diagnostic.problem)
      }
      let input = @mini.PlaybackInput::text(source)
      let inspected = Some(input.reader().events()) catch { _ => None }
      (edited == Some(OverLimit(Song(EntryPeriod)))) == !loops &&
      inspected is Some(_)
    },
    max_success=300,
  )
}

///|
let entry_period_stack_transforms : Array[String] = [
  "", ".rev()", ".slow(2)", ".iter(4)", ".ply(2)", ".degradeBy(0.3)", ".scramble(4, 0.5)",
  ".fast(3)", ".loopCycle(0, 2)", ".every(3, slow(7))", ".jux(slow(205))", ".struct(\"x ~\")",
  ".slice(4, \"<0 1 2>\")",
]

///|
fn entry_period_stack(ops : Array[Int32]) -> String {
  let codes = ops[:ops.length().min(4)].map(raw => raw & 0x7fffffff)
  let layer_codes = if codes.is_empty() { [0] } else { codes }
  let layers = layer_codes.map(code => {
    let divisor = entry_period_divisors[code /
      4 %
      entry_period_divisors.length()]
    let atom = match code % 4 {
      0 => "s(\"bd\")"
      1 => "s(\"~\")"
      2 => "s(\"~ ~\")"
      _ => "s(\"bd ~\")"
    }
    "\{atom}.slow(\{divisor})"
  })
  "stack(\{layers.join(", ")})"
}

///|
/// Whether the editor says that `source` can loop, and whether it compiles.
fn admitted_and_played(
  source : String,
  window : @pattern.QueryWindow,
) -> (Bool, Bool) raise {
  let admitted = @mini.Draft(source).check_playback_within(window) is Ok(_)
  let plays = try {
    let song = @mini.PlaybackInput::text(source).to_song()
    let _ = song.compile(@compiled.Request(hz=48000, window~, pools=[]))
    true
  } catch {
    _ => false
  }
  (admitted, plays)
}

///|
test "the editor and playback compiler agree on transformed stacks and silent layers" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  for transform in entry_period_stack_transforms {
    @qc.quick_check_fn_error(
      fn(ops : Array[Int32]) raise {
        let (admitted, plays) = admitted_and_played(
          "\{entry_period_stack(ops)}\{transform}",
          window,
        )
        admitted == plays
      },
      max_success=40,
    )
  }
}

///|
/// Both take what an operation does to a period from one place, so they can be wrong
/// together. A period is at most 10,000,000 cycles.
test "what each operation does to a period" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  for
    (loops, source) in [
      (true, ".slow(5000000).slow(2)"),
      // 15,000,000
      (false, ".slow(5000000).slow(3)"),
      // 3,000,000 / 3
      (true, ".slow(1000000).slow(3).fast(3)"),
      // The least number that 2,499,999 and 4 both divide is 9,999,996, and for 2,500,001
      // and 4 it is 10,000,004.
      (true, ".slow(2499999).every(4, rev())"),
      (true, ".slow(2499999).iter(4)"),
      (false, ".slow(2500001).iter(4)"),
      // Two cycles, whatever it repeats.
      (true, ".slow(3000000).loopCycle(0, 2)"),
      (true, ".slow(10000000).rev()"),
      (false, ".slow(10000001).rev()"),
    ] {
    @debug.assert_eq(
      admitted_and_played("s(\"bd\")\{source}", window),
      (loops, loops),
      msg=source,
    )
  }
}
