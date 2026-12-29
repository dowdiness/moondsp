///|
/// Names listed before the rest are counted, or are too many to mean one.
const HINT_NAMES : Int32 = 4

///|
/// The words of a name or a description, in lower case: runs of letters and
/// digits, where a capital after a small letter starts another. `hi-hat` gives
/// `hi` and `hat`, and also `hihat`.
fn words_of(text : String) -> Array[String] {
  let words = []
  for token in text.split(" ") {
    let parts = []
    let part = StringBuilder()
    let end = () => {
      if !part.is_empty() {
        parts.push(part.to_string())
        part.reset()
      }
    }
    let mut after_small = false
    for ch in token {
      if ch.is_ascii_uppercase() && after_small {
        end()
      }
      after_small = ch.is_ascii_lowercase()
      if ch.is_ascii_alphabetic() || ch.is_ascii_digit() {
        part.write_char(ch.to_ascii_lowercase())
      } else {
        end()
      }
    }
    end()
    words.append(parts)
    if token.contains("-") {
      words.push(parts.join(""))
    }
  }
  words
}

///|
/// Whether two words are one but for a last `s`, as `start` and `starts`. That of
/// `bass` is its own.
fn is_same_word(a : String, b : String) -> Bool {
  let stem = (word : String) => {
    if word.length() > 3 && word is [.. rest, 's'] && !rest.has_suffix("s") {
      rest
    } else {
      word[:]
    }
  }
  stem(a) == stem(b)
}

///|
/// One typo apart, with the first letter right. Names of two letters are all one
/// typo apart from each other.
fn is_typo(query : String, name : String) -> Bool {
  query.length() >= 3 &&
  name.length() >= 3 &&
  query[0] == name[0] &&
  one_typo_apart(query, name)
}

///|
/// Whether a word of the text is this one. Shorter words than three letters are
/// in every text and mean nothing alone.
fn has_word(text : String, query : String) -> Bool {
  query.length() >= 3 && words_of(text).any(word => is_same_word(word, query))
}

///|
/// Those of `items`, by name and description, that an unknown `name` could mean,
/// by the first rule that finds any: the same name in another case, a word of a
/// name or a description, a typo of a name or of a longer word in one.
fn[T] near(
  name : String,
  items : Array[T],
  text : (T) -> (String, String),
) -> Array[T] {
  let query = name.to_lower()
  let rules : Array[(String, String) -> Bool] = [
    (name, _) => name.to_lower() == query,
    (name, description) => has_word(name, query) || has_word(description, query),
    (name, _) => {
      is_typo(query, name.to_lower()) ||
      words_of(name).any(word => {
        query.length() >= 4 && word.length() >= 4 && is_typo(query, word)
      })
    },
  ]
  for rule in rules {
    let found = items.filter(item => {
      let (name, description) = text(item)
      rule(name, description)
    })
    if !found.is_empty() {
      return found
    }
  }
  []
}
