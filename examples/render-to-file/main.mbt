///|
/// render-to-file: render a Mini score offline with the browser's standard
/// sounds and write it as a 48 kHz stereo 16-bit WAV file. Only the native
/// target writes files; the others print how to run it.
///
/// From the repository root:
///
/// ```sh
/// moon run examples/render-to-file --target native
/// moon run examples/render-to-file --target native -- 'note("60 [64 67]")' out.wav 2000
/// ```
///
/// The third argument is the length in milliseconds. Without it, a song
/// renders to its end and one more second of tails; a pattern, which plays
/// forever, needs it.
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
    @render.Frames(@string.parse_int64(args[3]) * RATE.to_int64() / 1000L)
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
  match write_file(output, bytes) {
    0 =>
      println("wrote " + output + ": " + bytes.length().to_string() + " bytes")
    -100 =>
      println(
        "file writing requires the native target: moon run examples/render-to-file --target native",
      )
    code => println("write failed with code " + code.to_string())
  }
}
