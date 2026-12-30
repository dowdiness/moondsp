///|
/// A text that is read up to its score.
pub(all) struct Heading {
  /// What stands above the score.
  above : String
  /// The score. It is as long as the text, so that every position is the same in both.
  score : String
  /// What the score can name.
  catalog : @palette.Catalog
}

///|
/// Reads what stands above the score in a text. The names of the catalog are there
/// without it.
type ReadHeading = (String, @palette.Catalog) -> Heading raise SourceProblem

///|
/// The heading of a text that is edited.
priv struct LiveHeading {
  reader : ReadHeading
  /// What it is read with.
  given : @palette.Catalog
  /// What stood above the score in the last text in which that had no mistake.
  above : String
}

///|
fn LiveHeading::LiveHeading(
  given : @palette.Catalog,
  reader : ReadHeading,
) -> LiveHeading {
  { reader, given, above: "", }
}

///|
/// A text that is too long is not read.
fn LiveHeading::read(
  self : LiveHeading,
  input : String,
) -> Heading raise SourceProblem {
  check_length(input)
  let heading = (self.reader)(input, self.given)
  let length = heading.score.length()
  guard length == input.length() else {
    abort("the score has \{length} characters, and the text \{input.length()}")
  }
  heading
}
