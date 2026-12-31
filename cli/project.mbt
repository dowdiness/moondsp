///|
/// The samples of the author that a score can use: the `samples.json` beside it,
/// if there is one.
priv struct Project {
  manifest : Manifest?
}

///|
priv struct Manifest {
  path : String
  entries : Array[@sample_files.Entry]
}

///|
/// The project of the score at `path`. Standard input has that of the current
/// directory.
async fn Project::beside(path : String) -> Project raise UsageError {
  let dir = @path.Path(path).dirname()
  let path = if path == "-" || dir.to_string() == "." {
    "samples.json"
  } else {
    dir.join(@path.Path("samples.json")).to_string()
  }
  let is_there = during("cannot read '\{path}'", () => @fs.exists(path))
  guard is_there else { return { manifest: None, } }
  let bytes = read_limited(
    path,
    "'\{path}'",
    limit_mib=@sample_files.MAX_MANIFEST_MIB,
  )
  let entries = @sample_files.parse_manifest(bytes) catch {
    ManifestError(message) => raise UsageError("\{path}: \{message}")
  }
  { manifest: Some({ path, entries, }), }
}

///|
fn Project::entries(self : Project) -> ArrayView[@sample_files.Entry] {
  self.manifest.map(manifest => manifest.entries[:]).unwrap_or([][:])
}

///|
/// An error of a sample is found in the manifest.
fn Project::explain(self : Project, error : @check.CheckError) -> UsageError {
  match (error, self.manifest) {
    (UnusableSample(message), Some({ path, .. })) =>
      UsageError("\{path}: \{message}")
    _ => UsageError(error.message())
  }
}

///|
/// A recording's file, which the manifest names from where it is.
fn Manifest::file(self : Manifest, entry : @sample_files.Entry) -> String {
  let recording = @path.Path(entry.file.0)
  if recording.is_absolute() {
    entry.file.0
  } else {
    @path.Path(self.path).dirname().join(recording).to_string()
  }
}

///|
/// Everything an output must not replace, whether the score uses it or not.
async fn Project::inputs(
  self : Project,
  scores : Array[String],
) -> Set[String] raise UsageError {
  let inputs = Set([])
  let files = scores.filter(score => score != "-")
  if self.manifest is Some(manifest) {
    files.push(manifest.path)
    files.append(manifest.entries.map(entry => manifest.file(entry)))
  }
  for file in files {
    // A recording that is not there fails only a score that plays it.
    let path = @fs.realpath(file) catch {
      @os_error.OsError(NotFound, ..) => continue
      error => raise UsageError(describe("cannot read '\{file}'", error))
    }
    inputs.insert(path)
  }
  inputs
}

///|
/// The recording of a sample: the author's, or else a standard one.
async fn Project::read_sample(
  self : Project,
  name : String,
) -> (Bytes, @palette.ChannelPolicy)? raise UsageError {
  if self.manifest is Some(manifest) &&
    manifest.entries.iter().find_first(entry => entry.name == name)
    is Some(entry) {
    let file = manifest.file(entry)
    let bytes = read_limited(file, "sample '\{name}' ('\{file}')", limit_mib=32)
    Some((bytes, entry.channels))
  } else {
    @recordings.file(name).map(bytes => (bytes, Preserve))
  }
}

///|
async fn read_limited(
  path : String,
  label : String,
  limit_mib~ : Int32,
) -> Bytes raise UsageError {
  during("cannot read \{label}", () => {
    guard @fs.kind(path) is Regular else {
      raise UsageError("\{label} needs a regular file")
    }
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    let size = file.size()
    guard size <= limit_mib.to_int64() * 1024L * 1024L else {
      raise UsageError("\{label} exceeds the \{limit_mib} MiB file limit")
    }
    file.read_exactly(size.to_int())
  })
}
