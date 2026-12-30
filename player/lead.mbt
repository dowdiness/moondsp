///|
/// Where a cue has to start so that a later part of it sounds as if it had been played
/// from the beginning.
pub struct Lead {
  /// A sample, a multiple of the block.
  from : Int64
  /// The effects or sounds that nothing says the end of, if it is earlier for them.
  endless : Array[String]
}

///|
/// Where to start for what is heard from the sample `at` on. `song` is what the cue was
/// compiled from, and `starts` are the samples at which its parts start. Ends what plays.
///
/// What is heard at `at` came through the sounds, their effects, the room or the delay,
/// and the master, one after the other. Each has its time to fall by 75 dB. The notes that
/// were held so long before can have started much earlier, so it starts with the first of
/// them.
///
/// An effect that never ends is as it is because of all that it played. That began with
/// its section.
pub fn Cue::lead(
  self : Cue,
  song : @song.Song,
  at : Int64,
  starts~ : ArrayView[Int64],
) -> Lead {
  let { player, selection: { playback, score, .. }, compiled, } = self
  let endless = []
  let rate = player.context.sample_rate.hz
  let most = key => song.range_of(key).map_or(0.0, range => range.1)
  // The sounds.
  let mut notes = 0.0
  for number, spec in playback.sounds() {
    guard song_has_pool(song, number) else { continue }
    match spec.patch.tail(key => song.range_of(key)) {
      Some(tail) => {
        let attack = spec.patch.bindings().default_value(Attack).unwrap_or(0.0)
        // A hold is counted from the start of its note, and can go on after it.
        let hold = if most(Hold) > 0.0 {
          most(Hold) + attack.max(most(Attack))
        } else {
          0.0
        }
        notes = notes.max(hold + tail)
      }
      None => return { from: 0L, endless: [spec.name], }
    }
  }
  // The effects.
  let { written, sections, } = playback.places()
  let calls = @local.places(compiled).written
  let names = @local.catalog(compiled).effects()
  let mut effects = 0.0
  let mut from = at
  let tails : Array[Double] = []
  for i, place in written {
    let { patch, into, section, .. } = place
    let values = calls[i].values
    let given = (key : @moondsp.PatchControl) => {
      for j, value in values {
        if key == @sound_bank.effect_input(j) {
          return Some((value.least, value.most))
        }
      }
      key.as_common().bind(key => song.range_of(key))
    }
    let after = if into < 0 { 0.0 } else { tails[into] }
    let own = patch.tail(given)
    tails.push(after + own.unwrap_or(0.0))
    if own is None || patch.moves() {
      let start = for part, its_section in sections; start = at {
        continue if its_section == section {
            start.min(if starts.is_empty() { 0L } else { starts[part] })
          } else {
            start
          }
      } nobreak {
        start
      }
      if start < at {
        let name = names[calls[i].effect].name
        if !endless.contains(name) {
          endless.push(name)
        }
      }
      from = from.min(start)
    }
    effects = effects.max(tails[i])
  }
  // What they all go through.
  apply_mix(player.bus, score.info, score.tempo)
  let mix = player.bus.tail(
    room=most(ReverbSend) > 0.0,
    delay=most(DelaySend) > 0.0,
  )
  let duck = if most(Duck) > 0.0 { player.scheduler.duck_tail() } else { 0.0 }
  let ringing = ((notes + effects + duck + mix) * rate).ceil().to_int64()
  if ringing < at {
    let held = playback.first_held(at - ringing)
    // It is not for the effects that it starts there.
    if held <= from {
      endless.clear()
    }
    from = from.min(held)
  } else {
    endless.clear()
    from = 0L
  }
  let block = player.context.block_size.to_int64()
  { from: from / block * block, endless, }
}

///|
/// Whether the score plays the sound with this number, the sampler first.
fn song_has_pool(song : @song.Song, number : Int32) -> Bool {
  let catalog = song.catalog()
  if number == 0 {
    catalog.samples().iter().any(sample => song.has_sound(sample.sound))
  } else {
    song.has_sound(catalog.instruments()[number - 1].sound)
  }
}
