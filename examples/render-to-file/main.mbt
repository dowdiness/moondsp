///|
fn main {
  run(@env.args()) catch {
    @mini.SourceProblem::Mistake(_) as problem => println(problem.to_string())
    @mini.SourceProblem::OverLimit(_) as problem => println(problem.to_string())
    @mini.SourceProblem::Internal(_) as problem => println(problem.to_string())
    @transport.TempoOutOfRange as error => println(error.message())
    @render.FramesOutOfRange =>
      println("the render is longer than one array of samples holds")
    @render.RenderError::Faulted(reason) => println(reason.message())
    CannotRead(path) => println("could not read " + path)
    error => println("render-to-file: \{error}")
  }
}

///|
const RATE : Int32 = 48000

///|
const BROWSER_INITIAL_LOOP_GAIN : Double = 0.3

///|
const BANK : String = "web/live/public/samples/vcsl/"

///|
suberror CannotRead {
  CannotRead(String)
}

///|
fn run(args : Array[String]) -> Unit raise {
  let source = if args.length() > 1 {
    args[1]
  } else {
    "song(section(\"a\",2,note(\"60 [64 67] 72 67\").release(0.2).room(0.4)),part(\"a1\",\"a\"))"
  }
  let output = if args.length() > 2 { args[2] } else { "out.wav" }
  let rate = @moondsp.SampleRate(RATE.to_double())
  let recordings = []
  for sample in @sounds.recorded() {
    let flac = @flac.decode(read_file(BANK + sample.name() + ".flac"))
    let recording = @sounds.Recording(
      flac.samples().exact_view(),
      sample_rate=flac.sample_rate(),
      channels=flac.channels(),
    )
    recordings.push((sample, recording))
  }
  // The browser's store: waveforms up to 30 s, 32 MiB in all.
  let samples = @moondsp.SampleStore(
    max_entries=@sound.Catalog::standard().samples().to_owned().length(),
    max_samples_per_entry=30 * RATE,
    total_sample_capacity=8388608,
  )
  @sounds.load_bank(samples, rate, recordings)
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size=128, samples~),
    @sounds.standard(),
  )
  guard player.set_gain(BROWSER_INITIAL_LOOP_GAIN) else {
    abort("the browser's initial loop gain is in 0..1")
  }
  let playable = @mini.PlaybackInput::text(source).playable_within(
    player.query_window(),
  )
  let score = @player.Score::from_mini(playable)
  let frames = if args.length() > 3 {
    let millis = args[3]
    guard (Some(@string.parse_int(millis)) catch { _ => None })
      is Some(millis_count) &&
      millis_count >= 0 else {
      println("invalid milliseconds: " + millis)
      return
    }
    @render.Frames(millis_count.to_int64() * RATE.to_int64() / 1000L)
  } else {
    guard score.end().bind(end_ => player.sample_at(score, end_))
      is Some(end_sample) else {
      println("the score does not end: pass a length in milliseconds")
      return
    }
    @render.Frames(end_sample + RATE.to_int64())
  }
  let samples = @render.render(player.cue(score), frames)
  let bytes = @wav.encode_from_float(
    format=PcmI16,
    sample_rate=RATE,
    channels=2,
    samples~,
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

///|
#borrow(nul_terminated_utf8_path)
extern "C" fn moondsp_file_size(nul_terminated_utf8_path : Bytes) -> Int32 = "moondsp_file_size"

///|
#borrow(nul_terminated_utf8_path, data)
extern "C" fn moondsp_read_file(
  nul_terminated_utf8_path : Bytes,
  data : FixedArray[Byte],
  data_len : Int32,
) -> Int32 = "moondsp_read_file"

///|
fn read_file(path : String) -> Bytes raise CannotRead {
  let c_path = @utf8.encode(path + "\u{0}")
  let size = moondsp_file_size(c_path)
  guard size >= 0 else { raise CannotRead(path) }
  let data = FixedArray::make(size, b'\x00')
  guard moondsp_read_file(c_path, data, size) == 0 else {
    raise CannotRead(path)
  }
  Bytes::from_array(data)
}
