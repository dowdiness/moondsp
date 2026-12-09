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
            "normalize",
            long="normalize",
            requires=["out"],
            allow_hyphen_values=true,
            about="Set the WAV sample peak in dBFS (0 or lower); requires --out.",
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
            about="Seconds rendered after the end, for releases, room, and delay.",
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
            about="Solo the referenced let patterns and report their levels and silence warnings.",
          ),
        ],
        positionals=[file_argument()],
      ),
    ],
  )
}

///|
priv enum Exit {
  Printed(String)
  Refused(String)
  Failed(String)
}

///|
fn failure(message : String) -> Exit {
  Failed("error: \{message}")
}

///|
priv enum Format {
  Text
  Json
}

///|
fn reported(report : @check.Report, path : String, format : Format) -> Exit {
  let text = match format {
    Text => report.to_text(path~)
    Json => report.to_json(path~).stringify()
  }
  match report.verdict {
    Accepted(_) => Printed(text)
    Refused(_) => Refused(text)
  }
}

///|
pub async fn run_cli() -> Unit noraise {
  let exit = dispatch() catch {
    UsageError(message) => failure(message)
    error => failure("\{error}")
  }
  let (stream, text, status) = match exit {
    Printed(text) => (@stdio.stdout, text, 0)
    Refused(text) => (@stdio.stdout, text, REFUSED)
    Failed(text) => (@stdio.stderr, text, 1)
  }
  stream.text.write("\{text}\n") catch {
    _ => ()
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
async fn dispatch() -> Exit {
  let matches = match
    root_command().parse_outcome(argv=@env.args()[1:], env=@env.get_env_vars()) {
    Parsed(matches) => matches
    Help(text) | Version(text) => return Printed(text.trim_end().to_owned())
    Failed(error) => return Failed("\{error}".trim_end().to_owned())
  }
  match matches.subcommand {
    Some(("check", matches)) => run_check(matches)
    Some(("render", matches)) => run_render(matches)
    _ => abort("argparse requires one of the subcommands")
  }
}

///|
fn format(matches : @argparse.Matches) -> Format raise UsageError {
  parsed(matches, "format", "expected text or json", text => {
    match text {
      "text" => Text
      "json" => Json
      _ => fail("")
    }
  })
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
async fn run_check(matches : @argparse.Matches) -> Exit {
  let format = format(matches)
  let sample_rate = integer(matches, "sample-rate")
  let block_size = integer(matches, "block-size")
  let player = @check.player(sample_rate~, block_size~) catch {
    error => return failure(error.message())
  }
  let path = value(matches, "file")
  let text = read_score(path)
  let verdict = @check.check(text, player) catch {
    error => return failure(error.message())
  }
  reported({ sample_rate, block_size, verdict, }, path, format)
}

///|
priv struct WavRequest {
  path : String
  target_peak : @limits.PeakTarget?
}

///|
fn parse_wav_request(
  matches : @argparse.Matches,
) -> WavRequest? raise UsageError {
  guard matches.values.get("out") is Some(_) else { return None }
  let path = value(matches, "out")
  let target_peak = match matches.values.get("normalize") {
    Some(_) =>
      Some(
        parsed(matches, "normalize", @limits.PeakTargetOutOfRange.message(), text => {
          @limits.PeakTarget(@string.parse_double(text))
        }),
      )
    None => None
  }
  Some({ path, target_peak, })
}

///|
async fn write_wav(
  encoded : @render.EncodedWav,
  destination : String,
) -> @render.WavExportReport {
  @fs.write_binary(destination, encoded.bytes)
  encoded.report_for(destination)
}

///|
async fn run_render(matches : @argparse.Matches) -> Exit {
  let format = format(matches)
  let cycles = match matches.values.get("cycles") {
    Some(_) =>
      Some(
        parsed(matches, "cycles", @limits.NotPositive.message(), text => {
          @limits.Cycles(@string.parse_int(text))
        }),
      )
    None => None
  }
  let tail = parsed(matches, "tail", @limits.TailOutOfRange.message(), text => {
    @limits.Tail(@string.parse_double(text))
  })
  let request = parse_wav_request(matches)
  let bank = match matches.values.get("samples") {
    Some(_) => read_bank(value(matches, "samples"))
    None => @bank.files()
  }
  let score_path = value(matches, "file")
  let source = read_score(score_path)
  let outcome = @render.render(
    source,
    bank,
    cycles?,
    tail~,
    layers=matches.flags.get("layers").unwrap_or(false),
  ) catch {
    error => return failure(error.message())
  }
  let rendering = match outcome {
    Rendered(rendering) => rendering
    Refused(refusal) =>
      return reported(
        {
          sample_rate: @render.RATE,
          block_size: @render.BLOCK,
          verdict: Refused(refusal),
        },
        score_path,
        format,
      )
  }
  let wav = if request is Some({ path: destination, target_peak, }) {
    let encoded = rendering.encode_wav(target_peak?) catch {
      error => return failure(error.message())
    }
    Some(write_wav(encoded, destination))
  } else {
    None
  }
  Printed(
    match format {
      Text => rendering.to_text(path=score_path, wav~)
      Json => rendering.to_json(path=score_path, wav~).stringify()
    },
  )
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
fn[T] parsed(
  matches : @argparse.Matches,
  name : String,
  expected : String,
  parse : (String) -> T raise,
) -> T raise UsageError {
  let text = value(matches, name)
  parse(text) catch {
    _ =>
      raise UsageError("invalid value '\{text}' for '--\{name}': \{expected}")
  }
}

///|
fn integer(matches : @argparse.Matches, name : String) -> Int32 raise {
  parsed(matches, name, "expected an integer", text => @string.parse_int(text))
}
