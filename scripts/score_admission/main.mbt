///|
fn mark() -> Unit = "benchmark" "mark"

///|
let chars : Array[Char] = []

///|
#export_name("push")
pub fn push(c : Int32) -> Unit {
  chars.push(c.unsafe_to_char())
}

///|
#export_name("measure")
pub fn measure() -> Bool {
  let player = try! @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    @presets.standard(),
  )
  let text = String::from_array(chars)
  chars.clear()
  mark()
  let input = try! @mini.PlaybackInput::text(text)
  mark()
  let cue = player.compile(input.to_song()) catch {
    problem => {
      mark()
      println(problem)
      return false
    }
  }
  mark()
  try! cue.start()
  mark()
  true
}
