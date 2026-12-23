///|
/// Names listed before the rest are counted.
const HINT_NAMES : Int32 = 4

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
/// The sounds an unknown `name` could mean, as `did you mean ...?`, by the
/// first rule that finds any: the same name in another case, a word of a name
/// or description, a single typo. `None` when nothing is close.
fn sound_hint(name : String, catalog : @sound.Catalog) -> String? {
  let query = name.to_lower()
  let mut close = [
    for sound in catalog.sounds() if sound.name().to_lower() == query => {
      "'\{sound.name()}'"
    }
  ]
  if close.is_empty() {
    close = catalog
      .sounds()
      .filter_map(sound => {
        if sound_words(sound.name()).contains(query) {
          Some("'\{sound.name()}'")
        } else if sound.description() is Some(description) &&
          sound_words(description).contains(query) {
          Some("'\{sound.name()}' (\{description})")
        } else {
          None
        }
      })
      .collect()
  }
  if close.is_empty() {
    close = [
      for sound in catalog.sounds() if is_sound_typo(query, sound.name()) => {
        "'\{sound.name()}'"
      }
    ]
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
  let message = "unknown sound name '\{name}'"
  match sound_hint(name, catalog) {
    Some(hint) => "\{message}; \{hint}"
    None => message
  }
}
