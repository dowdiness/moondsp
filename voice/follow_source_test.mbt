///|
priv struct TrialSource {
  signal : @voice.FollowSource[@control.Control]
  reader : ((Int64, Int64) -> @control.ControlValue)?
  bound_reads : Ref[Int32]
  key_reads : Ref[Int32]
}

///|
fn trial_source() -> TrialSource {
  let bound_reads = Ref(0)
  let key_reads = Ref(0)
  let signal : @voice.FollowSource[@control.Control] = @voice.FollowSource::bind(
    bound_reads,
    tracks=(_, k) => k is Gain,
    sample=(n, _) => {
      n.val += 1
      @control.ControlValue(0.25)
    },
  )
  let reader = Some((num : Int64, den : Int64) => {
    key_reads.val += 1
    @control.ControlValue(num.to_double() / den.to_double())
  })
  { signal, reader, bound_reads, key_reads, }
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
  let a = trial_source()
  let b = trial_source()
  let mut owner = 0
  let mut h = None
  let totals = [0, 0, 0, 0, 0]
  for _ in 0..<128 {
    let op = gen.next(9)
    let s = if op <= 2 { a } else { b }
    match op {
      1 | 3 => {
        guard pool.note_following(
            s,
            value=(_, _) => @control.ControlValue::absent(),
            signals=t => t.signal,
          )
          is Started(note) else {
          return false
        }
        h = Some(note)
        owner = op
      }
      2 | 4 => {
        guard pool.note_on(s, value=(_, _) => @control.ControlValue::absent(), reader=(
            t,
            k,
          ) => if k is Gain { t.reader } else { None })
          is Started(note) else {
          return false
        }
        h = Some(note)
        owner = op
      }
      5 => if h is Some(note) { ignore(pool.note_off(note)) }
      6 => {
        guard pool.note_following(
            s,
            value=(_, k) => {
              if k is Pan {
                @control.ControlValue(2.0)
              } else {
                @control.ControlValue::absent()
              }
            },
            signals=t => t.signal,
          )
          is PatchRejected else {
          return false
        }
      }
      7 => {
        pool.silence_all()
        owner = 0
        h = None
      }
      8 => {
        h = start(pool, fixed([(Gain, 1.0)]))
        owner = 0
      }
      _ => ()
    }
    pool.update_follows(3L, 4L)
    totals[owner] += 1
    guard a.bound_reads.val == totals[1] &&
      a.key_reads.val == totals[2] &&
      b.bound_reads.val == totals[3] &&
      b.key_reads.val == totals[4] else {
      return false
    }
    guard pool.has_followers() == (owner != 0) else { return false }
    if owner != 0 {
      let expected = if owner % 2 == 1 { 0.25 } else { 0.75 }
      guard pool.followed_value(h.unwrap(), 0).unwrap_or(-1.0) == expected else {
        return false
      }
    }
  }
  true
}

///|
test "prop: keyed and bound signals never cross on one slot" {
  @qc.quick_check_fn(
    seed => alternation(seed) catch { _ => false },
    max_success=300,
  )
}

///|
test "a bound release keeps its original destinations until the slot is stolen" {
  let patches = pool_templates()
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    patches[0],
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
  )
  let reads : Array[@control.Control] = []
  let source : @voice.FollowSource[@control.Control] = @voice.FollowSource::bind(
    reads,
    tracks=(_, key) => key is (LowpassCutoff | Gate | Pan),
    sample=(seen, key) => {
      seen.push(key)
      @control.ControlValue(if key is Pan { -0.5 } else { 1200.0 })
    },
  )
  guard pool.note_following(
      source,
      value=(_, _) => @control.ControlValue::absent(),
      signals=s => s,
    )
    is Started(note) else {
    abort("expected a voice")
  }
  ignore(pool.note_off(note))
  pool.set_patch(patches[1])
  pool.update_follows(1L, 2L)
  assert_true(pool.followed_key(note, 0) is Some(LowpassCutoff))
  assert_true(pool.followed_key(note, 1) is Some(Pan))
  assert_true(pool.followed_key(note, 2) is None)
  assert_eq(pool.followed_value(note, 0).unwrap_or(-1.0), 1200.0)
  assert_eq(pool.followed_value(note, 1).unwrap_or(-1.0), -0.5)
  assert_true(reads[:] is [LowpassCutoff, Pan])
  assert_true(start(pool, fixed([(Gain, 1.0)])) is Some(_))
  pool.update_follows(3L, 4L)
  assert_true(pool.followed_key(note, 0) is None)
  assert_eq(reads.length(), 2)
}
