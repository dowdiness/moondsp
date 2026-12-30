///|
const VERSION : String = "0.6.0"

///|
const FAILED : Int32 = 1

///|
const REFUSED : Int32 = 2

///|
priv suberror UsageError {
  UsageError(String)
}

///|
fn root_command() -> @argparse.Command {
  @argparse.Command(
    "moondsp",
    about="Say what is wrong with a score, how near it is to the limits of live playback, and how it sounds. Nothing is played aloud.",
    version="moondsp \{VERSION}",
    positionals=[
      @argparse.PositionArg(
        "score",
        num_args=@argparse.ValueRange::single(),
        about="A file, or - for standard input. A samples.json beside it (for -, in the current directory) adds your own samples.",
      ),
    ],
    options=[
      @argparse.OptionArg(
        "file",
        short='o',
        long="",
        action=Append,
        about="Write the sound (.wav, 16-bit stereo at 48 kHz) or its notes (.jsonl). Repeatable.",
      ),
      @argparse.OptionArg(
        "from..to",
        long="cycles",
        about="Measure and write only these cycles, as 16..32, as they sound in the whole score. The report has the cycles of each part.",
      ),
      @argparse.OptionArg(
        "old",
        long="compare",
        about="Also say what changed in the sound from this older version of the score, or from - for standard input. Both use the same samples.json.",
      ),
      @argparse.OptionArg(
        "dB",
        long="normalize",
        allow_hyphen_values=true,
        about="Scale the WAV to this peak, from -90 to 0. Without it, a sound above 0 dB is not written.",
      ),
    ],
    flags=[
      @argparse.FlagArg(
        "loop",
        long="loop",
        about="Write one pass of a score that repeats, to be played over and over: what rings past its end is heard at its start. Without it, files hold what the report describes, with its ring.",
      ),
    ],
  )
}

///|
fn body(lines : Array[String]) -> String {
  lines.map(line => one_line(line)).join("\n")
}

///|
/// Write a part of the report. When it cannot be read, the run ends here, before
/// it writes any file.
async fn say(lines : Array[String]) -> Unit raise UsageError {
  during("cannot write the report", () => {
    @stdio.stdout.text.write("\{body(lines)}\n")
  })
}

///|
/// Anything beside the report. With standard error gone, only the exit status is
/// left to tell.
async fn note(lines : Array[String]) -> Unit noraise {
  @stdio.stderr.text.write("\{body(lines)}\n") catch {
    _ => ()
  }
}

///|
fn explained(error : Error) -> String {
  if error is UsageError(message) {
    message
  } else {
    "\{error}"
  }
}

