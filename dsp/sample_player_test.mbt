///|
priv struct TestFrame {
  left : Float
  right : Float
}

///|
fn sample_frame(
  player : @dsp.SamplePlayer,
  number~ : @dsp.SampleNumber,
  pitch~ : Double,
  speed~ : Double,
  begin~ : @dsp.SliceFraction = @dsp.SliceFraction::assume_valid(0),
  end~ : @dsp.SliceFraction = @dsp.SliceFraction::assume_valid(1),
  loop_samples~ : Double = 0,
) -> TestFrame {
  let block = @dsp.StereoBuffer::filled(1)
  ignore(
    player.fill(block, number~, pitch~, speed~, begin~, end~, loop_samples~),
  )
  { left: block.left().get(0), right: block.right().get(0), }
}

///|
fn sample_test_store() -> @dsp.SampleStore {
  try! @dsp.SampleStore(
    max_entries=4,
    max_frames=FrameCount(16),
    capacity=ScalarCount(64),
  )
}

///|
fn sample_test_waveform(
  length : Int32,
  at : (Int32) -> Double,
) -> FixedArray[Float] {
  FixedArray::makei(length, index => Float::from_double(at(index)))
}

///|
/// The first `count` samples of `waveform`, as the player renders them.
fn sample_test_doubles(
  waveform : FixedArray[Float],
  count : Int32,
) -> Array[Double] {
  Array::makei(count, index => waveform[index].to_double())
}

///|
/// Plays `count` samples of `player`, one block of 4 at a time.
fn sample_test_play(
  player : @dsp.SamplePlayer,
  count : Int32,
  number~ : Double = 0.0,
  pitch~ : Double = 60.0,
  speed~ : Double = 1.0,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
) -> Array[Double] raise {
  let block = @dsp.StereoBuffer::filled(4)
  let played = []
  while played.length() < count {
    let layout = player.fill(
      block,
      number=@dsp.SampleNumber(number),
      pitch~,
      speed~,
      begin=@dsp.SliceFraction(begin),
      end=@dsp.SliceFraction(end),
    )
    assert_true(layout is Mono)
    for index in 0..<4 {
      assert_eq(block.left().get(index), block.right().get(index))
      played.push(block.left().get(index).to_double())
    }
  }
  played[:count].to_owned()
}

///|
test "a waveform plays unchanged at its root pitch and speed 1, then silence" {
  let store = sample_test_store()
  // Distinct, exactly representable values, so any misread shows.
  let waveform = sample_test_waveform(10, index => {
    (index + 1).to_double() / 16.0
  })
  assert_eq(
    store.register(
      layout=Mono,
      id=2,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let played = sample_test_play(@dsp.SamplePlayer(store), 12, number=2.0)
  for index in 0..<10 {
    assert_eq(played[index], waveform[index].to_double())
  }
  assert_eq(played[10:].to_owned(), [0.0, 0.0])
}

///|
test "speed 2 and a pitch an octave above the root both read every second sample" {
  let store = sample_test_store()
  let waveform = sample_test_waveform(12, index => index.to_double() / 8.0 - 0.5)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(48.0),
    ),
    None,
  )
  let expected = [
    waveform[0].to_double(),
    waveform[2].to_double(),
    waveform[4].to_double(),
    waveform[6].to_double(),
    waveform[8].to_double(),
    waveform[10].to_double(),
    0.0,
    0.0,
  ]
  let by_speed = sample_test_play(
    @dsp.SamplePlayer(store),
    8,
    pitch=48.0,
    speed=2.0,
  )
  let by_pitch = sample_test_play(@dsp.SamplePlayer(store), 8, pitch=60.0)
  assert_eq(by_speed, expected)
  assert_eq(by_pitch, expected)
}

///|
test "half speed interpolates between samples, and a negative speed plays backwards" {
  let store = sample_test_store()
  let waveform = sample_test_waveform(4, index => [1.0, 0.5, -0.5, 0.25][index])
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let slow = sample_test_play(
    @dsp.SamplePlayer(store),
    8,
    number=1.0,
    speed=0.5,
  )
  assert_eq(slow, [1.0, 0.75, 0.5, 0.0, -0.5, -0.125, 0.25, 0.0])
  let backwards = sample_test_play(
    @dsp.SamplePlayer(store),
    5,
    number=1.0,
    speed=-1.0,
  )
  assert_eq(backwards, [0.25, -0.5, 0.5, 1.0, 0.0])
}

