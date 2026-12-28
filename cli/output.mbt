///|
/// What a file holds, by its extension.
priv enum Format {
  Wav
  Onsets
}

///|
fn Format::of_name(name : String) -> Format raise UsageError {
  match @path.Path(name).basename().to_owned().to_lower() {
    [.., .. ".wav"] => Wav
    [.., .. ".jsonl"] => Onsets
    _ =>
      raise UsageError(
        "-o '\{name}' must end in .wav (the sound) or .jsonl (its notes)",
      )
  }
}

///|
priv struct Output {
  /// As the user wrote it.
  name : String
  path : String
  replace : Bool
  format : Format
}

///|
/// Where each file goes, if it may be written at all.
async fn outputs(
  names : Array[(String, Format)],
  inputs : Set[String],
) -> Array[Output] raise UsageError {
  let outputs : Array[Output] = []
  for entry in names {
    let (name, format) = entry
    let (path, replace) = destination(name)
    guard !inputs.contains(path) else {
      raise UsageError("-o must differ from the input file: '\{name}'")
    }
    guard !outputs.any(other => other.path == path) else {
      raise UsageError("-o names one file twice: '\{name}'")
    }
    outputs.push({ name, path, replace, format, })
  }
  outputs
}

///|
/// The resolved path, and whether a file is there now.
async fn destination(name : String) -> (String, Bool) raise UsageError {
  during("cannot write '\{name}'", () => {
    // Inspect the entry itself: a dangling link is not a free output name.
    try @fs.kind(name, follow_symlink=false) catch {
      @os_error.OsError(NotFound, ..) => {
        let path = @path.Path(name)
        let dir = @path.Path(@fs.realpath(path.dirname().to_string()))
        (dir.join(@path.Path(path.basename().to_owned())).to_string(), false)
      }
      error => raise error
    } noraise {
      Regular if @fs.can_write(name) => (@fs.realpath(name), true)
      SymLink => raise UsageError("-o cannot be a symbolic link: '\{name}'")
      _ => raise UsageError("-o requires a writable regular file: '\{name}'")
    }
  })
}

///|
/// Only fully written, closed files can be published.
priv struct StagedOutput {
  output : Output
  temp : String
}

///|
async fn Output::stage(
  self : Output,
  bytes : Bytes,
) -> StagedOutput raise UsageError {
  let dir = @path.Path(self.path).dirname()
  let temp = dir.join(@path.Path(".moondsp-\{@random.uint64()}")).to_string()
  during("cannot write '\{self.name}'", () => {
    let file = @fs.create(temp, allow_existing=false, permission=0o600)
    errdefer (@fs.remove(temp) catch { _ => () })
    defer file.close()
    file.write(bytes)
    file.sync(only_data=true)
  })
  { output: self, temp, }
}

///|
/// Give every staged file its name, in order, and return the names. Two
/// renames cannot be one step, so a failure says which names are taken. A
/// file leaves `staged` with its temporary name, which is then anyone's.
async fn publish(
  staged : Array[StagedOutput],
) -> Array[String] raise UsageError {
  let written = []
  while staged is [{ output, temp, }, ..] {
    @fs.rename(temp, output.path, replace=output.replace) catch {
      error =>
        raise UsageError(
          describe("cannot write '\{output.name}'", error) +
          already_written(written),
        )
    }
    staged.remove(0) |> ignore
    written.push(output.name)
  }
  written
}

///|
/// Remove what a failed run staged and did not publish.
async fn discard(staged : Array[StagedOutput]) -> Unit noraise {
  for { temp, .. } in staged {
    @fs.remove(temp) catch {
      _ => ()
    }
  }
}
