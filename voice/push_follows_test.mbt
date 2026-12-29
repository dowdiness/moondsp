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
  let mut stale : @voice.VoiceHandle? = None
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
        if handle is Some(prev) {
          stale = Some(prev)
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
        if handle is Some(prev) {
          stale = Some(prev)
        }
        owner = 0
        handle = None
      }
      6 => {
        if handle is Some(prev) {
          stale = Some(prev)
        }
        handle = start(pool, fixed([(Gain, 1.0)]))
        owner = 0
      }
      _ => ()
    }
    if stale is Some(old_note) {
      let stale_feed = TrialFeed::{ value: 0.5, reads: 0, }
      guard !pool.push_follows(
        old_note,
        stale_feed,
        value=TrialFeed::follow_value,
      ) else {
        return false
      }
      guard stale_feed.reads == 0 else { return false }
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
test "prop: push_follows never crosses or leaks across slot reuse" {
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

///|
test "push_follows_all updates all sounding and releasing voices and skips idle slots" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let patch : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    let env = p.adsr(
      attack=0.00001,
      decay=0.00001,
      sustain=1.0,
      release=1.0,
      gate=p.gate(Gate),
    )
    p.constant(1.0).shaped_by(env, level=1.0)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=3,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
  )
  let feed = TrialFeed::{ value: 1.0, reads: 0, }
  let start_followed = () => {
    match
      pool.note_on(
        feed,
        value=(_, k) => {
          if k is Gain {
            @control.ControlValue(1.0)
          } else {
            @control.ControlValue::absent()
          }
        },
        follows=TrialFeed::follows,
      ) {
      Started(h) => h
      PatchRejected => abort("expected Started")
    }
  }
  let output = @dsp.StereoBuffer::filled(4)
  let level = () => {
    output.left.fill(0.0)
    output.right.fill(0.0)
    pool.process(output=output.mut_view())
    output.left.get(3)
  }
  let active = start_followed()
  let releasing = start_followed()
  let silenced = start_followed()
  // Advance past the 0.01 ms attack so `releasing` enters sustain before note_off.
  ignore(level())
  assert_true(pool.note_off(releasing) is Applied)
  assert_true(pool.silence_voice(silenced) is Applied)
  let before = level()
  assert_true(pool.voice_state(active) is Active)
  assert_true(pool.voice_state(releasing) is Releasing)
  assert_true(pool.voice_state(silenced) is Idle)
  // Push gain=0.25 across the pool: both active and releasing voices read once, idle slot is skipped.
  let updated = TrialFeed::{ value: 0.25, reads: 0, }
  pool.push_follows_all(updated, value=TrialFeed::follow_value)
  assert_eq(updated.reads, 2)
  let after = level()
  assert_true((after / before - 0.25).abs() < 0.002)
}

///|
test "push_follows does not overwrite a voice stolen re-entrantly during value callback" {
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
  let feed = TrialFeed::{ value: 1.0, reads: 0, }
  guard pool.note_on(
      feed,
      value=(_, k) => {
        if k is Gain {
          @control.ControlValue(1.0)
        } else {
          @control.ControlValue::absent()
        }
      },
      follows=TrialFeed::follows,
    )
    is Started(first) else {
    abort("expected Started")
  }
  let output = @dsp.StereoBuffer::filled(4)
  let level = () => {
    output.left.fill(0.0)
    output.right.fill(0.0)
    pool.process(output=output.mut_view())
    output.left.get(3)
  }
  let before = level()
  // Callback steals the sole slot with a new gain=1.0 voice, then returns 0.0 for the old voice.
  let still_sounding = pool.push_follows(first, pool, value=(p, _) => {
    ignore(start(p, fixed([(Gain, 1.0)])))
    @control.ControlValue(0.0)
  })
  assert_false(still_sounding)
  let after = level()
  assert_true((after - before).abs() < 0.000001)
}

///|
test "push_follows_all does not overwrite a voice stolen re-entrantly during value callback" {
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
  let feed = TrialFeed::{ value: 1.0, reads: 0, }
  guard pool.note_on(
      feed,
      value=(_, k) => {
        if k is Gain {
          @control.ControlValue(1.0)
        } else {
          @control.ControlValue::absent()
        }
      },
      follows=TrialFeed::follows,
    )
    is Started(_) else {
    abort("expected Started")
  }
  let output = @dsp.StereoBuffer::filled(4)
  let level = () => {
    output.left.fill(0.0)
    output.right.fill(0.0)
    pool.process(output=output.mut_view())
    output.left.get(3)
  }
  let before = level()
  pool.push_follows_all(pool, value=(p, _) => {
    ignore(start(p, fixed([(Gain, 1.0)])))
    @control.ControlValue(0.0)
  })
  let after = level()
  assert_true((after - before).abs() < 0.000001)
}
