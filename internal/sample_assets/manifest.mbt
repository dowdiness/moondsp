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
pub fn FileName::parse(file : String) -> FileName? {
  guard !file.trim().is_empty() && !file.contains("\u0000") else { return None }
  Some(FileName(file))
}

///|
impl @json.FromJson for FileName with fn from_json(json, ctx) {
  guard json is String(file) && FileName::parse(file) is Some(path) else {
    raise ctx.error("expected a recording path")
  }
  path
}

///|
pub(all) enum ChannelPolicy {
  Mono
  Preserve
}

///|
pub fn ChannelPolicy::parse(value : String) -> ChannelPolicy? {
  match value {
    "preserve" => Some(Preserve)
    "mono" => Some(Mono)
    _ => None
  }
}

///|
pub fn ChannelPolicy::name(self : ChannelPolicy) -> String {
  match self {
    Preserve => "preserve"
    Mono => "mono"
  }
}

///|
impl ToJson for ChannelPolicy with fn to_json(self) {
  Json::string(self.name())
}

///|
#derive(ToJson)
pub(all) struct Entry {
  name : String
  file : FileName
  root : String
  channels : ChannelPolicy
}

///|
impl @json.FromJson for Entry with fn from_json(json, ctx) {
  guard json is { "name": name, "file": file, "root": root, .. } else {
    raise ctx.error("expected a sample with name, file and root")
  }
  let channels = match json {
    { "channels": String(value), .. } if ChannelPolicy::parse(value)
      is Some(policy) => policy
    { "channels": _, .. } =>
      raise ctx.add_key("channels").error("expected 'mono' or 'preserve'")
    _ => Preserve
  }
  {
    name: @json.from_json(name, path=ctx.add_key("name")),
    file: @json.from_json(file, path=ctx.add_key("file")),
    root: @json.from_json(root, path=ctx.add_key("root")),
    channels,
  }
}

///|
#derive(FromJson, ToJson)
priv struct Manifest {
  samples : Array[Entry]
}

///|
pub fn encode_manifest(samples : Array[Entry]) -> Result[Bytes, String] {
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
