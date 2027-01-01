///|
/// What was played before a sample, so that all that is heard from there on is heard as if
/// the cue had been played from the beginning.
pub struct Lead {
  frames : Int64
  /// The effects or sounds that nothing says the end of, if it is so much for them.
  endless : Array[String]
}

///|
/// Start this cue and play it up to the sample `at`, from so early that it then sounds as
/// if it had been played from the beginning. `until` is as in `Cue::start`. Not for the
/// audio thread, and not for a cue from `Player::cue_from_words`, which has no song.
pub fn Cue::start_at(
  self : Cue,
  at : Int64,
  until? : Int64,
) -> Lead raise StartError {
  let { player, .. } = self
  self.check_player()
  // Loading can fail, so before `start_for` ends what plays.
  let entries = self.entries()
  let (from, endless) = self.start_for(at, until)
  self.begin(self.selection.playback.exchange(), entries, from, until)
  let block = player.block_size().to_int64()
  for now = from; now < at; now = now + block {
    if player.process(up_to=(at - now).min(block).to_int()) is Some(reason) {
      raise Faulted(reason)
    }
  }
  { frames: at - from, endless, }
}

///|
/// Where to start for what is heard from the sample `at` on, a multiple of the block, and
/// the names for `Lead::endless`. Ends what plays.
///
/// What is heard at `at` came through the sounds, their effects, the room or the delay,
/// and the master, one after the other. Each has its time to fall by 75 dB, or to forget what
/// it heard. The notes that were held so long before can have started much earlier, so it
/// starts with the first of them.
///
/// An effect that slept in a pause is as new when its section comes back. So where its past
/// is no silence, it starts early enough to sleep in the same pauses.
///
/// An effect that never forgets is as it is because of all that it played. That began with
/// its section.
fn Cue::start_for(
  self : Cue,
  at : Int64,
  until : Int64?,
) -> (Int64, Array[String]) {
  guard self.song is Some(song) else { abort("a cue from words has no song") }
  let { player, selection: { playback, score, .. }, compiled, .. } = self
  let rate = player.context.sample_rate.hz
  let most = key => song.range_of(key).map_or(0.0, range => range.1)
  // The sounds.
  let mut notes = 0.0
  // How long their voices can be in use, which plays on into their effects.
  let mut voices = 0.0
  for number, spec in playback.sounds() {
    guard song_has_pool(song, number) else { continue }
    let given = key => song.range_of(key)
    guard spec.tail(given) is Some(tail) else { return (0L, [spec.name]) }
    notes = notes.max(tail)
    voices = voices.max(spec.finishes_after(given).unwrap_or(@double.infinity))
  }
  // The effects, each with a room and a delay before it like the ones that all share.
  apply_mix(player.bus, score.info, score.tempo)
  let { written, .. } = playback.effects()
  let calls = @local.effects(compiled).written
  let mut effects = 0.0
  let endless = []
  let tails : Array[Double] = []
  // How long each can stay awake once nothing plays into it, and those whose past is no
  // silence.
  let alone : Array[Double] = []
  let restless = []
  for i, effect in written {
    let { patch, plays_into, section, hears_room, delay, .. } = effect
    let { values, effect: number, .. } = calls[i]
    let given = (key : @moondsp.PatchControl) => {
      for j, value in values {
        if key == @sound_bank.effect_input(j) {
          return Some((value.least, value.most))
        }
      }
      key.as_common().bind(key => song.range_of(key))
    }
    let after = plays_into.map_or(0.0, into => tails[into])
    let own = patch.forgets_after(given)
    let before = player.bus.sends_tail(room=hears_room, delay=delay is Some(_))
    tails.push(before + own.unwrap_or(0.0) + after)
    alone.push(
      if effect.sounds_by_itself {
        // It fades out, however loud it is.
        0.0
      } else {
        before + patch.finishes_after(given).unwrap_or(@double.infinity)
      },
    )
    if own is None {
      endless.push((section, number))
    } else if !patch.rests_in_silence(given) {
      restless.push(i)
    }
    effects = effects.max(tails[i])
  }
  // What they all go through.
  let mix = player.bus.tail(
    room=most(ReverbSend) > 0.0,
    delay=most(DelaySend) > 0.0,
  )
  let duck = if most(Duck) > 0.0 { player.scheduler.duck_tail() } else { 0.0 }
  let ringing = ((notes + effects + duck + mix) * rate).ceil().to_int64()
  let block = player.context.block_size.to_int64()
  let sleepers = if restless.is_empty() {
    []
  } else {
    let awake = seconds_awake(written, alone, voices)
    restless.map(i => {
      let samples = (seconds : Double) => (seconds * rate).ceil().to_int64()
      @scheduler.Sleeper::{
        section: written[i].section,
        awake: samples(awake[i]),
        // What it knows is as old as what is heard of it, and whether it sleeps is as
        // old as the time in which it falls asleep.
        forgets: samples((notes + effects).max(awake[i])),
      }
    })
  }
  let (from, section) = playback.start_for(
    playback.start_awake(
      (at - ringing).max(0L) / block * block,
      at~,
      until~,
      sleepers~,
    ),
    sections=endless.map(effect => effect.0)[:],
  )
  let names = @local.catalog(compiled).effects()
  let endless = [
    for effect in endless if section == Some(effect.0) => names[effect.1].name
  ]
  endless.sort()
  endless.dedup()
  (from, endless)
}

///|
/// Whether the score plays the sound with this number, the sampler first.
fn song_has_pool(song : @song.Song, number : Int32) -> Bool {
  let catalog = song.catalog()
  if number == 0 {
    catalog.samples().iter().any(sample => song.has_sound(sample.sound))
  } else {
    number <= catalog.instruments().length() &&
    song.has_sound(catalog.instruments()[number - 1].sound)
  }
}

///|
/// For how many seconds at most each of `effects` can stay awake once its section is over and
/// the notes of it too, whose voices are then in use for `voices`. `alone` is how long each
/// stays so once nothing plays into it.
fn seconds_awake(
  effects : ReadOnlyArray[@scheduler.PlayableEffect],
  alone : Array[Double],
  voices : Double,
) -> Array[Double] {
  let fed = FixedArray::make(effects.length(), voices)
  let awake = FixedArray::make(effects.length(), 0.0)
  // What plays into another one comes after it.
  for i in effects.length()>..0 {
    // A little to fade and to decide.
    awake[i] = fed[i] + alone[i] + 0.02
    if effects[i].plays_into is Some(into) {
      fed[into] = fed[into].max(awake[i])
    }
  }
  Array::from_fixed_array(awake)
}
