///|
pub const MAX_MANIFEST_MIB = 1

///|
pub const MAX_MANIFEST_BYTES : Int32 = MAX_MANIFEST_MIB * 1024 * 1024

///|
pub struct FileName(String)

///|
impl ToJson for FileName with fn to_json(self) {
  Json::string(self.0)
}

///|
fn recording_path(file : String) -> FileName? {
  guard !file.trim().is_empty() && !file.contains("\u0000") else { return None }
  Some(FileName(file))
}

///|
impl @json.FromJson for FileName with fn from_json(json, ctx) {
  guard json is String(file) && recording_path(file) is Some(path) else {
    raise ctx.error("expected a recording path")
  }
  path
}

///|
#derive(FromJson, ToJson)
pub struct Entry {
  name : String
  file : FileName
  root : String
}

///|
#derive(FromJson, ToJson)
priv struct Manifest {
  samples : Array[Entry]
}

///|
/// Names and roots are already declared. A replacement can change the file.
pub fn encode_manifest(
  entries : Array[(String, String, String)],
) -> Result[Bytes, String] {
  let samples : Array[Entry] = []
  for entry in entries {
    let (name, file, root) = entry
    guard recording_path(file) is Some(path) else {
      return Err(
        "Invalid recording path for '\{name}'. Rename and reconnect the file before exporting.",
      )
    }
    samples.push({ name, file: path, root, })
  }
  let manifest : Manifest = { samples, }
  let bytes = @utf8.encode(ToJson::to_json(manifest).stringify())
  guard bytes.length() <= MAX_MANIFEST_BYTES else {
    return Err(
      "Sample manifest exceeds \{MAX_MANIFEST_MIB} MiB. Reconnect files with shorter names or reopen with fewer samples before exporting.",
    )
  }
  Ok(bytes)
}

///|
/// Decode the wire format without interpreting paths or assuming a catalog.
pub fn parse_manifest(bytes : Bytes) -> Result[Array[Entry], String] {
  guard bytes.length() <= MAX_MANIFEST_BYTES else {
    return Err("Sample manifest exceeds \{MAX_MANIFEST_MIB} MiB")
  }
  let text = @utf8.decode(bytes[:]) catch {
    _ => return Err("sample manifest must be UTF-8")
  }
  try {
    let manifest : Manifest = @json.from_json(
      @json.parse(text, reject_duplicate_keys=true),
    )
    Ok(manifest.samples)
  } catch {
    error => Err("invalid sample bank JSON: \{error}")
  }
}

///|
/// File pickers and manifests use the same Mini spelling and catalog rules.
pub fn declare_sample(
  catalog : @sound.Catalog,
  name : String,
  pitch : String,
) -> Result[@sound.Catalog, String] {
  guard @mini.sample_root(pitch) is Some(root) else {
    return Err("sample '\{name}' needs a root note such as A4")
  }
  match @sound.SampleName::parse(name) {
    Err(reason) => Err(reason)
    Ok(name) => catalog.add(name~, root~)
  }
}
