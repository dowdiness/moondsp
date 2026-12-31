///|
priv struct TestImage {
  words : Array[Int32]
}

///|
fn TestImage::TestImage() -> TestImage {
  // Nothing in a score is at 0.
  { words: [0], }
}

///|
fn TestImage::append(self : TestImage, words : Array[Int32]) -> Int32 {
  let at = self.words.length()
  self.words.append(words)
  at
}

///|
fn TestImage::node(self : TestImage, record : NodeRecord) -> Node {
  Node(self.append(record.to_words()))
}

///|
fn TestImage::image(self : TestImage) -> ScoreImage {
  ScoreImage(FixedArray::from_array(self.words))
}

///|
test "what sounds is read back as it was written" {
  let test_image = TestImage()
  let note = test_image.node(Note(sound=5, pitch=-60.5, atom=-7L))
  let chord = test_image.node(
    Chord(sound=6, pitches=[60, 64, 67], atom=1L << 40),
  )
  let voice = test_image.node(Voice(sound=9))
  let index = test_image.node(Trigger(slice=Some((8, 3))))
  let pulse = test_image.node(Trigger(slice=None))
  let image = test_image.image()
  assert_eq(note.operation(image), Note)
  assert_eq(note.sound(image), 5)
  assert_eq(note.pitch(image), -60.5)
  assert_eq(note.source_atom(image), -7L)
  assert_eq(chord.operation(image), Chord)
  assert_eq(chord.sound(image), 6)
  assert_eq(chord.tone_count(image), 3)
  assert_eq(Array::makei(3, i => chord.chord_pitch(image, i)), [
    60.0, 64.0, 67.0,
  ])
  assert_eq(chord.source_atom(image), 1L << 40)
  assert_eq(voice.operation(image), Voice)
  assert_eq(voice.sound(image), 9)
  assert_true(index.has_slice(image))
  assert_eq((index.slice_count(image), index.slice_index(image)), (8, 3))
  assert_eq(pulse.operation(image), Trigger)
  assert_false(pulse.has_slice(image))
}

///|
test "where a phrase is written is read back" {
  let test_image = TestImage()
  let child = test_image.node(Silence)
  let once = test_image.node(Frame(child, frame=4L, period=None))
  let again = test_image.node(Frame(child, frame=5L, period=Some(6L)))
  let reference = test_image.node(Reference(child, serials=(7L, 8L, 9L)))
  let image = test_image.image()
  assert_eq(once.source_frame(image), 4L)
  assert_false(once.has_source_period(image))
  assert_eq(again.source_frame(image), 5L)
  assert_true(again.has_source_period(image))
  assert_eq(again.source_period(image), 6L)
  assert_eq(Array::makei(3, i => reference.reference_serial(image, i)), [
    7L, 8L, 9L,
  ])
  for node in [once, again, reference] {
    assert_true(node.child(image, 0) == child)
  }
}

///|
test "steps have their children, their ends and their rests" {
  let test_image = TestImage()
  let a = test_image.node(Silence)
  let b = test_image.node(Number(0.5))
  let even = test_image.node(Sequence([a, b]))
  let weighted = test_image.node(Weighted([a, b, a], weights=[2, 1, 3]))
  let euclid = test_image.node(Euclid(b, steps=[true, false, true]))
  let image = test_image.image()
  let read = (node : Node) => {
    let ends = node.step_ends(image)
    Array::makei(node.step_count(image), i => {
      (
        node.child_at_step(image, i).map(child => child.0),
        ends.start(image, i),
        ends.end(image, i),
      )
    })
  }
  assert_eq(read(even), [(Some(a.0), 0, 1), (Some(b.0), 1, 2)])
  assert_eq(read(weighted), [
    (Some(a.0), 0, 2),
    (Some(b.0), 2, 3),
    (Some(a.0), 3, 6),
  ])
  assert_eq(read(euclid), [(Some(b.0), 0, 1), (None, 1, 2), (Some(b.0), 2, 3)])
}

