// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Frame header parsing. Field widths and checks are cross-checked against
// ffmpeg: 14-bit sync, reserved bit, block size, sample rate, channel
// assignment, and bit depth codes, a UTF-8-like coded number, extension fields,
// and CRC-8.

///|
/// A parsed frame header.
priv struct FrameHeader {
  /// Samples per channel in this frame.
  block_size : Int32
  /// Channel assignment: 0..7 independent channels, 8 left/side, 9 right/side,
  /// 10 mid/side.
  channel_assignment : Int32
  /// Channel count.
  channels : Int32
  /// Bit depth of this frame (a side channel has one more bit).
  bits_per_sample : Int32
  /// Byte offset of the frame start, where the CRC-16 coverage begins.
  start_byte : Int32
  /// Blocking strategy: true when block sizes vary and the coded number is
  /// the frame's first sample, false when it is the frame's index.
  variable_blocksize : Bool
  /// The coded frame index or first sample number.
  coded_number : Int64
}

///|
/// The sample rate for sample rate codes 1..11.
fn fixed_sample_rate(code : Int32) -> Int32 {
  if code == 1 {
    return 88200
  }
  if code == 2 {
    return 176400
  }
  if code == 3 {
    return 192000
  }
  if code == 4 {
    return 8000
  }
  if code == 5 {
    return 16000
  }
  if code == 6 {
    return 22050
  }
  if code == 7 {
    return 24000
  }
  if code == 8 {
    return 32000
  }
  if code == 9 {
    return 44100
  }
  if code == 10 {
    return 48000
  }
  96000
}

///|
/// Reads the coded frame or sample number: UTF-8-shaped bytes holding up to
/// 36 bits, not Unicode. 0xFF and a lone leading 1 are invalid; continuation
/// bytes are 10xxxxxx.
fn read_coded_number(br : BitReader) -> Int64 raise FlacError {
  let b0 = br.read_bits64(8).to_int()
  br.check()
  if b0 == 0xFF {
    raise InvalidStream("coded number starts with 0xFF")
  }
  let mut k = 0
  let mut mask = 0x80
  while mask != 0 && (b0 & mask) != 0 {
    k += 1
    mask = mask >> 1
  }
  if k == 0 {
    return b0.to_int64()
  }
  if k == 1 {
    // 10xxxxxx is a continuation byte and cannot start a number
    raise InvalidStream("coded number starts with a continuation byte")
  }
  // k leading 1s: k bytes in all, with 8 - k - 1 data bits in the first
  let mut value = (b0 & ((1 << (7 - k)) - 1)).to_int64()
  for _ in 1..<k {
    let b = br.read_bits64(8).to_int()
    br.check()
    if (b & 0xC0) != 0x80 {
      raise InvalidStream("invalid coded number continuation byte")
    }
    value = (value << 6) | (b & 0x3F).to_int64()
  }
  value
}

///|
/// Parses the frame header at the reader's position, a frame start, and
/// checks its CRC-8. The reader then stands at the first subframe.
fn parse_frame_header(
  br : BitReader,
  info : StreamInfo,
) -> FrameHeader raise FlacError {
  if !br.is_aligned() {
    raise InvalidStream("frame header is not byte-aligned")
  }
  let start_byte = br.pos >> 3
  let sync = br.read_bits64(14).to_int()
  // Check for truncation after each field, so data that ends early reports
  // Truncated rather than an invalid value read from past the end.
  br.check()
  if sync != 0x3FFE {
    raise InvalidStream("no frame sync code")
  }
  let reserved = br.read_bit()
  br.check()
  if reserved != 0 {
    raise InvalidStream("nonzero reserved bit in frame header")
  }
  let variable_blocksize = br.read_bit() != 0
  br.check()
  let bs_code = br.read_bits64(4).to_int()
  br.check()
  if bs_code == 0 {
    raise InvalidStream("reserved block size code 0")
  }
  let sr_code = br.read_bits64(4).to_int()
  br.check()
  if sr_code == 15 {
    raise InvalidStream("reserved sample rate code 15")
  }
  let ch_code = br.read_bits64(4).to_int()
  br.check()
  if ch_code > 10 {
    raise InvalidStream("reserved channel assignment above 10")
  }
  let ss_code = br.read_bits64(3).to_int()
  br.check()
  if ss_code == 3 {
    raise InvalidStream("reserved bit depth code 3")
  }
  let last_reserved = br.read_bit()
  br.check()
  if last_reserved != 0 {
    raise InvalidStream("nonzero reserved bit after bit depth")
  }
  let coded_number = read_coded_number(br)
  // Block size extension field, after the coded number
  let mut block_size = if bs_code == 1 {
    192
  } else if bs_code <= 5 {
    576 << (bs_code - 2)
  } else if bs_code <= 7 {
    0 // 8- or 16-bit extension field, read below
  } else {
    256 << (bs_code - 8)
  }
  if bs_code == 6 {
    block_size = br.read_bits64(8).to_int() + 1
  } else if bs_code == 7 {
    block_size = br.read_bits64(16).to_int() + 1
  }
  br.check()
  // RFC 9639 section 9.1.6 forbids a block size of 65536 (field value 65535
  // with code 7), since STREAMINFO's max_block_size is u(16). The largest
  // valid block size is 65535.
  if block_size < 1 || block_size > 65535 {
    raise InvalidStream("block size outside 1..65535")
  }
  // Sample rate extension field
  let mut sample_rate = if sr_code == 0 {
    info.sample_rate
  } else if sr_code <= 11 {
    fixed_sample_rate(sr_code)
  } else {
    0
  }
  if sr_code == 12 {
    sample_rate = br.read_bits64(8).to_int() * 1000
  } else if sr_code == 13 {
    sample_rate = br.read_bits64(16).to_int()
  } else if sr_code == 14 {
    sample_rate = br.read_bits64(16).to_int() * 10
  }
  br.check()
  if sample_rate < 1 {
    raise InvalidStream("sample rate 0")
  }
  // Every frame header field ends on a byte boundary here
  if !br.is_aligned() {
    raise InvalidStream("frame header does not end on a byte boundary")
  }
  let header_end = br.pos >> 3
  let expect_crc = br.read_bits64(8).to_int()
  br.check()
  let actual = crc8_range(br.data, start_byte, header_end)
  if expect_crc != actual {
    raise CrcMismatch("CRC-8")
  }
  let channels = if ch_code < 8 { ch_code + 1 } else { 2 }
  let bits_per_sample = if ss_code == 0 {
    info.bits_per_sample
  } else if ss_code == 1 {
    8
  } else if ss_code == 2 {
    12
  } else if ss_code == 4 {
    16
  } else if ss_code == 5 {
    20
  } else if ss_code == 6 {
    24
  } else {
    32
  }
  // The decoded file has one rate, channel count, and bit depth, the ones
  // STREAMINFO declares (RFC 9639 section 9.1), so every frame must match them.
  guard sample_rate == info.sample_rate &&
    channels == info.channels &&
    bits_per_sample == info.bits_per_sample else {
    raise InvalidStream(
      "frame at byte " +
      start_byte.to_string() +
      " has " +
      sample_rate.to_string() +
      " Hz, " +
      channels.to_string() +
      " channels, " +
      bits_per_sample.to_string() +
      " bits; STREAMINFO declares " +
      info.sample_rate.to_string() +
      " Hz, " +
      info.channels.to_string() +
      " channels, " +
      info.bits_per_sample.to_string() +
      " bits",
    )
  }
  {
    block_size,
    channel_assignment: ch_code,
    channels,
    bits_per_sample,
    start_byte,
    variable_blocksize,
    coded_number,
  }
}
