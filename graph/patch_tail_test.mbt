///|
/// The tail with nothing set by a score, or with one control from `least` to `most`.
fn tail_of(
  build : (@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl],
  set? : (Ctl, Double, Double),
) -> Double? raise {
  @graph.Patch::build(build).tail(key => {
    match set {
      Some((name, least, most)) if name == key => Some((least, most))
      _ => None
    }
  })
}

///|
/// The ring of a filter with resonance `q` at `hz`: 75 dB is 8.634694 nepers, and its
/// slowest part falls by one neper in `max(2 q, 1 / q)` turns, over 2 pi.
fn ring_of(q : Double, hz : Double) -> Double {
  (2.0 * q).max(1.0 / q) * 8.634694098727671 / (2.0 * @math.PI * hz)
}

///|
fn assert_near(tail : Double?, seconds : Double) -> Unit raise {
  guard tail is Some(tail) && (tail - seconds).abs() < 0.000001 else {
    fail("expected \{seconds}, got \{@debug.to_string(tail)}")
  }
}

///|
test "a product is over with its first factor, a sum with its last term" {
  let gate = (p : @graph.PatchBuilder[Ctl]) => p.gate(Gate("gate"))
  let fall = (p : @graph.PatchBuilder[Ctl], time : Double) => {
    p.shape(gate=gate(p), decay=time)
  }
  assert_near(tail_of(p => p.sine(440.0) * fall(p, 0.3)), 0.3)
  assert_near(tail_of(p => fall(p, 0.3) * fall(p, 2.0)), 0.3)
  assert_near(
    tail_of(p => p.sine(440.0) * fall(p, 0.3) + p.noise() * fall(p, 2.0)),
    2.0,
  )
  assert_eq(tail_of(p => p.sine(440.0) + p.noise() * fall(p, 2.0)), None)
  assert_near(
    tail_of(p => (p.sine(440.0) * fall(p, 0.3)).ago(0.1, longest_s=0.25)),
    0.55,
  )
}

///|
test "what is multiplied with 0 is silent, however long it goes on" {
  let level = Ctl::Param("level", Gain)
  let fall = (p : @graph.PatchBuilder[Ctl]) => {
    p.sine(440.0) * p.shape(gate=p.gate(Gate("gate")), decay=0.3)
  }
  assert_near(tail_of(p => p.noise().gain(0.0)), 0.0)
  assert_near(tail_of(p => fall(p) + p.noise().gain(0.0)), 0.3)
  assert_near(tail_of(p => p.sine(1.0).gain(0.0).shaped_by(p.noise())), 0.0)
  assert_near(
    tail_of(p => {
      p.feedback(past => fall(p) + past.ago(0.1, longest_s=0.1).gain(0.0))
    }),
    0.3,
  )
  assert_near(forgets_after(p => p.input() + p.noise().gain(0.0)), 0.0)
  // A score can bring it back.
  let set = (p : @graph.PatchBuilder[Ctl]) => {
    fall(p) + p.noise().gain(p.bind(level, default=0.0))
  }
  assert_near(tail_of(set), 0.3)
  assert_eq(tail_of(set, set=(level, 0.0, 0.5)), None)
}

///|
test "an adsr is over after its release, also the longest that a score gives" {
  let release = Ctl::Param("release", Release)
  let voice = (p : @graph.PatchBuilder[Ctl]) => {
    p
    .saw(110.0)
    .shaped_by(
      p.adsr(
        gate=p.gate(Gate("gate")),
        attack=0.4,
        decay=1.2,
        sustain=0.7,
        release=p.bind(release, default=0.9),
      ),
    )
  }
  assert_near(tail_of(voice), 0.9)
  assert_near(tail_of(voice, set=(release, 0.1, 3.0)), 3.0)
  // A note that the score leaves out keeps the default.
  assert_near(tail_of(voice, set=(release, 0.1, 0.2)), 0.9)
}

///|
test "a shape ends by its release, by a fall to 0 or with its note" {
  let shape = (
    decay : Double,
    sustain : Double,
    release : Double,
    ends_with_note : Bool,
  ) => {
    tail_of(p => {
      p.sine(440.0) *
      p.shape(
        gate=p.gate(Gate("gate")),
        attack=0.1,
        decay~,
        sustain~,
        release~,
        ends_with_note~,
      )
    })
  }
  let never = @dsp.FOREVER
  assert_near(shape(never, 1.0, 0.5, false), 0.6)
  assert_near(shape(2.0, 0.0, never, false), 2.1)
  assert_near(shape(never, 1.0, never, true), 0.105)
  assert_eq(shape(never, 1.0, never, false), None)
  assert_eq(shape(2.0, 0.5, never, false), None)
}

