///|
#derive(Eq, Hash)
priv enum WbKey {
  Gate
}

///|
fn unbound_pool(
  ctx : DspContext,
  max_voices~ : Int32,
) -> VoicePool[WbKey] raise {
  let patch : Patch[WbKey] = @graph.Patch::build(p => p.constant(440.0))
  VoicePool(patch, ctx, max_voices~, gate_key=Gate)
}

///|
/// Force a slot's generation to a specific value.
/// Whitebox test helper — needs access to private `slots` field.
fn[K] set_slot_generation(
  pool : VoicePool[K],
  slot_index : Int32,
  generation : Int32,
) -> Unit {
  if slot_index >= 0 && slot_index < pool.slots.length() {
    pool.slots[slot_index].generation = generation
  }
}

///|
/// Force the pool's next_allocation_order to a specific value.
/// Whitebox test helper — needs access to private field.
fn[K] set_next_allocation_order(pool : VoicePool[K], value : Int32) -> Unit {
  pool.next_allocation_order = value
}

///|
fn no_controls() -> Map[WbKey, Double] {
  Map([])
}

///|
/// Start a note on `pool`, which takes it.
fn[K : Eq + Hash] start(
  pool : VoicePool[K],
  controls : Map[K, Double],
) -> VoiceHandle? {
  guard pool.note_on(controls, value=wb_map_value) is Started(handle) else {
    return None
  }
  Some(handle)
}

///|
test "VoiceHandle becomes invalid after generation overflow resets to 0" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  @feat.small_check_error(
    (c : StealCountCase) => {
      let steals = c.0
      let pool = unbound_pool(ctx, max_voices=1)
      set_slot_generation(pool, 0, @int.MAX_VALUE - 2)
      let h1 = start(pool, no_controls()).unwrap()
      assert_true(pool.voice_state(h1) is VoiceState::Active)
      let mut latest = h1
      for _ in 0..<steals {
        latest = start(pool, no_controls()).unwrap()
        assert_true(pool.voice_state(latest) is VoiceState::Active)
        assert_true(pool.voice_state(h1) is VoiceState::Idle)
        assert_true(pool.note_off(h1) is InvalidVoiceHandle)
      }
      assert_true(pool.note_off(latest) is Applied)
    },
    max_size=5,
  )
}

///|
test "compact_allocation_orders preserves relative voice age" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  @feat.small_check_error(
    (c : VoicePoolSizeCase) => {
      let max_voices = c.0
      let pool = unbound_pool(ctx, max_voices~)
      let handles : Array[VoiceHandle] = []
      for _ in 0..<(max_voices - 1) {
        handles.push(start(pool, no_controls()).unwrap())
      }
      set_next_allocation_order(pool, @int.MAX_VALUE - 1)
      handles.push(start(pool, no_controls()).unwrap())
      for i in 0..<max_voices {
        assert_true(pool.voice_state(handles[i]) is VoiceState::Active)
        @debug.assert_eq(pool.slots[handles[i].slot()].allocation_order, i)
      }
      @debug.assert_eq(pool.next_allocation_order, max_voices)
    },
    max_size=7,
  )
}

///|
test "compacted allocation orders keep the sounding voices' age order and steal the oldest" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let pool = unbound_pool(ctx, max_voices=4)
  let handles = Array::makei(3, _ => start(pool, no_controls()).unwrap())
  pool.slots[handles[0].slot()].allocation_order = 900
  pool.slots[handles[1].slot()].allocation_order = 40
  pool.slots[handles[2].slot()].allocation_order = 7000
  ignore(pool.silence_voice(handles[1]))
  set_next_allocation_order(pool, @int.MAX_VALUE - 1)
  let newest = start(pool, no_controls()).unwrap()
  @debug.assert_eq(newest.slot(), handles[1].slot())
  @debug.assert_eq(
    [handles[0], handles[2], newest].map(handle => {
      pool.slots[handle.slot()].allocation_order
    }),
    [0, 1, 2],
  )
  @debug.assert_eq(pool.next_allocation_order, 3)
  let fourth = start(pool, no_controls()).unwrap()
  @debug.assert_eq(pool.slots[fourth.slot()].allocation_order, 3)
  let stealing = start(pool, no_controls()).unwrap()
  @debug.assert_eq(stealing.slot(), handles[0].slot())
  assert_true(pool.voice_state(handles[0]) is VoiceState::Idle)
}

///|
fn[K : Eq + Hash] wb_map_value(
  controls : Map[K, Double],
  key : K,
) -> ControlValue {
  match controls.get(key) {
    Some(v) => ControlValue(v)
    None => ControlValue::absent()
  }
}

///|
#derive(Debug)
priv struct StealCountCase(Int32)

///|
impl @feat.Enumerable for StealCountCase with fn enumerate() {
  @feat.finite(@list.List([ for n in 1..<=5 => StealCountCase(n) ]))
}

///|
#derive(Debug)
priv struct VoicePoolSizeCase(Int32)

///|
impl @feat.Enumerable for VoicePoolSizeCase with fn enumerate() {
  @feat.finite(@list.List([ for n in 2..<=8 => VoicePoolSizeCase(n) ]))
}
