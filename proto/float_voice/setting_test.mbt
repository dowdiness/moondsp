// Setting criteria: every setting is accepted exactly when it is in its
// documented domain, and a refusal names why. The domains are stated here
// from the documentation, over doubles that are often NaN, an infinity, a
// signed zero or near an edge.

///|
/// Whether `x` is NaN or an infinity.
fn not_finite(x : Double) -> Bool {
  x.is_nan() || x.is_inf()
}

///|
test "a sample rate is accepted exactly when it is positive and finite, and refused as not a rate otherwise" {
  @qc.quick_check_fn((bits : UInt32) => {
    let hz = edgy_double(bits) * 48000.0
    let valid = hz > 0.0 && !not_finite(hz)
    (refusal(() => ignore(@float_voice.SampleRate(hz))) ==
    (if valid { None } else { Some(NotARate) }))
    |> @qc.classify(valid, "a rate")
  })
}

///|
test "a count of ticks is refused when negative, instant when 0, and otherwise over exactly that many ticks" {
  @qc.quick_check_fn_error((count : Int32) => {
    (if count < 0 {
      refusal(() => ignore(@float_voice.Ticks::of_count(count))) ==
      Some(Negative)
    } else {
      match @float_voice.Ticks::of_count(count) {
        Instant => count == 0
        Over(n) => n == count && count > 0
      }
    })
    |> @qc.collect(
      if count < 0 {
        "negative"
      } else if count == 0 {
        "0"
      } else {
        "positive"
      },
    )
  })
}

///|
test "a duration in seconds is refused when not finite, negative or over 2^31 - 1 ticks, and otherwise takes the fewest whole ticks that cover it" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32)) => {
      let hz = match input.1 % 4 {
        0 => 1.0
        1 => 48000.0
        2 => 1.0e-3
        _ => 1.0e9
      }
      // Often right at 2³¹ − 1 ticks, where a duration becomes too long.
      let seconds = match mix(input.0, 7) % 4 {
        0 =>
          (
            2147483647.0 +
            (mix(input.0, 8) % 5).reinterpret_as_int().to_double() -
            2.0
          ) /
          hz
        _ => edgy_double(input.0)
      }
      let exact = seconds * hz
      let case = if not_finite(seconds) {
        "not finite"
      } else if seconds < 0.0 {
        "negative"
      } else if exact > 2147483647.0 {
        "too long"
      } else if exact == 0.0 {
        "instant"
      } else {
        "over ticks"
      }
      let refused = refusal(() => {
        ignore(
          @float_voice.Ticks::of_seconds(seconds, @float_voice.SampleRate(hz)),
        )
      })
      (if not_finite(seconds) {
        refused == Some(NotFinite)
      } else if seconds < 0.0 {
        refused == Some(Negative)
      } else if exact > 2147483647.0 {
        refused == Some(TooLong)
      } else {
        match
          @float_voice.Ticks::of_seconds(seconds, @float_voice.SampleRate(hz)) {
          Instant => exact == 0.0
          Over(n) => n.to_double() >= exact && n.to_double() - 1.0 < exact
        }
      })
      |> @qc.collect(case)
    },
    max_success=400,
  )
}

///|
test "a sustain level is accepted exactly when it is from 0 to 1, refused as not finite for NaN or an infinity and as out of range otherwise" {
  @qc.quick_check_fn_error((bits : UInt32) => {
    let level = edgy_double(bits) * (if bits % 64 < 32 { 1.0 } else { 0.5 })
    let in_range = level >= 0.0 && level <= 1.0
    (if not_finite(level) {
      refusal(() => ignore(@float_voice.SustainLevel(level))) == Some(NotFinite)
    } else if !in_range {
      refusal(() => ignore(@float_voice.SustainLevel(level))) ==
      Some(OutOfRange)
    } else {
      @float_voice.SustainLevel(level).level() == Float::from_double(level)
    })
    |> @qc.classify(in_range, "from 0 to 1")
    |> @qc.classify(not_finite(level), "not finite")
  })
}

///|
test "a smoothing time is refused when not finite or negative; an accepted one moves a share from 2^-24 to 1, 1 at 0 s, less for a longer time, and a time longer than one refused as too slow is refused too" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32)) => {
      let rate = rate()
      let smoothing = (seconds : Double) => {
        Ok(@float_voice.Smoothing::of_seconds(seconds, rate)) catch {
          refused => Err(refused)
        }
      }
      let first = edgy_double(input.0) * 200.0
      let second = edgy_double(input.1) * 200.0
      let (short, long) = if first <= second {
        (first, second)
      } else {
        (second, first)
      }
      let in_domain = (
        seconds : Double,
        made : Result[@float_voice.Smoothing, @float_voice.InvalidSetting],
      ) => {
        match made {
          Err(NotFinite) => not_finite(seconds)
          Err(Negative) => !not_finite(seconds) && seconds < 0.0
          Err(TooSlow) => !not_finite(seconds) && seconds > 0.0
          Err(_) => false
          Ok(made) =>
            !not_finite(seconds) &&
            seconds >= 0.0 &&
            made.share() >= 5.9604644775390625e-8 &&
            made.share() <= 1.0 &&
            (seconds != 0.0 || made.share() == 1.0)
        }
      }
      let pair = (smoothing(short), smoothing(long))
      let ordered = match pair {
        (Ok(a), Ok(b)) => a.share() >= b.share()
        (Err(TooSlow), made) => not_finite(long) || made is Err(TooSlow)
        _ => true
      }
      (in_domain(short, smoothing(short)) &&
      in_domain(long, smoothing(long)) &&
      ordered)
      |> @qc.classify(pair is (Ok(_), Ok(_)), "both accepted")
      |> @qc.classify(pair is (_, Err(TooSlow)), "the longer too slow")
      |> @qc.classify(pair is (Err(TooSlow), _), "the shorter too slow")
    },
    max_success=500,
  )
}

///|
test "the slowest smoothing accepted at 48 kHz is about 349.5 s, where a share of 2^-24 is reached" {
  // Below a share of 2⁻²⁴ a carry in [1/2, 1) no longer moves by a whole
  // binary32 step a tick; it stalls from 2⁻²⁵ (about 699 s).
  let smoothing = (seconds : Double) => {
    refusal(() => ignore(@float_voice.Smoothing::of_seconds(seconds, rate())))
  }
  assert_eq(smoothing(349.0), None)
  assert_eq(smoothing(350.0), Some(TooSlow))
}

///|
test "a prepared phase step is refused as not finite exactly when its turns are NaN or an infinity" {
  @qc.quick_check_fn((bits : UInt32) => {
    let turns = edgy_double(bits)
    refusal(() => ignore(@float_voice.StepQ32::from_turns(turns))) ==
    (if not_finite(turns) { Some(NotFinite) } else { None })
  })
}
