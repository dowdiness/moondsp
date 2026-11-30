// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// The two CRCs FLAC uses (polynomials and coverage cross-checked against ffmpeg):
// - CRC-8: x^8 + x^2 + x + 1 (0x07), over the frame header up to the CRC-8 byte;
// - CRC-16: x^16 + x^15 + x^2 + 1 (0x8005), over the frame up to the
//   byte-aligned end of its subframes.
// Both start at 0, with no reflection and no final XOR.

///|
/// The `width`-bit CRC (8 or 16) of `data` with polynomial `poly`.
fn crc(data : BytesView, width : Int32, poly : Int32) -> Int32 {
  let top = 1 << (width - 1)
  let mask = (1 << width) - 1
  let mut c = 0
  for b in data {
    c = c ^ (b.to_int() << (width - 8))
    for _ in 0..<8 {
      c = ((c << 1) ^ (if (c & top) != 0 { poly } else { 0 })) & mask
    }
  }
  c
}

///|
/// The part of `whole` before `tail`, a suffix of it: the bytes a CRC covers.
fn covered(whole : BytesView, tail : BytesView) -> BytesView {
  whole[:whole.length() - tail.length()]
}
