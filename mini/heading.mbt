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
  /// What it is read with.
  given : @sound.Catalog
  /// Its text and the names that a score has below it, when it had no mistake.
  text : String
  catalog : @sound.Catalog
}

///|
fn LiveHeading::LiveHeading(
  given : @sound.Catalog,
  read : ReadHeading,
) -> LiveHeading {
  { read, given, text: "", catalog: given, }
}

///|
fn LiveHeading::advance(
  self : LiveHeading,
  input : String,
) -> LiveHeading raise SourceProblem {
  // Nobody reads a text that is too long. As a score, it is refused.
  guard input.length() <= MAX_SOURCE_LENGTH else { return self }
  let { read, given, .. } = self
  let { score_at, catalog, } = read(input, given)
  { read, given, catalog, text: input[:score_at].to_owned(), }
}

///|
/// The text as the score sees it: every place is the same, and nothing is above it.
fn LiveHeading::score_in(self : LiveHeading, input : String) -> String {
  guard input.length() <= MAX_SOURCE_LENGTH else { return input }
  let score_at = self.text.length()
  " ".repeat(score_at) + input[score_at:].to_owned()
}
