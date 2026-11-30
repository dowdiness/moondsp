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
/// CRC-8 (polynomial 0x07) of the bytes `[start, end)`.
fn crc8_range(data : Bytes, start : Int32, end : Int32) -> Int32 {
  let mut c = 0
  let hi = if end < data.length() { end } else { data.length() }
  let mut i = start
  while i < hi {
    c = c ^ data.unsafe_get(i).to_int()
    for _ in 0..<8 {
      c = if (c & 0x80) != 0 {
        ((c << 1) ^ 0x07) & 0xFF
      } else {
        (c << 1) & 0xFF
      }
    }
    i += 1
  }
  c
}

///|
/// CRC-16 (polynomial 0x8005) of the bytes `[start, end)`.
fn crc16_range(data : Bytes, start : Int32, end : Int32) -> Int32 {
  let mut c = 0
  let hi = if end < data.length() { end } else { data.length() }
  let mut i = start
  while i < hi {
    c = c ^ (data.unsafe_get(i).to_int() << 8)
    for _ in 0..<8 {
      c = if (c & 0x8000) != 0 {
        ((c << 1) ^ 0x8005) & 0xFFFF
      } else {
        (c << 1) & 0xFFFF
      }
    }
    i += 1
  }
  c
}
