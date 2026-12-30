///|
/// The sounds that every score has. They take 30 ms to make, which a page can do
/// without until a text has sounds of its own.
let bank : Lazy[@sound_bank.Sounds] = Lazy(() => @sounds.standard())

///|
/// Read what a score can name below the text `sounds`, on a page with these samples.
/// `on_read` gets it, unless the sounds cannot be read: then the draft of the whole text
/// has the reason and its place.
#export_name("catalog_below")
pub fn catalog_below(
  sounds : String,
  samples : @sound.Catalog,
  on_read : (@sound.Catalog) -> Unit,
) -> Unit {
  guard sounds != "" else { on_read(samples) }
  let { sounds, .. } = @draft.read(sounds, bank.force(), samples) catch {
    _ => return
  }
  on_read(sounds.catalog())
}
