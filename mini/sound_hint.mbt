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
  let sounds = [
    ..catalog
    .instruments()
    .filter(each => catalog.names(each.sound))
    .map(each => (each.sound.name(), each.description)),
    ..catalog
    .samples()
    .filter(each => catalog.names(each.sound))
    .map(each => (each.sound.name(), each.description)),
  ]
  let mut close = [
    for (sound, _) in sounds if sound.to_lower() == query => "'\{sound}'"
  ]
  if close.is_empty() {
    close = sounds.filter_map(each => {
      let (sound, description) = each
      if sound_words(sound).contains(query) {
        Some("'\{sound}'")
      } else if description is Some(description) &&
        sound_words(description).contains(query) {
        Some("'\{sound}' (\{description})")
      } else {
        None
      }
    })
  }
  if close.is_empty() {
    close = [
      for (sound, _) in sounds if is_sound_typo(query, sound) => "'\{sound}'"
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
fn NotationCursor::unknown_sound(
  self : NotationCursor,
  at : Int32,
  name : String,
  catalog : @sound.Catalog,
) -> SourceProblem {
  if catalog.effect(name) is Some(_) {
    return self.mistake(
      at,
      "a note cannot play '\{name}': it works on what stands before it, as in note(\"c4\").\{name}()",
    )
  }
  if catalog.missing_input(name) is Some(input) {
    return self.mistake(
      at,
      "a note cannot play '\{name}': its input '\{input}' has no value of its own, as in \{input} = 1",
    )
  }
  let message = "unknown sound name '\{name}'"
  UnknownSound(
    self.offset + at,
    match sound_hint(name, catalog) {
      Some(hint) => "\{message}; \{hint}"
      None => message
    },
  )
}
