///|
/// Plays `blocks` block lengths, cycling through `lengths`, and records each
/// onset as its absolute sample and payload. `tempo_at` changes the tempo
/// before the block starting at that sample, when one starts there.
fn[T] played(
  sequencer : @transport.Sequencer[T],
  lengths : Array[Int32],
  until : Int64,
  tempo_at? : (Int64, @transport.Tempo),
) -> Array[(Int64, T)] raise {
  let trace = []
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    if tempo_at is Some((at, tempo)) && at == sample {
      sequencer.set_tempo(tempo)
    }
    let length = lengths[i % lengths.length()]
    let length = if until - sample < length.to_int64() {
      (until - sample).to_int()
    } else {
      length
    }
    let length = if tempo_at is Some((at, _)) &&
      sample < at &&
      at - sample < length.to_int64() {
      (at - sample).to_int()
    } else {
      length
    }
    i += 1
    assert_true(
      sequencer.begin_block(@transport.BlockFrames::BlockFrames(length)) is None,
    )
    while sequencer.next_onset() is Some(payload) {
      let offset = sequencer.onset_offset()
      assert_true(offset >= 0 && offset < length)
      trace.push((sample + offset.to_int64(), payload))
    }
    sample += length.to_int64()
  }
  trace
}

///|
fn four_on_the_floor() -> Array[Int32?] {
  [
    for i in 0..<16 => if i % 4 == 0 { Some(i) } else { None }
  ]
}

///|
fn running(
  steps : Array[Int32?],
  bpm : Double,
  sample_rate : Double,
) -> @transport.Sequencer[Int32] raise {
  let sequencer = @transport.Sequencer::Sequencer(
    steps,
    @transport.Tempo(bpm),
    sample_rate~,
  )
  sequencer.start()
  sequencer
}

///|
test "four on the floor at 48 kHz and 120 BPM plays every 24000 samples" {
  let expected = [ for i in 0..<9 => (i.to_int64() * 24000L, i % 4 * 4) ]
  for lengths in [[64], [128], [256], [100], [6000], [1, 255, 37, 4096]] {
    assert_eq(
      played(running(four_on_the_floor(), 120.0, 48000.0), lengths, 192001L),
      expected,
    )
  }
}

///|
test "an onset on a block's edge plays at the first sample of the next block" {
  let every = [ for i in 0..<16 => Some(i) ]
  let sequencer = running(every, 120.0, 48000.0)
  // 6000-sample blocks: every sixteenth falls on a block's first sample.
  for block in 0..<20 {
    assert_true(
      sequencer.begin_block(@transport.BlockFrames::BlockFrames(6000)) is None,
    )
    assert_eq(sequencer.next_onset(), Some(block % 16))
    assert_eq(sequencer.onset_offset(), 0)
    assert_eq(sequencer.next_onset(), None)
  }
}

///|
test "fractional step lengths round each onset up, without drift" {
  // 44.1 kHz at 120 BPM: a sixteenth is 5512.5 samples.
  let every = [ for i in 0..<16 => Some(i) ]
  let trace = played(running(every, 120.0, 44100.0), [256], 88201L)
  assert_eq(trace.length(), 17)
  for i, entry in trace {
    let (at, step) = entry
    assert_eq(step, i % 16)
    assert_eq(at, (i.to_int64() * 11025L + 1L) / 2L)
  }
}

///|
test "an hour at a fractional tempo keeps every onset on its exact sample" {
  let every = [ for i in 0..<16 => Some(i) ]
  let trace = played(running(every, 120.123, 48000.0), [256], 48000L * 3600L)
  // A step is 48000 * 240000 / (16 * 120123) samples; each onset rounds up.
  let scale = 48000L * 240000L
  for i, entry in trace {
    let (at, _) = entry
    let num = i.to_int64() * scale
    let den = 16L * 120123L
    assert_eq(at, (num + den - 1L) / den)
  }
  assert_eq(trace.length(), (16L * 3600L * 120123L / 240000L + 1L).to_int())
}

