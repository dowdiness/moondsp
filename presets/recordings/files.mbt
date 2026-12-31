///|
/// Decode the bytes of one recording without visiting the other waveforms.
pub fn file(name : String) -> Bytes? {
  recordings.get(name).map(decode)
}

///|
/// A full replacement bank for hosts which check every recording up front.
pub fn files() -> Map[String, Bytes] {
  let bank : Map[String, Bytes] = Map([])
  for name, text in recordings {
    bank[name] = decode(text)
  }
  bank
}
