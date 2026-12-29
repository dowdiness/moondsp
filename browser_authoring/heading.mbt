///|
/// The sounds that every score has. They take 30 ms to make, which a page can do
/// without until a text has sounds of its own.
let bank : Lazy[@sound_bank.Sounds] = Lazy(() => @sounds.standard())

///|
/// Read the sounds that are written above a score, for a page with these samples.
fn read_heading(
  text : String,
  samples : @sound.Catalog,
) -> @mini.Heading raise @mini.SourceProblem {
  let sounds = @sound_bank.with_samples_of(bank.force(), samples)
  let { sounds, score_at, .. } = @instrument.read(text, sounds) catch {
    Mistake(at, message) => raise Mistake(at, message)
  }
  { score_at, catalog: sounds.catalog(), }
}

///|
/// What a score can name below `sounds`, on a page with these samples. Sounds that
/// cannot be read, as one with the name of a sample that is new, add nothing.
#export_name("catalog_below")
pub fn catalog_below(
  sounds : String,
  samples : @sound.Catalog,
) -> @sound.Catalog {
  guard sounds != "" else { return samples }
  read_heading(sounds, samples).catalog catch {
    _ => samples
  }
}