///|
test "property: interpolation chooses the nearest stored neighbor across a binary32 midpoint" {
  @qc.quick_check_fn_error((input : (UInt32, Bool)) => {
    let (offset, negative) = input
    let bits = 0x3F800000U + offset % 0x800000U
    let low = Float::reinterpret_from_uint(bits)
    let high = Float::reinterpret_from_uint(bits + 1)
    let a = if negative { -low } else { low }
    let b = if negative { -high } else { high }
    let store = sample_test_store()
    assert_eq(
      store.register(
        layout=Mono,
        id=0,
        [a, b],
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      ),
      None,
    )
    let number = @dsp.SampleNumber(0.0)
    for side in [-1, 0, 1] {
      let player = @dsp.SamplePlayer(store)
      let speed = 0.5 + side.to_double() / 268435456.0
      assert_eq(sample_frame(player, number~, pitch=60.0, speed~).left, a)
      let expected = if side > 0 || (side == 0 && bits % 2 == 1) {
        b
      } else {
        a
      }
      assert_eq(
        sample_frame(player, number~, pitch=60.0, speed~).left,
        expected,
      )
    }
  })
}

///|
test "property: opposite finite peaks interpolate to zero even when their span exceeds Float range" {
  @qc.quick_check_fn_error((mantissa : UInt32) => {
    let peak = Float::reinterpret_from_uint(
      0x7F000000U | (mantissa & 0x007FFFFFU),
    )
    let store = sample_test_store()
    assert_eq(
      store.register(
        layout=Mono,
        id=0,
        [-peak, peak],
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      ),
      None,
    )
    let number = @dsp.SampleNumber(0.0)
    let player = @dsp.SamplePlayer(store)
    assert_eq(sample_frame(player, number~, pitch=60.0, speed=0.5).left, -peak)
    assert_eq(sample_frame(player, number~, pitch=60.0, speed=0.5).left, 0.0)
    assert_eq(sample_frame(player, number~, pitch=60.0, speed=0.5).left, peak)
  })
}

///|
test "property: fractional playback retains position across long index boundaries" {
  let length = (1 << 24) + 32
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(length),
    capacity=ScalarCount(length),
  )
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(length),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // One shared fixture. Only the two short ramps are read after the seek.
  let mut next = 0
  for center in [1 << 23, 1 << 24] {
    for _ in next..<(center - 16) {
      ignore(store.append(0))
    }
    for i in 0..<33 {
      assert_eq(store.append(Float::from_double(i.to_double() / 32.0)), None)
    }
    next = center + 17
  }
  for _ in next..<length {
    ignore(store.append(0))
  }
  assert_true(store.commit())
  let number = @dsp.SampleNumber(0.0)
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, c) = input
    let center = if a % 2 == 0 { 1 << 23 } else { 1 << 24 }
    let offset = (b % 17).reinterpret_as_int() - 8
    let player = @dsp.SamplePlayer(store)
    ignore(
      sample_frame(
        player,
        number~,
        pitch=60.0,
        speed=(center + offset).to_double(),
      ),
    )
    let quarters = [1, -1, 2, -2][(c % 4).reinterpret_as_int()]
    for frame in 0..<9 {
      let sample = sample_frame(
        player,
        number~,
        pitch=60.0,
        speed=quarters.to_double() / 4.0,
      )
      // Count quarter frames in integers; the ramp is exactly representable.
      assert_eq(
        sample.left.to_double(),
        ((16 + offset) * 4 + frame * quarters).to_double() / 128.0,
      )
    }
  })
}

