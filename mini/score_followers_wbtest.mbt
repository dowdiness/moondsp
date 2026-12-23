///|
test "whole-score follower maxima respect patch keys, route forks and selector rests" {
  let keys : FixedArray[FixedArray[@control.Control]] = FixedArray::make(
    pool_count,
    [Gain],
  )
  let bass = INSTRUMENT_BASE + @sound.Instrument::bass().number()
  let pad = INSTRUMENT_BASE + @sound.Instrument::pad().number()
  let plain = INSTRUMENT_BASE + @sound.Instrument::default().number()
  let kick = INSTRUMENT_BASE + @sound.Instrument::kick().number()
  keys[bass] = [Pan, Pan]
  keys[pad] = []
  let text =
    #|let a=note("60").s("bass ~ pad piano_c4").gain(saw).pan(sine);
    #|song(section("one",1,stack(a,a)),section("two",1,s("bd").fadeIn(2).rev()),part("a","one"),part("b","two"))
  let p = finish_score(PlaybackInput::text(text), keys~).program
  for i in 0..<pool_count {
    let expected = if i == bass || i == plain || i == 0 || i == kick {
      3
    } else {
      0
    }
    assert_eq(@read.follower_maximum(p, i), expected, msg="pool \{i}")
  }
  let other = finish_score(
      PlaybackInput::text("note(\"60\").s(\"bass\").gain(saw)"),
      keys~,
    ).program
  for i in 0..<pool_count {
    assert_eq(@read.follower_maximum(other, i), 0)
  }
}
