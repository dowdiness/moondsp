///|
/// The controls of the strip that every voice has behind its graph.
let mix_keys : @moondsp.VoiceMixKeys[@control.Control] = VoiceMixKeys(
  gain=Gain,
  pan=Pan,
  reverb_send=ReverbSend,
  delay_send=DelaySend,
  duck=Duck,
)

///|
/// What the notes of one sound play.
pub(all) struct PoolSpec {
  /// A sound that is changed is known by it.
  name : String
  patch : @moondsp.Patch[@control.Control]
  /// What all its voices ring in, if anything.
  body : @moondsp.Patch[@control.Control]?
  voices : Int32
}

///|
/// The controls of an envelope, without its hold.
let shape_parts : ReadOnlyArray[@control.Control] = [
  Attack,
  Decay,
  Sustain,
  Release,
]

///|
/// Whether a score shapes its notes by the parts of one envelope.
fn PoolSpec::takes_shape(self : PoolSpec) -> Bool {
  self.patch.takes_shape(hold=Hold, parts=shape_parts)
}

///|
/// An upper bound of the seconds from the written end of a note to the end of its sound,
/// or `None` if nothing says that it ends. `given` is the least and the most that a score
/// sets a control to.
pub fn PoolSpec::tail(
  self : PoolSpec,
  given : (@control.Control) -> (Double, Double)?,
) -> Double? {
  self.over_after(given, patch => patch.tail(given))
}

///|
/// An upper bound of the seconds from the written end of a note until its voice is free, but
/// for a block, or `None` if nothing says that it ever is. Until then it plays into its
/// effect, if only silence. `given` is as for `tail`.
pub fn PoolSpec::finishes_after(
  self : PoolSpec,
  given : (@control.Control) -> (Double, Double)?,
) -> Double? {
  self.over_after(given, patch => patch.finishes_after(given))
}

///|
/// From the written end of a note to what `seconds` says of a patch, of its voice and then of
/// the body that all voices ring in.
fn PoolSpec::over_after(
  self : PoolSpec,
  given : (@control.Control) -> (Double, Double)?,
  seconds : (@moondsp.Patch[@control.Control]) -> Double?,
) -> Double? {
  guard seconds(self.patch) is Some(voice) &&
    self.body.map_or(Some(0.0), seconds) is Some(body) else {
    return None
  }
  let most = key => given(key).map_or(0.0, range => range.1)
  let hold = most(Hold)
  // A shape has its own hold. Any other sound is held from the start of its note on, and
  // can so go on after its end.
  let held = if hold > 0.0 && !self.takes_shape() {
    hold + self.default_value(Attack).unwrap_or(0.0).max(most(Attack))
  } else {
    0.0
  }
  Some(held + voice + body)
}

///|
/// The controls of a score that its notes can follow.
pub fn PoolSpec::keys(self : PoolSpec) -> ReadOnlyArray[@control.Control] {
  mix_keys
  .keys_with(self.patch)
  .filter(key => {
    key.follows() &&
    !(key is Gate) &&
    (self.patch.control(key) is Some(_) || mix_keys.contains(key))
  })
}

///|
fn PoolSpec::default_value(
  self : PoolSpec,
  key : @control.Control,
) -> @control.ControlValue {
  let value = match self.patch.bindings().default_value(key) {
    None => mix_keys.default_value(key)
    value => value
  }
  value.map_or(@control.ControlValue::absent(), value => {
    @control.ControlValue(value)
  })
}

///|
/// Refuse a sound that has no voices for this context.
pub fn PoolSpec::check(
  self : PoolSpec,
  ctx : @moondsp.DspContext,
) -> Unit raise @moondsp.VoicePoolError {
  @moondsp.VoicePool::check(
    self.patch,
    ctx,
    max_voices=self.voices,
    gate_key=Gate,
    mix=mix_keys,
    body?=self.body,
  )
}

///|
fn[T] checked(make : () -> T raise @moondsp.VoicePoolError) -> T {
  make() catch {
    error => abort("a sound was not checked: \{error}")
  }
}