///|
test "an operation on time has what it was written with" {
  let test_image = TestImage()
  let child = test_image.node(Silence)
  let fast = test_image.node(Fast(child, rate=(3L, 2L)))
  let shift = test_image.node(Shift(child, cycles=(-1L, 4L)))
  let iter = test_image.node(Iter(child, pieces=5))
  let ply = test_image.node(Ply(child, copies=6))
  let repeated = test_image.node(LoopCycle(child, start=7, length=8))
  let scramble = test_image.node(
    Scramble(child, slots=9, seed=-10, threshold=1UL << 52),
  )
  let degrade = test_image.node(Degrade(child, seed=-11, threshold=12UL))
  let every = test_image.node(Every(child, fast, period=13))
  let image = test_image.image()
  assert_eq((fast.rate_num(image), fast.rate_den(image)), (3L, 2L))
  assert_eq((shift.shift_num(image), shift.shift_den(image)), (-1L, 4L))
  assert_eq(iter.iter_pieces(image), 5L)
  assert_eq(ply.ply_copies(image), 6)
  assert_eq((repeated.loop_start(image), repeated.loop_length(image)), (7L, 8L))
  assert_eq(
    (scramble.scramble_slots(image), scramble.scramble_seed(image)),
    (9, -10),
  )
  assert_eq(scramble.scramble_threshold(image), 1UL << 52)
  assert_eq(degrade.degrade_seed(image), -11)
  assert_eq(degrade.degrade_threshold(image), 12UL)
  assert_eq(every.every_period(image), 13L)
  assert_true(every.child(image, 0) == child)
  assert_true(every.child(image, 1) == fast)
}

///|
test "a control has a value or a provider, and a key for each instrument it sets" {
  let test_image = TestImage()
  let notes = test_image.node(Silence)
  let signal = test_image.node(
    Signal(shape=SAW, low=-1.0, high=2.0, rate=(1L, 3L), atom=Some(4L)),
  )
  let level = slot => @control.Control::FollowParam(2, instrument=slot).encode()
  let gain = @control.Control::Gain.encode()
  let fixed = test_image.node(
    Control(notes, setting=Fixed(0.25), keys=One(gain)),
  )
  let ramped = test_image.node(
    Control(
      notes,
      setting=Provider(signal, is_one_shot=true),
      keys=One(level(3)),
    ),
  )
  let shared = test_image.node(
    Control(
      notes,
      setting=Provider(signal, is_one_shot=false),
      keys=ForInstruments([(1, level(1)), (40, level(40)), (63, level(63))]),
    ),
  )
  let input = test_image.node(Control(notes, setting=Fixed(0.5), keys=OfNoNote))
  let image = test_image.image()
  assert_eq(signal.signal_shape(image), SAW)
  assert_eq((signal.signal_low(image), signal.signal_high(image)), (-1.0, 2.0))
  assert_eq(
    (signal.signal_rate_num(image), signal.signal_rate_den(image)),
    (1L, 3L),
  )
  assert_eq(signal.source_atom(image), 4L)
  assert_false(fixed.has_provider(image))
  assert_eq(fixed.fixed_value(image), 0.25)
  assert_eq(input.fixed_value(image), 0.5)
  assert_eq(fixed.key_for(image, 7), Some(gain))
  for control in [ramped, shared] {
    assert_true(control.provider(image) == signal)
    let is_one_shot = control.is_one_shot(image)
    assert_eq(control.provider_reads(image), 0)
    control.set_provider_reads(image, 12)
    assert_eq(control.provider_reads(image), 12)
    assert_eq(control.is_one_shot(image), is_one_shot)
  }
  assert_true(ramped.is_one_shot(image))
  assert_false(shared.is_one_shot(image))
  // A key of one instrument is for that one only.
  assert_eq([1, 3].map(slot => ramped.key_for(image, slot)), [
    None,
    Some(level(3)),
  ])
  assert_eq([0, 1, 2, 40, 63, 64].map(slot => shared.key_for(image, slot)), [
    None,
    Some(level(1)),
    None,
    Some(level(40)),
    Some(level(63)),
    None,
  ])
}
