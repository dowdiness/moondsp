///|
let shape_rate : Double = 1000.0

///|
/// `samples` at a rate where one sample is one millisecond.
fn stage(samples : Int32) -> @dsp.StageTime raise {
  @dsp.StageTime::seconds(
    samples.to_double() / shape_rate,
    @dsp.SampleRate(shape_rate),
  )
}

///|
fn shape(
  attack~ : Int32 = 0,
  hold? : Int32,
  decay? : Int32,
  sustain? : Double,
  release? : Int32,
  ends_with_note~ : Bool = false,
) -> @dsp.Shape raise {
  let sample_rate = @dsp.SampleRate(shape_rate)
  let time = (samples : Int32?) => {
    let seconds = samples.map_or(@dsp.FOREVER, n => n.to_double() / shape_rate)
    @dsp.ShapeTime::assume_valid_seconds(seconds, sample_rate)
  }
  let sustain = sustain.unwrap_or(if decay is None { 1.0 } else { 0.0 })
  @dsp.Shape(
    attack=stage(attack),
    hold=time(hold),
    decay=time(decay),
    sustain=@dsp.SustainLevel(sustain),
    release=time(release),
    ends_with_note~,
    sample_rate~,
  )
}

///|
/// The levels of `samples` ticks, for a note of `note` samples.
fn heard(moving : @dsp.Shape, note : Int32, samples : Int32) -> Array[Double] {
  moving.gate_on()
  Array::makei(samples, i => {
    if i == note {
      moving.gate_off()
    }
    moving.tick().to_double()
  })
}

///|
fn near(got : Double, wanted : Double) -> Unit raise {
  assert_true((got - wanted).abs() < 1.0e-3, msg="\{got}, not \{wanted}")
}

///|
test "a shape rises, falls to its sustain, stays and is let go" {
  let moving = shape(attack=10, decay=200, sustain=0.5, release=100)
  assert_true(moving.is_idle())
  let y = heard(moving, 1000, 1200)
  near(y[4], 0.5)
  near(y[9], 1.0)
  // Half the time is half of the 60 dB, of the way down to the sustain.
  near(y[110], 0.5 + 0.5 * 0.0316228)
  near(y[300], 0.5)
  near(y[999], 0.5)
  near(y[1049], 0.25)
  assert_eq(y[1099], 0.0)
  assert_true(moving.is_idle())
}

///|
test "a note that ends early is let go from where it is" {
  let make = () => shape(attack=100, release=100)
  let y = heard(make(), 50, 200)
  near(y[49], 0.5)
  near(y[99], 0.25)
  assert_eq(y[149], 0.0)
  let again = make()
  ignore(heard(again, 50, 100))
  // The next attack starts from the level that is left, and takes its share.
  let next = heard(again, 1000, 100)
  near(next[0], 0.26)
  near(next[74], 1.0)
}

///|
test "without a release the end of the note changes nothing" {
  let struck = shape(decay=400)
  let decay = @dsp.Decay(time=stage(400))
  decay.start()
  for y in heard(struck, 10, 500) {
    assert_eq(y, decay.tick().to_double())
  }
  assert_true(struck.is_idle())
  let rise = shape(attack=100)
  let y = heard(rise, 50, 200)
  near(y[49], 0.5)
  near(y[150], 1.0)
  // It stays at 1, and nothing more will happen.
  assert_true(rise.is_idle())
  rise.gate_on()
  assert_true(!rise.is_idle())
}

///|
test "a hold without a decay says how long the note is" {
  let make = () => shape(attack=10, hold=100, release=200)
  let short = heard(make(), 5, 400)
  assert_eq(short, heard(make(), 1000, 400))
  near(short[9], 1.0)
  near(short[109], 1.0)
  near(short[209], 0.5)
  assert_eq(short[309], 0.0)
  // With a decay it is how long the value stays at the top.
  let y = heard(shape(hold=100, decay=200), 5, 400)
  near(y[99], 1.0)
  near(y[200], 0.0316228)
  assert_eq(y[301], 0.0)
}

///|
test "a shape without a fall is the envelope of an adsr that stays at 1" {
  let rate = @dsp.SampleRate(shape_rate)
  for note in [3, 7, 40, 90] {
    let adsr = @dsp.Adsr::Adsr(
      attack=stage(37),
      decay=stage(0),
      sustain=@dsp.SustainLevel(1.0),
      release=@dsp.StageTime::seconds(0.053, rate),
    )
    adsr.gate_on()
    let y = heard(shape(attack=37, release=53), note, 200)
    for i, level in y {
      if i == note {
        adsr.gate_off()
      }
      assert_eq(level, adsr.tick().to_double())
    }
  }
}

