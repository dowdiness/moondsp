///|
/// What a host has read above a score.
pub(all) struct Heading {
  /// Where the score starts.
  score_at : Int32
  /// What the score can name.
  catalog : @sound.Catalog
}

///|
/// Reads what stands above the score in a text. The names of the catalog are there
/// without it.
type ReadHeading = (String, @sound.Catalog) -> Heading raise SourceProblem

///|
/// The heading of a text that is edited.
priv struct LiveHeading {
  read : ReadHeading
  /// What it was read with.
  given : @sound.Catalog
  /// Its text. All but `score_at` is as it was when it had no mistake.
  text : String
  catalog : @sound.Catalog
  score_at : Int32
}

///|
fn LiveHeading::LiveHeading(
  given : @sound.Catalog,
  read : ReadHeading,
) -> LiveHeading {
  { read, given, text: "", catalog: given, score_at: 0, }
}

///|
/// The heading of `input`, which `edits` have made from the text before. While it has
/// a mistake, which comes with it, the score is still read with what the heading was.
fn LiveHeading::advance(
  self : LiveHeading,
  input : String,
  edits : Array[TextEdit],
  given : @sound.Catalog,
) -> (LiveHeading, SourceProblem?) {
  let unread = { ..self, given, score_at: moved(self.score_at, edits), }
  // The score refuses a text that is too long, with this in it.
  guard input.length() <= MAX_SOURCE_LENGTH else { return (unread, None) }
  let { read, .. } = self
  try read(input, given) catch {
    problem => (unread, Some(problem))
  } noraise {
    { score_at, catalog, } => {
      let text = input[:score_at].to_owned()
      ({ read, given, text, catalog, score_at, }, None)
    }
  }
}

///|
/// The text as the score sees it: every place is the same, and nothing is above it.
fn LiveHeading::score_in(self : LiveHeading, input : String) -> String {
  " ".repeat(self.score_at) + input[self.score_at:].to_owned()
}

///|
/// Where the place `at` between two letters is after `edits`. What is written there
/// comes after it.
fn moved(at : Int32, edits : Array[TextEdit]) -> Int32 {
  let mut delta = 0
  for edit in edits {
    if edit.to <= at && edit.from < at {
      delta += edit.inserted.length() - (edit.to - edit.from)
    } else if edit.from < at {
      return edit.from + delta + edit.inserted.length()
    }
  }
  at + delta
}
