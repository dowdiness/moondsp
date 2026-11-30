// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// MSB-first bit reader for the parts of a frame that do not start on a byte
// boundary: subframes and their residuals. FLAC reads the most significant
// bit first, bit 7 of each byte before bit 0, and earlier bytes before later
// ones. Byte-aligned fields are parsed with bitstring patterns instead.
// Reading past the end raises Truncated.

///|
/// MSB-first bit reader. The position is a byte index, which never passes the
/// data's length, and a bit within that byte, so it cannot overflow.
priv struct BitReader {
  data : BytesView
  mut byte : Int32
  mut bit : Int32 // 0 to 7, from the most significant bit
}

///|
/// A reader over `data`, starting at its first bit.
fn BitReader::BitReader(data : BytesView) -> BitReader {
  { data, byte: 0, bit: 0, }
}

///|
/// Reads one bit (MSB first).
fn BitReader::read_bit(self : BitReader) -> Int32 raise FlacError {
  guard self.byte < self.data.length() else {
    raise Truncated("subframes run past the end of the data")
  }
  let v = (self.data.unsafe_get(self.byte).to_int() >> (7 - self.bit)) & 1
  if self.bit == 7 {
    self.bit = 0
    self.byte += 1
  } else {
    self.bit += 1
  }
  v
}

///|
/// Reads `n` bits (at most 33) as an unsigned Int64.
fn BitReader::read_bits64(self : BitReader, n : Int32) -> Int64 raise FlacError {
  let mut acc = 0L
  for _ in 0..<n {
    acc = acc * 2 + self.read_bit().to_int64()
  }
  acc
}

///|
/// Reads `n` bits (0 to 33: a side channel at 32 bps is 33 bits wide) as a
/// two's-complement Int64. Zero bits read as 0.
fn BitReader::read_sample64(
  self : BitReader,
  n : Int32,
) -> Int64 raise FlacError {
  if n == 0 {
    return 0L
  }
  let v = self.read_bits64(n)
  if v >= 1L << (n - 1) {
    v - (1L << n)
  } else {
    v
  }
}

///|
/// Whether the position is on a byte boundary.
fn BitReader::is_aligned(self : BitReader) -> Bool {
  self.bit == 0
}

///|
/// The data after the bytes read so far; the position must be on a byte
/// boundary.
fn BitReader::rest(self : BitReader) -> BytesView {
  self.data[self.byte:]
}