///|
test "prop: every block partition plays the transport's onset trace, across a tempo change" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, UInt32, Array[UInt32]),
  ) => {
    let (rate, first, second, steps, rests, lengths) = values
    let rate = (rate % 376001U).to_uint64().reinterpret_as_int64() + 8000L
    let first = millibeats((first % 1000000U).reinterpret_as_int() + 1)
    let second = millibeats((second % 1000000U).reinterpret_as_int() + 1)
    let steps = (steps % 64U).reinterpret_as_int() + 1
    // Bit i of `rests` silences step i; a step at or past 32 always plays.
    let pattern = [
      for i in 0..<steps => {
        if i < 32 && (rests >> i) % 2U == 1U {
          None
        } else {
          Some(i)
        }
      }
    ]
    let lengths = [
      for l in lengths => {
        let options = [64, 128, 256, 100]
        if l % 2U == 0U {
          options[(l / 2U % 4U).reinterpret_as_int()]
        } else {
          (l % 4096U).reinterpret_as_int() + 1
        }
      }
    ]
    let lengths = if lengths.is_empty() { [100] } else { lengths }
    let reference = []
    for
      entry in onset_trace(
        rate.to_double(),
        first,
        second,
        6400L,
        12800L,
        steps.to_int64(),
        [6400U],
      ) {
      let (step, at) = entry
      if at < 12800L &&
        pattern[(step % steps.to_int64()).to_int()] is Some(payload) {
        reference.push((at, payload))
      }
    }
    let sequencer = @transport.Sequencer::Sequencer(
      pattern,
      first,
      sample_rate=rate.to_double(),
    )
    sequencer.start()
    assert_eq(
      played(sequencer, lengths, 12800L, tempo_at=(6400L, second)),
      reference,
    )
    true
  })
}

///|
test "steps on the same sample play in step order" {
  // At 1 Hz and 1000 BPM one sample spans 1000/240 cycles, about 66.7
  // sixteenths: step 0 plays at sample 0, steps 1 through 66 at sample 1.
  let every = [ for i in 0..<16 => Some(i) ]
  let sequencer = running(every, 1000.0, 1.0)
  let one = @transport.BlockFrames::BlockFrames(1)
  assert_true(sequencer.begin_block(one) is None)
  assert_eq(sequencer.next_onset(), Some(0))
  assert_eq(sequencer.next_onset(), None)
  assert_true(sequencer.begin_block(one) is None)
  let order = []
  while sequencer.next_onset() is Some(step) {
    assert_eq(sequencer.onset_offset(), 0)
    order.push(step)
  }
  assert_eq(order, [ for k in 1..<=66 => k % 16 ])
}

///|
test "a stopped sequencer plays nothing; a start plays step 0 at the next block's first sample" {
  let sequencer = @transport.Sequencer::Sequencer(
    four_on_the_floor(),
    @transport.Tempo(120.0),
    sample_rate=48000.0,
  )
  assert_eq(played(sequencer, [256], 48000L), [])
  sequencer.start()
  assert_eq(played(sequencer, [256], 30000L), [(0L, 0), (24000L, 4)])
  // A stop silences the rest of the block it comes in.
  assert_true(
    sequencer.begin_block(@transport.BlockFrames::BlockFrames(50000)) is None,
  )
  assert_eq(sequencer.next_onset(), Some(8))
  sequencer.stop()
  assert_eq(sequencer.next_onset(), None)
  assert_eq(played(sequencer, [256], 96000L), [])
  // A restart, running or stopped, plays from step 0 again.
  sequencer.start()
  assert_eq(played(sequencer, [100], 25000L), [(0L, 0), (24000L, 4)])
  sequencer.start()
  assert_eq(played(sequencer, [100], 1L), [(0L, 0)])
}

