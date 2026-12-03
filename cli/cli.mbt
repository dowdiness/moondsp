///|
const VERSION : String = "0.6.0"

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
    about="Check Mini scores without a browser.",
    version="moondsp \{VERSION}",
    subcommand_required=true,
    subcommands=[
      @argparse.Command(
        "check",
        about="Report whether the live editor and a player accept a score.",
        options=[
          @argparse.OptionArg(
            "format",
            long="format",
            default_values=["text"],
            about="Report format: text or json.",
          ),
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
        positionals=[
          @argparse.PositionArg(
            "file",
            num_args=@argparse.ValueRange::single(),
            allow_hyphen_values=true,
            about="Score file, or - for standard input.",
          ),
        ],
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
    name => fail("unhandled subcommand: \{name}")
  }
}

///|
async fn run_check(matches : @argparse.Matches) -> Int32 {
  let json = match value(matches, "format") {
    "text" => false
    "json" => true
    other =>
      raise UsageError(
        "invalid value '\{other}' for '--format': expected text or json",
      )
  }
  let sample_rate = positive_int(matches, "sample-rate")
  let block_size = positive_int(matches, "block-size")
  let path = value(matches, "file")
  let text = if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
  let report = @check.check(text, sample_rate~, block_size~)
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
