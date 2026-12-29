///|
/// The sounds an unknown `name` could mean, as `did you mean ...?`. `None` when
/// nothing is close.
fn sound_hint(name : String, catalog : @palette.Catalog) -> String? {
  let sounds = [
    ..catalog
    .instruments()
    .filter(each => catalog.names(each.sound))
    .map(each => (each.sound.name(), each.description.unwrap_or(""))),
    ..catalog
    .samples()
    .filter(each => catalog.names(each.sound))
    .map(each => (each.sound.name(), each.description.unwrap_or(""))),
  ]
  let close = near(name, sounds, each => each)
  guard !close.is_empty() else { return None }
  let query = name.to_lower()
  let close = close.map(each => {
    let (sound, description) = each
    if has_word(description, query) && !has_word(sound, query) {
      "'\{sound}' (\{description})"
    } else {
      "'\{sound}'"
    }
  })
  let listed = if close.length() > HINT_NAMES {
    [..close[:HINT_NAMES], "\{close.length() - HINT_NAMES} more"]
  } else {
    close
  }
  Some("did you mean \{or_list(listed)}?")
}

///|
fn NotationCursor::unknown_sound(
  self : NotationCursor,
  at : Int32,
  name : String,
  catalog : @palette.Catalog,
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
  Answered(
    self.offset + at,
    match sound_hint(name, catalog) {
      Some(hint) => "\{message}; \{hint}"
      None => message
    },
    AmongSounds(catalog),
  )
}
