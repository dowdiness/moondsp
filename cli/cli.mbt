///|
const VERSION : String = "0.6.0"

///|
const REFUSED : Int32 = 2

///|
priv suberror UsageError {
  UsageError(String)
}

///|
fn format_option() -> @argparse.OptionArg {
  @argparse.OptionArg(
    "format",
    long="format",
    default_values=["text"],
    about="Report format: text or json.",
  )
}

///|
fn file_argument() -> @argparse.PositionArg {
  @argparse.PositionArg(
    "file",
    num_args=@argparse.ValueRange::single(),
    allow_hyphen_values=true,
    about="Score file, or - for standard input.",
  )
}

///|
fn root_command() -> @argparse.Command {
  @argparse.Command(
    "moondsp",
    about="Check and render Mini scores without a browser.",
    version="moondsp \{VERSION}",
    subcommand_required=true,
    subcommands=[
      @argparse.Command(
        "check",
        about="Report whether the live editor and a player accept a score.",
        options=[
          format_option(),
          @argparse.OptionArg(
            "sample-rate",
            long="sample-rate",
            default_values=["48000"],
            about="Sample rate of the player, in Hz.",
          ),
          @argparse.OptionArg(
            "block-size",
            long="block-size",
            default_values=["128"],
            about="Frames the player renders per block.",
          ),
        ],
        positionals=[file_argument()],
      ),
      @argparse.Command(
        "render",
        about="Render a score at 48000 Hz and report its levels by section and layer.",
        options=[
          format_option(),
          @argparse.OptionArg(
            "out",
            long="out",
            about="Write the render to this file as 32-bit float WAV.",
          ),
          @argparse.OptionArg(
            "cycles",
            long="cycles",
            about="Render this many cycles; a pattern needs it, a song defaults to its end.",
          ),
          @argparse.OptionArg(
            "tail",
            long="tail",
            default_values=["2"],
            about="Seconds rendered after the end, for releases and the room.",
          ),
          @argparse.OptionArg(
            "samples",
            long="samples",
            env="MOONDSP_SAMPLES",
            about="Directory of <name>.flac recordings to use instead of the built-in bank.",
          ),
        ],
        flags=[
          @argparse.FlagArg(
            "layers",
            long="layers",
            about="Also render each let pattern alone and report its levels.",
          ),
        ],
        positionals=[file_argument()],
      ),
    ],
  )
}

///|
pub async fn run_cli() -> Unit noraise {
  let status = dispatch() catch {
    error => {
      @stdio.stderr.text.write("error: \{error_message(error)}\n") catch {
        _ => ()
      }
      @env.exit(1)
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
fn error_message(error : Error) -> String {
  match error {
    UsageError(message) => message
    @check.CheckError::UnsupportedFormat(sample_rate~, block_size~) =>
      @check.CheckError::UnsupportedFormat(sample_rate~, block_size~).message()
    @check.CheckError::UnreadableSource(error) =>
      @check.CheckError::UnreadableSource(error).message()
    @render.RenderFailure(message) => message
    error => {
      let text = "\{error}"
      match text.strip_prefix("error: ") {
        Some(rest) => rest.to_owned()
        None => text
      }
    }
  }
}

///|
async fn dispatch() -> Int32 {
  let matches = @argparse.parse(root_command(), env=@env.get_env_vars())
  guard matches.subcommand is Some((name, matches)) else {
    fail("missing subcommand (argparse should have rejected this)")
  }
  match name {
    "check" => run_check(matches)
    "render" => run_render(matches)
    name => fail("unhandled subcommand: \{name}")
  }
}

///|
fn json_format(matches : @argparse.Matches) -> Bool raise {
  match value(matches, "format") {
    "text" => false
    "json" => true
    other =>
      raise UsageError(
        "invalid value '\{other}' for '--format': expected text or json",
      )
  }
}

///|
async fn read_score(path : String) -> String {
  if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
}

///|
async fn refused(report : @check.Report, path : String, json : Bool) -> Int32 {
  let output = if json {
    report.to_json(path~).stringify()
  } else {
    report.to_text(path~)
  }
  @stdio.stdout.text.write("\{output}\n")
  if report.verdict is Accepted(..) {
    0
  } else {
    REFUSED
  }
}

///|
async fn run_check(matches : @argparse.Matches) -> Int32 {
  let json = json_format(matches)
  let sample_rate = positive_int(matches, "sample-rate")
  let block_size = positive_int(matches, "block-size")
  let path = value(matches, "file")
  let report = @check.check(read_score(path), sample_rate~, block_size~)
  refused(report, path, json)
}

///|
async fn run_render(matches : @argparse.Matches) -> Int32 {
  let json = json_format(matches)
  let cycles = matches.values
    .get("cycles")
    .map(_ => positive_int(matches, "cycles"))
  let tail_text = value(matches, "tail")
  let tail_seconds = @string.parse_double(tail_text) catch { _ => -1.0 }
  guard tail_seconds >= 0.0 && tail_seconds <= 3600.0 else {
    raise UsageError(
      "invalid value '\{tail_text}' for '--tail': expected seconds from 0 to 3600",
    )
  }
  let out = matches.values.get("out").map(_ => value(matches, "out"))
  let bank = match matches.values.get("samples") {
    Some(_) => read_bank(value(matches, "samples"))
    None => @bank.files()
  }
  let path = value(matches, "file")
  let outcome = @render.render(
    read_score(path),
    bank,
    cycles?,
    tail_seconds~,
    layers=matches.flags.get("layers").unwrap_or(false),
  )
  let rendering = match outcome {
    Rendered(rendering) => rendering
    Refused(report) => return refused(report, path, json)
  }
  if out is Some(out) {
    @fs.write_binary(out, rendering.wav())
  }
  let output = if json {
    rendering.to_json(path~, out~).stringify()
  } else {
    rendering.to_text(path~, out~)
  }
  @stdio.stdout.text.write("\{output}\n")
  0
}

///|
async fn read_bank(dir : String) -> Map[String, Bytes] {
  let bank = Map([])
  for file in @fs.readdir(dir) {
    if file.strip_suffix(".flac") is Some(name) {
      bank[name.to_owned()] = @fs.read_binary("\{dir}/\{file}")
    }
  }
  bank
}

///|
fn value(matches : @argparse.Matches, name : String) -> String {
  guard matches.values.get(name) is Some([.., last]) else {
    abort("argparse gives '\{name}' a value")
  }
  last
}

///|
fn positive_int(matches : @argparse.Matches, name : String) -> Int32 raise {
  let text = value(matches, name)
  let parsed = @string.parse_int(text) catch { _ => 0 }
  guard parsed > 0 else {
    raise UsageError(
      "invalid value '\{text}' for '--\{name}': expected a positive integer",
    )
  }
  parsed
}
