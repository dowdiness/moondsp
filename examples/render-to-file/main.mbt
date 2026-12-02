///|
fn main {
  run(@env.args()) catch {
    @player.ScoreError::InvalidSource(problem) => println(problem.to_string())
    error => println("render-to-file: \{error}")
  }
}

///|
const RATE : Int32 = 48000

///|
const BROWSER_INITIAL_LOOP_GAIN : Double = 0.3

///|
fn run(args : Array[String]) -> Unit raise {
  let source = if args.length() > 1 {
    args[1]
  } else {
    "song(section(\"a\",2,note(\"60 [64 67] 72 67\").release(0.2).room(0.4)),part(\"a1\",\"a\"))"
  }
  let output = if args.length() > 2 { args[2] } else { "out.wav" }
  let sample_rate = @moondsp.SampleRate(RATE.to_double())
  let player = @player.Player(
    @moondsp.DspContext(sample_rate~, block_size=128),
    @sounds.standard(),
  )
  player.set_gain(BROWSER_INITIAL_LOOP_GAIN)
  let score = player.compile(@mini.PlaybackInput::text(source))
  let frames = if args.length() > 3 {
    let millis = args[3]
    let frames = @render.Frames(
      @string.parse_int(millis).to_int64() * RATE.to_int64() / 1000L,
    ) catch {
      _ => {
        println("invalid milliseconds: " + millis)
        return
      }
    }
    frames
  } else {
    match score.end().bind(end_ => score.sample_at(end_, sample_rate~)) {
      Some(end_sample) => @render.Frames(end_sample + RATE.to_int64())
      None => {
        println("the score does not end: pass a length in milliseconds")
        return
      }
    }
  }
  let samples = @render.render(player, score, frames)
  let bytes = @wav.encode(
    format=PcmI16,
    sample_rate=RATE,
    channels=2,
    samples=samples.exact_view(),
  )
  if write_file(output, bytes) {
    println("wrote " + output + ": " + bytes.length().to_string() + " bytes")
  } else {
    println("could not write " + output)
  }
}

///|
#borrow(nul_terminated_utf8_path, data)
extern "C" fn moondsp_write_file(
  nul_terminated_utf8_path : Bytes,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "moondsp_write_file"

///|
fn write_file(path : String, bytes : Bytes) -> Bool {
  moondsp_write_file(@utf8.encode(path + "\u{0}"), bytes, bytes.length()) == 0
}
