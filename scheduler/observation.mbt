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
/// Evaluate the fallible traces of an offline note before touching the
/// mixer. The voice pool reads only the values of a successful sample.
priv struct OfflineSignals {
  controls : @pattern.Controls
  material_start : @time.Rational
  traces : Map[@control.Control, @pattern.ControlTrace]
  values : Map[@control.Control, @control.ControlValue]
  mut observing : Bool
  mut material : Double
}

///|
fn OfflineSignals::OfflineSignals(
  controls : @pattern.Controls,
  material_start : @time.Rational,
  observing : Bool,
) -> OfflineSignals {
  {
    controls,
    material_start,
    observing,
    material: 0.0,
    traces: Map([]),
    values: Map([]),
  }
}

///|
fn OfflineSignals::source(
  self : OfflineSignals,
) -> @moondsp.FollowSource[@control.Control] {
  @moondsp.FollowSource::bind(
    self,
    tracks=(s, key) => {
      guard key.follows() && s.controls.trace(key) is Some(trace) else {
        return false
      }
      s.traces[key] = trace
      true
    },
    sample=(s, key) => s.values[key],
  )
}

///|
priv struct FollowingVoices {
  slots : FixedArray[FixedArray[(@moondsp.VoiceHandle, OfflineSignals)?]]
}

///|
fn FollowingVoices::FollowingVoices(
  pools : Array[@moondsp.VoicePool[@control.Control]],
) -> FollowingVoices {
  {
    slots: FixedArray::makei(pools.length(), i => {
      FixedArray::make(pools[i].max_voices(), None)
    }),
  }
}

///|
fn FollowingVoices::attach(
  self : FollowingVoices,
  instrument : Int32,
  handle : @moondsp.VoiceHandle,
  signals : OfflineSignals,
) -> Unit {
  self.slots[instrument][handle.slot()] = if signals.traces.is_empty() {
    None
  } else {
    Some((handle, signals))
  }
}

///|
fn FollowingVoices::forget_all(self : FollowingVoices) -> Unit {
  for slots in self.slots {
    slots.fill(None)
  }
}

///|
/// Report the sample and source of each tracked onset. Use
/// `event.origin().atom()` to find the note or hit in the score.
/// Untracked events still sound. Pass `None` to stop listening.
pub fn OfflineRenderer::observe_onsets(
  self : OfflineRenderer,
  observer : ((
    Int64,
    @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ) -> Unit)?,
) -> Unit {
  self.onset_observer = observer
}

///|
pub fn OfflineRenderer::observe_signals(
  self : OfflineRenderer,
  observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?,
) -> Unit {
  self.signal_observer = observer
  if observer is None {
    for slots in self.following.slots {
      for slot in slots {
        if slot is Some((_, signals)) {
          signals.observing = false
        }
      }
    }
  }
}

///|
fn OfflineRenderer::sample_followers(
  self : OfflineRenderer,
  time : @time.Rational,
  sample : Int64,
) -> Unit raise @pattern.QueryError {
  for i, pool in self.mix.pools {
    let slots = self.following.slots[i]
    for j, slot in slots {
      guard slot is Some((handle, signals)) else { continue }
      guard pool.followed_key(handle, 0) is Some(_) else {
        slots[j] = None
        continue
      }
      if signals.observing && self.signal_observer is Some(_) {
        signals.material = @pattern.TimeSpan(signals.material_start, time)
          .duration()
          .to_double()
      }
      for key, trace in signals.traces {
        signals.values[key] = trace.value_at(time)
      }
    }
  }
  for pool in self.mix.pools {
    pool.update_follows(time.num, time.den)
  }
  guard self.signal_observer is Some(report) else { return }
  for i, pool in self.mix.pools {
    for slot in self.following.slots[i] {
      guard slot is Some((handle, signals)) && signals.observing else {
        continue
      }
      let controls = signals.controls
      for j = 0; ; j = j + 1 {
        guard pool.followed_key(handle, j) is Some(key) else { break }
        guard controls.signal_source(key) is Some(signal) else { continue }
        if pool.followed_value(handle, j).get() is Some(value) {
          report(sample, signal, signals.material, value)
        }
      }
    }
  }
}
