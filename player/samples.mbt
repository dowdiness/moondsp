///|
/// Where the waveforms in a player's store come from.
pub(all) enum SampleSupply {
  /// The player asks for what a cue plays when the cue starts or replaces another, and
  /// keeps it in its store, which nobody else writes to. `None` is a sample without a
  /// waveform, which no score can start with. Never called on the audio thread.
  Loaded((@palette.Sample) -> @moondsp.Pcm? raise)
  /// The host writes each sample of its catalog to the entry with the number of its slot,
  /// also while the score plays. Until then its notes are silent.
  Host(&@palette.CatalogReader)
}

///|
priv enum Samples {
  Own(Shelf)
  Host(&@palette.CatalogReader)
}

///|
priv struct Shelf {
  load : (@palette.Sample) -> @moondsp.Pcm? raise
  /// What is in each entry of the store.
  entries : FixedArray[@palette.Sample?]
}

///|
/// The entries of a store for a player that loads its samples: enough for a cue, the one
/// that it replaces, and the one that was heard last.
const ENTRIES : Int32 = 3 * @palette.SAMPLE_ENTRIES

///|
/// An empty store for a player that loads its samples. It grows with them.
pub fn sample_store() -> @moondsp.SampleStore {
  @moondsp.SampleStore(
    max_entries=ENTRIES,
    max_frames=FrameCount(@int.MAX_VALUE),
    capacity=ScalarCount(0),
  ) catch {
    _ => abort("a store without memory is valid")
  }
}

///|
/// The place of the sample, whatever its number is in the catalog of a score.
fn Shelf::find(self : Shelf, sample : @palette.Sample) -> Int32? {
  for id, held in self.entries {
    if held is Some(held) && held.is_same_recording(sample) {
      return Some(id)
    }
  }
  None
}

///|
/// Put the waveforms in the store, in place of what is not in `kept`. If there are not
/// enough entries, everything stays as it is.
fn Player::shelve(
  self : Player,
  shelf : Shelf,
  loaded : Array[(@palette.Sample, @moondsp.Pcm)],
  kept~ : Array[@palette.Sample],
) -> Unit raise SampleError {
  let store = self.context.samples
  let free = [
    for id, held in shelf.entries if !(held is Some(held) &&
    kept.any(sample => sample.is_same_recording(held))) => id
  ]
  guard loaded.get(free.length()) is None else {
    raise Refused(loaded[free.length()].0, Limit(Entries))
  }
  for id in free {
    store.clear(id~)
    shelf.entries[id] = None
  }
  self.reclaim_samples()
  for i, each in loaded {
    let (sample, { values, layout, }) = each
    store.make_room(ScalarCount(values.length()))
    if store.register(id=free[i], values, layout~, root_pitch=sample.sound.root)
      is Some(error) {
      raise Refused(sample, error)
    }
    shelf.entries[free[i]] = Some(sample)
  }
}

///|
/// Have what this cue plays in the store. Gives the entry of each sample of its catalog,
/// or `None` if the loader selected another cue or changed the transport: the newer action
/// takes precedence.
fn Cue::load_samples(self : Cue) -> ReadOnlyArray[Int32]? raise SampleError {
  let { player, compiled, .. } = self
  let slots = @local.catalog(compiled).samples().length()
  guard player.samples is Own(shelf) else {
    return Some(ReadOnlyArray::makei(slots, slot => slot))
  }
  let session = player.session
  let state = player.state()
  let tempo = player.tempo()
  // Advancing even one block can change the voices admitted for replacement.
  let position = player.scheduler.sample_counter()
  let loaded = []
  for sample in self.samples() {
    if shelf.find(sample) is Some(_) {
      continue
    }
    let answer : Result[@moondsp.Pcm, SampleError] = try
      (shelf.load)(sample)
    catch {
      reason => Err(LoadFailed(sample, reason))
    } noraise {
      Some(pcm) =>
        match player.context.samples.check(pcm.values, layout=pcm.layout) {
          None => Ok(pcm)
          Some(error) => Err(Refused(sample, error))
        }
      None => Err(Missing(sample))
    }
    guard physical_equal(player.session, session) &&
      player.state() == state &&
      player.tempo() == tempo &&
      player.scheduler.sample_counter() == position else {
      return None
    }
    match answer {
      Ok(pcm) => loaded.push((sample, pcm))
      Err(error) => raise error
    }
  }
  // From here on no code of the host runs.
  if !loaded.is_empty() {
    let kept = [..player.heard, ..self.samples()]
    if session is Selected(selection~, ..) {
      kept.append(selection.samples)
    }
    player.shelve(shelf, loaded, kept~)
  }
  let entries = FixedArray::make(slots, -1)
  for sample in self.samples() {
    entries[sample.sound.slot] = shelf.find(sample).unwrap()
  }
  Some(ReadOnlyArray::from_iter(entries.iter()))
}
