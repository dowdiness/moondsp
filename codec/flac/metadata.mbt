// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// The stream head: the `fLaC` marker and a chain of metadata blocks.
// STREAMINFO is the first block and the only one of its type (RFC 9639
// sections 8 and 8.2); decoding skips the other blocks (PADDING, SEEKTABLE,
// VORBIS_COMMENT, and so on).

///|
/// The fields of STREAMINFO that decoding uses.
priv struct StreamInfo {
  /// Sample rate in Hz, 1..1048575.
  sample_rate : Int32
  /// Channel count, 1..8.
  channels : Int32
  /// Bit depth, 4..32.
  bits_per_sample : Int32
  /// Total samples per channel, when STREAMINFO states it.
  total_samples : Int64?
}

///|
/// Parses the `fLaC` marker and every metadata block, and returns STREAMINFO
/// and the frames after them.
fn parse_stream_head(
  data : BytesView,
) -> (StreamInfo, BytesView) raise FlacError {
  let blocks = match data {
    [.. b"fLaC", .. rest] => rest
    [_, _, _, _, ..] => raise NotFlac
    _ => raise Truncated("shorter than the fLaC marker")
  }
  let (info, last, rest) = match blocks {
    [
      u1be(last),
      u7be(0),
      u24be(34),
      u16be(min_block_size),
      u16be(max_block_size),
      u48be(_), // minimum and maximum frame sizes, which decoding does not use
      u20be(sample_rate),
      u3be(channels),
      u5be(bits),
      u36be(total),
      u64be(_), // an MD5 of the decoded samples, which decode does not check
      // (ADR-0041)
      u64be(_),
      .. rest,
    ] => {
      // RFC 9639 section 8.2 allows a rate of 0 only for non-audio data. A
      // frame header can state at most 655350 Hz itself, but STREAMINFO may
      // hold more; frames then use sample rate code 0 to refer to it.
      if sample_rate == 0 {
        raise InvalidStream("sample rate 0")
      }
      let bits_per_sample = bits.reinterpret_as_int() + 1
      if bits_per_sample < 4 {
        raise InvalidStream("bit depth below 4")
      }
      if max_block_size < 16 ||
        min_block_size < 1 ||
        min_block_size > max_block_size {
        raise InvalidStream("invalid block size range")
      }
      let info = {
        sample_rate: sample_rate.reinterpret_as_int(),
        channels: channels.reinterpret_as_int() + 1,
        bits_per_sample,
        total_samples: if total == 0 {
          None
        } else {
          Some(total.reinterpret_as_int64())
        },
      }
      (info, last == 1, rest)
    }
    [u1be(_), u7be(0), u24be(34), ..] => raise Truncated("STREAMINFO")
    [u32be(_), ..] =>
      raise InvalidStream(
        "the first metadata block is not a 34-byte STREAMINFO",
      )
    _ => raise Truncated("the first metadata block header")
  }
  // The other blocks are skipped. 127 is forbidden, so a block header cannot
  // look like a frame sync code; 7..126 are reserved but used in real files
  // (xiph's test files have 126) and skipped, as libFLAC does.
  let mut last = last
  let mut rest = rest
  while !last {
    match rest {
      [u1be(_), u7be(0), ..] => raise InvalidStream("more than one STREAMINFO")
      [u1be(_), u7be(127), ..] =>
        raise InvalidStream("forbidden metadata block type 127")
      [u1be(is_last), u7be(_), u24be(length), .. body] => {
        let length = length.reinterpret_as_int()
        guard length <= body.length() else {
          raise Truncated("a metadata block of \{length} bytes")
        }
        last = is_last == 1
        rest = body[length:]
      }
      _ => raise Truncated("a metadata block header")
    }
  }
  (info, rest)
}