///|
test "begin and end play a slice forwards and backwards; an empty slice is silent" {
  let store = sample_test_store()
  // Values 1 to 8, so each played value names its waveform sample.
  let waveform = sample_test_waveform(8, index => (index + 1).to_double())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let play = (begin, end, speed) => {
    sample_test_play(@dsp.SamplePlayer(store), 6, speed~, begin~, end~)
  }
  // 0.25 × 8 = 2 and 0.75 × 8 = 6: samples 2 to 5.
  assert_eq(play(0.25, 0.75, 1.0), [3.0, 4.0, 5.0, 6.0, 0.0, 0.0])
  assert_eq(play(0.25, 0.75, -1.0), [6.0, 5.0, 4.0, 3.0, 0.0, 0.0])
  // Bounds round to the nearest sample: 0.3 × 8 = 2.4 starts at sample 2,
  // and 0.6 × 8 = 4.8 ends before sample 5.
  assert_eq(play(0.3, 0.6, 1.0), [3.0, 4.0, 5.0, 0.0, 0.0, 0.0])
  // 0.35 × 8 = 2.8 starts at sample 3, and 0.55 × 8 = 4.4 before sample 4.
  assert_eq(play(0.35, 0.55, 1.0), [4.0, 0.0, 0.0, 0.0, 0.0, 0.0])
  for slice in [(0.5, 0.5), (0.75, 0.25)] {
    assert_eq(play(slice.0, slice.1, 1.0), [0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    assert_eq(play(slice.0, slice.1, -1.0), [0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
  }
}

///|
test "a slice fraction is from 0 to 1, and a sample number a whole number from 0" {
  let fraction = (value : Double) => {
    (Ok(@dsp.SliceFraction(value)) catch { e => Err(e) }) is Ok(_) &&
    @dsp.SliceFraction::is_valid(value)
  }
  for value in [0.0, -0.0, 0.25, 1.0] {
    assert_true(fraction(value))
  }
  for value in [-1.0e-9, 1.0000000000000002, 2.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_true(
      (Ok(@dsp.SliceFraction(value)) catch { e => Err(e) })
      is Err(InvalidSliceFraction(_)) &&
      !@dsp.SliceFraction::is_valid(value),
    )
  }
  let number = (value : Double) => {
    (Ok(@dsp.SampleNumber(value)) catch { e => Err(e) }) is Ok(_) &&
    @dsp.SampleNumber::is_valid(value)
  }
  for value in [0.0, -0.0, 3.0, 2147483647.0] {
    assert_true(number(value))
  }
  for value in [-1.0, 0.5, 2147483648.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_true(
      (Ok(@dsp.SampleNumber(value)) catch { e => Err(e) })
      is Err(InvalidSampleNumber(_)) &&
      !@dsp.SampleNumber::is_valid(value),
    )
  }
}

///|
test "a slice bound a rounding error off a whole sample lands on it" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(100),
    capacity=ScalarCount(100),
  )
  let waveform = sample_test_waveform(100, index => (index + 1).to_double())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // 0.07 × 100 is 7.000000000000001 and 0.29 × 100 is 28.999999999999996
  // in doubles; the slice is samples 7 to 28.
  let played = sample_test_play(
    @dsp.SamplePlayer(store),
    23,
    begin=0.07,
    end=0.29,
  )
  assert_eq(played[0], 8.0)
  assert_eq(played[21], 29.0)
  assert_eq(played[22], 0.0)
}

///|
test "the slice follows begin and end; a finished player stays silent" {
  let store = sample_test_store()
  let waveform = sample_test_waveform(8, index => (index + 1).to_double())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let player = @dsp.SamplePlayer(store)
  let head = sample_test_play(player, 4, end=0.5)
  // A later end moves the slice, not the read position.
  let tail = sample_test_play(player, 4, end=0.75)
  assert_eq([..head, ..tail], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 0.0, 0.0])
  // The position left the slice, so a wider one does not bring it back.
  assert_eq(sample_test_play(player, 4, end=1.0), [0.0, 0.0, 0.0, 0.0])
  player.reset()
  assert_eq(sample_test_play(player, 4, begin=0.0, end=0.25), [
    1.0, 2.0, 0.0, 0.0,
  ])
}

///|
test "a sample number with no waveform plays silence" {
  let store = sample_test_store()
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      sample_test_waveform(4, _ => 1.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // Unregistered, past the entries, and a context's default store: each
  // plays as a sample not loaded yet (ADR-0026 Decision 5).
  for number in [3.0, 4.0, 2147483647.0] {
    let played = sample_test_play(@dsp.SamplePlayer(store), 4, number~)
    assert_eq(played, [0.0, 0.0, 0.0, 0.0])
  }
  let default_store = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  ).samples()
  assert_eq(default_store.entries(), 0)
  let played = sample_test_play(@dsp.SamplePlayer(default_store), 4)
  assert_eq(played, [0.0, 0.0, 0.0, 0.0])
}

///|
test "a sounding player keeps its waveform when the store replaces it" {
  let store = sample_test_store()
  let first = sample_test_waveform(8, index => (index + 1).to_double() / 8.0)
  let second = sample_test_waveform(8, index => -(index + 1).to_double() / 8.0)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      first,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let sounding = @dsp.SamplePlayer(store)
  let head = sample_test_play(sounding, 4)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      second,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let tail = sample_test_play(sounding, 4)
  assert_eq([..head, ..tail], sample_test_doubles(first, 8))
  let fresh = sample_test_play(@dsp.SamplePlayer(store), 4)
  assert_eq(fresh, sample_test_doubles(second, 4))
}

///|
test "reset forgets the waveform and the read position" {
  let store = sample_test_store()
  let first = sample_test_waveform(8, index => (index + 1).to_double() / 8.0)
  let second = sample_test_waveform(8, index => -(index + 1).to_double() / 8.0)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      first,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let player = @dsp.SamplePlayer(store)
  ignore(sample_test_play(player, 4))
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      second,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  player.reset()
  let played = sample_test_play(player, 4)
  assert_eq(played, sample_test_doubles(second, 4))
}

///|
test "a registration over a limit fails and leaves the store unchanged" {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(4),
    capacity=ScalarCount(6),
  )
  let four = sample_test_waveform(4, _ => 0.5)
  assert_eq(
    store.register(
      layout=Mono,
      id=2,
      four,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Entries)),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=-1,
      four,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Entries)),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      sample_test_waveform(5, _ => 0.5),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Length)),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      four,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // Four of six samples are used, so a second waveform of four does not fit.
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      four,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  assert_true(store.has(id=0))
  assert_true(!store.has(id=1))
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 4), [0.5, 0.5, 0.5, 0.5])
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      sample_test_waveform(2, _ => 0.25),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 2, number=1.0), [
    0.25, 0.25,
  ])
}

