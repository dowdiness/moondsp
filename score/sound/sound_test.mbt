///|
test "drums can be constructed directly and all lists every drum once" {
  let expected : Array[@sound.Drum] = [
    @sound.Bd,
    @sound.Sd,
    @sound.Cp,
    @sound.Hh,
    @sound.Oh,
  ]
  assert_eq(@sound.Drum::all(), expected)
  for i, drum in expected {
    // No wildcard: a new variant must also be included in this test's list.
    let index = match drum {
      Bd => 0
      Sd => 1
      Cp => 2
      Hh => 3
      Oh => 4
    }
    assert_eq(index, i)
    assert_eq(@sound.Drum::parse(drum.name()), Some(drum))
  }
}

///|
test "instruments can be constructed directly and all lists every instrument once" {
  let expected : Array[@sound.Instrument] = [
    @sound.Triangle,
    @sound.Bass,
    @sound.Pad,
    @sound.Pluck,
    @sound.Sawtooth,
  ]
  assert_eq(@sound.Instrument::all(), expected)
  assert_eq(@sound.Instrument::default(), @sound.Triangle)
  for i, instrument in expected {
    let index = match instrument {
      Triangle => 0
      Bass => 1
      Pad => 2
      Pluck => 3
      Sawtooth => 4
    }
    assert_eq(index, i)
    assert_eq(@sound.Instrument::parse(instrument.name()), Some(instrument))
  }
}

///|
test "samples can be constructed directly and all follows sample-number order" {
  let expected : Array[@sound.Sample] = [
    @sound.Ping,
    @sound.Burst,
    @sound.PianoC2,
    @sound.PianoC4,
    @sound.PianoC6,
    @sound.UprightA4,
    @sound.MbiraE3,
    @sound.MbiraB4,
    @sound.MbiraFs5,
    @sound.KalimbaCs5,
    @sound.KalimbaG5,
  ]
  assert_eq(@sound.Sample::all(), expected)
  for i, sample in expected {
    let index = match sample {
      Ping => 0
      Burst => 1
      PianoC2 => 2
      PianoC4 => 3
      PianoC6 => 4
      UprightA4 => 5
      MbiraE3 => 6
      MbiraB4 => 7
      MbiraFs5 => 8
      KalimbaCs5 => 9
      KalimbaG5 => 10
    }
    assert_eq(index, i)
    assert_eq(sample.number(), i)
    assert_eq(@sound.Sample::parse(sample.name()), Some(sample))
  }
}
