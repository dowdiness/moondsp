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
/// The policy that a manifest writes as `value`.
pub fn parse_channels(value : String) -> @pcm.ChannelPolicy? {
  match value {
    "preserve" => Some(Preserve)
    "mono" => Some(Mono)
    _ => None
  }
}

///|
pub fn channels_name(channels : @pcm.ChannelPolicy) -> String {
  match channels {
    Preserve => "preserve"
    Mono => "mono"
  }
}

///|
pub(all) struct Entry {
  name : String
  file : FileName
  root : String
  channels : @pcm.ChannelPolicy
}

///|
impl ToJson for Entry with fn to_json(self) {
  {
    "name": self.name,
    "file": self.file,
    "root": self.root,
    "channels": channels_name(self.channels),
  }
}

///|
impl @json.FromJson for Entry with fn from_json(json, ctx) {
  guard json is { "name": name, "file": file, "root": root, .. } else {
    raise ctx.error("expected a sample with name, file and root")
  }
  let channels = match json {
    { "channels": String(value), .. } if parse_channels(value) is Some(policy) =>
      policy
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
/// Why a manifest or one of its samples cannot be used, in words for its author.
pub suberror ManifestError {
  ManifestError(String)
}

///|
pub impl Show for ManifestError with fn output(self, logger) {
  let ManifestError(reason) = self
  logger.write_string(reason)
}

///|
pub fn encode_manifest(samples : Array[Entry]) -> Bytes raise ManifestError {
  let manifest : Manifest = { samples, }
  let bytes = @utf8.encode(ToJson::to_json(manifest).stringify())
  guard bytes.length() <= MAX_MANIFEST_BYTES else {
    raise ManifestError(
      "Sample manifest exceeds \{MAX_MANIFEST_MIB} MiB. Reconnect files with shorter names or reopen with fewer samples before exporting.",
    )
  }
  bytes
}

///|
/// Decode the wire format without interpreting paths or assuming a catalog.
pub fn parse_manifest(bytes : Bytes) -> Array[Entry] raise ManifestError {
  guard bytes.length() <= MAX_MANIFEST_BYTES else {
    raise ManifestError("Sample manifest exceeds \{MAX_MANIFEST_MIB} MiB")
  }
  let text = @utf8.decode(bytes[:]) catch {
    _ => raise ManifestError("sample manifest must be UTF-8")
  }
  try {
    let manifest : Manifest = @json.from_json(
      @json.parse(text, reject_duplicate_keys=true),
    )
    manifest.samples
  } catch {
    error => raise ManifestError("invalid sample bank JSON: \{error}")
  }
}

///|
/// File pickers and manifests use the same Mini spelling and catalog rules.
pub fn declare_sample(
  catalog : @palette.Catalog,
  name : String,
  pitch : String,
) -> @palette.Catalog raise ManifestError {
  guard @pitch.RootPitch::parse(pitch) is Some(root) else {
    raise ManifestError("sample '\{name}' needs a root note such as A4")
  }
  catalog.add_sample(name[:], root~) catch {
    error => raise ManifestError("\{error}")
  }
}