///|
test "a chunked registration is invisible until commit, and a new begin reuses its memory" {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(4),
    capacity=ScalarCount(4),
  )
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(4),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(store.append(1.0), None)
  assert_true(!store.has(id=0))
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 2), [0.0, 0.0])
  // Abandoning the pending waveform frees its four samples.
  assert_eq(
    store.begin(
      layout=Mono,
      id=1,
      frames=FrameCount(4),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  for _ in 0..<4 {
    assert_eq(store.append(0.5), None)
  }
  assert_true(store.commit())
  assert_true(!store.commit())
  assert_true(!store.has(id=0))
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 5, number=1.0), [
    0.5, 0.5, 0.5, 0.5, 0.0,
  ])
}

///|
fn sample_append_refusal(input : (Bool, Int32, Int32, Int32)) -> Bool raise {
  let (pending, raw_length, prefix, kind) = input
  let length = (raw_length & 7) + 1
  let values = [
    0.75, @double.not_a_number, @double.infinity, @double.neg_infinity,
  ]
  let value = Float::from_double(values[kind & 3])
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(8),
    capacity=ScalarCount(8),
  )
  guard store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(length),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    )
    is None else {
    return false
  }
  let next = if pending { (prefix & 15) % (length + 1) } else { length }
  for _ in 0..<next {
    guard store.append(0.25) is None else { return false }
  }
  if !pending {
    guard store.commit() else { return false }
  }
  let expected : @dsp.SampleAppendError? = if !pending {
    Some(NoRegistration)
  } else if next == length {
    Some(Full)
  } else if (kind & 3) != 0 {
    Some(NotFinite)
  } else {
    None
  }
  guard store.append(value) == expected else { return false }
  if pending {
    if expected is Some(_) {
      return store.append(0.25) == Some(NoRegistration) &&
        !store.commit() &&
        !store.has(id=0)
    }
    for _ in (next + 1)..<length {
      guard store.append(0.25) is None else { return false }
    }
    guard store.commit() else { return false }
  }
  let played = sample_test_play(@dsp.SamplePlayer(store), length)
  for index in 0..<length {
    let written = expected is None && index == next
    guard played[index] == (if written { 0.75 } else { 0.25 }) else {
      return false
    }
  }
  true
}

///|
test "prop: a refused append leaves the store idle without changing published samples" {
  @qc.quick_check_fn(
    (input : (Bool, Int32, Int32, Int32)) => {
      sample_append_refusal(input) catch {
        _ => false
      }
    },
    max_success=500,
  )
}

