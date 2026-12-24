///|
const VERSION : String = "0.6.0"

///|
const FAILED : Int32 = 1

///|
const REFUSED : Int32 = 2

///|
const MAX_EXTRA_SECONDS : Int32 = 3600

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
fn sample_bank_option() -> @argparse.OptionArg {
  @argparse.OptionArg(
    "sample-bank",
    long="sample-bank",
    action=Append,
    about="Add a JSON sample manifest (repeatable); files are relative to the manifest.",
  )
}

///|
fn file_argument() -> @argparse.PositionArg {
  @argparse.PositionArg(
    "file",
    num_args=@argparse.ValueRange::single(),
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
          sample_bank_option(),
        ],
        positionals=[file_argument()],
      ),
      @argparse.Command(
        "render",
        about="Render at 48000 Hz and report levels. By default, stop at --cycles or the end of the song.",
        groups=[ArgGroup("ending", args=["tail", "play-on"], multiple=false)],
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
            about="Length in cycles. Required for patterns and repeating songs.",
          ),
          @argparse.OptionArg(
            "tail",
            about="Let notes, room and delay ring for 0 to \{MAX_EXTRA_SECONDS} extra seconds without starting new notes.",
          ),
          @argparse.OptionArg(
            "play-on",
            about="Keep playing the score for 0 to \{MAX_EXTRA_SECONDS} extra seconds, including new notes.",
          ),
          @argparse.OptionArg(
            "samples",
            long="samples",
            env="MOONDSP_SAMPLES",
            about="Directory of <name>.flac recordings to use instead of the built-in bank.",
          ),
          sample_bank_option(),
        ],
        flags=[
          @argparse.FlagArg(
            "layers",
            long="layers",
            about="Report each used let's level before the mix, its sends, and where it is silent.",
          ),
        ],
        positionals=[file_argument()],
      ),
    ],
  )
}

///|
priv enum Body {
  Text(Array[String])
  Json(Json)
}

///|
fn Body::to_string(self : Body) -> String {
  match self {
    Text(lines) => lines.map(line => one_line(line)).join("\n")
    Json(json) => json.stringify()
  }
}

///|
priv enum Exit {
  /// `written` names the output files that already hold this run's result.
  Printed(Body, written~ : Array[String])
  Refused(Body)
  Failed(Array[String])
}

///|
fn failure(message : String) -> Exit {
  Failed(["error: \{message}"])
}

///|
priv enum Format {
  Text
  Json
}

///|
fn reported(report : @check.Report, path : String, format : Format) -> Exit {
  let body = match format {
    Text => Body::Text(report.to_lines(path~))
    Json => Body::Json(report.to_json(path~))
  }
  match report.verdict {
    Accepted(_) => Printed(body, written=[])
    Refused(_) => Refused(body)
  }
}

///|
/// Returns the exit status, so a lost report cannot pass for a printed one.
async fn print_report(
  body : Body,
  written~ : Array[String],
  status~ : Int32,
) -> Int32 noraise {
  try @stdio.stdout.text.write("\{body.to_string()}\n") catch {
    error => {
      let message = describe("cannot write the report", error)
      print_failure(["error: \{message}\{already_written(written)}"])
    }
  } noraise {
    _ => status
  }
}

///|
async fn print_failure(lines : Array[String]) -> Int32 noraise {
  // With standard error gone too, only the status is left to tell.
  @stdio.stderr.text.write("\{Body::Text(lines).to_string()}\n") catch {
    _ => ()
  }
  FAILED
}

