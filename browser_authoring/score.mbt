///|
priv struct Base {
  slot : Int32
  program : @build.Program
}

///|
priv enum PublicationState {
  Available(Base?)
  Published(base~ : Base?, next~ : Base, id~ : Int32)
}

///|
const LOCAL_SAMPLES : Int32 = 14

///|
extern "js" fn acquire(a : @build.ArenaWords, index : Int32) -> Int32 =
  #| (a, index) => Atomics.load(a, index)

///|
extern "js" fn publish(a : @build.ArenaWords, slot : Int32) -> Unit =
  #| (a, slot) => { Atomics.store(a, 0, -slot); }

///|
fn profile(a : FixedArray[Int32]) -> @compiled.Request {
  let hz = a[@build.RATE]
  let frames = a[@build.FRAMES]
  let count = a[@build.POOLS]
  guard @build.header_fits_pools(count) else { abort("invalid voice layout") }
  let window = try! @scheduler.max_query_window_for(
    sample_rate=@transport.SampleRate(hz.to_double()),
    frames=@transport.BlockFrames(frames),
  )
  let controls = @control.Control::all()
  let pools = ReadOnlyArray::from_array(
    [
      for i in 0..<count => {
        let bits = a[@build.MASKS + i].reinterpret_as_uint()
        let keys = ReadOnlyArray::from_array(
          [
            for index, key in controls if (bits & (1U << index)) != 0U => key
          ],
        )
        @compiled.PoolProfile(
          keys~,
          max_voices=a[@build.pool_voices_slot(count, i)],
          // Only an effect asks, and a published score has none.
          has_body=false,
        )
      }
    ],
  )
  @compiled.Request(hz~, window~, pools~)
}

///|
#export_name("connect_publisher")
pub fn connect_publisher(
  memory : @build.ArenaWords,
) -> (Int32, Int32, Bool, String, @sound.Catalog) -> String {
  let a = @build.view_words(memory)
  guard acquire(memory, 0) == 1 && a[@build.BASE] == 0 && a[@build.ACK] == 0 else {
    abort("expected a fresh score session")
  }
  let request = profile(a)
  let factory_count = factory_catalog().samples().length()
  let mut state : PublicationState = Available(None)
  fn(id, run, restart, wire, catalog) {
    // Both endpoints append the same ordered declarations. A committed
    // prefix authorizes every older draft, independently of PCM loading.
    if catalog.samples().length() - factory_count >
      acquire(memory, LOCAL_SAMPLES) {
      return "waiting"
    }
    let slot = acquire(memory, 0)
    let base = match state {
      Available(base) => base
      Published(base~, next~, id=sent) => {
        if slot == -next.slot {
          return "waiting"
        }
        guard a[@build.ACK] == sent else {
          abort("wrong score acknowledgement")
        }
        let chosen = match a[@build.DECISION] {
          1 => Some(next)
          2..<=6 => base
          _ => abort("broken score session")
        }
        // A failed compilation must not consume this acknowledgement twice.
        state = Available(chosen)
        chosen
      }
    }
    let prior = match base {
      Some(b) => b.slot
      None => 0
    }
    guard slot >= 1 &&
      slot <= @build.SLOTS &&
      slot != prior &&
      a[@build.BASE] == prior else {
      abort("invalid score grant")
    }
    let input = match @mini.PlaybackInput::decode_wire(wire, catalog~) {
      Err(message) =>
        return ({ "kind": "internal", "message": Json(message) } : Json).stringify()
      Ok(input) => input
    }
    let (output, _, _) = @mini.PreparedScore::from_input(input).compile(request) catch {
      problem => return problem_json(problem).stringify()
    }
    let (program, _, places) = @compiled.unpack(output)
    guard places.written.is_empty() else {
      abort("a published score has no effects after phrases")
    }
    let prior_program = if restart { None } else { base.map(b => b.program) }
    @build.write_score(memory, slot, program, base?=prior_program)
    a[@build.REQUEST] = id
    a[@build.RESTART] = if restart { 1 } else { 0 }
    a[@build.RUN] = run
    state = Published(base~, next={ slot, program, }, id~)
    publish(memory, slot)
    "published"
  }
}

///|
pub struct WarmupPool {
  mask : UInt32
  max_voices : Int32
}

///|
pub fn WarmupPool::WarmupPool(
  mask~ : UInt32,
  max_voices~ : Int32,
) -> WarmupPool {
  guard max_voices >= 1 else { abort("pool max_voices must be positive") }
  { mask, max_voices, }
}

///|
pub fn warmup_note(
  hz : Int32,
  frames : Int32,
  pools : ReadOnlyArray[WarmupPool],
) -> (Array[Int32], Int32) {
  let count = pools.length()
  guard @build.header_fits_pools(count) else { abort("invalid voice layout") }
  let memory = @build.arena_words(@build.HEADER_WORDS + @build.SLOT_WORDS)
  let a = @build.view_words(memory)
  a[0] = 1
  a[@build.RATE] = hz
  a[@build.FRAMES] = frames
  a[@build.POOLS] = count
  for i, entry in pools {
    a[@build.MASKS + i] = entry.mask.reinterpret_as_int()
    a[@build.pool_voices_slot(count, i)] = entry.max_voices
  }
  let submit = connect_publisher(memory)
  let wire =
    #|{"schema":2,"text":"note(\"60\")"}
  let result = submit(1, 0, true, wire, factory_catalog())
  guard result == "published" else { abort(result) }
  (
    [
      for i in 0..<a[@build.SIZE] => a[@build.HEADER_WORDS + i]
    ],
    a[@build.PREFIX],
  )
}
