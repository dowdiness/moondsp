///|
/// A sample to change something at, below `until`: any sample, a sample next
/// to the start of a cycle, or the sample of a step's onset.
fn change_sample(config : Config, until : Int64, bits : UInt64) -> Int64 {
  let steps = config.pattern.length().to_int64()
  let at = match bits % 3UL {
    0UL => (bits / 3UL % until.reinterpret_as_uint64()).reinterpret_as_int64()
    1UL => {
      let cycle = (bits / 3UL % 4UL).reinterpret_as_int64()
      config.onset(cycle * steps) +
      (bits / 12UL % 3UL).reinterpret_as_int64() -
      1L
    }
    _ => config.onset((bits / 3UL % 1000UL).reinterpret_as_int64())
  }
  if at < 0L {
    0L
  } else if at >= until {
    until - 1L
  } else {
    at
  }
}

///|
/// Steps of `count`, each a rest or a payload from `base`, chosen by `bits`:
/// sometimes all rests or all payloads.
fn steps_of(count : Int32, bits : UInt64, base : Int32) -> Array[Int32?] {
  [
    for i in 0..<count => {
      let rest = match bits % 4UL {
        0UL => true
        1UL => false
        _ => (bits >> (i % 62 + 2)) % 2UL == 1UL
      }
      if rest {
        None
      } else {
        Some(base + i)
      }
    }
  ]
}

///|
/// Up to five changes, each at a sample below `until`, in the order they are
/// made: edits of the steps last played, other steps of 1 to 64, and at most
/// one tempo change.
fn changes(
  config : Config,
  until : Int64,
  raw : Array[(UInt64, UInt64)],
) -> Array[(Int64, Change[Int32])] raise {
  let mut count = config.pattern.length()
  let wheres = [
    for i, entry in raw[:if raw.length() < 5 { raw.length() } else { 5 }] => {
      (change_sample(config, until, entry.0), (i, entry.1))
    }
  ]
  by_sample(wheres)
  let changes = []
  let mut tempo = false
  for (at, (i, what)) in wheres {
    let change = match what % 3UL {
      0UL => {
        let index = (what / 3UL % count.to_uint64()).to_int()
        Edit(
          index,
          if what / 192UL % 2UL == 0UL {
            None
          } else {
            Some(1000 + 100 * i + index)
          },
        )
      }
      _ if what % 3UL == 2UL && !tempo => {
        tempo = true
        SetTempo(millibeats((what / 3UL % 1000000UL).to_int() + 1))
      }
      _ => {
        count = (what / 3UL % 64UL).to_int() + 1
        Play(steps_of(count, what / 192UL, 2000 + 100 * i))
      }
    }
    changes.push((at, change))
  }
  changes
}

///|
/// Sorts `changes` by sample, keeping the order of changes at one sample.
fn[T] by_sample(changes : Array[(Int64, T)]) -> Unit {
  for i in 1..<changes.length() {
    for j = i; j > 0 && changes[j - 1].0 > changes[j].0; j = j - 1 {
      changes.swap(j - 1, j)
    }
  }
}

///|
/// What `changes` make of `config`: between two changes, the onsets of the
/// steps then playing, each on the first sample at or after its place in the
/// cycle, by the clock alone.
fn edited(
  config : Config,
  until : Int64,
  changes : Array[(Int64, Change[Int32])],
) -> Array[(Int64, Int32)] raise {
  let tempo = millibeats(config.milli.to_int())
  let mut change = -1L
  let mut after = tempo
  for entry in changes {
    if entry is (at, SetTempo(tempo)) {
      change = at
      after = tempo
    }
  }
  let expected = []
  let mut steps = config.pattern.copy()
  let mut next = 0
  let mut from = 0L
  while from < until {
    while next < changes.length() && changes[next].0 == from {
      match changes[next].1 {
        Edit(index, step) => steps[index] = step
        Play(table) => steps = table.copy()
        SetTempo(_) => ()
      }
      next += 1
    }
    let to = if next < changes.length() { changes[next].0 } else { until }
    let count = steps.length().to_int64()
    for
      entry in onset_trace(
        config.rate.to_double(),
        tempo,
        after,
        change,
        until,
        count,
        [6400U],
      ) {
      let (step, at) = entry
      if at >= from &&
        at < to &&
        steps[(step % count).to_int()] is Some(payload) {
        expected.push((at, payload))
      }
    }
    from = to
  }
  expected
}

///|
test "prop: a change between blocks plays from the next block's first sample, under any partition" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      Array[UInt32],
      Array[(UInt64, UInt64)],
    ),
  ) => {
    let (rate, milli, steps, rests, raw, edits) = values
    let config = config(rate, milli, steps, rests, lowest_rate=8000L)
    let until = config.until(12800L)
    let changes = changes(config, until, edits)
    let steps = config.steps()
    assert_eq(
      played(config.playing(steps), lengths(raw), until, steps~, changes~),
      edited(config, until, changes),
    )
    true
  })
}

