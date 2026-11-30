// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// The stream head: the `fLaC` marker and a chain of metadata blocks.
// STREAMINFO is required and appears once; decoding skips the other blocks
// (PADDING, SEEKTABLE, VORBIS_COMMENT, and so on).
// Every check on the input raises FlacError: the file is untrusted input.

///|
/// The fields of STREAMINFO that decoding uses.
priv struct StreamInfo {
  /// Sample rate in Hz, 1..1048575 (RFC 9639 section 8.2).
  sample_rate : Int32
  /// Channel count, 1..8.
  channels : Int32
  /// Bit depth, 4..32.
  bits_per_sample : Int32
  /// Total samples per channel; 0 means unknown.
  total_samples : Int64
  /// MD5 of the decoded samples (16 bytes); all zero means none.
  md5 : Bytes
}

///|
/// The parsed stream head.
priv struct ParsedMetadata {
  /// The stream's STREAMINFO.
  stream_info : StreamInfo
  /// Byte offset of the first frame.
  frame_offset : Int32
}

///|
/// Raises Truncated unless `[offset, offset + length)` lies within `data`.
fn require_range(
  data : Bytes,
  offset : Int32,
  length : Int32,
) -> Unit raise FlacError {
  if offset < 0 ||
    length < 0 ||
    offset > data.length() ||
    data.length() - offset < length {
    raise Truncated(
      "need " + length.to_string() + " bytes at offset " + offset.to_string(),
    )
  }
}

///|
/// Reads a 1- to 3-byte big-endian unsigned integer, which fits in an Int.
fn read_be(
  data : Bytes,
  offset : Int32,
  length : Int32,
) -> Int32 raise FlacError {
  require_range(data, offset, length)
  let mut v = 0
  for i in 0..<length {
    v = (v << 8) | data.unsafe_get(offset + i).to_int()
  }
  v
}

///|
/// Parses the 34-byte STREAMINFO payload.
fn parse_streaminfo(data : Bytes, offset : Int32) -> StreamInfo raise FlacError {
  require_range(data, offset, 34)
  let min_block_size = read_be(data, offset, 2)
  let max_block_size = read_be(data, offset + 2, 2)
  // Bytes 4..10 hold the minimum and maximum frame sizes, which decoding does not use.
  // Bytes 10..18: 20-bit sample rate | 3-bit channels - 1 | 5-bit bps - 1 |
  // 36-bit total samples
  let b0 = data.unsafe_get(offset + 10).to_int()
  let b1 = data.unsafe_get(offset + 11).to_int()
  let b2 = data.unsafe_get(offset + 12).to_int()
  let b3 = data.unsafe_get(offset + 13).to_int()
  let sample_rate = (b0 << 12) | (b1 << 4) | (b2 >> 4)
  let channels = ((b2 >> 1) & 0x7) + 1
  let bits_per_sample = (((b2 & 0x1) << 4) | (b3 >> 4)) + 1
  let mut total = (b3 & 0x0F).to_int64() << 32
  for i in 14..<18 {
    total = total |
      (data.unsafe_get(offset + i).to_int().to_int64() << ((17 - i) * 8))
  }
  // The sample rate is u(20), valid from 1 to 1048575 Hz. A frame header can
  // state at most 655350 Hz itself, but STREAMINFO may hold more; frames then
  // use sample rate code 0 to refer to it, so a larger rate is valid.
  if sample_rate < 1 || sample_rate > 1048575 {
    raise InvalidStream("sample rate outside 1..1048575 Hz")
  }
  if bits_per_sample < 4 || bits_per_sample > 32 {
    raise InvalidStream("bit depth outside 4..32")
  }
  if channels < 1 || channels > 8 {
    raise InvalidStream("invalid channel count")
  }
  if max_block_size < 16 ||
    min_block_size < 1 ||
    min_block_size > max_block_size {
    raise InvalidStream("invalid block size range")
  }
  let md5w = @buffer.Buffer()
  for i in 18..<34 {
    md5w.write_byte(data.unsafe_get(offset + i))
  }
  {
    sample_rate,
    channels,
    bits_per_sample,
    total_samples: total,
    md5: md5w.to_bytes(),
  }
}

///|
/// Parses the `fLaC` marker and every metadata block, and returns
/// STREAMINFO and the offset of the first frame.
fn parse_metadata(data : Bytes) -> ParsedMetadata raise FlacError {
  require_range(data, 0, 4)
  if data.unsafe_get(0).to_int() != 0x66 ||
    data.unsafe_get(1).to_int() != 0x4C ||
    data.unsafe_get(2).to_int() != 0x61 ||
    data.unsafe_get(3).to_int() != 0x43 {
    raise NotFlac
  }
  let mut info : StreamInfo? = None
  let mut p = 4
  let mut frame_offset = -1
  while frame_offset < 0 {
    require_range(data, p, 4)
    let first = data.unsafe_get(p).to_int()
    let last = (first >> 7) & 1
    let block_type = first & 0x7F
    // 24-bit block length; reading 32 bits would pull in the last-block flag
    let length = (data.unsafe_get(p + 1).to_int() << 16) |
      (data.unsafe_get(p + 2).to_int() << 8) |
      data.unsafe_get(p + 3).to_int()
    require_range(data, p + 4, length)
    if block_type == 0 {
      if info is Some(_) {
        raise InvalidStream("more than one STREAMINFO")
      }
      if length != 34 {
        raise InvalidStream("STREAMINFO length is not 34")
      }
      info = Some(parse_streaminfo(data, p + 4))
    } else if block_type == 127 {
      // 127 is forbidden, so a block header cannot look like a frame sync code;
      // 7..126 are reserved but used in real files (xiph's test files have 126)
      // and skipped, as libFLAC does
      raise InvalidStream("forbidden metadata block type 127")
    }
    p = p + 4 + length
    if last != 0 {
      frame_offset = p
    }
  }
  match info {
    Some(stream_info) => { stream_info, frame_offset, }
    None => raise InvalidStream("no STREAMINFO")
  }
}
