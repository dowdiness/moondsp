///|
#valtype
#derive(Eq, Debug)
pub struct PitchRange {
  low : @pitch.MidiNote
  high : @pitch.MidiNote
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidPitchRange

///|
pub fn PitchRange::PitchRange(
  low : @pitch.MidiNote,
  high : @pitch.MidiNote,
) -> PitchRange raise InvalidPitchRange {
  guard low <= high else { raise InvalidPitchRange }
  { low, high, }
}

///|
/// How the tones above the bass are stacked.
#derive(Eq, Debug)
pub(all) enum Spacing {
  /// Every tone within the octave above the lowest one.
  Close
  /// A close voicing with its second-highest tone dropped an octave. On a
  /// triad this is the open voicing. It needs at least three sounding tones.
  Drop2
}

///|
/// A `bass`, `omit` or `spacing` that cannot describe a voicing of the chord.
#derive(Eq, Debug)
pub(all) suberror VoicingRequestError {
  /// The requested bass is not a tone of the chord.
  BassNotAChordTone(PitchClass)
  /// The omitted pitch class is not a tone of the chord.
  OmitNotAChordTone(PitchClass)
  /// The tone is both the requested bass and the omitted tone.
  BassOmitted(PitchClass)
  /// `Drop2` with fewer than three sounding tones, which have no
  /// second-highest tone above the bass to drop.
  TooFewTonesForDrop2
}

///|
/// Every voicing of the chord that sounds each of its tones once, except
/// `omit`, is stacked by `spacing`, lies in `range` and has `bass` lowest
/// when given, ordered from the lowest pitches up. A range too narrow for
/// the chord leaves it empty.
pub fn Chord::voicings(
  self : Chord,
  range : PitchRange,
  bass? : PitchClass,
  omit? : PitchClass,
  spacing~ : Spacing = Close,
) -> Array[Voicing] raise VoicingRequestError {
  let chord_tones = self.pitch_set()
  let effective_bass = match bass {
    Some(_) => bass
    None => self.bass
  }
  if effective_bass is Some(tone) && !chord_tones.contains(tone) {
    raise BassNotAChordTone(tone)
  }
  if omit is Some(tone) && !chord_tones.contains(tone) {
    raise OmitNotAChordTone(tone)
  }
  if effective_bass is Some(tone) && omit == effective_bass {
    raise BassOmitted(tone)
  }
  let tones = match omit {
    Some(tone) => chord_tones.remove(tone)
    None => chord_tones
  }
  if spacing is Drop2 && tones.count() < 3 {
    raise TooFewTonesForDrop2
  }
  let found : Array[Voicing] = []
  let tone_list = tones.to_array()
  for lowest in tone_list {
    let offsets = tone_list.map(tone => lowest.distance_up(tone).semitones())
    offsets.sort()
    for base = lowest.semitone(); base <= 127; base = base + 12 {
      let pitches = offsets.map(offset => base + offset)
      if spacing is Drop2 {
        pitches[pitches.length() - 2] -= 12
        pitches.sort()
      }
      guard pitches[0] >= range.low.number() &&
        pitches[pitches.length() - 1] <= range.high.number() else {
        continue
      }
      guard effective_bass is None ||
        effective_bass == Some(PitchClass(pitches[0])) else {
        continue
      }
      found.push({ pitches: pitches.map(@pitch.MidiNote::assume_valid), })
    }
  }
  // Every voicing has as many pitches, so this is lowest pitches first.
  found.sort_by((a, b) => a.pitches.compare(b.pitches))
  found
}

///|
const NO_PAIRING : Int32 = 2147483647

///|
/// What happens to one voice between two voicings.
#derive(Eq, Debug)
pub(all) enum VoiceMove {
  Keep(@pitch.MidiNote)
  /// From the first pitch to the second.
  Move(@pitch.MidiNote, @pitch.MidiNote)
  Add(@pitch.MidiNote)
  Remove(@pitch.MidiNote)
}

///|
/// A plan from one voicing to `target`. Timing, glides and note lifecycle
/// are the player's concern.
#derive(Eq, Debug)
pub struct Transition {
  target : Voicing
  /// Each source voice from the lowest up, as `Keep`, `Move` or `Remove`,
  /// then each `Add` from the lowest up.
  moves : Array[VoiceMove]
  /// Total semitones the moved voices travel.
  displacement : Int32
}

///|
/// The cheapest plan to `target`. As many voices as possible continue, so
/// only the larger voicing's surplus is added or removed. Common tones are
/// kept; the other continuing voices pair in pitch order with the least total
/// displacement. On equal displacement the higher voice is the one added or
/// removed.
pub fn Voicing::transition_to(self : Voicing, target : Voicing) -> Transition {
  let sources = self.pitches.filter(pitch => !target.pitches.contains(pitch))
  let targets = target.pitches.filter(pitch => !self.pitches.contains(pitch))
  let m = sources.length()
  let n = targets.length()
  // best[i][j]: least displacement pairing the first i sources with the first
  // j targets, where only the longer side may skip a voice.
  let best = Array::makei(m + 1, _ => Array::make(n + 1, NO_PAIRING))
  best[0][0] = 0
  for i in 0..<=m {
    for j in 0..<=n {
      if i > 0 && j > 0 && best[i - 1][j - 1] != NO_PAIRING {
        best[i][j] = best[i][j].min(
          best[i - 1][j - 1] +
          sources[i - 1].interval_to(targets[j - 1]).abs().semitones(),
        )
      }
      if m > n && i > 0 && best[i - 1][j] != NO_PAIRING {
        best[i][j] = best[i][j].min(best[i - 1][j])
      }
      if n > m && j > 0 && best[i][j - 1] != NO_PAIRING {
        best[i][j] = best[i][j].min(best[i][j - 1])
      }
    }
  }
  // Walk back from the highest voices, skipping before pairing on a tie.
  let paired : Map[@pitch.MidiNote, @pitch.MidiNote] = Map([])
  let added : Array[@pitch.MidiNote] = []
  let mut i = m
  let mut j = n
  while i > 0 || j > 0 {
    if m > n && i > 0 && best[i - 1][j] == best[i][j] {
      i -= 1
    } else if n > m && j > 0 && best[i][j - 1] == best[i][j] {
      added.push(targets[j - 1])
      j -= 1
    } else {
      paired[sources[i - 1]] = targets[j - 1]
      i -= 1
      j -= 1
    }
  }
  let moves : Array[VoiceMove] = []
  for pitch in self.pitches {
    if target.pitches.contains(pitch) {
      moves.push(Keep(pitch))
    } else if paired.get(pitch) is Some(to) {
      moves.push(Move(pitch, to))
    } else {
      moves.push(Remove(pitch))
    }
  }
  added.rev_in_place()
  for pitch in added {
    moves.push(Add(pitch))
  }
  { target, moves, displacement: best[m][n], }
}

///|
/// The transition to the candidate `cost` ranks lowest, or `None` when there
/// are none. `cost` is the caller's policy, not a measure of musical quality;
/// by default it is the displacement. Equal costs go to the smaller
/// displacement, then to the earlier candidate.
pub fn Voicing::lead_to(
  self : Voicing,
  candidates : Array[Voicing],
  cost~ : (Transition) -> Int32 = transition => transition.displacement,
) -> Transition? {
  let mut chosen : (Transition, Int32)? = None
  for candidate in candidates {
    let transition = self.transition_to(candidate)
    let price = cost(transition)
    match chosen {
      Some((best, best_price)) if best_price < price ||
        (best_price == price && best.displacement <= transition.displacement) =>
        ()
      _ => chosen = Some((transition, price))
    }
  }
  chosen.map(pair => pair.0)
}
