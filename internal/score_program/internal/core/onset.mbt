///|
/// The sound of note `i`, by `@palette.Sound::code`.
pub fn sound(query : ScoreQuery, i : Int32) -> Int32 {
  let { written_as, played_by, .. } = query.notes[i]
  played_by.unwrap_or(written_as).sound(query.image)
}

///|
pub fn pitch(query : ScoreQuery, i : Int32) -> Double {
  let { image, .. } = query
  let { written_as, tone, .. } = query.notes[i]
  if written_as.operation(image) is Chord {
    written_as.chord_pitch(image, tone)
  } else {
    written_as.pitch(image)
  }
}

///|
pub fn source_epoch(query : ScoreQuery) -> Int64 {
  query.image.source_epoch()
}

///|
pub fn source_atom(query : ScoreQuery, i : Int32) -> Int64 {
  query.notes[i].written_as.source_atom(query.image)
}

///|
pub fn source_frame(query : ScoreQuery, i : Int32) -> Int64 {
  match query.notes[i].frame {
    Some(frame) => frame.source_frame(query.image)
    None => 0L
  }
}

///|
pub fn source_start(query : ScoreQuery, i : Int32) -> Double {
  query.notes[i].source_start
}

///|
/// Zero-based part index in the song outline, or `-1` for a standalone pattern.
pub fn part_index(query : ScoreQuery) -> Int32 {
  query.part.unwrap_or(-1)
}

///|
/// One-based song repetition count, or `0` for a standalone pattern.
pub fn part_repetition(query : ScoreQuery) -> Int64 {
  if query.part is None {
    0L
  } else {
    query.lap + 1L
  }
}

///|
/// The effect that the note goes into.
pub fn effect_of(query : ScoreQuery, i : Int32) -> Int32? {
  effect_on_route(query.image, query.notes[i].route)
}

///|
/// The innermost effect on `route`. What stands there goes into it.
pub fn effect_on_route(image : ScoreImage, route : Route) -> Int32? {
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    if step.effect(image) is Some(effect) {
      return Some(effect)
    }
  }
  None
}

///|
/// Write the three serials of each reference that the note came through into `dest`, the
/// outermost first, and give how many there are.
pub fn copy_bindings(
  query : ScoreQuery,
  i : Int32,
  dest : FixedArray[Int64],
) -> Int32 {
  let { references, reference_count, .. } = query.notes[i]
  for j in 0..<reference_count {
    let reference = references[reference_count - j - 1]
    for k in 0..<3 {
      dest[j * 3 + k] = reference.reference_serial(query.image, k)
    }
  }
  reference_count
}

///|
/// Whether it sets `key`, for the notes of the instrument that has it.
fn Node::sets(self : Node, image : ScoreImage, key : @control.Control) -> Bool {
  let instrument = match key {
    OnsetParam(_, instrument~) | FollowParam(_, instrument~) => instrument
    _ => -1
  }
  self.key_for(image, instrument) is Some(set) && set == key.encode()
}

///|
/// The serial of the outermost signal that moves `key` for the note, or 0.
pub fn signal_serial(follower : Follower, key : @control.Control) -> Int64 {
  let { image, route, .. } = follower
  let mut serial = 0L
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    if step.effect(image) is Some(_) {
      if key.is_about_sound() {
        break
      }
      continue
    }
    let control = step.control(image)
    if control.sets(image, key) && control.has_provider(image) {
      let provider = control.provider(image)
      if provider.operation(image) is Signal && provider.has_source(image) {
        serial = provider.source_atom(image)
      }
    }
  }
  serial
}

///|
/// Whether note `i` starts in the window and not before it.
pub fn is_onset(query : ScoreQuery, i : Int32) -> Bool {
  let { starts, seen_from, .. } = query.notes[i]
  starts.is_at(seen_from)
}