///|
test "prop: setting the steps a track already plays changes nothing" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32], Array[UInt64]),
  ) => {
    let (rate, milli, steps, rests, raw, wheres) = values
    let config = config(rate, milli, steps, rests)
    let until = config.until(20000L)
    let count = config.pattern.length()
    let changes = [
      for i, where_ in wheres => {
        let at = change_sample(config, until, where_)
        if i % 2 == 0 {
          (at, Play(config.pattern.copy()))
        } else {
          let index = (where_ % count.to_uint64()).to_int()
          (at, Edit(index, config.pattern[index]))
        }
      }
    ]
    by_sample(changes)
    let steps = config.steps()
    assert_eq(
      played(config.playing(steps), lengths(raw), until, steps~, changes~),
      config.expected(until),
    )
    true
  })
}

///|
test "prop: a change made while a block's onsets are unread plays as if made after the block" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      Array[UInt32],
      (UInt32, UInt32, UInt64),
    ),
  ) => {
    let (rate, milli, steps, rests, raw, (block, reads, bits)) = values
    let config = config(rate, milli, steps, rests)
    let lengths = lengths(raw)
    let until = config.until(20000L)
    let count = config.pattern.length()
    let change_block = (block % 8U).reinterpret_as_int()
    let change_after = 1 + (reads % 8U).reinterpret_as_int()
    let other = @transport.Steps::over(
      steps_of((bits % 64UL).to_int() + 1, bits / 64UL, 5000)[:],
      cycles=1,
    )
    let run = (mid_block : Bool) => {
      let steps = config.steps()
      let sequencer = config.playing(steps)
      let replacement = sequencer.track.cue(other)
      let change = () => {
        steps[(bits % count.to_uint64()).to_int()] = Some(9999)
        if bits % 2UL == 0UL {
          replacement.play()
        }
      }
      let trace = []
      let mut sample = 0L
      for i = 0; sample < until; i = i + 1 {
        let wanted = lengths[i % lengths.length()].to_int64()
        let length = (if wanted < until - sample {
          wanted
        } else {
          until - sample
        }).to_int()
        guard sequencer.clock.next_block(@meter.BlockFrames(length))
          is Some(block) else {
          fail("expected block")
        }
        let mut read = 0
        while sequencer.track.next_hit(block)
              is Some({ offset, payload: Some(payload), .. }) {
          trace.push((sample + offset.to_int64(), payload))
          read += 1
          if mid_block && i == change_block && read == change_after {
            change()
          }
        }
        if i == change_block && (!mid_block || read < change_after) {
          change()
        }
        sample += length.to_int64()
      }
      trace
    }
    assert_eq(run(true), run(false))
    true
  })
}

///|
test "prop: edits while stopped play nothing, and play from step 0 at the next start" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      (UInt32, UInt32, Array[UInt32]),
      UInt64,
    ),
  ) => {
    let (rate, milli, steps, rests, (before, reads, raw), bits) = values
    let config = config(rate, milli, steps, rests)
    let lengths = lengths(raw)
    let until = config.until(20000L)
    let count = config.pattern.length()
    let steps = config.steps()
    let sequencer = config.playing(steps)
    let last = (before % 8U).reinterpret_as_int()
    for i in 0..<=last {
      let frames = @meter.BlockFrames(lengths[i % lengths.length()])
      guard sequencer.clock.next_block(frames) is Some(block) else {
        fail("expected block")
      }
      if i < last {
        while sequencer.track.next_hit(block) is Some(_) {

        }
      } else {
        for _ in 0..<(reads % 4U).reinterpret_as_int() {
          ignore(sequencer.track.next_hit(block))
        }
      }
    }
    sequencer.clock.stop()
    let edited = steps_of(count, bits, 6000)
    for i, step in edited {
      steps[i] = step
    }
    assert_eq(played(sequencer, lengths, until), [])
    sequencer.clock.start()
    assert_eq(
      played(sequencer, lengths, until),
      { ..config, pattern: edited, }.expected(until),
    )
    true
  })
}

///|
test "prop: steps read back every edit at once, and an array given to them stays apart" {
  @qc.quick_check_fn_error((values : (UInt32, UInt64, Array[(UInt32, Bool)])) => {
    let (count, bits, edits) = values
    let count = (count % 64U).reinterpret_as_int() + 1
    let given = steps_of(count, bits, 0)
    let steps = @transport.Steps::over(given[:], cycles=1)
    let expected = given.copy()
    given.fill(Some(-1))
    for (index, rest) in edits {
      let index = (index % count.reinterpret_as_uint()).reinterpret_as_int()
      let step = if rest { None } else { Some(100 + index) }
      steps[index] = step
      expected[index] = step
    }
    assert_eq(steps.length(), count)
    assert_eq([ for i in 0..<count => steps[i] ], expected)
    assert_eq(
      [
        for i, step in steps => (i, step)
      ],
      [
        for i, step in expected => (i, step)
      ],
    )
    true
  })
}
