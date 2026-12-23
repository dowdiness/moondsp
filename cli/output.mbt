///|
priv struct Output {
  /// As the user wrote it.
  name : String
  path : String
  replace : Bool
}

///|
async fn output(
  matches : @argparse.Matches,
  option : String,
  inputs : Set[String],
) -> Output? raise UsageError {
  guard matches.values.get(option) is Some([.., name]) else { return None }
  guard !name.is_empty() && !name.has_suffix(@path.sep.to_string()) else {
    raise UsageError("--\{option} requires a file name")
  }
  during("cannot write '\{name}'", () => {
    // Inspect the entry itself: a dangling link is not a free output name.
    let destination = try @fs.kind(name, follow_symlink=false) catch {
      @os_error.OsError(NotFound, ..) => {
        let path = @path.Path(name)
        let dir = @path.Path(@fs.realpath(path.dirname().to_string()))
        let path = dir.join(@path.Path(path.basename().to_owned())).to_string()
        return Some({ name, path, replace: false, })
      }
      error => raise error
    } noraise {
      Regular if @fs.can_write(name) => @fs.realpath(name)
      SymLink =>
        raise UsageError("--\{option} cannot be a symbolic link: '\{name}'")
      _ =>
        raise UsageError(
          "--\{option} requires a writable regular file: '\{name}'",
        )
    }
    if inputs.contains(destination) {
      raise UsageError("--\{option} must differ from the input file: '\{name}'")
    }
    Some({ name, path: destination, replace: true, })
  })
}

///|
/// Only fully written, closed files can be published.
priv struct StagedOutput {
  output : Output
  temp : String
}

///|
async fn[T] Output::stage(
  self : Output,
  write : async (@fs.File) -> T,
) -> (T, StagedOutput) {
  let action = "cannot write '\{self.name}'"
  let dir = @path.Path(self.path).dirname()
  let temp = dir.join(@path.Path(".moondsp-\{@random.uint64()}")).to_string()
  let file = during(action, () => {
    @fs.create(temp, allow_existing=false, permission=0o600)
  })
  errdefer (@fs.remove(temp) catch { _ => () })
  defer file.close()
  let result = write(file) catch {
    @io.WriterError::_ as error => raise UsageError(describe(action, error))
    error => raise error
  }
  during(action, () => file.sync(only_data=true))
  (result, { output: self, temp, })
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