///|
test "a reservation survives abandoned writes and protects a delayed first load from replacement" {
  let store = try! @dsp.SampleStore(
    max_entries=3,
    max_frames=FrameCount(10),
    capacity=ScalarCount(10),
  )
  assert_eq(store.reserve(layout=Mono, id=0, frames=4), None)
  assert_false(store.has(id=0))
  assert_eq(store.reserve(layout=Mono, id=0, frames=4), Some(Entries))
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(5),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(Length),
  )
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(4),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(store.append(0.5), None)
  let wave = sample_test_waveform(3, _ => 0.25)
  for id in [1, 2] {
    assert_eq(
      store.register(
        layout=Mono,
        id~,
        wave,
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      ),
      None,
    )
  }
  assert_false(store.has(id=0))
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      wave,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(Limit(Memory)),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      sample_test_waveform(4, _ => @double.not_a_number),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(NotFinite),
  )
  assert_false(store.has(id=0))
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      wave,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_true(store.has(id=0))
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 4), [
    0.25, 0.25, 0.25, 0.0,
  ])
  store.scan(() => ())
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(3),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(Memory),
  )
}

///|
test "a registration with a non-finite sample is refused and leaves nothing pending" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(4),
    capacity=ScalarCount(4),
  )
  for poison in [@double.not_a_number, @double.infinity, @double.neg_infinity] {
    let data = sample_test_waveform(4, index => {
      if index == 2 {
        poison
      } else {
        0.5
      }
    })
    assert_eq(
      store.register(
        layout=Mono,
        id=0,
        data,
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      ),
      Some(@dsp.SampleRegistrationError::NotFinite),
    )
    assert_true(!store.has(id=0))
    assert_true(!store.commit())
  }
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      sample_test_waveform(4, _ => 0.5),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 4), [0.5, 0.5, 0.5, 0.5])
}

///|
/// Scan `store` for the waveforms `players` still play.
fn sample_test_scan(
  store : @dsp.SampleStore,
  players : Array[@dsp.SamplePlayer],
) -> Unit {
  store.scan(() => {
    for player in players {
      player.mark_samples()
    }
  })
}

///|
test "a replaced waveform's memory is free after a scan finds no player on it" {
  // Room for two waveforms of six: a replacement is written while the
  // waveform it replaces still plays.
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(6),
    capacity=ScalarCount(12),
  )
  let first = sample_test_waveform(6, index => (index + 1).to_double())
  let second = sample_test_waveform(6, index => -(index + 1).to_double())
  let third = sample_test_waveform(6, index => (index + 1).to_double() / 8.0)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      first,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let sounding = @dsp.SamplePlayer(store)
  let head = sample_test_play(sounding, 4)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      second,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // The scan finds `first` still playing, so a third waveform has no room.
  sample_test_scan(store, [sounding])
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      third,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  // The sounding player plays `first` to its end.
  let tail = sample_test_play(sounding, 4)
  assert_eq([..head, ..tail], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 0.0, 0.0])
  sample_test_scan(store, [sounding])
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      third,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(
    sample_test_play(@dsp.SamplePlayer(store), 6),
    sample_test_doubles(third, 6),
  )
  // Playback has ended, so the player stays silent even when its speed
  // turns back into memory that now holds `third`.
  assert_eq(sample_test_play(sounding, 4, speed=-1.0), [0.0, 0.0, 0.0, 0.0])
}