///|
pub async fn run_cli() -> Unit noraise {
  let status = run() catch {
    error => {
      note(["error: \{explained(error)}"])
      FAILED
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
/// Text from the argument parser, which breaks its own lines.
fn parser_lines(text : String) -> Array[String] {
  text.trim_end().split("\n").map(StringView::to_owned).collect()
}

///|
async fn run() -> Int32 {
  let argv = @env.args()[1:]
  let argv = if argv.is_empty() { ["--help"][:] } else { argv }
  match root_command().parse_outcome(argv~) {
    Parsed(matches) => return run_score(Request(matches))
    Help(text) => {
      say(
        [
          ..parser_lines(text),
          "",
          ..examples,
          "",
          ..@check.language_lines(),
          "",
          ..instrument_lines(),
          "",
          ..{ manifest: None, }.listed(
            "Samples, as in s(\"piano_c4\") or note(\"c4 e4\").s(\"piano_c4\").",
            @palette.Catalog::standard().samples().iter(),
          ),
        ],
      )
      let own = Project::beside("-").sample_lines()
      if !own.is_empty() {
        say(["", ..own])
      }
    }
    Version(text) => say(parser_lines(text))
    Failed(error) => {
      note(parser_lines("\{error}"))
      return FAILED
    }
  }
  0
}

///|
/// What the author asked for, checked as far as it can be without the score.
priv struct Request {
  score : String
  outputs : Array[(String, Format)]
  range : @time.Span?
  loop_ : Bool
  /// The older version to compare with.
  old : String?
  target_peak : @render.PeakTarget?
}

///|
fn Request::Request(matches : @argparse.Matches) -> Request raise UsageError {
  guard matches.values.get("score") is Some([score]) else {
    abort("argparse requires one score")
  }
  let outputs = matches.values
    .get("file")
    .unwrap_or([])
    .map(name => (name, Format::of_name(name)))
  let target_peak = match matches.values.get("dB") {
    Some([.., text]) =>
      Some(@render.PeakTarget(@string.parse_double(text))) catch {
        _ =>
          raise UsageError(
            "invalid value '\{text}' for '--normalize': expected a number of dB from -90 to 0",
          )
      }
    _ => None
  }
  if target_peak is Some(_) && !outputs.any(output => output.1 is Wav) {
    raise UsageError("--normalize scales a WAV: add -o with a .wav file")
  }
  let range = match matches.values.get("from..to") {
    Some([.., text]) => {
      guard parse_range(text) is Some(range) else {
        raise UsageError(
          "invalid value '\{text}' for '--cycles': expected where to start and where to end, as in 0..8",
        )
      }
      Some(range)
    }
    _ => None
  }
  let loop_ = matches.flags.get("loop").unwrap_or(false)
  if loop_ && outputs.is_empty() {
    raise UsageError("--loop says what a file holds: add -o with its name")
  }
  if loop_ && range is Some(_) {
    raise UsageError(
      "--loop writes what the score repeats, and --cycles what you choose: leave one out",
    )
  }
  let old = matches.values.get("old").bind(names => names.last())
  if score == "-" && old == Some("-") {
    raise UsageError(
      "the score and --compare cannot both be standard input: give one a file",
    )
  }
  { score, outputs, range, loop_, old, target_peak, }
}

///|
/// Two cycles as the report writes them, such as `30..143/4`.
fn parse_range(text : String) -> @time.Span? {
  let cycle = (text : StringView) => {
    let (n, d) = match text.split_once("/") {
      Some(pair) => pair
      None => (text, "1")
    }
    let n = @string.parse_int64(n, radix=10) catch { _ => return None }
    let d = @string.parse_int64(d, radix=10) catch { _ => return None }
    guard n >= 0L && d > 0L else { return None }
    Some(@time.Rational(n, d))
  }
  guard text.split_once("..") is Some((start, end)) &&
    cycle(start) is Some(start) &&
    cycle(end) is Some(end) &&
    start < end else {
    return None
  }
  Some(@time.Span(start, end))
}

///|
/// The score at `path`, if it can be played. A refusal is said here.
async fn accepted(path : String, project : Project) -> @check.AcceptedScore? {
  let text = read_score(path)
  let verdict = @check.check(text, samples=project.entries()) catch {
    error => raise project.explain(error)
  }
  match verdict {
    Accepted(score) => Some(score)
    Refused(refusal) => {
      say(refusal.to_lines(path~))
      None
    }
  }
}

///|
/// Only an accepted score can be played. What can fail without playing does so
/// first.
async fn run_score(request : Request) -> Int32 {
  let project = Project::beside(request.score)
  if project.manifest is Some({ path, .. }) {
    note(["samples: \{path}"])
  }
  let outputs = outputs(
    request.outputs,
    project.inputs([request.score, ..request.old.map_or([], old => [old])]),
  )
  guard accepted(request.score, project) is Some(score) else { return REFUSED }
  let job = @render.Job(score, range?=request.range)
  let comparison = match request.old {
    Some(old) => {
      guard accepted(old, project) is Some(old) else { return REFUSED }
      Some(job.compare(old))
    }
    None => None
  }
  say(job.to_lines())
  let looping = if request.loop_ { Some(job.looping()) } else { None }
  let samples = job.load(name => project.read_sample(name))
  let log = outputs.any(output => output.format is Onsets)
  let log_now = log && looping is None
  let (rendering, compared) = match comparison {
    Some(comparison) => {
      ignore(comparison.old.load(name => project.read_sample(name)))
      let (rendering, compared) = comparison.play(log=log_now)
      (rendering, Some(compared))
    }
    None => (job.play(log=log_now), None)
  }
  say(["", ..rendering.to_lines()])
  if !samples.is_empty() {
    let rows = samples.map(each => (each.0, Ok(each.1)))
    say(["", ..@render.sample_lines("The samples it plays.", rows)])
  }
  if compared is Some(compared) {
    say(["", ..compared.to_lines()])
  }
  guard !outputs.is_empty() else { return 0 }
  let loop_ = looping.map(looping => looping.play(rendering, log~))
  let sound = loop_.map(loop_ => loop_.sound).unwrap_or(rendering.whole)
  let gain = request.target_peak.map(target => target.gain(sound))
  if loop_ is Some(loop_) {
    note(loop_.to_lines(rendering, gain?))
  }
  let written = write(sound, outputs, gain)
  let from = if request.score == "-" { "standard input" } else { request.score }
  // Not in the report, so that two renders of one score read the same.
  note(["\{from} -> \{written.join(", ")}"])
  0
}

///|
/// Write the files and return their names. None is written unless all can be
/// made. Only a rename that fails after another can leave some of them.
async fn write(
  sound : @render.Sound,
  outputs : Array[Output],
  gain : Double?,
) -> Array[String] {
  let staged = []
  errdefer @async.protect_from_cancel(() => discard(staged))
  // A sound that is too loud stops the run before any file takes its name.
  for output in outputs {
    let bytes = match output.format {
      Wav => sound.encode_wav(gain?)
      Onsets => @utf8.encode(sound.onsets)
    }
    staged.push(output.stage(bytes))
  }
  publish(staged)
}
