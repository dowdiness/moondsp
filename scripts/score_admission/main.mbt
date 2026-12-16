///|
fn mark() -> Unit = "benchmark" "mark"

///|
let chars : Array[Char] = []

///|
let wire : Ref[String] = Ref("")

///|
#export_name("push")
pub fn push(c : Int32) -> Unit {
  chars.push(c.unsafe_to_char())
}

///|
#export_name("wire_char")
pub fn wire_char(i : Int32) -> Int32 {
  wire.val.unsafe_get(i).to_int()
}

///|
#export_name("measure")
pub fn measure() -> Int32 {
  let player = try! @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    @sounds.standard(),
  )
  let text = String::from_array(chars)
  chars.clear()
  mark()
  let input = try! @mini.PlaybackInput::text(text)
  mark()
  let cue = player.compile(input) catch {
    problem => {
      mark()
      wire.val = input.encode_wire()
      println(problem.message())
      return -wire.val.length()
    }
  }
  mark()
  ignore(try! cue.start())
  mark()
  wire.val = input.encode_wire()
  wire.val.length()
}