///|
test "a loop is over when all its turns to come are 75 dB down" {
  let echo = (share : Double) => {
    tail_of(p => {
      p.feedback(past => p.input() + past.ago(0.1, longest_s=0.1).gain(share))
    })
  }
  // (8.634694 + ln 2) / ln 2 = 13.46 turns, and (8.634694 + ln 10) / -ln 0.9 = 103.8.
  assert_near(echo(0.5), 1.4)
  assert_near(echo(-0.5), 1.4)
  assert_near(echo(0.9), 10.4)
  assert_eq(echo(1.0), None)
  let delayed = (feedback : Double) => {
    tail_of(p => p.input().delay(max_delay_s=0.5, delay_s=0.2, feedback~))
  }
  assert_near(delayed(0.0), 0.2)
  assert_near(delayed(0.5), 0.2 + 14.0 * 0.2)
}

///|
test "two ways around add up, and so does a loop in a loop" {
  let two = (first : Double, second : Double) => {
    tail_of(p => {
      p.feedback(past => {
        p.input() +
        past.ago(0.1, longest_s=0.1).gain(first) +
        past.ago(0.2, longest_s=0.2).gain(second)
      })
    })
  }
  // Half of it in 0.2 s at most: 14 turns.
  assert_near(two(0.25, 0.25), 2.8)
  assert_eq(two(0.5, 0.5), None)
  let nested = tail_of(p => {
    p.feedback(outer => {
      p.feedback(inner => {
        p.input() +
        outer.ago(0.2, longest_s=0.2).gain(0.25) +
        inner.ago(0.1, longest_s=0.1).gain(0.25)
      })
    })
  })
  assert_near(nested, 2.8)
  // The inner loop has 7 turns of 0.1 s and is a third louder than what goes in. A third
  // in 0.2 + 0.7 s is (8.634694 + 0.405465) / 1.098612 = 8.23 turns.
  let within = tail_of(p => {
    p.feedback(outer => {
      let echo = p.feedback(inner => {
        p.input() +
        outer.ago(0.2, longest_s=0.2) +
        inner.ago(0.1, longest_s=0.1).gain(0.25)
      })
      echo.gain(0.25)
    })
  })
  assert_near(within, 0.7 + 9.0 * (0.2 + 0.7))
}

///|
test "a loop ends by what stands in it" {
  let level = Ctl::Param("level", Value)
  let echo = (p : @graph.PatchBuilder[Ctl]) => {
    p.feedback(past => {
      p.input() + past.ago(0.1, longest_s=0.1) * p.param(level, default=0.25)
    })
  }
  // With 0.25 7 turns, with 0.5 14.
  assert_near(tail_of(echo), 0.7)
  assert_near(tail_of(echo, set=(level, 0.1, 0.5)), 1.4)
  assert_eq(tail_of(echo, set=(level, 0.1, 1.5)), None)
  let filtered = tail_of(p => {
    p.feedback(past => {
      p.input() +
      past.ago(0.1, longest_s=0.1).lowpass(cutoff_hz=800.0, q=0.5).gain(0.5)
    })
  })
  assert_near(filtered, 14.0 * (0.1 + ring_of(0.5, 800.0)))
  // What it gives times itself has no share that is known.
  assert_eq(
    tail_of(p => {
      p.feedback(past => {
        let late = past.ago(0.1, longest_s=0.1)
        p.input() + late * late
      })
    }),
    None,
  )
  // Something in it that goes on by itself.
  let hum = (p : @graph.PatchBuilder[Ctl]) => {
    p.feedback(past => p.sine(440.0) + past.ago(0.1, longest_s=0.1).gain(0.5))
  }
  assert_eq(tail_of(hum), None)
  assert_near(
    tail_of(p => hum(p) * p.shape(gate=p.gate(Gate("gate")), decay=1.0)),
    1.0,
  )
}

