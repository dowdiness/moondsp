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
test "the editor refuses what cannot loop, as compiling it does, and inspecting it does not" {
  let window = @pattern.QueryWindow::from_span(@pattern.Rational(1L, 90L)).unwrap()
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let (source, loops) = entry_period_score(ops)
      let edited = match @mini.Draft(source).check_playback_within(window) {
        Ok(_) => None
        Err(diagnostic) => Some(diagnostic.problem())
      }
      let input = @mini.PlaybackInput::text(source)
      let compiled : @mini.SourceProblem? = try
        input.playable_within(window)
      catch {
        problem => Some(problem)
      } noraise {
        _ => None
      }
      let inspected = Some(input.lower()) catch { _ => None }
      edited == compiled &&
      (compiled == Some(OverLimit(EntryPeriod))) == !loops &&
      inspected is Some(_)
    },
    max_success=300,
  )
}
