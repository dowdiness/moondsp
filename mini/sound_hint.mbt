///|
/// Names listed before the rest are counted.
const HINT_NAMES : Int32 = 4

///|
/// A sound that could stand where the unknown name is written.
priv struct SoundCandidate {
  name : String
  /// `None` for a sound the host added, whose stock text says nothing.
  description : String?
}

///|
fn drum_and_sample_candidates(
  catalog : @sound.Catalog,
) -> Array[SoundCandidate] {
  let drums = @sound.Drum::all().map(drum => SoundCandidate::{
    name: drum.name(),
    description: Some(drum.description()),
  })
  drums + sample_candidates(catalog)
}

///|
fn instrument_and_sample_candidates(
  catalog : @sound.Catalog,
) -> Array[SoundCandidate] {
  let built_in = @sound.Catalog::standard()
  let instruments = [
    for instrument in catalog.instruments() => {
      SoundCandidate::{
        name: instrument.name(),
        description: built_in
        .instrument(instrument.name())
        .map(instrument => instrument.description()),
      }
    }
  ]
  instruments + sample_candidates(catalog)
}

///|
fn sample_candidates(catalog : @sound.Catalog) -> Array[SoundCandidate] {
  let built_in = @sound.Catalog::standard()
  [
    for sample in catalog.samples() => {
      SoundCandidate::{
        name: sample.name(),
        description: built_in
        .sample(sample.name())
        .map(sample => sample.description()),
      }
    }
  ]
}

///|
/// `piano_c2` gives `piano` and `c2`. A hyphenated word is also given whole,
/// so `closed hi-hat` answers to `hat` and to `hihat`.
fn sound_words(text : String) -> Array[String] {
  let words = []
  for token in text.to_lower().split(" ") {
    let parts = token
      .split("_")
      .flat_map(part => part.split("-"))
      .map(part => part.trim(chars=",").to_owned())
      .filter(part => !part.is_empty())
      .collect()
    words.append(parts)
    if token.contains("-") {
      words.push(parts.join(""))
    }
  }
  words
}

///|
/// The sounds an unknown `name` could mean, as `did you mean ...?`. The same
/// name in another case settles it. A word of
/// a name or description counts first, and a single typo only when no word
/// does. `None` when nothing is close.
fn sound_hint(name : String, candidates : Array[SoundCandidate]) -> String? {
  let query = name.to_lower()
  let same = candidates
    .iter()
    .filter(candidate => candidate.name.to_lower() == query)
    .map(candidate => "'\{candidate.name}'")
    .collect()
  guard same.is_empty() else { return Some("did you mean \{or_list(same)}?") }
  let named = []
  for candidate in candidates {
    if sound_words(candidate.name).contains(query) {
      named.push("'\{candidate.name}'")
    } else if candidate.description is Some(description) &&
      sound_words(description).contains(query) {
      named.push("'\{candidate.name}' (\{description})")
    }
  }
  let close = if named.is_empty() {
    [
      for candidate in candidates if is_sound_typo(query, candidate.name) => {
        "'\{candidate.name}'"
      }
    ]
  } else {
    named
  }
  guard !close.is_empty() else { return None }
  let listed = if close.length() > HINT_NAMES {
    [..close[:HINT_NAMES], "\{close.length() - HINT_NAMES} more"]
  } else {
    close
  }
  Some("did you mean \{or_list(listed)}?")
}

///|
/// Two-letter names are all one typo apart from each other, so a typo is only
/// looked for in longer ones.
fn is_sound_typo(query : String, name : String) -> Bool {
  let name = name.to_lower()
  (query.length() >= 3 && name.length() >= 3 && one_typo_apart(query, name)) ||
  sound_words(name).any(word => {
    query.length() >= 4 && word.length() >= 4 && one_typo_apart(query, word)
  })
}

///|
fn unknown_sound(name : String, catalog : @sound.Catalog) -> String {
  let message = "unknown drum or sample name '\{name}'"
  if catalog.instrument(name) is Some(_) {
    return "\{message}; '\{name}' is an instrument, so write note(\"...\").s(\"\{name}\")"
  }
  match sound_hint(name, drum_and_sample_candidates(catalog)) {
    Some(hint) => "\{message}; \{hint}"
    None => message
  }
}

///|
fn unknown_voice(name : String, catalog : @sound.Catalog) -> String {
  let message = "unknown instrument or sample name '\{name}'"
  if @sound.Drum::parse(name) is Some(_) {
    return "\{message}; '\{name}' is a drum, so write s(\"\{name}\")"
  }
  match sound_hint(name, instrument_and_sample_candidates(catalog)) {
    Some(hint) => "\{message}; \{hint}"
    None => message
  }
}
