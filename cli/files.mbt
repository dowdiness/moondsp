///|
/// What was being done and why it failed, without the name of the internal
/// call that found out.
fn describe(action : String, error : Error) -> String {
  match error {
    @os_error.OsError(_) as error =>
      "\{@os_error.OsError::wrap_context(error, _ => action)}"
    @io.ReaderError::TransportError(cause, ..)
    | @io.WriterError::TransportError(cause, ..) => describe(action, cause)
    @io.ReaderError::MalformedText => "\{action}: not UTF-8 text"
    error => "\{action}: \{error}"
  }
}

///|
/// Run a step on files. The signature lets no other error escape, so a caller
/// cannot forget to say what it was doing.
async fn[T] during(action : String, step : async () -> T) -> T raise UsageError {
  step() catch {
    UsageError(message) => raise UsageError(message)
    error => raise UsageError(describe(action, error))
  }
}

///|
async fn read_score(path : String) -> String raise UsageError {
  if path == "-" {
    during("cannot read standard input", () => @stdio.stdin.text.read_all())
  } else {
    during("cannot read '\{path}'", () => @fs.read_text(path))
  }
}