///|
test "a scan marks copied players, and not reset ones" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(6),
    capacity=ScalarCount(12),
  )
  let waveform = (sign : Double) => {
    sample_test_waveform(6, index => sign * (index + 1).to_double())
  }
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform(1.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let player = @dsp.SamplePlayer(store)
  ignore(sample_test_play(player, 2))
  let copy = @dsp.SamplePlayer(store)
  copy.copy_state_from(player)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform(-1.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  player.reset()
  // The copy still plays the first waveform.
  sample_test_scan(store, [player, copy])
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform(2.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  // The helper plays blocks of 4, so the original stopped after sample 4.
  assert_eq(sample_test_play(copy, 2), [5.0, 6.0])
  copy.reset()
  sample_test_scan(store, [player, copy])
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform(2.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
}

///|
test "freed memory merges with its free neighbours" {
  let store = try! @dsp.SampleStore(
    max_entries=3,
    max_frames=FrameCount(8),
    capacity=ScalarCount(8),
  )
  let fill = (value : Double, length : Int32) => {
    sample_test_waveform(length, _ => value)
  }
  // Entry 0 at 0–2, entry 1 at 3–5, and 6–7 free.
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      fill(1.0, 3),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      fill(2.0, 3),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // Entry 0 moves to 6–7, and a scan frees 0–2. Entry 1 moves to 0–1, and a
  // scan frees 3–5, which merges with the free 2 into 2–5.
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      fill(3.0, 2),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  sample_test_scan(store, [])
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      fill(4.0, 2),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  sample_test_scan(store, [])
  assert_eq(
    store.register(
      layout=Mono,
      id=2,
      fill(5.0, 4),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  for (number, value, length) in [(0.0, 3.0, 2), (1.0, 4.0, 2), (2.0, 5.0, 4)] {
    let played = sample_test_play(@dsp.SamplePlayer(store), length, number~)
    assert_eq(played, Array::make(length, value))
  }
}

///|
test "replaced waveforms still playing beyond the block table fail as Memory" {
  // One entry: its waveform and one replaced waveform are guaranteed.
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(4),
    capacity=ScalarCount(400),
  )
  let waveform = sample_test_waveform(4, _ => 0.5)
  let players = []
  let mut refused = None
  for _ in 0..<20 {
    match
      store.register(
        layout=Mono,
        id=0,
        waveform,
        root_pitch=@pitch.RootPitch::assume_valid(60.0),
      ) {
      None => {
        let player = @dsp.SamplePlayer(store)
        ignore(
          sample_frame(
            player,
            number=@dsp.SampleNumber(0.0),
            pitch=60.0,
            speed=1.0,
          ),
        )
        players.push(player)
      }
      limit => {
        refused = limit
        break
      }
    }
  }
  assert_eq(refused, Some(@dsp.SampleRegistrationError::Limit(Memory)))
  assert_true(players.length() >= 2)
  // Once those voices end, the same registration fits.
  for player in players {
    player.reset()
  }
  sample_test_scan(store, players)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
}

///|
test "a player on a number with no waveform holds no memory and stays silent until its note restarts" {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(4),
    capacity=ScalarCount(8),
  )
  let waveform = sample_test_waveform(4, index => (index + 1).to_double())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let waiting = @dsp.SamplePlayer(store)
  assert_eq(sample_test_play(waiting, 4, number=1.0), [0.0, 0.0, 0.0, 0.0])
  // The replaced waveform is free after a scan of the waiting player, so
  // entry 1 fits in its memory.
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  sample_test_scan(store, [waiting])
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  // The player took no waveform at its onset, so it stays silent.
  assert_eq(sample_test_play(waiting, 4, number=1.0), [0.0, 0.0, 0.0, 0.0])
  waiting.reset()
  assert_eq(sample_test_play(waiting, 4, number=1.0), [1.0, 2.0, 3.0, 4.0])
}

///|
test "zero-length recordings are rejected and clear unpublishes an entry without allocating memory" {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(4),
    capacity=ScalarCount(4),
  )
  let full = sample_test_waveform(4, _ => 0.5)
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      full,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(
    store.begin(
      layout=Mono,
      id=0,
      frames=FrameCount(0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleLimit::Length),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      sample_test_waveform(0, _ => 0.0),
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Length)),
  )
  assert_true(!store.has(id=0))
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 2), [0.0, 0.0])
  // Clearing entry 1 unpublishes it and lets scan reclaim its full arena.
  store.clear(id=1)
  assert_true(!store.has(id=1))
  sample_test_scan(store, [])
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      full,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  assert_eq(sample_test_play(@dsp.SamplePlayer(store), 4, number=0.0), [
    0.5, 0.5, 0.5, 0.5,
  ])
}

///|
/// A pitch and speed for a waveform rooted at pitch 60: half the time a slow
/// finite rate, at most 0.5 samples per sample; otherwise one whose rate,
/// `2^((pitch - 60) / 12) × speed`, is not finite.
fn rate_candidate(bits : UInt64) -> (Double, Double) {
  let slow : FixedArray[Double] = [0.0, 0.125, 0.25]
  let not_finite : FixedArray[(Double, Double)] = [
    (13000.0, 0.25),
    (13000.0, 0.0),
    (60.0, @double.infinity),
    (60.0, @double.neg_infinity),
    (60.0, @double.not_a_number),
    (@double.not_a_number, 1.0),
    (1.0e308, 0.125),
  ]
  match bits % 2UL {
    0UL =>
      (
        48.0 + ((bits >> 1) % 25UL).to_double(),
        slow[((bits >> 6) % 3UL).to_int()],
      )
    _ => not_finite[((bits >> 1) % not_finite.length().to_uint64()).to_int()]
  }
}

