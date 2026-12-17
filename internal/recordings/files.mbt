///|
/// Decode the bytes of one recording without visiting the other waveforms.
pub fn file(name : String) -> Bytes? {
  recordings.get(name).map(entry => decode(entry.0))
}

///|
/// A full replacement bank for hosts which check every recording up front.
pub fn files() -> Map[String, Bytes] {
  let bank : Map[String, Bytes] = Map([])
  for name, entry in recordings {
    bank[name] = decode(entry.0)
  }
  bank
}

///|
/// The built-in recordings are mono. Reserve at least one frame per file,
/// rounded up at the destination rate, before any voices borrow the store.
pub fn capacity(hz : Double) -> Int32 {
  let mut frames = 0
  for _, entry in recordings {
    frames += (entry.1 * hz).ceil().max(1.0).to_int()
  }
  frames
}