///|
test "nobody knows when a loop is over in which a filter moves" {
  // What moves can let out what the filter has kept.
  let echo = (cutoff : (@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl]) => {
    @graph.Patch::build((p : @graph.PatchBuilder[Ctl]) => {
      p.feedback(past => {
        p.input() +
        past
        .ago(0.1, longest_s=0.1)
        .lowpass(cutoff_hz=cutoff(p), q=0.5)
        .gain(0.5)
      })
    })
  }
  let stands = 14.0 * (0.1 + ring_of(0.5, 800.0))
  assert_near(echo(p => p.constant(800.0)).tail(_ => None), stands)
  assert_eq(echo(p => p.sine(1.0).gain(500.0)).tail(_ => None), None)
  let tone = Ctl::Param("tone", Value)
  let set = echo(p => p.param(tone, default=800.0))
  assert_near(set.tail(_ => None), stands)
  assert_eq(set.tail(_ => Some((400.0, 900.0))), None)
}

///|
test "a filter rings by its resonance and its lowest cutoff" {
  let q = Ctl::Param("q", Q)
  let heard = (p : @graph.PatchBuilder[Ctl]) => {
    p.input().lowpass(cutoff_hz=800.0, q=p.bind(q, default=2.0))
  }
  assert_near(tail_of(heard), ring_of(2.0, 800.0))
  assert_near(tail_of(heard, set=(q, 0.1, 1.0)), ring_of(0.1, 800.0))
  assert_near(tail_of(heard, set=(q, 1.0, 20.0)), ring_of(20.0, 800.0))
  // One that moves goes down to 10 Hz at most.
  assert_near(
    tail_of(p => p.input().lowpass(cutoff_hz=p.sine(1.0).gain(500.0), q=2.0)),
    ring_of(2.0, 10.0),
  )
}

///|
test "the past of a loop, heard outside of it, ends after the loop" {
  // 14 turns of 0.1 s, and 0.1 s to come from the loop.
  assert_near(
    tail_of(p => {
      let mut late = None
      let echo = p.feedback(past => {
        let ago = past.ago(0.1, longest_s=0.1)
        late = Some(ago)
        p.input() + ago.gain(0.5)
      })
      echo.gain(0.0) + late.unwrap()
    }),
    1.5,
  )
}

///|
/// The seconds after its first sample to the last that is within 75 dB of an impulse of 1.
fn heard_for(patch : @graph.Patch[Ctl], seconds : Double) -> Double raise {
  let heard = render_ago(patch, (seconds * 1000.0).to_int(), before=(turn, dsp) => {
    if turn == 0 {
      assert_true(dsp.set_gate(Gate("gate"), true) is Applied)
    }
  })
  let mut last = 0
  for i, sample in heard {
    if sample.abs() > 0.000178 {
      last = i
    }
  }
  last.to_double() / 1000.0
}

///|
test "prop: nothing is heard of a click in a loop after the tail" {
  let shares = [0.0, 0.3, 0.6, 0.85]
  let mut tightest = 0.0
  for first in shares {
    for second in [0.0, -0.1, 0.12] {
      for cutoff in [30.0, 300.0] {
        for q in [0.3, 0.707, 1.05] {
          for sway in [0.0, 0.004] {
            let build = (p : @graph.PatchBuilder[Ctl]) => {
              p.feedback(past => {
                let time = p.constant(0.03) + p.sine(3.0).gain(sway)
                click_of(p) * p.shape(gate=p.gate(Gate("gate")), decay=0.01) +
                past
                .ago(time, longest_s=0.034)
                .lowpass(cutoff_hz=cutoff, q~)
                .gain(first) +
                past.ago(0.05, longest_s=0.05).gain(second)
              })
            }
            let patch = @graph.Patch::build(build)
            guard patch.tail(_ => None) is Some(tail) else { continue }
            let heard = heard_for(patch, tail + 1.0)
            tightest = tightest.max(heard / tail)
            assert_true(
              heard <= tail,
              msg="\{first} \{second} \{cutoff} \{q} \{sway}: \{heard} after \{tail}",
            )
          }
        }
      }
    }
  }
  // It is not far above what is heard.
  assert_true(tightest > 0.7)
}

///|
test "a bend ends with what it bends, and makes a loop longer" {
  let struck = (p : @graph.PatchBuilder[Ctl]) => {
    p.sine(440.0) * p.shape(gate=p.gate(Gate("gate")), decay=0.3)
  }
  assert_near(tail_of(p => struck(p).warm(p.sine(1.0))), 0.3)
  assert_near(tail_of(p => struck(p).fold(3.0)), 0.3)
  let loop_ = (gain : Double, amount : Double) => {
    tail_of(p => {
      p.feedback(past => {
        struck(p) + past.ago(0.1, longest_s=0.1).warm(amount).gain(gain)
      })
    })
  }
  // 0.25 * sqrt(1 + 3) is 0.5.
  let as_loud = tail_of(p => {
    p.feedback(past => struck(p) + past.ago(0.1, longest_s=0.1).gain(0.5))
  })
  guard as_loud is Some(as_loud) else { fail("it ends") }
  assert_near(loop_(0.25, 3.0.sqrt()), as_loud)
  // 0.5 * 2
  assert_true(loop_(0.5, 1.7320509) is None)
}

