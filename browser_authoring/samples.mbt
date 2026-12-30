///|
#export_name("factory_catalog")
pub fn factory_catalog() -> @palette.Catalog {
  @palette.Catalog::standard()
}

///|
/// Build-time inputs for Live's page-side admission estimate.
#export_name("sample_budget")
pub fn sample_budget() -> String {
  let generated : Map[String, Json] = Map([])
  for sample in @palette.Catalog::standard().samples() {
    if sample.waveform is Generated(generator) {
      generated[sample.sound.name()] = Json::number(
        @presets.generator_duration(generator),
      )
    }
  }
  let budget : Json = {
    "store": @presets.DEFAULT_STORE_SCALARS,
    "limit": @presets.DEFAULT_SAMPLE_MAX_FRAMES,
    "generated": Json::object(generated),
  }
  budget.stringify()
}

///|
#export_name("factory_recording_info")
pub fn factory_recording_info(bytes : Bytes) -> String {
  let file = @flac.decode(bytes) catch { error => abort("\{Repr(error)}") }
  let info : Json = {
    "seconds": file.frame_count().to_double() / file.sample_rate.to_double(),
    "channels": file.channels,
  }
  info.stringify()
}

///|
#export_name("draft_catalog")
pub fn draft_catalog(draft : @mini.Draft) -> @palette.Catalog {
  draft.catalog()
}

///|
#export_name("extend_draft_catalog")
pub fn extend_draft_catalog(
  draft : @mini.Draft,
  catalog : @palette.Catalog,
  refused : (String) -> Unit,
) -> Unit {
  if draft.extend_catalog(catalog) is Err(error) {
    refused("\{Repr(error)}")
  }
}

///|
#export_name("sample_root_matches")
pub fn sample_root_matches(pitch : String, midi : Double) -> Bool {
  @pitch.RootPitch::parse(pitch) is Some(root) && root.midi == midi
}

///|
#export_name("add_recording")
pub fn add_recording(
  catalog : @palette.Catalog,
  name : String,
  pitch : String,
  added : (@palette.Catalog, Double, Int32) -> Unit,
  refused : (String) -> Unit,
) -> Unit {
  match @sample_assets.declare_sample(catalog, name, pitch) {
    Ok(next) => {
      let sample = next.samples()[catalog.samples().length()]
      added(next, sample.sound.root.midi, next.samples().length() - 1)
    }
    Err(reason) => refused(reason)
  }
}

///|
#export_name("manifest_byte_limit")
pub fn manifest_byte_limit() -> Int32 {
  @sample_assets.MAX_MANIFEST_BYTES
}

///|
#export_name("encode_manifest")
pub fn encode_manifest(
  visit : ((String, String, String, String) -> Unit) -> Unit,
  ready : (Bytes) -> Unit,
  refused : (String) -> Unit,
) -> Unit {
  let entries : Array[@sample_assets.Entry] = []
  let mut invalid = None
  visit((name, file, root, policy) => {
    guard @sample_assets.ChannelPolicy::parse(policy) is Some(channels) else {
      invalid = Some("Invalid channel policy for '\{name}'.")
      return
    }
    guard @sample_assets.FileName::parse(file) is Some(path) else {
      invalid = Some(
        "Invalid recording path for '\{name}'. Rename and reconnect the file before exporting.",
      )
      return
    }
    entries.push({ name, file: path, root, channels, })
  })
  if invalid is Some(reason) {
    return refused(reason)
  }
  match @sample_assets.encode_manifest(entries) {
    Ok(bytes) => ready(bytes)
    Err(reason) => refused(reason)
  }
}

///|
#export_name("parse_manifest")
pub fn parse_manifest(
  bytes : Bytes,
  emit : (String, String, String, String) -> Unit,
  refused : (String) -> Unit,
) -> Unit {
  match @sample_assets.parse_manifest(bytes) {
    Err(reason) => refused(reason)
    Ok(entries) =>
      for entry in entries {
        emit(entry.name, entry.file.0, entry.root, entry.channels.name())
      }
  }
}

///|
#export_name("vocabulary")
pub fn vocabulary(catalog : @palette.Catalog) -> String {
  ToJson::to_json(@mini.vocabulary(catalog~)).stringify()
}

///|
#export_name("methods_after")
pub fn methods_after(catalog : @palette.Catalog, receiver : String) -> String {
  ToJson::to_json(@mini.methods_after(receiver, catalog~)).stringify()
}

///|
extern "js" fn format_frames(frames : Int32) -> String =
  #| frames => frames.toLocaleString("en-US")

///|
/// Called in a dedicated worker, never in the AudioWorklet.
#export_name("prepare_recording")
pub fn prepare_recording(
  bytes : Bytes,
  hz : Double,
  policy : String,
  ready : (FixedArray[Float], Int32) -> Unit,
  refused : (String) -> Unit,
) -> Unit {
  let rate = @moondsp.SampleRate(hz) catch { e => return refused("\{e}") }
  guard @sample_assets.ChannelPolicy::parse(policy) is Some(channels) else {
    return refused("Invalid channel policy: \{policy}")
  }
  let (pcm, layout) = @sample_assets.prepare_pcm(
    bytes,
    rate,
    channels~,
    max_frames=FrameCount(@presets.DEFAULT_SAMPLE_MAX_FRAMES),
  ) catch {
    TooManyFrames(limit) =>
      return refused(
        "Recording exceeds \{format_frames(limit)} frames after conversion",
      )
    e => return refused("\{e}")
  }
  ready(pcm, layout.width())
}
