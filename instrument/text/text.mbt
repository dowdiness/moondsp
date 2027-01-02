///|
/// Read `text` for a host that has `sounds` and the samples of `samples`. A sound of the
/// text cannot have the name of such a sample. The whole text has the length limit of a score.
pub fn read(
  text : String,
  sounds : @sound_bank.Sounds,
  samples : @palette.Catalog,
) -> @instrument.Document raise @mini.SourceProblem {
  @mini.check_length(text)
  @instrument.read(text, @sound_bank.with_samples_of(sounds, samples)) catch {
    Mistake(at, message) => raise Mistake(at, message)
  }
}

///|
/// Reads the sounds above a score for `@mini.Draft`. The catalog of that draft says which
/// samples there are.
pub fn heading(
  sounds : @sound_bank.Sounds,
) -> (String, @palette.Catalog) -> @mini.Heading raise @mini.SourceProblem {
  (text, samples) => {
    let { sounds, above, score, } = read(text, sounds, samples)
    { above, score, catalog: sounds.catalog(), }
  }
}