///|
test "a held value ends at the next moment, and steps with what they round" {
  let struck = (p : @graph.PatchBuilder[Ctl]) => {
    p.sine(440.0) * p.shape(gate=p.gate(Gate("gate")), decay=0.3)
  }
  assert_near(tail_of(p => struck(p).crush(4.0)), 0.3)
  assert_near(tail_of(p => struck(p).rate(5.0)), 0.5)
  let set = Ctl::Param("rate", Value)
  assert_near(
    tail_of(p => struck(p).rate(p.param(set, default=5.0)), set=(set, 2.0, 9.0)),
    0.8,
  )
  // Nobody knows how slow a rate gets that moves: a tenth a second at least.
  assert_near(tail_of(p => struck(p).rate(p.sine(1.0))), 10.3)
}

///|
test "a calculation is over when what it leaves is silence" {
  let gate = (p : @graph.PatchBuilder[Ctl]) => p.gate(Gate("gate"))
  let struck = (p : @graph.PatchBuilder[Ctl], time : Double) => {
    p.sine(440.0) * p.shape(gate=gate(p), decay=time)
  }
  let limited = (p : @graph.PatchBuilder[Ctl], x : @graph.Signal[Ctl]) => {
    x.min(p.constant(0.5)).max(p.constant(-0.5))
  }
  assert_near(tail_of(p => limited(p, struck(p, 0.3))), 0.3)
  assert_near(tail_of(p => struck(p, 0.3).max(struck(p, 0.4))), 0.4)
  assert_eq(tail_of(p => struck(p, 0.3).max(p.sine(1.0))), None)
  // It stands at 0.1 and not at 0.
  assert_eq(tail_of(p => struck(p, 0.3).max(p.constant(0.1))), None)
  // 0.1 taken away again, times -1, and over 0.1 less 1.
  assert_near(
    tail_of(p => struck(p, 0.3).max(p.constant(0.1)) + p.constant(-0.1)),
    0.3,
  )
  assert_near(
    tail_of(p => p.constant(0.1) + -struck(p, 0.3).max(p.constant(0.1))),
    0.3,
  )
  let loudness = (p : @graph.PatchBuilder[Ctl]) => {
    struck(p, 2.0).max(p.constant(0.25))
  }
  assert_near(tail_of(p => struck(p, 0.3) / loudness(p)), 0.3)
  assert_near(
    tail_of(p => loudness(p) / p.constant(0.25) + p.constant(-1.0)),
    2.0,
  )
  // Over what never stands still, but never comes to 0.
  assert_near(
    tail_of(p => struck(p, 0.3) / (p.sine(1.0) + p.constant(2.0))),
    0.3,
  )
}

///|
test "a loop rings as long as its limits and divisors say" {
  let loop_ = (
    through : (@graph.PatchBuilder[Ctl], @graph.Signal[Ctl]) -> @graph.Signal[
      Ctl,
    ],
  ) => {
    tail_of(p => {
      p.feedback(past => {
        p.sine(440.0) * p.shape(gate=p.gate(Gate("gate")), decay=0.3) +
        through(p, past.ago(0.1, longest_s=0.1))
      })
    })
  }
  guard loop_((_, past) => past.gain(0.5)) is Some(plain) else {
    fail("it ends")
  }
  // 0.25 over 0.5 and more.
  assert_near(
    loop_((p, past) => {
      past.gain(0.25) / (p.sine(1.0).gain(0.5) + p.constant(1.0))
    }),
    plain,
  )
  assert_near(
    loop_((p, past) => past.gain(0.5).min(p.constant(1.0)).max(p.constant(-1.0))),
    plain,
  )
  assert_true(
    loop_((p, past) => past.gain(0.001) / past.max(p.constant(0.5))) is None,
  )
}