///|
test "onsets left unread play at the first sample of the next block" {
  let every = [ for i in 0..<16 => Some(i) ]
  let sequencer = running(every, 120.0, 48000.0)
  assert_true(
    sequencer.begin_block(@transport.BlockFrames::BlockFrames(12001)) is None,
  )
  assert_eq(sequencer.next_onset(), Some(0))
  assert_true(
    sequencer.begin_block(@transport.BlockFrames::BlockFrames(10)) is None,
  )
  assert_eq(sequencer.next_onset(), Some(1))
  assert_eq(sequencer.onset_offset(), 0)
  assert_eq(sequencer.next_onset(), Some(2))
  assert_eq(sequencer.onset_offset(), 0)
  assert_eq(sequencer.next_onset(), None)
}

///|
test "a sequencer refuses no steps, too many steps and an invalid sample rate" {
  let tempo = @transport.Tempo(120.0)
  for count in [0, 65537] {
    let steps : Array[Int32?] = Array::make(count, Some(1))
    assert_true(
      (Ok(@transport.Sequencer::Sequencer(steps, tempo, sample_rate=48000.0)) catch {
        e => Err(e)
      })
      is Err(InvalidStepCount),
    )
  }
  for count in [1, 65536] {
    let steps : Array[Int32?] = Array::make(count, None)
    let sequencer = @transport.Sequencer::Sequencer(
      steps,
      tempo,
      sample_rate=48000.0,
    )
    sequencer.start()
    assert_eq(played(sequencer, [256], 2560L), [])
  }
  assert_true(
    (Ok(@transport.Sequencer::Sequencer([Some(1)], tempo, sample_rate=0.5)) catch {
      e => Err(e)
    })
    is Err(InvalidSampleRate),
  )
}

///|
test "a tempo change keeps the musical position: the next onset follows the remaining distance" {
  let sequencer = running(four_on_the_floor(), 120.0, 48000.0)
  // Half way to the second beat at 120 BPM, then half speed.
  assert_eq(played(sequencer, [12000], 12000L), [(0L, 0)])
  sequencer.set_tempo(@transport.Tempo(60.0))
  assert_eq(played(sequencer, [256], 24001L), [(24000L, 4)])
}

///|
#derive(Eq, Debug)
priv struct Hit {
  material : Double
  decay : Double
}

///|
test "payloads of any type come back as they were given" {
  let steps = [Some({ material: 0.25, decay: 1.5, }), None, None, None]
  let sequencer = @transport.Sequencer::Sequencer(
    steps,
    @transport.Tempo(120.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  assert_eq(played(sequencer, [256], 96001L), [
    (0L, { material: 0.25, decay: 1.5, }),
    (96000L, { material: 0.25, decay: 1.5, }),
  ])
}

///|
test "a tempo change while a block is read takes effect from the next block" {
  let every = [ for i in 0..<16 => Some(i) ]
  let frames = @transport.BlockFrames::BlockFrames(10000)
  let read = (change_mid_block : Bool) => {
    let sequencer = running(every, 120.0, 48000.0)
    let trace = []
    for block in 0..<4 {
      assert_true(sequencer.begin_block(frames) is None)
      let mut first = true
      while sequencer.next_onset() is Some(step) {
        trace.push((block * 10000 + sequencer.onset_offset(), step))
        if block == 0 && first && change_mid_block {
          sequencer.set_tempo(@transport.Tempo(60.0))
        }
        first = false
      }
      if block == 0 && !change_mid_block {
        sequencer.set_tempo(@transport.Tempo(60.0))
      }
    }
    trace
  }
  let expected = read(false)
  // 120 BPM until 10000: steps at 0 and 6000; then 12000 samples a step.
  assert_eq(expected[:4].to_owned(), [(0, 0), (6000, 1), (14000, 2), (26000, 3)])
  assert_eq(read(true), expected)
}
