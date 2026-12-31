///|
/// Waveforms of 3, 2 and 4 values are at 0, 3 and 5. Without the second there is a gap
/// of 2, so 2 fit without more memory, and 3 come after all.
test "a store makes room only where no gap is large enough" {
  let store = SampleStore(
    max_entries=4,
    max_frames=FrameCount(8),
    capacity=ScalarCount(0),
  )
  let root = @pitch.RootPitch(60.0)
  let add = (id : Int32, values : FixedArray[Float]) => {
    store.make_room(ScalarCount(values.length()))
    assert_true(
      store.register(id~, values, layout=Mono, root_pitch=root) is None,
    )
  }
  add(0, [1.0, 2.0, 3.0])
  add(1, [4.0, 5.0])
  add(2, [6.0, 7.0, 8.0, 9.0])
  assert_eq(store.memory.length(), 9)
  store.clear(id=1)
  store.scan(() => ())
  store.make_room(ScalarCount(2))
  assert_eq(store.memory.length(), 9)
  add(3, [10.0, 11.0, 12.0])
  assert_eq(store.memory, [
    1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0,
  ])
}

///|
test "a waveform that no memory can hold is refused and changes nothing" {
  let store = SampleStore(
    max_entries=2,
    max_frames=FrameCount(8),
    capacity=ScalarCount(4),
  )
  let root = @pitch.RootPitch(60.0)
  assert_true(
    store.register(id=0, [1.0, 2.0, 3.0, 4.0], layout=Mono, root_pitch=root)
    is None,
  )
  store.make_room(ScalarCount(2147483647))
  assert_eq(store.memory, [1.0, 2.0, 3.0, 4.0])
  assert_true(
    store.register(id=1, [5.0], layout=Mono, root_pitch=root)
    is Some(Limit(Memory)),
  )
}
