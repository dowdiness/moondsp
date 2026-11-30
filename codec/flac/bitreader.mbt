// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// MSB-first bit reader: FLAC reads the most significant bit first, bit 7 of
// each byte before bit 0, and earlier bytes before later ones.
//
// Reading past the end does not panic: it sets `truncated` and returns 0,
// and callers turn that into an error with `check` at field boundaries.

///|
/// MSB-first bit reader.
priv struct BitReader {
  data : Bytes
  mut pos : Int32 // current bit position, from 0
  mut truncated : Bool // whether a read went past the end
}

///|
/// A reader over `data`, starting at bit 0.
fn BitReader::BitReader(data : Bytes) -> BitReader {
  { data, pos: 0, truncated: false, }
}

///|
/// Total bit count.
fn BitReader::total_bits(self : BitReader) -> Int32 {
  self.data.length() * 8
}

///|
/// Moves to bit position `pos`. A position out of range counts as a failed
/// read, not a panic.
fn BitReader::seek(self : BitReader, pos : Int32) -> Unit {
  if pos < 0 || pos > self.total_bits() {
    self.truncated = true
    self.pos = if pos < 0 { 0 } else { self.total_bits() }
    return
  }
  self.pos = pos
}

///|
/// Reads one bit (MSB first). Past the end it returns 0 and sets `truncated`.
fn BitReader::read_bit(self : BitReader) -> Int32 {
  let byte_index = self.pos >> 3
  if byte_index >= self.data.length() {
    self.truncated = true
    return 0
  }
  let shift = 7 - (self.pos & 7)
  self.pos += 1
  (self.data.unsafe_get(byte_index).to_int() >> shift) & 1
}

///|
/// Reads `n` bits (`0 <= n <= 40`) as an unsigned Int64.
/// Accumulating in Int64 keeps shifts past 31 bits from overflowing Int.
fn BitReader::read_bits64(self : BitReader, n : Int32) -> Int64 {
  guard! n >= 0 && n <= 40
  let mut acc = 0L
  for _ in 0..<n {
    acc = acc * 2 + self.read_bit().to_int64()
  }
  acc
}

///|
/// Reads `n` bits and sign-extends them to Int64 (a subframe is up to 33 bits
/// wide: a side channel at 32 bps).
fn BitReader::read_sample64(self : BitReader, n : Int32) -> Int64 {
  if n <= 0 {
    if n < 0 {
      self.truncated = true
    }
    return 0L
  }
  if n >= 64 {
    self.truncated = true
    return 0L
  }
  let v = self.read_bits64(n)
  let limit = (1).to_int64() << (n - 1)
  if v >= limit {
    v - ((1).to_int64() << n)
  } else {
    v
  }
}

///|
/// Whether the position is on a byte boundary.
fn BitReader::is_aligned(self : BitReader) -> Bool {
  (self.pos & 7) == 0
}

///|
/// Raises Truncated, with the position, if a read went past the end.
fn BitReader::check(self : BitReader) -> Unit raise FlacError {
  if self.truncated {
    let offset = self.pos
    self.truncated = false
    raise Truncated("read past the end at bit " + offset.to_string())
  }
}
