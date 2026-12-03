///|
/// Which chord tone sounds lowest.
#derive(Eq, Debug)
pub(all) enum Bass {
  /// Any chord tone, so every inversion qualifies.
  AnyTone
  Root
  /// A chord tone, such as the third for a first inversion. A pitch class
  /// outside the chord raises `BassNotInChord`.
  Tone(PitchClass)
}

///|
/// How the tones above the bass are stacked.
#derive(Eq, Debug)
pub(all) enum Spacing {
  /// Every tone within the octave above the lowest one.
  Close
  /// A close voicing with its second-highest tone dropped an octave. On a
  /// triad this is the open voicing. It needs at least three tones.
  Drop2
}

///|
/// A request that names something outside MIDI or the chord, as opposed to
/// one that is valid but has no voicing.
#derive(Eq, Debug)
pub(all) suberror VoicingRequestError {
  /// `low` or `high` lies outside MIDI 0 to 127.
  PitchOutsideMidi(Int32)
  /// `low` is above `high`.
  InvertedRange(low~ : Int32, high~ : Int32)
  /// `max_tones` is below 1, so no voicing could sound.
  NoTonesAllowed(Int32)
  /// The requested bass is not a tone of the chord.
  BassNotInChord(PitchClass)
}

///|
/// Every voicing of the chord that sounds each of its tones once, is stacked
/// by `spacing`, fits from `low` to `high` and has the requested bass, ordered
/// from the lowest pitches up. Constraints that no voicing satisfies, such as
/// a range narrower than the chord, leave it empty.
///
/// Omission policy: with more tones than `max_tones`, only the perfect fifth
/// above the root is left out. A chord that would need more omissions, or
/// whose fifth is the requested bass, has no voicing.
pub fn Chord::voicings(
  self : Chord,
  low~ : Int32,
  high~ : Int32,
  bass~ : Bass = AnyTone,
  spacing~ : Spacing = Close,
  max_tones? : Int32,
) -> Array[Voicing] raise VoicingRequestError {
  for pitch in [low, high] {
    guard pitch >= 0 && pitch <= 127 else { raise PitchOutsideMidi(pitch) }
  }
  guard low <= high else { raise InvertedRange(low~, high~) }
  if max_tones is Some(limit) && limit < 1 {
    raise NoTonesAllowed(limit)
  }
  let all = self.pitch_classes()
  if bass is Tone(tone) && !all.contains(tone) {
    raise BassNotInChord(tone)
  }
  let fifth = self.root.transpose(7)
  let tones = match max_tones {
    Some(limit) if all.length() > limit => all.filter(tone => tone != fifth)
    _ => all
  }
  let found : Array[Voicing] = []
  if max_tones is Some(limit) && tones.length() > limit {
    return found
  }
  if spacing is Drop2 && tones.length() < 3 {
    return found
  }
  for lowest in tones {
    let offsets = tones.map(tone => {
      (tone.semitone() - lowest.semitone() + 12) % 12
    })
    offsets.sort()
    for base = lowest.semitone(); base <= 127; base = base + 12 {
      let pitches = offsets.map(offset => base + offset)
      if spacing is Drop2 {
        pitches[pitches.length() - 2] -= 12
        pitches.sort()
      }
      guard pitches[0] >= low && pitches[pitches.length() - 1] <= high else {
        continue
      }
      let sounding_bass = PitchClass(pitches[0])
      let bass_ok = match bass {
        AnyTone => true
        Root => sounding_bass == self.root
        Tone(tone) => sounding_bass == tone
      }
      if bass_ok {
        found.push({ pitches, })
      }
    }
  }
  found.sort_by((a, b) => compare_pitches(a.pitches, b.pitches))
  found
}

///|
fn compare_pitches(a : Array[Int32], b : Array[Int32]) -> Int32 {
  for i in 0..<a.length().min(b.length()) {
    if a[i] != b[i] {
      return a[i].compare(b[i])
    }
  }
  a.length().compare(b.length())
}