///|
test "settings change a shape while it moves" {
  let rate = @dsp.SampleRate(shape_rate)
  let moving = shape(attack=100, hold=50, decay=100, sustain=0.25, release=100)
  ignore(heard(moving, 1000, 50))
  // Half of the rise is left, and takes half of the new time.
  moving.set_attack(stage(20))
  for _ in 0..<10 {
    ignore(moving.tick())
  }
  near(moving.tick().to_double(), 1.0)
  for _ in 0..<19 {
    ignore(moving.tick())
  }
  // 20 samples have been held.
  moving.set_hold(@dsp.ShapeTime::assume_valid_seconds(0.03, rate))
  for _ in 0..<10 {
    ignore(moving.tick())
  }
  assert_eq(moving.tick(), 1.0)
  assert_true(moving.tick() < 1.0)
  moving.set_decay(@dsp.ShapeTime::assume_valid_seconds(0.0, rate))
  ignore(moving.tick())
  assert_eq(moving.tick(), 0.25)
  moving.set_sustain(@dsp.SustainLevel(0.75))
  assert_eq(moving.tick(), 0.75)
  moving.gate_off()
  for _ in 0..<50 {
    ignore(moving.tick())
  }
  moving.set_release(@dsp.ShapeTime::assume_valid_seconds(0.01, rate))
  for _ in 0..<5 {
    ignore(moving.tick())
  }
  assert_eq(moving.tick(), 0.0)
  assert_true(moving.is_idle())
  moving.gate_on()
  ignore(moving.tick())
  moving.reset()
  assert_eq(moving.tick(), 0.0)
  assert_true(moving.is_idle())
}

///|
test "a level ends with its note" {
  for
    level in [
      shape(attack=10, ends_with_note=true),
      shape(ends_with_note=true),
      shape(decay=20, sustain=0.5, ends_with_note=true),
    ] {
    let y = heard(level, 100, 120)
    assert_true(y[99] >= 0.5)
    assert_true(y[102] < y[99] && y[102] > 0.0)
    assert_eq(y[104], 0.0)
    assert_true(level.is_idle())
  }
  // This one comes to 0 by itself.
  let struck = heard(shape(decay=400, ends_with_note=true), 10, 500)
  assert_eq(struck, heard(shape(decay=400), 10, 500))
  // An earlier hold ends it too.
  let short = heard(shape(hold=20, ends_with_note=true), 100, 120)
  assert_eq((short[19], short[24]), (1.0, 0.0))
}

///|
test "a time that cannot be counted never ends" {
  let rate = @dsp.SampleRate(192000.0)
  let long = @dsp.ShapeTime::assume_valid_seconds(20000.0, rate)
  assert_eq(long, @dsp.ShapeTime::assume_valid_seconds(@dsp.FOREVER, rate))
  assert_true(!@dsp.ShapeTime::is_valid(-1.0))
  assert_true(!@dsp.ShapeTime::is_valid(@double.not_a_number))
  assert_true(!@dsp.ShapeTime::is_valid(@double.infinity))
}

///|
test "a shape without a release is heard to its last sample" {
  assert_eq(heard(shape(hold=2, release=0, ends_with_note=true), 100, 4), [
    1, 1, 0, 0,
  ])
  let peak = heard(shape(attack=10, hold=0, release=0), 100, 12)
  near(peak[9], 1.0)
  assert_eq(peak[10], 0.0)
}

///|
test "a shape that is changed after its note still ends" {
  let rate = @dsp.SampleRate(shape_rate)
  let time = seconds => @dsp.ShapeTime::assume_valid_seconds(seconds, rate)
  // Each of these would stay where it is.
  for
    change in [
      (moving : @dsp.Shape) => moving.set_sustain(@dsp.SustainLevel(0.5)),
      moving => moving.set_decay(time(@dsp.FOREVER)),
    ] {
    let moving = shape(decay=100, ends_with_note=true)
    ignore(heard(moving, 5, 10))
    change(moving)
    for _ in 0..<10 {
      ignore(moving.tick())
    }
    assert_eq(moving.tick(), 0.0)
    assert_true(moving.is_idle())
  }
}

