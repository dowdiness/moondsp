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
/// What is in each entry of the store.
priv struct Shelf {
  load : (@palette.Sample) -> @moondsp.Pcm? raise
  entries : FixedArray[Held?]
}

///|
priv struct Held {
  sample : @palette.Sample
  /// `Player::rendered` when a cue that plays or is to play last had it. A note can wait
  /// until the next block, so nothing is given up before that.
  mut used_at : Int64
}

///|
/// The entries of a store for a player that loads its samples: enough for a cue and the
/// one that it replaces.
const ENTRIES : Int32 = 2 * @palette.SAMPLE_ENTRIES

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
  for i, held in self.entries {
    if held is Some(held) && held.sample.is_same_recording(sample) {
      return Some(i)
    }
  }
  None
}

///|
fn Shelf::use_at(self : Shelf, sample : @palette.Sample, now : Int64) -> Bool {
  guard self.find(sample) is Some(i) && self.entries[i] is Some(held) else {
    return false
  }
  held.used_at = now
  true
}

///|
fn Shelf::put(
  self : Shelf,
  store : @moondsp.SampleStore,
  sample : @palette.Sample,
  pcm : @moondsp.Pcm,
  now : Int64,
) -> Unit raise SampleError {
  let free = for id, held in self.entries {
    if held is None {
      break Some(id)
    }
  } nobreak {
    None
  }
  guard free is Some(id) else { raise Refused(sample, Limit(Entries)) }
  store.make_room(ScalarCount(pcm.values.length()))
  if store.register(
      id~,
      pcm.values,
      layout=pcm.layout,
      root_pitch=sample.sound.root,
    )
    is Some(error) {
    raise Refused(sample, error)
  }
  self.entries[id] = Some({ sample, used_at: now, })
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
  // Advancing even one block can change the voices admitted for replacement.
  let state = player.state()
  let now = player.rendered
  let tempo = player.tempo()
  if session is Selected(selection~, ..) {
    for sample in selection.samples {
      ignore(shelf.use_at(sample, now))
    }
  }
  let loaded = []
  for sample in self.samples() {
    if shelf.use_at(sample, now) {
      continue
    }
    let pcm = (shelf.load)(sample) catch {
      reason => raise LoadFailed(sample, reason)
    }
    guard physical_equal(player.session, session) &&
      player.state() == state &&
      player.rendered == now &&
      player.tempo() == tempo else {
      return None
    }
    guard pcm is Some(pcm) else { raise Missing(sample) }
    loaded.push((sample, pcm))
  }
  // From here on no code of the host runs.
  if !loaded.is_empty() {
    let store = player.context.samples
    for id, held in shelf.entries {
      if held is Some(held) && held.used_at != now {
        store.clear(id~)
        shelf.entries[id] = None
      }
    }
    player.reclaim_samples()
    for each in loaded {
      let (sample, pcm) = each
      if !shelf.use_at(sample, now) {
        shelf.put(store, sample, pcm, now)
      }
    }
  }
  let entries = FixedArray::make(slots, -1)
  for sample in self.samples() {
    entries[sample.sound.slot] = shelf.find(sample).unwrap()
  }
  Some(ReadOnlyArray::from_iter(entries.iter()))
}
