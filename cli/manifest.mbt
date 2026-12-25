///|
priv struct Manifest {
  catalog : @sound.Catalog
  files : Map[String, (String, @sample_assets.ChannelPolicy)]
}

///|
/// Add the samples of every manifest to `catalog`. Check and render share this
/// validation. Only render opens recordings.
async fn read_manifests(
  matches : @argparse.Matches,
  catalog : @sound.Catalog,
  inputs : Set[String],
) -> Manifest raise UsageError {
  let mut catalog = catalog
  let files = Map([])
  for path in matches.values.get("sample-bank").unwrap_or([]) {
    let resolved = during("cannot read sample manifest '\{path}'", () => {
      @fs.realpath(path)
    })
    inputs.insert(resolved)
    let dir = @path.Path(path).dirname()
    let bytes = read_bank_file(
      path,
      "sample manifest '\{path}'",
      limit_mib=@sample_assets.MAX_MANIFEST_MIB,
    )
    let entries = match @sample_assets.parse_manifest(bytes) {
      Ok(entries) => entries
      Err(message) => raise UsageError("\{path}: \{message}")
    }
    for { name, file, root, channels, } in entries {
      catalog = match @sample_assets.declare_sample(catalog, name, root) {
        Ok(next) => next
        Err(message) => raise UsageError("\{path}: \{message}")
      }
      let recording = @path.Path(file.0)
      let resolved = if recording.is_absolute() {
        file.0
      } else {
        dir.join(recording).to_string()
      }
      files[name] = (resolved, channels)
    }
  }
  { catalog, files, }
}

///|
async fn read_bank_file(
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
