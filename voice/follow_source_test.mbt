///|
priv struct TrialFeed {
  value : Double
  mut reads : Int32
}

///|
fn TrialFeed::follows(_ : TrialFeed, key : @control.Control) -> Bool {
  key is Gain
}

///|
fn TrialFeed::follow_value(
  self : TrialFeed,
  key : @control.Control,
) -> @control.ControlValue {
  if key is Gain {
    self.reads += 1
    @control.ControlValue(self.value)
  } else {
    @control.ControlValue::absent()
  }
}

///|
fn alternation(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let patch : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    p.constant(1.0)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
  )
  let a = TrialFeed::{ value: 0.25, reads: 0, }
  let b = TrialFeed::{ value: 0.75, reads: 0, }
  let mut owner = 0
  let mut handle : @voice.VoiceHandle? = None
  let totals = [0, 0, 0]
  for _ in 0..<128 {
    let op = gen.next(8)
    let feed = if op == 1 { a } else { b }
    match op {
      1 | 2 => {
        guard pool.note_on(
            feed,
            value=(_, _) => @control.ControlValue::absent(),
            follows=TrialFeed::follows,
          )
          is Started(note) else {
          return false
        }
        handle = Some(note)
        owner = op
      }
      3 => if handle is Some(note) { ignore(pool.note_off(note)) }
      4 => {
        guard pool.note_on(
            feed,
            value=(_, k) => {
              if k is Pan {
                @control.ControlValue(2.0)
              } else {
                @control.ControlValue::absent()
              }
            },
            follows=TrialFeed::follows,
          )
          is PatchRejected else {
          return false
        }
      }
      5 => {
        pool.silence_all()
        owner = 0
        handle = None
      }
      6 => {
        handle = start(pool, fixed([(Gain, 1.0)]))
        owner = 0
      }
      _ => ()
    }
    if handle is Some(note) {
      let active_feed = if owner == 1 { a } else { b }
      let sounding = pool.push_follows(
        note,
        active_feed,
        value=TrialFeed::follow_value,
      )
      guard sounding else { return false }
      if owner != 0 {
        totals[owner] += 1
      }
    }
    guard a.reads == totals[1] && b.reads == totals[2] else { return false }
    guard pool.has_followers() == (owner != 0) else { return false }
  }
  true
}

///|
test "prop: FollowFeed push never crosses or leaks across slot reuse" {
  @qc.quick_check_fn(
    seed => alternation(seed) catch { _ => false },
    max_success=300,
  )
}

///|
priv struct RecordingFeed {
  seen : Array[@control.Control]
  pan : Double
  cutoff : Double
}

///|
fn RecordingFeed::follows(_ : RecordingFeed, key : @control.Control) -> Bool {
  key is (LowpassCutoff | Gate | Pan)
}

///|
fn RecordingFeed::follow_value(
  self : RecordingFeed,
  key : @control.Control,
) -> @control.ControlValue {
  self.seen.push(key)
  @control.ControlValue(if key is Pan { self.pan } else { self.cutoff })
}

///|
test "a releasing voice keeps its original destinations across set_patch until stolen" {
  let patches = pool_templates()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    patches[0],
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
  )
  let feed = RecordingFeed::{ seen: [], pan: -0.5, cutoff: 1200.0, }
  guard pool.note_on(
      feed,
      value=(_, _) => @control.ControlValue::absent(),
      follows=RecordingFeed::follows,
    )
    is Started(note) else {
    abort("expected a voice")
  }
  ignore(pool.note_off(note))
  pool.set_patch(patches[1])
  assert_true(pool.push_follows(note, feed, value=RecordingFeed::follow_value))
  assert_true(feed.seen[:] is [LowpassCutoff, Pan])
  assert_true(start(pool, fixed([(Gain, 1.0)])) is Some(_))
  assert_false(pool.push_follows(note, feed, value=RecordingFeed::follow_value))
  assert_eq(feed.seen.length(), 2)
}

///|
test "push_follows refuses out-of-range values without altering prior target level" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let patch : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    p.constant(1.0)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
  )
  let feed = TrialFeed::{ value: 0.5, reads: 0, }
  guard pool.note_on(
      feed,
      value=(_, k) => {
        if k is Gain {
          @control.ControlValue(0.5)
        } else {
          @control.ControlValue::absent()
        }
      },
      follows=TrialFeed::follows,
    )
    is Started(note) else {
    abort("expected Started")
  }
  let output = @dsp.StereoBuffer::filled(4)
  let sample = () => {
    output.left.fill(0.0)
    output.right.fill(0.0)
    pool.process(output=output.mut_view())
    output.left.get(3)
  }
  let initial = sample()
  // Negative gain is refused by the mixer strip; audio level stays at 0.5.
  let bad = TrialFeed::{ value: -1.0, reads: 0, }
  assert_true(pool.push_follows(note, bad, value=TrialFeed::follow_value))
  assert_true((sample() - initial).abs() < 0.000001)
  // Valid update after refusal applies normally.
  let good = TrialFeed::{ value: 0.25, reads: 0, }
  assert_true(pool.push_follows(note, good, value=TrialFeed::follow_value))
  assert_true((sample() / initial - 0.5).abs() < 0.000001)
}