///|
test "prop: once pitch and speed give a rate that is not finite, the player is silent" {
  let waveform = sample_test_waveform(16, index => {
    0.25 + index.to_double() / 64.0
  })
  let zero = @dsp.SampleNumber(0.0)
  @qc.quick_check_fn(
    (ticks : Array[UInt64]) => {
      let store = sample_test_store()
      guard store.register(
          layout=Mono,
          id=0,
          waveform,
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        )
        is None else {
        return false
      }
      let player = @dsp.SamplePlayer(store)
      let mut silent = false
      for bits in ticks.iter().take(24) {
        let (pitch, speed) = rate_candidate(bits)
        let rate = @math.pow(2.0, (pitch - 60.0) / 12.0) * speed
        silent = silent || !@dsp.is_finite(rate)
        let sample = sample_frame(player, number=zero, pitch~, speed~)
        if silent && (sample.left != 0.0 || sample.right != 0.0) {
          return false
        }
      }
      true
    },
    max_success=1000,
  )
}

///|
test "a registration refused at its beginning leaves nothing pending either" {
  @feat.small_check_error(
    (c : RefusedRegCase) => {
      let max_entries = c.max_entries
      let frames = c.frames
      let store = try! @dsp.SampleStore(
        max_entries~,
        max_frames=FrameCount(frames),
        capacity=ScalarCount(frames * max_entries * 2),
      )
      assert_eq(
        store.begin(
          layout=Mono,
          id=0,
          frames=FrameCount(frames),
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        ),
        None,
      )
      assert_eq(
        store.register(
          layout=Mono,
          id=max_entries,
          sample_test_waveform(frames, _ => 0.5),
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        ),
        Some(@dsp.SampleRegistrationError::Limit(Entries)),
      )
      assert_eq(store.append(0.5), Some(@dsp.SampleAppendError::NoRegistration))
      assert_true(!store.commit())
    },
    max_size=32,
  )
}

///|
test "SampleStore rejects invalid budgets before allocating its arena" {
  let exact = @dsp.SampleStore(
    max_entries=65536,
    max_frames=FrameCount(4),
    capacity=ScalarCount(4),
  )
  assert_eq(exact.entries(), 65536)
  assert_eq(exact.scalar_capacity().0, 4)
  for entries in [-1, 65537, 536870911, 1073741824, 2147483647] {
    try
      @dsp.SampleStore(
        max_entries=entries,
        max_frames=FrameCount(4),
        capacity=ScalarCount(4),
      )
    catch {
      InvalidEntryCount(n) => assert_eq(n, entries)
      e => raise e
    } noraise {
      _ => fail("invalid entry count accepted")
    }
  }
  try
    @dsp.SampleStore(
      max_entries=1,
      max_frames=FrameCount(-1),
      capacity=ScalarCount(4),
    )
  catch {
    InvalidFrameLimit(-1) => ()
    e => raise e
  } noraise {
    _ => fail("negative frame limit accepted")
  }
  try
    @dsp.SampleStore(
      max_entries=1,
      max_frames=FrameCount(4),
      capacity=ScalarCount(-1),
    )
  catch {
    InvalidScalarCapacity(-1) => ()
    e => raise e
  } noraise {
    _ => fail("negative capacity accepted")
  }
}

///|
test "SamplePlayer::copy_state_from resets when copying from a different SampleStore" {
  @cqc.check(
    (c : CrossStoreCopyCase) => {
      let large_entries = c.large_entries
      let large_frames = c.large_frames
      let target_id = c.target_id
      let large = try! @dsp.SampleStore(
        max_entries=large_entries,
        max_frames=FrameCount(large_frames),
        capacity=ScalarCount(large_entries * large_frames * 2),
      )
      let small = try! @dsp.SampleStore(
        max_entries=1,
        max_frames=FrameCount(2),
        capacity=ScalarCount(4),
      )
      for id in 0..<large_entries {
        let v = (id + 1).to_double() * 0.25
        assert_eq(
          large.register(
            layout=Mono,
            id~,
            sample_test_waveform(large_frames, _ => v),
            root_pitch=@pitch.RootPitch::assume_valid(60.0),
          ),
          None,
        )
      }
      let source = @dsp.SamplePlayer(large)
      let expected_src = (target_id + 1).to_double() * 0.25
      assert_eq(
        sample_frame(
          source,
          number=@dsp.SampleNumber(target_id.to_double()),
          pitch=60.0,
          speed=1.0,
        ).left,
        Float::from_double(expected_src),
      )
      let dest = @dsp.SamplePlayer(small)
      dest.copy_state_from(source)
      sample_test_scan(small, [dest])
      assert_eq(
        sample_frame(dest, number=@dsp.SampleNumber(0.0), pitch=60.0, speed=1.0).left,
        0.0,
      )
      assert_eq(
        small.register(
          layout=Mono,
          id=0,
          sample_test_waveform(2, i => (i + 1).to_double()),
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        ),
        None,
      )
      dest.reset()
      assert_eq(
        sample_frame(dest, number=@dsp.SampleNumber(0.0), pitch=60.0, speed=1.0).left,
        1.0,
      )
      assert_eq(
        small.register(
          layout=Mono,
          id=0,
          sample_test_waveform(2, i => -(i + 1).to_double()),
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        ),
        None,
      )
      dest.copy_state_from(source)
      sample_test_scan(small, [dest])
      assert_eq(
        small.register(
          layout=Mono,
          id=0,
          sample_test_waveform(2, i => (i + 3).to_double()),
          root_pitch=@pitch.RootPitch::assume_valid(60.0),
        ),
        None,
      )
      assert_eq(
        sample_frame(dest, number=@dsp.SampleNumber(0.0), pitch=60.0, speed=1.0).left,
        3.0,
      )
      true
    },
    count=30,
  )
}

