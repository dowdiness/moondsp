///|
priv struct Output {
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
        return Some({ path, replace: false, })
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
    Some({ path: destination, replace: true, })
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
  let action = "cannot write '\{self.path}'"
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
async fn StagedOutput::publish(self : StagedOutput) -> Unit raise UsageError {
  during("cannot write '\{self.output.path}'", () => {
    @fs.rename(self.temp, self.output.path, replace=self.output.replace)
  })
}
