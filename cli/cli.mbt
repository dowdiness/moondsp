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
        about="Report whether a player accepts a score.",
        options=[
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
        about="Render at 48000 Hz and report levels. Plays a song once, or one pass of a loop, and lets it ring until silent.",
        options=[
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
            about="Stop after exactly this many cycles, without letting the sound ring.",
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
            about="Report the level of each used let and each branch of a pattern before the mix, its sends, and where it is silent.",
          ),
        ],
        positionals=[file_argument()],
      ),
    ],
  )
}

///|
fn body(lines : Array[String]) -> String {
  lines.map(line => one_line(line)).join("\n")
}

///|
priv enum Exit {
  Printed(Array[String], saved~ : Saved?)
  Refused(Array[String])
  Failed(Array[String])
}

///|
/// The output files that already hold this run's result.
priv struct Saved {
  score : String
  files : Array[String]
}

///|
fn failure(message : String) -> Exit {
  Failed(["error: \{message}"])
}

///|
fn reported(report : @check.Report, path : String) -> Exit {
  let lines = report.to_lines(path~)
  match report.verdict {
    Accepted(_) => Printed(lines, saved=None)
    Refused(_) => Refused(lines)
  }
}

///|
/// Returns the exit status, so a lost report cannot pass for a printed one.
async fn print_report(
  lines : Array[String],
  saved~ : Saved?,
  status~ : Int32,
) -> Int32 noraise {
  try @stdio.stdout.text.write("\{body(lines)}\n") catch {
    error => {
      let message = describe("cannot write the report", error)
      let written = saved.map(s => already_written(s.files)).unwrap_or("")
      print_failure(["error: \{message}\{written}"])
    }
  } noraise {
    _ => {
      // Not in the report, so that two renders of one score read the same.
      if saved is Some({ score, files, }) && !files.is_empty() {
        let score = if score == "-" { "standard input" } else { score }
        print_error(["\{score} -> \{files.join(", ")}"])
      }
      status
    }
  }
}

///|
/// With standard error gone, only the exit status is left to tell.
async fn print_error(lines : Array[String]) -> Unit noraise {
  @stdio.stderr.text.write("\{body(lines)}\n") catch {
    _ => ()
  }
}

///|
async fn print_failure(lines : Array[String]) -> Int32 noraise {
  print_error(lines)
  FAILED
}

///|
pub async fn run_cli() -> Unit noraise {
  let exit = dispatch() catch {
    UsageError(message) => failure(message)
    error => failure("\{error}")
  }
  let status = match exit {
    Printed(lines, saved~) => print_report(lines, saved~, status=0)
    Refused(lines) => print_report(lines, saved=None, status=REFUSED)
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
    Help(text) | Version(text) => return Printed(parser_lines(text), saved=None)
    Failed(error) => return Failed(parser_lines("\{error}"))
  }
  match matches.subcommand {
    Some(("check", matches)) => run_check(matches)
    Some(("render", matches)) => run_render(matches)
    _ => abort("argparse requires one of the subcommands")
  }
}

///|
async fn run_check(matches : @argparse.Matches) -> Exit {
  let sample_rate = integer(matches, "sample-rate")
  let block_size = integer(matches, "block-size")
  let path = value(matches, "file")
  let text = read_score(path)
  let { score, sounds, } = @instrument.read(text, @sounds.standard()) catch {
    Mistake(at, message) => {
      let verdict = @check.Refused(
        @check.Refusal::unready(text, Mistake(at, message)),
      )
      return reported({ sample_rate, block_size, verdict, }, path)
    }
  }
  let manifest = read_manifests(matches, sounds.catalog(), Set([]))
  let player = @check.player(
    sample_rate~,
    block_size~,
    sounds~,
    catalog=manifest.catalog,
  ) catch {
    error => return failure(error.message())
  }
  let verdict = @check.check(score, player) catch {
    error => return failure(error.message())
  }
  reported({ sample_rate, block_size, verdict, }, path)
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
async fn run_render(matches : @argparse.Matches) -> Exit {
  let cycles = match matches.values.get("cycles") {
    Some(_) =>
      Some(
        parsed(matches, "cycles", @limits.NotPositive.message(), text => {
          @limits.Cycles(@string.parse_int(text))
        }),
      )
    None => None
  }
  let target_peak = parse_normalization(matches)
  let inputs : Set[String] = Set([])
  let score_path = value(matches, "file")
  let text = read_score(score_path)
  if score_path != "-" {
    let resolved = during("cannot read '\{score_path}'", () => {
      @fs.realpath(score_path)
    })
    inputs.insert(resolved)
  }
  fn refused(refusal : @check.Refusal) -> Exit {
    reported(
      {
        sample_rate: @render.RATE,
        block_size: @render.BLOCK,
        verdict: Refused(refusal),
      },
      score_path,
    )
  }
  let { score, sounds, } = @instrument.read(text, @sounds.standard()) catch {
    Mistake(at, message) =>
      return refused(@check.Refusal::unready(text, Mistake(at, message)))
  }
  let manifest = read_manifests(matches, sounds.catalog(), inputs)
  let embedded = match matches.values.get("samples") {
    Some(_) => {
      let dir = value(matches, "samples")
      for sample in @sounds.recorded() {
        let name = sample.sound.name()
        // No score can name a built-in one that a manifest replaces.
        manifest.files.get_or_init(name, () => ("\{dir}/\{name}.flac", Preserve))
        |> ignore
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
  let wav = output(matches, "out", inputs)
  let events = output(matches, "events", inputs)
  if wav is Some(audio) && events is Some(log) && audio.path == log.path {
    return failure("--out and --events must name different files")
  }
  async fn mix(on_onset_json : (async (String) -> Unit)?) -> @render.Rendering {
    @render.render(
      score,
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
      sounds~,
      catalog=manifest.catalog,
      cycles?,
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
    @render.Refused(refusal) => return refused(refusal)
    error => raise error
  }
  let wav = if wav is Some(audio) {
    let encoded = rendering.encode_wav(target_peak?)
    let (_, file) = audio.stage(file => file.write(encoded.bytes))
    staged.push(file)
    Some(encoded)
  } else {
    None
  }
  let files = publish(staged)
  Printed(rendering.to_lines(wav?), saved=Some({ score: score_path, files, }))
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