///|
const NO_PAIRING : Int32 = 2147483647

///|
/// What happens to one voice between two voicings, in MIDI pitches.
#derive(Eq, Debug)
pub(all) enum VoiceMove {
  Keep(Int32)
  /// From the first pitch to the second.
  Move(Int32, Int32)
  Add(Int32)
  Remove(Int32)
}

///|
/// How a voice-leading choice is priced. Every weight is explicit policy,
/// not a measure of musical quality.
#derive(Eq, Debug)
pub struct LeadingCost {
  /// Per semitone a moved voice travels.
  semitone : Int32
  /// Per voice that changes pitch: above 0, a voicing that keeps more
  /// common tones wins over one that spreads the same distance over more
  /// voices.
  moved_voice : Int32
  /// Per voice the target adds. At 0, a larger candidate is judged only by
  /// the voices that continue.
  added_voice : Int32
  /// Per voice the target removes. At 0, a smaller candidate is judged only
  /// by the voices that continue.
  removed_voice : Int32
}

///|
/// A `LeadingCost` weight below 0.
#derive(Eq, Debug)
pub(all) suberror NegativeCostWeight

///|
/// The default prices semitone displacement only.
pub fn LeadingCost::LeadingCost(
  semitone~ : Int32 = 1,
  moved_voice~ : Int32 = 0,
  added_voice~ : Int32 = 0,
  removed_voice~ : Int32 = 0,
) -> LeadingCost raise NegativeCostWeight {
  guard semitone >= 0 &&
    moved_voice >= 0 &&
    added_voice >= 0 &&
    removed_voice >= 0 else {
    raise NegativeCostWeight
  }
  { semitone, moved_voice, added_voice, removed_voice, }
}

///|
let semitones_only : LeadingCost = {
  semitone: 1,
  moved_voice: 0,
  added_voice: 0,
  removed_voice: 0,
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
  cost : Int32
}

///|
/// The cheapest plan to `target`. As many voices as possible continue, so
/// only the larger voicing's surplus is added or removed. Common tones are
/// kept; the other continuing voices pair in pitch order with the least total
/// displacement. On equal displacement the higher voice is the one added or
/// removed. Every plan that continues as many voices adds and removes the
/// same number, so this plan is the cheapest of them under every
/// `LeadingCost`.
pub fn Voicing::transition_to(
  self : Voicing,
  target : Voicing,
  cost~ : LeadingCost = semitones_only,
) -> Transition {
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
          best[i - 1][j - 1] + (sources[i - 1] - targets[j - 1]).abs(),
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
  let paired : Map[Int32, Int32] = Map([])
  let added : Array[Int32] = []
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
  let mut moved = 0
  let mut removed = 0
  for pitch in self.pitches {
    if target.pitches.contains(pitch) {
      moves.push(Keep(pitch))
    } else if paired.get(pitch) is Some(to) {
      moves.push(Move(pitch, to))
      moved += 1
    } else {
      moves.push(Remove(pitch))
      removed += 1
    }
  }
  added.rev_in_place()
  for pitch in added {
    moves.push(Add(pitch))
  }
  let displacement = best[m][n]
  {
    target,
    moves,
    displacement,
    cost: cost.semitone * displacement +
    cost.moved_voice * moved +
    cost.added_voice * added.length() +
    cost.removed_voice * removed,
  }
}

///|
/// The cheapest transition to one of `candidates`, or `None` when there are
/// none. Equal costs go to the smaller displacement, then to the earlier
/// candidate.
pub fn Voicing::lead_to(
  self : Voicing,
  candidates : Array[Voicing],
  cost~ : LeadingCost = semitones_only,
) -> Transition? {
  let mut chosen : Transition? = None
  for candidate in candidates {
    let transition = self.transition_to(candidate, cost~)
    match chosen {
      Some(best) if best.cost < transition.cost ||
        (
          best.cost == transition.cost &&
          best.displacement <= transition.displacement
        ) => ()
      _ => chosen = Some(transition)
    }
  }
  chosen
}