///|
test "nothing is known of a number that a clip or a mixdown changes" {
  // 1 - 2, for ever.
  assert_eq(tail_of(p => p.constant(2.0).clip(1.0) + p.constant(-2.0)), None)
  assert_eq(
    tail_of(p => p.constant(2.0).pan(0.5).mixdown() + p.constant(-2.0)),
    None,
  )
}

///|
/// The seconds after which it forgets what went into it, as `tail_of`.
fn forgets_after(
  build : (@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl],
  set? : (Ctl, Double, Double),
) -> Double? raise {
  @graph.Patch::build(build).forgets_after(key => {
    match set {
      Some((name, least, most)) if name == key => Some((least, most))
      _ => None
    }
  })
}

///|
/// `signal` with what half of it gave 0.1 s ago, and so on: 1.4 s, as above.
fn echo_of(
  p : @graph.PatchBuilder[Ctl],
  signal : @graph.Signal[Ctl],
  share~ : Double = 0.5,
) -> @graph.Signal[Ctl] {
  p.feedback(past => signal + past.ago(0.1, longest_s=0.1).gain(share))
}

///|
test "a product forgets no sooner than its factors, as the next note can bring them back" {
  let fall = (p : @graph.PatchBuilder[Ctl], time : Double) => {
    p.shape(decay=time)
  }
  let late = (p : @graph.PatchBuilder[Ctl]) => p.input().ago(0.5, longest_s=0.5)
  assert_near(forgets_after(p => late(p) * fall(p, 0.3)), 0.5)
  assert_near(forgets_after(p => p.input() * fall(p, 0.3)), 0.3)
  assert_near(forgets_after(p => p.input() * late(p)), 0.5)
  assert_near(forgets_after(p => p.input() * echo_of(p, p.input())), 1.4)
  assert_near(forgets_after(p => p.input().shaped_by(late(p))), 0.5)
  // Also where a factor comes to rest at a number that is not 0.
  let left = (p : @graph.PatchBuilder[Ctl]) => p.constant(1.0) - p.input()
  assert_near(
    forgets_after(p => p.input() * left(p).ago(0.5, longest_s=0.5)),
    0.5,
  )
  assert_near(
    forgets_after(p => {
      p.input() * (p.constant(1.0) - fall(p, 0.3)).ago(0.5, longest_s=0.5)
    }),
    0.8,
  )
  assert_near(
    forgets_after(p => p.input() * left(p).lowpass(cutoff_hz=2.0, q=1.0)),
    ring_of(1.0, 10.0),
  )
  // What the score sets was set as long ago as it is heard.
  let level = Ctl::Param("level", Value)
  assert_near(
    forgets_after(p => {
      p.input() * p.param(level, default=1.0).ago(0.5, longest_s=0.5)
    }),
    0.5,
  )
  assert_near(
    forgets_after(p => {
      late(p) / p.param(level, default=1.0).max(p.constant(0.1))
    }),
    0.5,
  )
}

///|
test "a patch rests in silence unless it keeps something else" {
  let late = (s : @graph.Signal[Ctl]) => s.ago(0.5, longest_s=0.5)
  let level = Ctl::Param("level", Value)
  let cases : Array[(Bool, (@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl])] = [
    (true, p => p.input()),
    (true, p => p.input() * late(p.input())),
    (true, p => echo_of(p, p.input())),
    (true, p => late(p.input() * p.param(level, default=1.0))),
    (true, p => late(p.input() * p.shape(decay=0.1))),
    // Nothing of these is kept.
    (true, p => p.input() * (p.constant(1.0) - p.input())),
    (false, p => p.input() * late(p.constant(1.0) - p.input())),
    (false, p => p.input() * late(late(p.constant(1.0) - p.input()))),
    (
      false,
      p => {
        p.input() * (p.constant(1.0) - p.input()).lowpass(cutoff_hz=20.0, q=1.0)
      },
    ),
    (false, p => p.input() * echo_of(p, p.constant(1.0) - p.input())),
    (false, p => p.input() * late(p.param(level, default=1.0))),
    (
      false,
      p => p.input() * late(p.constant(1.0) - p.shape(attack=0.1, release=0.1)),
    ),
  ]
  for i, each in cases {
    let (rests, build) = each
    assert_eq(
      @graph.Patch::build(build).rests_in_silence(_ => None),
      rests,
      msg=i.to_string(),
    )
  }
}

