///|
/// The sample store of the browser host (ADR-0026 Decision 6): 64 sample
/// numbers, waveforms up to 30 s at 48 kHz, and 32 MiB of samples in all.
pub const SAMPLE_ENTRIES : Int32 = @sound.SAMPLE_ENTRIES

///|
/// Make the browser's sample store at `sample_rate`, with what `load` puts in
/// it. Making it takes 15–20 ms, so the host makes it before the first render.
pub fn init_sample_store(
  sample_rate : Double,
  load : (@moondsp.SampleStore, @moondsp.SampleRate) -> Unit raise,
) -> Bool {
  guard playback_host.state is NoStore else {
    ignore(set_scheduler_parse_error("Sample store is already initialized"))
    return false
  }
  let rate = @moondsp.SampleRate(sample_rate) catch {
    error => {
      ignore(set_scheduler_parse_error("\{error}"))
      return false
    }
  }
  let store = try! @moondsp.SampleStore(
    max_entries=SAMPLE_ENTRIES,
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
    capacity=ScalarCount(@sample_bank.STORE_SCALARS),
  )
  load(store, rate) catch {
    error => {
      ignore(set_scheduler_parse_error("\{error}"))
      return false
    }
  }
  playback_host.state = Ready(
    samples=store,
    rate~,
    layout=@sound.CatalogBuffer(),
  )
  ignore(set_scheduler_parse_success())
  true
}

///|
/// The built-in bank by sample number, built once so loading on the audio
/// thread reads it without allocating.
let bank : ArrayView[@sound.Sample] = @sound.Catalog::standard().samples()

///|
pub fn sample_layout_stage(index : Int32, root : Double) -> Bool {
  defer clear_playback_input()
  match playback_host.state {
    NoStore => false
    Ready(layout~, ..) | Playing(layout~, ..) =>
      layout.stage(
        index,
        playback_host.input.chars,
        root,
        truncated=playback_host.input.error is Some(_),
      )
      is Accepted
  }
}

///|
pub fn sample_layout_commit(count : Int32) -> Bool {
  match playback_host.state {
    NoStore => false
    Ready(layout~, ..) | Playing(layout~, ..) =>
      layout.commit(count) is Accepted
  }
}

///|
/// The number of samples in the built-in bank; sample number `n` is
/// `@sound.Catalog::standard().samples()[n]`.
pub fn sample_bank_count() -> Int32 {
  bank.length()
}

///|
/// The name of bank sample `entry`, or "" outside the bank.
pub fn sample_bank_name(entry : Int32) -> String {
  if entry >= 0 && entry < bank.length() {
    bank[entry].name()
  } else {
    ""
  }
}

///|
fn sample_limit_code(limit : @moondsp.SampleLimit?) -> Int32 {
  match limit {
    None => 0
    Some(Entries) => 1
    Some(Length) => 2
    Some(Memory) => 3
  }
}

///|
fn pcm_layout(channels : Int32) -> @moondsp.PcmLayout? {
  match channels {
    1 => Some(Mono)
    2 => Some(Stereo)
    _ => None
  }
}

///|
pub fn sample_reserve(entry : Int32, frames : Int32, channels : Int32) -> Int32 {
  guard pcm_layout(channels) is Some(layout) else { return 2 }
  guard entry >= 0 && entry < bank.length() && bank[entry].source() is Recorded else {
    return 1
  }
  match playback_host.state {
    NoStore => 4
    Ready(samples~, ..) | Playing(samples~, ..) =>
      sample_limit_code(
        samples.reserve(id=entry, layout~, frames=FrameCount(frames)),
      )
  }
}

///|
/// Begin loading `frames` mono or stereo frames into sample number
/// `entry`, whose root is its `@sound.Sample::root_pitch`, which `s("…")`
/// plays it at. Returns 0, or what refused it: 1 the sample number, 2 the length or width, 3 the
/// store's memory (ADR-0026 Decision 6), 4 no store yet.
pub fn sample_load_begin(
  entry : Int32,
  frames : Int32,
  channels : Int32,
) -> Int32 {
  let (store, catalog) = match playback_host.state {
    NoStore => return 4
    Ready(samples=store, layout~, ..) => {
      store.scan(() => ())
      (store, layout.snapshot())
    }
    Playing(samples=store, player~, ..) => {
      player.reclaim_samples()
      (store, player.catalog())
    }
  }
  guard pcm_layout(channels) is Some(layout) else {
    store.abandon()
    return 2
  }
  guard catalog.at(entry) is Some(sample) else {
    store.abandon()
    return 1
  }
  sample_limit_code(
    store.begin(
      id=entry,
      layout~,
      frames=FrameCount(frames),
      root_pitch=sample.root_pitch(),
    ),
  )
}

///|
/// Append one scalar (interleaved L/R for stereo). Returns 0, or what
/// refused it: 1 nothing being loaded, 2 waveform already full, 3
/// a non-finite value, 4 no store yet. Allocates nothing.
pub fn sample_load_append(value : Float) -> Int32 {
  match playback_host.state {
    NoStore => 4
    Ready(samples=store, ..) | Playing(samples=store, ..) =>
      match store.append(value) {
        None => 0
        Some(NoRegistration) => 1
        Some(Full) => 2
        Some(NotFinite) => 3
      }
  }
}

///|
/// Finish loading, so new notes on the sample number play the waveform.
/// Returns false when the load is absent or incomplete.
pub fn sample_load_commit() -> Bool {
  match playback_host.state {
    NoStore => false
    Ready(samples=store, ..) | Playing(samples=store, ..) => store.commit()
  }
}

///|
/// Whether sample number `entry` has a waveform.
pub fn sample_loaded(entry : Int32) -> Bool {
  match playback_host.state {
    NoStore => false
    Ready(samples=store, ..) | Playing(samples=store, ..) => store.has(id=entry)
  }
}
