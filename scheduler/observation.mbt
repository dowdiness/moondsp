///|
/// The realtime path observes already compiled bindings.
pub fn PatternScheduler::observe_signals(
  self : PatternScheduler,
  observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?,
) -> Unit {
  self.signal_observer = observer
  if observer is None {
    for slots in self.compiled.voices {
      for row in slots {
        row.observing = false
      }
    }
  }
}

///|
/// The voices that follow authored signals, one entry per voice slot of every
/// pool, so it never fills. A note that follows a signal takes its voice's
/// slot at dispatch with its controls, which name each signal's source and
/// the material clock; the pool owns which voices still follow what, so an
/// entry ends exactly when its voice does.
priv struct FollowingVoices {
  /// Where each pool's slots start.
  offsets : FixedArray[Int32]
  /// The generation of the note followed on each slot, read only where
  /// `controls` holds that note's controls.
  generations : FixedArray[Int32]
  controls : FixedArray[@pattern.Controls?]
}

///|
fn FollowingVoices::FollowingVoices(
  pools : Array[@moondsp.VoicePool[@control.Control]],
) -> FollowingVoices {
  let offsets = FixedArray::make(pools.length(), 0)
  let mut total = 0
  for index, pool in pools {
    offsets[index] = total
    total += pool.max_voices()
  }
  {
    offsets,
    generations: FixedArray::make(total, 0),
    controls: FixedArray::make(total, None),
  }
}

///|
fn FollowingVoices::forget_all(self : FollowingVoices) -> Unit {
  for index in 0..<self.controls.length() {
    self.controls[index] = None
  }
}

///|
/// Report each tracked onset to `observer` from now on: the sample it sounds
/// at and its event. `None` stops. The observer runs on the render path and
/// must not allocate.
pub fn OfflineRenderer::observe_onsets(
  self : OfflineRenderer,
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
pub fn OfflineRenderer::observe_signals(
  self : OfflineRenderer,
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
fn OfflineRenderer::follow_voice(
  self : OfflineRenderer,
  instrument : Int32,
  handle : @moondsp.VoiceHandle,
  controls : @pattern.Controls,
) -> Unit {
  guard self.signal_observer is Some(_) else { return }
  let following = self.following
  let index = following.offsets[instrument] + handle.slot()
  guard self.mix.pools[instrument].followed_key(handle, 0) is Some(_) else {
    following.controls[index] = None
    return
  }
  following.generations[index] = handle.generation()
  following.controls[index] = Some(controls)
}

///|
/// Report what each followed voice reads at the block that starts at
/// playback time `num / den` and sample `sample`, and forget voices that no
/// longer follow anything.
fn OfflineRenderer::observe_followed(
  self : OfflineRenderer,
  num : Int64,
  den : Int64,
  sample : Int64,
) -> Unit {
  guard self.signal_observer is Some(report) else { return }
  let following = self.following
  let cycle = num.to_double() / den.to_double()
  for instrument, pool in self.mix.pools {
    let first = following.offsets[instrument]
    for index in first..<(first + pool.max_voices()) {
      guard following.controls[index] is Some(controls) else { continue }
      let handle = @moondsp.VoiceHandle::from_parts(
        slot=index - first,
        generation=following.generations[index],
      )
      // Playback cycle `t` is material time `(t - origin) * rate`.
      let material = (cycle - controls.material_origin().to_double()) *
        controls.material_rate().to_double()
      let mut follower_index = 0
      while pool.followed_key(handle, follower_index) is Some(key) {
        let index = follower_index
        follower_index += 1
        guard controls.signal_source(key) is Some(signal) else { continue }
        let value = pool.followed_value(handle, index)
        if !value.is_absent() {
          report(sample, signal, material, value.unwrap_or(0.0))
        }
      }
      // An idle voice, or one whose slot a newer note took, follows nothing.
      if follower_index == 0 {
        following.controls[index] = None
      }
    }
  }
}
