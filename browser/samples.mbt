///|
/// The sample store of the browser host (ADR-0026 Decision 6): 64 sample
/// numbers, waveforms up to 30 s at 48 kHz, and 32 MiB of samples in all.
const SAMPLE_ENTRIES : Int32 = @sound.SAMPLE_ENTRIES

///|
/// Make the browser's sample store at `sample_rate`, with what `load` puts in
/// it. Making it takes 15–20 ms, so the host makes it before the first render.
fn sample_store_init_with(
  sample_rate : Double,
  load : (@moondsp.SampleStore, @moondsp.SampleRate) -> Unit raise,
) -> Bool {
  guard playback_host.state is NoStore else {
    return fail_playback("Sample store is already initialized")
  }
  let rate = @moondsp.SampleRate(sample_rate) catch {
    error => return fail_playback("\{error}")
  }
  let store = try! @moondsp.SampleStore(
    max_entries=SAMPLE_ENTRIES,
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
    capacity=ScalarCount(@sample_bank.STORE_SCALARS),
  )
  load(store, rate) catch {
    error => return fail_playback("\{error}")
  }
  playback_host.state = Ready(
    samples=store,
    rate~,
    layout=@sound.CatalogBuffer(),
  )
  clear_playback_error()
  true
}

///|
/// The built-in bank by sample number, built once so loading on the audio
/// thread reads it without allocating.
let bank : ArrayView[@sound.Sound] = @sound.Catalog::standard().samples()

///|
#export_name("sample_layout_stage")
pub fn sample_layout_stage(index : Int32, root : Double) -> Bool {
  defer sample_clear_name()
  playback_host.state.layout() is Some(layout) &&
  layout.stage(
    index~,
    name_codes=playback_host.input.chars,
    root_midi=root,
    truncated=playback_host.input.invalid,
  )
  is Accepted
}

///|
#export_name("sample_layout_commit")
pub fn sample_layout_commit(count : Int32) -> Bool {
  playback_host.state.layout() is Some(layout) &&
  layout.commit(count~) is Accepted
}

///|
/// The number of samples in the built-in bank; sample number `n` is
/// `@sound.Catalog::standard().samples()[n]`.
#export_name("sample_bank_count")
pub fn sample_bank_count() -> Int32 {
  bank.length()
}

///|
/// The name of bank sample `entry`, or "" outside the bank.
fn sample_bank_name(entry : Int32) -> String {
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
#export_name("sample_reserve")
pub fn sample_reserve(entry : Int32, frames : Int32, channels : Int32) -> Int32 {
  guard pcm_layout(channels) is Some(layout) else { return 2 }
  guard entry >= 0 &&
    entry < bank.length() &&
    bank[entry].source is Sample(waveform=Recorded, ..) else {
    return 1
  }
  guard playback_host.state.store() is Some(samples) else { return 4 }
  sample_limit_code(
    samples.reserve(id=entry, layout~, frames=FrameCount(frames)),
  )
}

///|
/// Begin loading `frames` mono or stereo frames into sample number
/// `entry`, whose root is its `root`, which `s("…")`
/// plays it at. Returns 0, or what refused it: 1 the sample number, 2 the length or width, 3 the
/// store's memory (ADR-0026 Decision 6), 4 no store yet.
#export_name("sample_load_begin")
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
  guard catalog.samples().get(entry) is Some(sample) else {
    store.abandon()
    return 1
  }
  sample_limit_code(
    store.begin(
      id=entry,
      layout~,
      frames=FrameCount(frames),
      root_pitch=sample.root,
    ),
  )
}

///|
/// Append one scalar (interleaved L/R for stereo). Returns 0, or what
/// refused it: 1 nothing being loaded, 2 waveform already full, 3
/// a non-finite value, 4 no store yet. Allocates nothing.
#export_name("sample_load_append")
pub fn sample_load_append(value : Float) -> Int32 {
  guard playback_host.state.store() is Some(store) else { return 4 }
  match store.append(value) {
    None => 0
    Some(NoRegistration) => 1
    Some(Full) => 2
    Some(NotFinite) => 3
  }
}

///|
/// Finish loading, so new notes on the sample number play the waveform.
/// Returns false when the load is absent or incomplete.
#export_name("sample_load_commit")
pub fn sample_load_commit() -> Bool {
  playback_host.state.store() is Some(store) && store.commit()
}

///|
/// Whether sample number `entry` has a waveform.
#export_name("sample_loaded")
pub fn sample_loaded(entry : Int32) -> Bool {
  playback_host.state.store() is Some(store) && store.has(id=entry)
}

///|
#export_name("sample_store_init")
pub fn sample_store_init(sample_rate : Double) -> Bool {
  sample_store_init_with(sample_rate, (store, rate) => {
    @sounds.load_generated(store, rate)
  })
}

///|
#export_name("sample_bank_capacity")
pub fn sample_bank_capacity() -> Int32 {
  SAMPLE_ENTRIES
}

///|
#export_name("sample_bank_name_length")
pub fn sample_bank_name_length(entry : Int32) -> Int32 {
  sample_bank_name(entry).length()
}

///|
#export_name("sample_bank_name_char")
pub fn sample_bank_name_char(entry : Int32, index : Int32) -> Int32 {
  sample_bank_name(entry).get(index).map_or(0, UInt16::to_int)
}