///|
test "loop_samples stretches and compresses playback rate and composes with speed and pitch" {
  let store = sample_test_store()
  // 8-sample ramp 1..8
  let waveform = sample_test_waveform(8, index => (index + 1).to_double())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let number = @dsp.SampleNumber(0.0)
  let play = (
    frames : Int32,
    loop_samples : Double,
    speed : Double,
    pitch : Double,
  ) => {
    let player = @dsp.SamplePlayer(store)
    let block = @dsp.StereoBuffer::filled(frames)
    ignore(player.fill(block, number~, pitch~, speed~, loop_samples~))
    Array::makei(frames, i => block.left().get(i).to_double())
  }
  // 8-sample waveform stretched to 16 samples -> rate = 0.5
  let stretched = play(6, 16.0, 1.0, 60.0)
  assert_eq(stretched, [1.0, 1.5, 2.0, 2.5, 3.0, 3.5])
  // 8-sample waveform compressed to 4 samples -> rate = 2.0
  let compressed = play(6, 4.0, 1.0, 60.0)
  assert_eq(compressed, [1.0, 3.0, 5.0, 7.0, 0.0, 0.0])
  // Reverse playback with loop_samples=4.0 -> rate = -2.0 from last sample (8.0)
  let reversed = play(6, 4.0, -1.0, 60.0)
  assert_eq(reversed, [8.0, 6.0, 4.0, 2.0, 0.0, 0.0])
  // Composes with speed=2.0 and pitch=+12 (octave up = 2x): 0.5 * 2 * 2 = 2.0
  let composed = play(6, 16.0, 2.0, 72.0)
  assert_eq(composed, [1.0, 3.0, 5.0, 7.0, 0.0, 0.0])
  // loop_samples=0.0 disables loop scaling -> original rate = 1.0
  let unscaled = play(4, 0.0, 1.0, 60.0)
  assert_eq(unscaled, [1.0, 2.0, 3.0, 4.0])
}

///|
#derive(Debug)
priv struct RefusedRegCase {
  max_entries : Int32
  frames : Int32
}

///|
impl @feat.Enumerable for RefusedRegCase with fn enumerate() {
  let cases : Array[RefusedRegCase] = []
  for max_entries in 1..<=4 {
    for frames in 2..<=9 {
      cases.push(RefusedRegCase::{ max_entries, frames, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
#derive(Debug)
priv struct CrossStoreCopyCase {
  large_entries : Int32
  large_frames : Int32
  target_id : Int32
}

///|
impl @cqc.Arbitrary for CrossStoreCopyCase with fn arbitrary(size, rs) {
  @cqc.int_range(2, 5, inclusive=true)
  .zip(@cqc.int_range(8, 23, inclusive=true))
  .flat_map(pair => {
    let (large_entries, large_frames) = pair
    @cqc.int_range(1, large_entries, inclusive=false).map(target_id => CrossStoreCopyCase::{
      large_entries,
      large_frames,
      target_id,
    })
  })
  .run(size, rs)
}

///|
impl @cqc.Shrink for CrossStoreCopyCase with fn shrink(self) {
  @cqc.Shrink::shrink((self.large_entries, self.large_frames, self.target_id))
  .filter(t => t.0 >= 2 && t.1 >= 8 && t.2 >= 1 && t.2 < t.0)
  .map(t => CrossStoreCopyCase::{
    large_entries: t.0,
    large_frames: t.1,
    target_id: t.2,
  })
}