///|
test "a fall that is told to last for ever stays where it is, and goes on from there" {
  let rate = @dsp.SampleRate(shape_rate)
  let moving = shape(decay=100)
  let before = heard(moving, 1000, 10)[9]
  moving.set_decay(@dsp.ShapeTime::assume_valid_seconds(@dsp.FOREVER, rate))
  let stays = Array::makei(50, _ => moving.tick().to_double())
  assert_eq(stays[0], before)
  assert_eq(stays[49], stays[0])
  assert_false(moving.is_idle())
  moving.set_decay(@dsp.ShapeTime::assume_valid_seconds(0.1, rate))
  near(moving.tick().to_double(), stays[0])
  for _ in 0..<120 {
    ignore(moving.tick())
  }
  assert_true(moving.is_idle())
}

///|
test "what has been held counts when the hold changes" {
  let rate = @dsp.SampleRate(shape_rate)
  for hold in [None, Some(100)] {
    let moving = shape(hold?, release=10)
    ignore(heard(moving, 1000, 70))
    moving.set_hold(@dsp.ShapeTime::assume_valid_seconds(0.01, rate))
    near(moving.tick().to_double(), 0.9)
  }
}

///|
test "a level that ends with its note is silent when it is idle, whatever was changed" {
  let rate = @dsp.SampleRate(shape_rate)
  let mut seed = 1U
  let below = (limit : Int32) => {
    seed = seed * 1664525 + 1013904223
    ((seed >> 8) % limit.reinterpret_as_uint()).reinterpret_as_int()
  }
  // Every seventh time never ends.
  let time = () => {
    @dsp.ShapeTime::assume_valid_seconds(
      if below(7) == 0 {
        @dsp.FOREVER
      } else {
        below(10).to_double() / shape_rate
      },
      rate,
    )
  }
  let sustain = () => @dsp.SustainLevel(below(3).to_double() / 2.0)
  for _ in 0..<10000 {
    let moving = @dsp.Shape(
      attack=stage(below(10)),
      hold=time(),
      decay=time(),
      sustain=sustain(),
      release=time(),
      ends_with_note=true,
      sample_rate=rate,
    )
    moving.gate_on()
    let end = below(12)
    for i in 0..<12 {
      if i == end {
        moving.gate_off()
      }
      match below(8) {
        0 => moving.set_attack(stage(below(10)))
        1 => moving.set_hold(time())
        2 => moving.set_decay(time())
        3 => moving.set_sustain(sustain())
        4 => moving.set_release(time())
        _ => ()
      }
      let level = moving.tick()
      assert_true(level >= 0.0 && level <= 1.0)
    }
    for _ in 0..<60 {
      ignore(moving.tick())
    }
    assert_eq((moving.tick(), moving.is_idle()), (0.0, true))
  }
}

///|
test "a hold goes on at its level when the decay is taken away" {
  let rate = @dsp.SampleRate(shape_rate)
  for ends_with_note in [false, true] {
    let moving = shape(
      attack=10,
      hold=100,
      decay=50,
      sustain=0.25,
      release=20,
      ends_with_note~,
    )
    ignore(heard(moving, 1000, 20))
    moving.set_decay(@dsp.ShapeTime::assume_valid_seconds(@dsp.FOREVER, rate))
    for _ in 0..<85 {
      assert_eq(moving.tick(), 1.0)
    }
    // The hold is now the whole note.
    for _ in 0..<30 {
      ignore(moving.tick())
    }
    assert_eq((moving.tick(), moving.is_idle()), (0.0, true))
  }
}

///|
test "a note without a sample is silent" {
  for
    moving in [
      shape(release=50),
      shape(decay=50, release=50),
      shape(hold=10, decay=50, release=50),
    ] {
    moving.gate_on()
    moving.gate_off()
    assert_eq((moving.tick(), moving.is_idle()), (0.0, true))
  }
}

///|
test "a sustain that is set again changes nothing" {
  let never = @dsp.ShapeTime::assume_valid_seconds(
    @dsp.FOREVER,
    @dsp.SampleRate(shape_rate),
  )
  for ends_with_note in [true, false] {
    for sustain in [0.0, 0.25] {
      // At every stage, with and without its decay.
      for at in [5, 20, 120, 200] {
        for takes_decay in [true, false] {
          let play = sets_again => {
            let moving = shape(
              attack=10,
              hold=100,
              decay=50,
              sustain~,
              release=20,
              ends_with_note~,
            )
            ignore(heard(moving, 1000, at))
            if takes_decay {
              moving.set_decay(never)
            }
            if sets_again {
              moving.set_sustain(@dsp.SustainLevel(sustain))
            }
            Array::makei(200, _ => moving.tick())
          }
          assert_eq(play(true), play(false))
        }
      }
    }
  }
}
