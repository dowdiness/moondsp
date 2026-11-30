///|
/// The voices that follow authored signals, one entry per voice slot of every
/// pool, so it never fills. A note that follows a signal takes its voice's
/// slot at dispatch; the pool owns which voices still follow what, so an
/// entry ends exactly when its voice does.
priv struct FollowingVoices {
  /// Where each pool's slots start.
  offsets : FixedArray[Int32]
  handles : FixedArray[@moondsp.VoiceHandle?]
  controls : FixedArray[@pattern.Controls?]
  /// Playback cycle `t` is material time `(t - origin) * rate`, as doubles so
  /// observing a block needs no exact arithmetic.
  origins : FixedArray[Double]
  rates : FixedArray[Double]
}

///|
fn FollowingVoices::FollowingVoices(
  pools : Array[@moondsp.BoundVoicePool],
) -> FollowingVoices {
  let offsets = FixedArray::make(pools.length(), 0)
  let mut total = 0
  for index, pool in pools {
    offsets[index] = total
    total += pool.max_voices()
  }
  {
    offsets,
    handles: FixedArray::make(total, None),
    controls: FixedArray::make(total, None),
    origins: FixedArray::make(total, 0.0),
    rates: FixedArray::make(total, 1.0),
  }
}

///|
fn FollowingVoices::forget_all(self : FollowingVoices) -> Unit {
  for index in 0..<self.handles.length() {
    self.handles[index] = None
    self.controls[index] = None
  }
}

///|
/// Report each tracked onset to `observer` from now on: the sample it sounds
/// at and its event. `None` stops. The observer runs on the render path and
/// must not allocate.
pub fn PatternScheduler::observe_onsets(
  self : PatternScheduler,
  observer : ((Int64, @pattern.EventWithOrigin[@score.ScoreEvent]) -> Unit)?,
) -> Unit {
  self.onset_observer = observer
}

///|
/// Report to `observer`, at each block start, what every sounding voice
/// reads from each authored signal it follows: the block's first sample, the
/// signal's source atom, the time in cycles of the material that dispatched
/// the voice's note, and the value. Voices whose notes started before this
/// call are not followed. `None` stops and forgets the voices followed. The
/// observer runs on the render path and must not allocate.
pub fn PatternScheduler::observe_signals(
  self : PatternScheduler,
  observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?,
) -> Unit {
  self.signal_observer = observer
  if observer is None {
    self.following.forget_all()
  }
}

///|
/// Follow the voice behind `handle`, in the pool `instrument`, when its note
/// follows any signal.
fn PatternScheduler::follow_voice(
  self : PatternScheduler,
  instrument : Int32,
  handle : @moondsp.VoiceHandle,
  controls : @pattern.Controls,
) -> Unit {
  guard self.signal_observer is Some(_) &&
    self.pools[instrument].followed(handle, 0) is Some(_) else {
    return
  }
  let following = self.following
  let index = following.offsets[instrument] + handle.slot
  following.handles[index] = Some(handle)
  following.controls[index] = Some(controls)
  following.origins[index] = controls.material_origin().to_double()
  following.rates[index] = controls.material_rate().to_double()
}

///|
/// Report what each followed voice reads at the block that starts at
/// playback time `at` and sample `sample`, and forget voices that no longer
/// follow anything.
fn PatternScheduler::observe_followed(
  self : PatternScheduler,
  at : @pattern.Rational,
  sample : Int64,
) -> Unit {
  guard self.signal_observer is Some(report) else { return }
  let following = self.following
  let cycle = at.num.to_double() / at.den.to_double()
  for instrument, pool in self.pools {
    let first = following.offsets[instrument]
    for index in first..<(first + pool.max_voices()) {
      guard following.handles[index] is Some(handle) &&
        following.controls[index] is Some(controls) else {
        continue
      }
      let material = (cycle - following.origins[index]) * following.rates[index]
      let mut follower_index = 0
      while pool.followed(handle, follower_index) is Some(follower) {
        follower_index += 1
        guard controls.signal_source(follower.key()) is Some(signal) else {
          continue
        }
        let value = follower.read()(at.num, at.den)
        if !value.is_absent() {
          report(sample, signal, material, value.unwrap_or(0.0))
        }
      }
      // An idle voice, or one whose slot a newer note took, follows nothing.
      if follower_index == 0 {
        following.handles[index] = None
        following.controls[index] = None
      }
    }
  }
}