///|
pub async fn run_cli() -> Unit noraise {
  let exit = dispatch() catch {
    UsageError(message) => failure(message)
    error => failure("\{error}")
  }
  let status = match exit {
    Printed(body, written~) => print_report(body, written~, status=0)
    Refused(body) => print_report(body, written=[], status=REFUSED)
    Failed(lines) => print_failure(lines)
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
async fn dispatch() -> Exit {
  let matches = match
    root_command().parse_outcome(argv=@env.args()[1:], env=@env.get_env_vars()) {
    Parsed(matches) => matches
    Help(text) | Version(text) =>
      return Printed(Text(parser_lines(text)), written=[])
    Failed(error) => return Failed(parser_lines("\{error}"))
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
async fn run_check(matches : @argparse.Matches) -> Exit {
  let format = format(matches)
  let sample_rate = integer(matches, "sample-rate")
  let block_size = integer(matches, "block-size")
  let manifest = read_manifests(matches, Set([]))
  let player = @check.player(
    sample_rate~,
    block_size~,
    catalog=manifest.catalog,
  ) catch {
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
fn parse_ending(
  matches : @argparse.Matches,
) -> @offline.Ending raise UsageError {
  fn duration(name : String) -> @offline.Length raise UsageError {
    parsed(matches, name, "expected seconds from 0 to \{MAX_EXTRA_SECONDS}", text => {
      let seconds = @string.parse_double(text)
      guard seconds >= 0.0 && seconds <= MAX_EXTRA_SECONDS.to_double() else {
        fail("")
      }
      Seconds(seconds)
    })
  }
  match matches.values {
    { "tail": _, .. } => LetRing(duration("tail"))
    { "play-on": _, .. } => KeepPlaying(duration("play-on"))
    { "tail"? : None, "play-on"? : None, .. } => Cut
  }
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
  let ending = parse_ending(matches)
  let target_peak = parse_normalization(matches)
  let inputs : Set[String] = Set([])
  let manifest = read_manifests(matches, inputs)
  let embedded = match matches.values.get("samples") {
    Some(_) => {
      let dir = value(matches, "samples")
      for sample in @sounds.recorded() {
        manifest.files[sample.sound.name()] = (
          "\{dir}/\{sample.sound.name()}.flac",
          Preserve,
        )
      }
      Map([])
    }
    None => @bank.files()
  }
  for name, source in manifest.files {
    let (file, _) = source
    let resolved = @fs.realpath(file) catch {
      @os_error.OsError(NotFound, ..) =>
        return failure("missing sample '\{name}': no file '\{file}'")
      error =>
        return failure(
          describe("cannot read sample '\{name}' ('\{file}')", error),
        )
    }
    inputs.insert(resolved)
  }
  let score_path = value(matches, "file")
  let source = read_score(score_path)
  if score_path != "-" {
    let resolved = during("cannot read '\{score_path}'", () => {
      @fs.realpath(score_path)
    })
    inputs.insert(resolved)
  }
  let wav = output(matches, "out", inputs)
  let events = output(matches, "events", inputs)
  if wav is Some(audio) && events is Some(log) && audio.path == log.path {
    return failure("--out and --events must name different files")
  }
  async fn mix(on_onset_json : (async (String) -> Unit)?) -> @render.Rendering {
    @render.render(
      source,
      name => {
        match manifest.files.get(name) {
          Some((path, channels)) =>
            Some(
              (
                read_bank_file(
                  path,
                  "sample '\{name}' ('\{path}')",
                  limit_mib=32,
                ),
                channels,
              ),
            )
          None => embedded.get(name).map(bytes => (bytes, Preserve))
        }
      },
      catalog=manifest.catalog,
      cycles?,
      ending~,
      layers=matches.flags.get("layers").unwrap_or(false),
      on_onset_json?,
    )
  }
  let staged = []
  errdefer @async.protect_from_cancel(() => discard(staged))
  let rendering = try {
    match events {
      None => mix(None)
      Some(log) => {
        let (rendering, file) = log.stage(file => {
          let buffer = @io.BufferedWriter(file)
          let writer = @io.Utf8Writer(buffer)
          let rendering = mix(Some(line => writer.write("\{line}\n")))
          buffer.flush()
          rendering
        })
        staged.push(file)
        rendering
      }
    }
  } catch {
    @render.Refused(refusal) =>
      return reported(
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
  let wav = if wav is Some(audio) {
    let encoded = rendering.encode_wav(target_peak?)
    let (_, file) = audio.stage(file => file.write(encoded.bytes))
    staged.push(file)
    Some(encoded.report_for(audio.name))
  } else {
    None
  }
  let written = publish(staged)
  Printed(
    match format {
      Text => Text(rendering.to_lines(path=score_path, wav~))
      Json => Json(rendering.to_json(path=score_path, wav~))
    },
    written~,
  )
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
