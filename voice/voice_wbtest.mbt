///|
using @graph {type AnalyzedGraph, type DspNode, type GraphDocument}

///|
fn unbound_pool(
  nodes : GraphDocument,
  ctx : DspContext,
  max_voices~ : Int32,
) -> VoicePool raise {
  VoicePool(
    BoundTemplate::of(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices~,
  )
}

///|
/// Force a slot's generation to a specific value.
/// Whitebox test helper — needs access to private `slots` field.
fn set_slot_generation(
  pool : VoicePool,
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
fn set_next_allocation_order(pool : VoicePool, value : Int32) -> Unit {
  pool.next_allocation_order = value
}

///|
fn no_controls() -> Map[@control.Control, Double] {
  Map([])
}

///|
/// Start a note on `pool`, which takes it.
fn start(
  pool : VoicePool,
  controls : Map[@control.Control, Double],
) -> VoiceHandle? {
  let start = NoteStart()
  guard pool.note_on(controls, start) is None else { return None }
  Some(start.handle())
}

///|
test "VoiceHandle becomes invalid after generation overflow resets to 0" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(nodes, ctx, max_voices=1)
  // Force generation near the overflow cap (@int.MAX_VALUE - 1 = 2147483646).
  // Next note_on increments to 2147483646, the one after triggers the guard.
  set_slot_generation(pool, 0, @int.MAX_VALUE - 2)
  // note_on #1: generation -> @int.MAX_VALUE - 1
  let h1 = start(pool, no_controls()).unwrap()
  assert_true(pool.voice_state(h1) is VoiceState::Active)
  // note_on #2: steals slot 0, guard resets generation to 0.
  // h1's generation no longer matches -> stale handle.
  let h2 = start(pool, no_controls()).unwrap()
  assert_true(pool.voice_state(h2) is VoiceState::Active)
  assert_true(pool.voice_state(h1) is VoiceState::Idle)
  assert_true(pool.note_off(h1) is Some(_))
  assert_true(pool.note_off(h2) is None)
}

///|
test "compact_allocation_orders preserves relative voice age" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(nodes, ctx, max_voices=4)
  // Activate 3 voices so they get sequential allocation_orders 0, 1, 2
  let h0 = start(pool, no_controls()).unwrap()
  let h1 = start(pool, no_controls()).unwrap()
  let h2 = start(pool, no_controls()).unwrap()
  // Force next_allocation_order near overflow to trigger compaction on next note_on
  set_next_allocation_order(pool, @int.MAX_VALUE - 1)
  // This note_on should trigger compact_allocation_orders
  let h3 = start(pool, no_controls()).unwrap()
  // All 4 voices should still be valid and active
  assert_true(pool.voice_state(h0) is VoiceState::Active)
  assert_true(pool.voice_state(h1) is VoiceState::Active)
  assert_true(pool.voice_state(h2) is VoiceState::Active)
  assert_true(pool.voice_state(h3) is VoiceState::Active)
  // The voice holding order 0 keeps it; the rest follow in age order.
  @debug.assert_eq(
    [h0, h1, h2, h3].map(handle => pool.slots[handle.slot()].allocation_order),
    [0, 1, 2, 3],
  )
  @debug.assert_eq(pool.next_allocation_order, 4)
}

///|
test "compacted allocation orders keep the sounding voices' age order and steal the oldest" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(nodes, ctx, max_voices=4)
  let handles = Array::makei(3, _ => start(pool, no_controls()).unwrap())
  pool.slots[handles[0].slot()].allocation_order = 900
  pool.slots[handles[1].slot()].allocation_order = 40
  pool.slots[handles[2].slot()].allocation_order = 7000
  ignore(pool.kill(handles[1]))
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
