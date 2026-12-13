///|
/// The sample store of the browser host (ADR-0026 Decision 6): 64 sample
/// numbers, waveforms up to 30 s at 48 kHz, and 32 MiB of samples in all.
pub const SAMPLE_ENTRIES : Int32 = 64

///|
pub const SAMPLE_MAX_LENGTH : Int32 = 1440000

///|
pub const SAMPLE_CAPACITY : Int32 = 8388608

///|
/// Make the browser's sample store at `sample_rate`, with what `load` puts in
/// it. Making it takes 15–20 ms, so the host makes it before the first render.
pub fn init_sample_store(
  sample_rate : Double,
  load : (@moondsp.SampleStore, @moondsp.SampleRate) -> Unit raise,
) -> Bool {
  guard host.val is NoStore else {
    ignore(set_scheduler_parse_error("Sample store is already initialized"))
    return false
  }
  let rate = @moondsp.SampleRate(sample_rate) catch {
    error => {
      ignore(set_scheduler_parse_error("\{error}"))
      return false
    }
  }
  let store = @moondsp.SampleStore(
    max_entries=SAMPLE_ENTRIES,
    max_samples_per_entry=SAMPLE_MAX_LENGTH,
    total_sample_capacity=SAMPLE_CAPACITY,
  )
  load(store, rate) catch {
    error => {
      ignore(set_scheduler_parse_error("\{error}"))
      return false
    }
  }
  host.val = Ready(samples=store, rate~)
  ignore(set_scheduler_parse_success())
  true
}

///|
/// The built-in bank by sample number, built once so loading on the audio
/// thread reads it without allocating.
let bank : Array[@sound.Sample] = @sound.Catalog::standard().samples().to_owned()

///|
/// The number of samples in the built-in bank; sample number `n` is
/// `@sound.Catalog::standard().samples().to_owned()[n]`.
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
/// Begin loading a waveform of `length` samples into bank sample number
/// `entry`, whose root is its `@sound.Sample::root_pitch`, which `s("…")`
/// plays it at. Returns 0, or what refused it: 1 the sample number, 2 the length, 3 the
/// store's memory (ADR-0026 Decision 6), 4 no store yet.
pub fn sample_load_begin(entry : Int32, length : Int32) -> Int32 {
  let store = match host.val {
    NoStore => return 4
    Ready(samples=store, ..) => {
      store.scan(() => ())
      store
    }
    Playing(samples=store, player~, ..) => {
      player.reclaim_samples()
      store
    }
  }
  guard entry >= 0 && entry < bank.length() else { return 1 }
  match store.begin(id=entry, length~, root_pitch=bank[entry].root_pitch()) {
    None => 0
    Some(Entries) => 1
    Some(Length) => 2
    Some(Memory) => 3
  }
}

///|
/// Write sample `offset` of the waveform being loaded. Returns 0, or what
/// refused it: 1 nothing being loaded, 2 an offset outside the waveform, 3
/// a non-finite value, 4 no store yet. Allocates nothing.
pub fn sample_load_write(offset : Int32, value : Float) -> Int32 {
  match host.val {
    NoStore => 4
    Ready(samples=store, ..) | Playing(samples=store, ..) =>
      match store.write(offset~, sample=value) {
        None => 0
        Some(NoRegistration) => 1
        Some(Offset) => 2
        Some(NotFinite) => 3
      }
  }
}

///|
/// Finish loading, so new notes on the sample number play the waveform.
/// Returns false when nothing was being loaded.
pub fn sample_load_commit() -> Bool {
  match host.val {
    NoStore => false
    Ready(samples=store, ..) | Playing(samples=store, ..) => store.commit()
  }
}

///|
/// Whether sample number `entry` has a waveform.
pub fn sample_loaded(entry : Int32) -> Bool {
  match host.val {
    NoStore => false
    Ready(samples=store, ..) | Playing(samples=store, ..) => store.has(id=entry)
  }
}