///|
test "a patch is finished when all its shapes are, and when what it remembers could be heard" {
  let fall = (p : @graph.PatchBuilder[Ctl], time : Double) => {
    p.shape(gate=p.gate(Gate("gate")), decay=time)
  }
  let finishes = (build : (@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl]) => {
    @graph.Patch::build(build).finishes_after(_ => None)
  }
  // Half as long again as its tail, as it can be that loud.
  assert_near(finishes(p => p.sine(440.0) * fall(p, 0.3)), 0.45)
  // The tail is 0.3, but the other shape goes on.
  assert_near(finishes(p => p.noise() * fall(p, 0.3) * fall(p, 2.0)), 2.0)
  // A tail of 0.55, and then it waits for 0.25.
  assert_near(
    finishes(p => (p.sine(440.0) * fall(p, 0.3)).ago(0.1, longest_s=0.25)),
    1.075,
  )
  // Silent after 0.3, but the second one never ends.
  assert_eq(
    finishes(p => {
      p.sine(440.0) *
      fall(p, 0.3) *
      p.shape(gate=p.gate(Gate("gate")), attack=0.1)
    }),
    None,
  )
  assert_eq(finishes(p => p.sine(440.0)), None)
}

///|
test "what sounds for ever can forget at once" {
  assert_near(forgets_after(p => p.input() + p.constant(0.1)), 0.0)
  assert_near(forgets_after(p => p.input().crush(4.0)), 0.0)
}

///|
test "a past that sets something else than a level counts too" {
  let late = (p : @graph.PatchBuilder[Ctl]) => p.input().ago(0.5, longest_s=0.5)
  // The filter still rings with what it was at another cutoff.
  assert_near(
    forgets_after(p => p.input().lowpass(cutoff_hz=late(p), q=1.0)),
    0.5 + ring_of(1.0, 10.0),
  )
  assert_near(forgets_after(p => p.input().warm(late(p))), 0.5)
  // A time that the score sets.
  let time = Ctl::Param("time", Value)
  let set = (p : @graph.PatchBuilder[Ctl]) => p.param(time, default=0.05)
  assert_near(forgets_after(p => p.input().ago(set(p), longest_s=0.2)), 0.2)
  assert_near(
    forgets_after(p => {
      p.feedback(past => p.input() + past.ago(set(p), longest_s=0.1).gain(0.5))
    }),
    1.4,
  )
}

///|
test "what counts on from when it started forgets nothing" {
  let cases : Array[(@graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl]] = [
    p => p.input() * p.sine(1.0),
    p => p.input() + p.noise(),
    p => p.input().lowpass(cutoff_hz=p.sine(1.0), q=1.0),
    p => p.input().ago(p.sine(1.0), longest_s=0.1),
    p => {
      p.feedback(past => {
        p.input() + past.ago(p.sine(1.0), longest_s=0.1).gain(0.5)
      })
    },
    p => p.input().rate(3.0),
    // Times that can be too fast to follow.
    p => p.input().ago(p.input(), longest_s=0.2),
    p => p.input().ago(p.shape(decay=0.1), longest_s=0.2),
    p => p.input().ago(p.adsr(), longest_s=0.2),
    p => {
      let late = p.input().ago(0.5, longest_s=0.5)
      p.feedback(past => p.input() + past.ago(late, longest_s=0.1).gain(0.5))
    },
    // A shape that stays where the last note left it.
    p => p.input() * p.shape(attack=0.2),
    // Loops that do not get weaker, wherever they are.
    p => p.input() * echo_of(p, p.input(), share=1.0),
    p => p.input() * echo_of(p, p.constant(1.0) - p.input(), share=1.2),
    p => p.input().lowpass(cutoff_hz=echo_of(p, p.input(), share=1.0), q=1.0),
    // Nobody knows what a loop does that sets its own filter.
    p => {
      p.feedback(past => {
        p.input().lowpass(cutoff_hz=past.ago(0.1, longest_s=0.1), q=1.0)
      })
    },
    // The least difference can become a step, at every turn.
    p => {
      p.feedback(past => {
        p.input() + past.ago(0.1, longest_s=0.1).crush(4.0).gain(0.1)
      })
    },
  ]
  for i, build in cases {
    assert_eq(forgets_after(build), None, msg=i.to_string())
  }
  let level = Ctl::Param("level", Sustain)
  let sustained = (p : @graph.PatchBuilder[Ctl]) => {
    p.input() * p.shape(decay=0.2, sustain=p.bind(level, default=0.0))
  }
  assert_near(forgets_after(sustained), 0.2)
  assert_eq(forgets_after(sustained, set=(level, 0.0, 0.5)), None)
}