///|
fn PoolSpec::voice_pool(
  self : PoolSpec,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool[@control.Control] {
  checked(() => {
    @moondsp.VoicePool(
      self.patch,
      ctx,
      max_voices=self.voices,
      gate_key=Gate,
      mix=mix_keys,
      body?=self.body,
    )
  })
}

///|
/// Whether voices of `other` can go on with this. A body belongs to its pool.
fn PoolSpec::fits(self : PoolSpec, other : PoolSpec) -> Bool {
  self.name == other.name &&
  self.voices == other.voices &&
  self.body == other.body
}

///|
#valtype
priv struct PoolDefaults {
  gain : @control.ControlValue
  pan : @control.ControlValue
  begin : @control.ControlValue
  end : @control.ControlValue
  speed : @control.ControlValue
  hold : @control.ControlValue
  attack : @control.ControlValue
  sustain : @control.ControlValue
}

///|
/// What a score can say to the notes of a pool.
priv struct PoolLayout {
  schema : @read.Schema
  keys : ReadOnlyArray[@control.Control]
  /// `keys` without `Duck`, for the notes that turn the others down.
  trigger_keys : ReadOnlyArray[@control.Control]
  defaults : PoolDefaults
  takes_shape : Bool
  /// Whether its envelope can be told to stay up for a time.
  takes_hold : Bool
}

///|
/// Not on the audio thread. What a note needs to know of its sound is read here, as asking the
/// patch for it allocates.
fn PoolLayout::PoolLayout(spec : PoolSpec) -> PoolLayout {
  let params : Array[@control.Control] = []
  let bound = match spec.body {
    Some(body) => [..spec.patch.bindings().keys(), ..body.bindings().keys()]
    None => [..spec.patch.bindings().keys()]
  }
  for key in bound {
    if key.is_instrument_param() && !params.contains(key) {
      params.push(key)
    }
  }
  let keys = spec.keys()
  let takes_hold = shape_parts.all(part => {
    spec.patch.bindings().bindings(part) is Some(_)
  })
  {
    schema: @read.Schema(ReadOnlyArray::from_array(params)),
    keys,
    trigger_keys: keys.filter(key => !(key is Duck)),
    defaults: {
      gain: spec.default_value(Gain),
      pan: spec.default_value(Pan),
      begin: spec.default_value(Begin),
      end: spec.default_value(End),
      speed: spec.default_value(Speed),
      hold: spec.default_value(Hold),
      attack: spec.default_value(Attack),
      sustain: spec.default_value(Sustain),
    },
    takes_shape: spec.takes_shape(),
    takes_hold,
  }
}

///|
/// The voices of one sound, and what they play.
priv struct Pool {
  voices : @moondsp.VoicePool[@control.Control]
  /// The note of each voice.
  notes : FixedArray[NoteRow]
  reservation : @read.Reservation
  mut spec : PoolSpec
  mut layout : PoolLayout
}

///|
fn Pool::Pool(spec : PoolSpec, ctx : @moondsp.DspContext) -> Pool {
  let layout = PoolLayout(spec)
  let slots = layout.schema.length()
  {
    voices: spec.voice_pool(ctx),
    notes: FixedArray::makei(spec.voices, _ => NoteRow(slots)),
    reservation: @read.reservation(spec.voices),
    spec,
    layout,
  }
}

///|
/// The voices of the sound with this number: 0 is the sampler, and the instruments follow.
pub fn PatternScheduler::voices(
  self : PatternScheduler,
  number : Int32,
) -> @moondsp.VoicePool[@control.Control] {
  self.compiled.pools[number].voices
}

///|
/// Other sounds for a scheduler, with all that they need to play.
priv struct PoolChange {
  owner : PatternScheduler
  /// By the number of the sound.
  pools : FixedArray[Pool]
  /// Those of them that go on with another patch.
  changed : Array[(Pool, PoolSpec, @voice.PreparedPatch[@control.Control])]
}

///|
/// Prepare to play `specs` instead of what is played now, each by its number. A sound goes
/// on with the voices of the one with its name, so notes that ring out share them only
/// with their own successors. Does not touch what plays.
fn PatternScheduler::prepare_pools(
  self : PatternScheduler,
  specs : ArrayView[PoolSpec],
  between~ : () -> Unit = () => (),
) -> PoolChange {
  let free = self.compiled.pools.iter().to_array()
  let changed = []
  let pools = [
    for spec in specs => {
      match free.search_by(pool => spec.fits(pool.spec)) {
        Some(at) => {
          let pool = free.remove(at)
          if pool.spec.patch != spec.patch {
            let prepared = checked(() => pool.voices.prepare_patch(spec.patch))
            changed.push((pool, spec, prepared))
            between()
          }
          pool
        }
        None => {
          let pool = Pool(spec, self.ctx)
          between()
          pool
        }
      }
    }
  ]
  { owner: self, pools: FixedArray::from_array(pools), changed, }
}

///|
/// Whether these are the sounds that play already, and nothing else rings out.
fn PoolChange::is_empty(self : PoolChange) -> Bool {
  let { owner, pools, changed, } = self
  let current = owner.compiled.pools
  changed.is_empty() &&
  pools.length() == current.length() &&
  pools.iter().zip(current.iter()).all(pair => physical_equal(pair.0, pair.1))
}

///|
/// Those that ring out from now on, the latest first: all that sound and do not go on. Where
/// there are too many, the notes of the oldest end at once, like one that gives its voice
/// to another.
fn PoolChange::ringing(self : PoolChange) -> Iter[Pool] {
  let { owner, pools, .. } = self
  let sounding = owner.compiled.pools
    .iter()
    .filter(pool => {
      !pools.any(kept => physical_equal(kept, pool)) &&
      !pool.voices.has_finished()
    })
  let mut past = 0.0
  sounding
  .take(RINGING_LIMIT)
  .take_while(pool => {
    past += pool.voices.past()
    past <= @graph.MAX_PAST
  })
}

///|
/// Play these sounds from the next note on, between two blocks. Notes that sound are played
/// to their end, also those of a sound that is not there any more.
fn PoolChange::commit(self : PoolChange) -> Unit {
  guard !self.is_empty() else { return }
  let { owner, pools, changed, } = self
  // Those that are due at the next sample still belong to the old sounds.
  owner.start_carried()
  for each in changed {
    let (pool, spec, prepared) = each
    prepared.install()
    pool.spec = spec
    pool.layout = PoolLayout(spec)
  }
  owner.compiled.set_pools(FixedArray::from_iter(pools.iter() + self.ringing()))
  owner.tap_voices()
}
