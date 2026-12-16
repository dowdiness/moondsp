///|
/// Local playback for the differential worklet replay. The caller skips
/// refused and expired edits entirely, including compilation.
let reference : Ref[@player.Player?] = Ref(None)

///|
#export_name("open_reference")
pub fn open_reference(rate : Int32) -> Unit {
  reference.val = Some(
    try! @player.Player(
      @moondsp.DspContext(
        sample_rate=@moondsp.SampleRate(rate.to_double()),
        block_size=128,
      ),
      @sounds.standard(),
    ),
  )
  ignore(reference.val.unwrap().set_gain(0.6))
}

///|
#export_name("select_score")
pub fn select_score(restart : Bool) -> Unit {
  let player = reference.val.unwrap()
  let input = try! @mini.PlaybackInput::text(String::from_array(chars))
  chars.clear()
  let cue = try! player.compile(input)
  if restart {
    ignore(try! cue.start())
  } else {
    try! cue.replace()
  }
}

///|
#export_name("advance")
pub fn advance() -> Double {
  let player = reference.val.unwrap()
  guard player.process() is None else { abort("local playback fault") }
  player.sample_position()
}

///|
#export_name("sample")
pub fn sample(right : Bool, i : Int32) -> Float {
  let output = reference.val.unwrap().output()
  if right {
    output.right()[i]
  } else {
    output.left()[i]
  }
}
