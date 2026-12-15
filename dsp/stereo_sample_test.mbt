///|
test "the last frame releases the waveform even at a block boundary" {
  for speed in [1.0, -1.0, 0.5, -0.5] {
    let store = @dsp.SampleStore(
      max_entries=1,
      max_frames=FrameCount(2),
      capacity=ScalarCount(8),
    )
    let player = @dsp.SamplePlayer(store)
    let number = @dsp.SampleNumber(0)
    let out = @dsp.StereoBuffer::filled(if speed.abs() == 1 { 2 } else { 3 })
    assert_eq(
      store.register(
        id=0,
        layout=Stereo,
        [1, -1, 2, -2],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    ignore(player.fill(out, number~, pitch=60, speed~))
    assert_eq(
      out.right().get(out.length() - 1),
      if speed > 0 {
        -2
      } else {
        -1
      },
    )
    assert_eq(
      store.register(
        id=0,
        layout=Stereo,
        [3, -3, 4, -4],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    store.scan(() => player.mark_samples())
    assert_eq(
      store.register(
        id=0,
        layout=Stereo,
        [5, -5, 6, -6],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    assert_true(player.fill(out, number~, pitch=60, speed=-speed) is Stereo)
    assert_eq(out.left().get(0), 0)
  }
}

///|
test "a reservation shrinks only on commit and the gap can be reused" {
  let store = @dsp.SampleStore(
    max_entries=3,
    max_frames=FrameCount(4),
    capacity=ScalarCount(9),
  )
  assert_eq(store.reserve(id=0, layout=Stereo, frames=FrameCount(4)), None)
  assert_eq(
    store.register(
      id=1,
      layout=Mono,
      [9],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.begin(
      id=0,
      layout=Stereo,
      frames=FrameCount(1),
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  store.abandon()
  assert_eq(
    store.register(
      id=2,
      layout=Mono,
      [3],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Memory)),
  )
  assert_eq(
    store.register(
      id=0,
      layout=Stereo,
      [1, -1],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.register(
      id=2,
      layout=Stereo,
      [2, -2, 3, -3, 4, -4],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let player = @dsp.SamplePlayer(store)
  assert_eq(
    sample_frame(player, number=@dsp.SampleNumber(1), pitch=60, speed=1).left,
    9,
  )
}

///|
test "fractional and endpoint roots preserve tuning while invalid roots are rejected before store access" {
  let store = @dsp.SampleStore(
    max_entries=3,
    max_frames=FrameCount(2),
    capacity=ScalarCount(12),
  )
  assert_eq(
    store.register(
      id=0,
      layout=Stereo,
      [1, -1],
      root_pitch=@pitch.RootPitch(60.25),
    ),
    None,
  )
  assert_eq(
    store.register(
      id=1,
      layout=Mono,
      [0.5, 0.25],
      root_pitch=@pitch.RootPitch(0.0),
    ),
    None,
  )
  assert_eq(
    store.register(
      id=2,
      layout=Mono,
      [0.75, 0.5],
      root_pitch=@pitch.RootPitch(127.0),
    ),
    None,
  )
  for
    bad in [
      -1.0,
      -0.001,
      127.001,
      128.0,
      @double.not_a_number,
      @double.infinity,
      -@double.infinity,
    ] {
    let refused = try {
      ignore(
        store.register(id=0, layout=Mono, [3], root_pitch=@pitch.RootPitch(bad)),
      )
      false
    } catch {
      InvalidRootPitch(_) => true
    }
    assert_true(refused)
    assert_false(store.commit())
  }
  let player = @dsp.SamplePlayer(store)
  assert_eq(
    sample_frame(player, number=@dsp.SampleNumber(0), pitch=60.25, speed=1).right,
    -1,
  )
  assert_eq(
    sample_frame(player, number=@dsp.SampleNumber(1), pitch=0.0, speed=1).left,
    0.5,
  )
  assert_eq(
    sample_frame(player, number=@dsp.SampleNumber(2), pitch=127.0, speed=1).left,
    0.75,
  )
}

///|
test "a reserved block is inaudible until the next trigger after publication" {
  let store = @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(1),
    capacity=ScalarCount(2),
  )
  let player = @dsp.SamplePlayer(store)
  let number = @dsp.SampleNumber(0)
  let out = @dsp.StereoBuffer::filled(1)
  assert_eq(store.reserve(id=0, layout=Stereo, frames=FrameCount(1)), None)
  assert_eq(
    store.begin(
      id=0,
      layout=Stereo,
      frames=FrameCount(1),
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(store.append(1), None)
  assert_false(store.has(id=0))
  ignore(player.fill(out, number~, pitch=60, speed=1))
  assert_eq(out.left().get(0), 0)
  assert_eq(store.append(-1), None)
  assert_true(store.commit())
  ignore(player.fill(out, number~, pitch=60, speed=1))
  assert_eq(out.right().get(0), 0)
  player.reset()
  assert_true(player.fill(out, number~, pitch=60, speed=1) is Stereo)
  assert_eq(out.right().get(0), -1)
  assert_true(player.fill(out, number~, pitch=60, speed=1) is Stereo)
  assert_eq(out.right().get(0), 0)
  assert_eq(
    store.register(
      id=0,
      layout=Mono,
      [],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  store.scan(() => player.mark_samples())
  assert_eq(
    store.register(
      id=0,
      layout=Mono,
      [2],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_true(player.fill(out, number~, pitch=60, speed=1) is Stereo)
  assert_eq(out.left().get(0), 0)
}

///|
test "chunked stereo replacement publishes only complete, contiguous frames" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(2),
    capacity=ScalarCount(6),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      [4, 5],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.begin(
      layout=Stereo,
      frames=FrameCount(2),
      id=0,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(store.append(1), None)
  assert_eq(store.append(-1), None)
  assert_false(store.commit())
  assert_eq(store.append(2), None)
  assert_eq(store.append(Float::from_double(@double.infinity)), Some(NotFinite))
  assert_eq(store.append(-2), Some(NoRegistration))
  assert_false(store.commit())
  assert_eq(
    store.begin(
      layout=Stereo,
      frames=FrameCount(2),
      id=0,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  for _ in 0..<4 {
    assert_eq(store.append(9), None)
  }
  assert_eq(store.append(9), Some(Full))
  assert_false(store.commit())
  let number = @dsp.SampleNumber(0)
  let old = @dsp.SamplePlayer(store)
  assert_eq(sample_frame(old, number~, pitch=60, speed=1).right, 4)
  assert_eq(
    store.begin(
      layout=Stereo,
      frames=FrameCount(2),
      id=0,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  for value in [1.0F, -1.0F, 2.0F, -2.0F] {
    assert_eq(store.append(value), None)
  }
  assert_true(store.commit())
  assert_eq(sample_frame(old, number~, pitch=60, speed=1).right, 5)
  let player = @dsp.SamplePlayer(store)
  for value in [1.0F, 2.0F, 0.0F] {
    let frame = sample_frame(player, number~, pitch=60, speed=1)
    assert_eq(frame.left, value)
    assert_eq(frame.right, -value)
  }
}

///|
test "stereo frame overflow refuses reservations and cancels the previous begin" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(2147483647),
    capacity=ScalarCount(2),
  )
  for frames in [-1, 1073741824, 2147483647] {
    assert_eq(
      store.reserve(layout=Stereo, frames=FrameCount(frames), id=0),
      Some(Length),
    )
    assert_eq(
      store.begin(
        layout=Stereo,
        frames=FrameCount(1),
        id=0,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    assert_eq(store.append(1), None)
    assert_eq(store.append(-1), None)
    assert_eq(
      store.begin(
        layout=Stereo,
        frames=FrameCount(frames),
        id=0,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      Some(Length),
    )
    assert_false(store.commit())
    assert_false(store.has(id=0))
  }
}

///|
test "prepared stereo impulses reproduce frame 240 at unity and exact capacity" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(4800),
    capacity=ScalarCount(9600),
  )
  let number = @dsp.SampleNumber(0)
  let player = @dsp.SamplePlayer(store)
  let pcm = FixedArray::make(9600, 0.0F)
  pcm[480] = 0.5
  pcm[481] = -0.5
  pcm[723] = 0.25
  pcm[1024] = -0.125
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let block = @dsp.StereoBuffer::filled(4801)
  assert_true(player.fill(block, number~, pitch=60, speed=1) is Stereo)
  for i in 0..<4800 {
    assert_eq(block.left().get(i), pcm[2 * i])
    assert_eq(block.right().get(i), pcm[2 * i + 1])
  }
  assert_eq(block.left().get(4800), 0)
  assert_eq(block.right().get(4800), 0)
}

///|
test "interleaved playback interpolates within each slice with one clock" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(4),
    capacity=ScalarCount(8),
  )
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      [9, 8, 1, -3, 3, 5, 7, -9],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let p = @dsp.SamplePlayer(store)
  let number = @dsp.SampleNumber(0)
  let read = (speed : Double, begin : Double, end : Double) => {
    let frame = sample_frame(
      p,
      number~,
      pitch=60,
      speed~,
      begin=@dsp.SliceFraction::assume_valid(begin),
      end=@dsp.SliceFraction::assume_valid(end),
    )
    (frame.left.to_double(), frame.right.to_double())
  }
  assert_eq(read(-0.5, 0.25, 0.75), (3.0, 5.0))
  assert_eq(read(-0.5, 0.25, 0.75), (2.0, 1.0))
  assert_eq(read(2, 0.25, 0.75), (1.0, -3.0))
  assert_eq(read(1, 0.25, 0.75), (0.0, 0.0))
  p.reset()
  assert_eq(read(0.5, 0.75, 1), (7.0, -9.0))
  assert_eq(read(0.5, 0.75, 1), (0.0, 0.0))
  p.reset()
  assert_eq(read(1, 0.5, 0.5), (0.0, 0.0))
  p.reset()
  ignore(sample_frame(p, number~, pitch=60, speed=1, loop_samples=8))
  assert_eq(read(1, 0, 1), (5.0, 2.5))
  p.reset()
  ignore(sample_frame(p, number~, pitch=66, speed=1))
  let x = read(1, 0, 1)
  assert_true(
    (x.0 - 1.828427).abs() < 0.000001 && (x.1 - 0.3137085).abs() < 0.000001,
  )
}

///|
test "scalar capacity, incomplete writes and cross-layout retirement" {
  let pcm : FixedArray[Float] = [1, -1, 2, -3]
  let small = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(2),
    capacity=ScalarCount(3),
  )
  assert_eq(
    small.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Memory)),
  )
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(2),
    capacity=ScalarCount(6),
  )
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      [1, 2, 3, 4, 5, 6],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Length)),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      [4, 5],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let number = @dsp.SampleNumber(0)
  let p = @dsp.SamplePlayer(store)
  for _ in 0..<10 {
    assert_eq(
      store.register(
        layout=Stereo,
        id=0,
        [1, 2, 3],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      Some(Limit(Length)),
    )
    assert_eq(
      store.register(
        layout=Stereo,
        id=0,
        [1, 2, 3, Float::from_double(@double.infinity)],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      Some(NotFinite),
    )
    assert_false(store.commit())
    assert_eq(sample_frame(p, number~, pitch=60, speed=1).left, 4)
    assert_eq(
      store.register(
        layout=Stereo,
        id=0,
        pcm,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    let mono = sample_frame(p, number~, pitch=60, speed=1)
    assert_eq(mono.left, 5)
    assert_eq(mono.right, 5)
    p.reset()
    store.scan(() => p.mark_samples())
    assert_eq(sample_frame(p, number~, pitch=60, speed=1).left, 1)
    let copy = @dsp.SamplePlayer(store)
    copy.copy_state_from(p)
    p.reset()
    assert_eq(
      store.register(
        layout=Mono,
        id=0,
        [4, 5],
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    store.scan(() => copy.mark_samples())
    assert_eq(
      store.register(
        layout=Stereo,
        id=0,
        pcm,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      Some(Limit(Memory)),
    )
    let stereo = sample_frame(copy, number~, pitch=60, speed=1)
    assert_eq(stereo.left, 2)
    assert_eq(stereo.right, -3)
    copy.reset()
    store.scan(() => copy.mark_samples())
  }
}
