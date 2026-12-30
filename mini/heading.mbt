///|
/// A text that is read up to its score.
pub(all) struct Heading {
  /// What stands above the score.
  above : String
  /// The score. It is as long as the text, so that every position is the same in both.
  score : String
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
  /// What it is read with.
  given : @sound.Catalog
  /// As it was in the last text in which it had no mistake.
  last : Heading
}

///|
fn LiveHeading::LiveHeading(
  given : @sound.Catalog,
  read : ReadHeading,
) -> LiveHeading {
  { read, given, last: { above: "", score: "", catalog: given, }, }
}

///|
/// A text that is too long is not read.
fn LiveHeading::advance(
  self : LiveHeading,
  input : String,
) -> LiveHeading raise SourceProblem {
  check_length(input)
  let last = (self.read)(input, self.given)
  guard last.score.length() == input.length() else {
    abort(
      "the score has \{last.score.length()} characters, and the text \{input.length()}",
    )
  }
  { ..self, last, }
}
