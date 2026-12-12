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
            "events",
            long="events",
            about="Write main-mix onsets as sample-aligned JSONL, with or without --out.",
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
fn parse_normalization(
  matches : @argparse.Matches,
) -> @limits.PeakTarget? raise UsageError {
  match matches.values.get("normalize") {
    Some(_) =>
      Some(
        parsed(matches, "normalize", @limits.PeakTargetOutOfRange.message(), text => {
          @limits.PeakTarget(@string.parse_double(text))
        }),
      )
    None => None
  }
}

///|
async fn output_path(
  name : String,
  option : String,
  inputs : Set[String],
) -> String {
  let path = @path.Path(name)
  guard !name.is_empty() && !name.has_suffix(@path.sep.to_string()) else {
    raise UsageError("--\{option} requires a file name")
  }
  let destination = if @fs.exists(name) {
    let resolved = @fs.realpath(name)
    guard @fs.kind(resolved) == Regular && @fs.can_write(resolved) else {
      raise UsageError("--\{option} requires a writable regular file: \{name}")
    }
    resolved
  } else {
    let parent = @fs.realpath(path.dirname().to_string())
    @path.Path(parent).join(@path.Path(path.basename().to_owned())).to_string()
  }
  if inputs.contains(destination) {
    raise UsageError("--\{option} must differ from the input file")
  }
  destination
}

///|
/// Stage on the destination filesystem so a single rename publishes the file.
async fn[T] write_output(
  destination : String,
  write : async (@fs.File) -> T,
) -> T {
  let dir = @path.Path(destination).dirname()
  let (temp, file) = for ;; {
    let path = dir.join(@path.Path(".moondsp-\{@random.uint64()}")).to_string()
    if path == destination {
      continue
    }
    try @fs.create(path, allow_existing=false, permission=0o600) catch {
      @os_error.OsError(AlreadyExists, ..) => continue
      error => raise error
    } noraise {
      file => break (path, file)
    }
  }
  errdefer (@fs.remove(temp) catch { _ => () })
  let result = {
    defer file.close()
    write(file)
  }
  @fs.rename(temp, destination)
  result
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
  let target_peak = parse_normalization(matches)
  let inputs : Set[String] = Set([])
  let bank = match matches.values.get("samples") {
    Some(_) => read_bank(value(matches, "samples"), inputs)
    None => @bank.files()
  }
  let score_path = value(matches, "file")
  let source = read_score(score_path)
  if score_path != "-" {
    inputs.insert(@fs.realpath(score_path))
  }
  let wav_path = if matches.values.contains("out") {
    Some(output_path(value(matches, "out"), "out", inputs))
  } else {
    None
  }
  let events = if matches.values.contains("events") {
    Some(output_path(value(matches, "events"), "events", inputs))
  } else {
    None
  }
  if events is Some(_) && wav_path == events {
    return failure("--out and --events must name different files")
  }
  async fn export_mix(event_file : @fs.File?) -> Exit {
    let buffer = event_file.map(file => @io.BufferedWriter(file))
    let on_onset_json : (async (String) -> Unit)? = buffer.map(buffer => {
      let writer = @io.Utf8Writer(buffer)
      line => writer.write("\{line}\n")
    })
    let rendering = @render.render(
      source,
      bank,
      cycles?,
      tail~,
      layers=matches.flags.get("layers").unwrap_or(false),
      on_onset_json?,
    )
    if buffer is Some(buffer) {
      buffer.flush()
    }
    let wav = if wav_path is Some(destination) {
      let encoded = rendering.encode_wav(target_peak?)
      write_output(destination, file => file.write(encoded.bytes))
      Some(encoded.report_for(value(matches, "out")))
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
  try {
    match events {
      None => export_mix(None)
      Some(path) => write_output(path, file => export_mix(Some(file)))
    }
  } catch {
    @render.Refused(refusal) =>
      reported(
        {
          sample_rate: @render.RATE,
          block_size: @render.BLOCK,
          verdict: Refused(refusal),
        },
        score_path,
        format,
      )
    error => raise error
  }
}

///|
async fn read_bank(dir : String, inputs : Set[String]) -> Map[String, Bytes] {
  let bank = Map([])
  for file in @fs.readdir(dir) {
    if file.strip_suffix(".flac") is Some(name) {
      let path = @fs.realpath("\{dir}/\{file}")
      inputs.insert(path)
      bank[name.to_owned()] = @fs.read_binary(path)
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
