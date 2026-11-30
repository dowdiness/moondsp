// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Frame header parsing. Field widths and checks are cross-checked against
// ffmpeg: 14-bit sync, reserved bit, block size, sample rate, channel
// assignment, and bit depth codes, a UTF-8-like coded number, extension fields,
// and CRC-8.

///|
/// How a frame codes its channels: each on its own, or a stereo pair as one
/// channel and a side channel (RFC 9639 section 9.1.3).
priv enum ChannelLayout {
  /// `n` channels, each coded as is.
  Independent(Int32)
  /// Left, then side = left - right.
  LeftSide
  /// Side = left - right, then right.
  RightSide
  /// Mid = (left + right) >> 1, then side = left - right.
  MidSide
}

///|
/// The frame's coded number, by blocking strategy.
#derive(Eq)
priv enum FrameNumber {
  /// Fixed block size: the frame's index.
  Index(Int64)
  /// Variable block size: the number of samples before the frame.
  FirstSample(Int64)
}

///|
/// The number for an error message.
fn FrameNumber::describe(self : FrameNumber) -> String {
  match self {
    Index(i) => "index " + i.to_string()
    FirstSample(s) => "first sample " + s.to_string()
  }
}

///|
/// A parsed frame header. Its sample rate, channel count, and bit depth have
/// been checked against STREAMINFO, so decoding takes them from there.
priv struct FrameHeader {
  /// Samples per channel in this frame.
  block_size : Int32
  layout : ChannelLayout
  number : FrameNumber
}

///|
/// A header value that a code names, or that an extension field after the
/// coded number holds, an 8- or 16-bit number times `scale` plus `offset`.
priv enum Coded {
  Value(Int32)
  Ext8(scale~ : Int32, offset~ : Int32)
  Ext16(scale~ : Int32, offset~ : Int32)
}

///|
/// The value, and the header after its extension field if it has one.
fn Coded::read(
  self : Coded,
  view : BytesView,
) -> (Int32, BytesView) raise FlacError {
  match (self, view) {
    (Value(v), _) => (v, view)
    (Ext8(scale~, offset~), [u8be(v), .. rest]) =>
      (v.reinterpret_as_int() * scale + offset, rest)
    (Ext16(scale~, offset~), [u16be(v), .. rest]) =>
      (v.reinterpret_as_int() * scale + offset, rest)
    _ => raise Truncated("frame header extension field")
  }
}

///|
/// Sample rates for sample rate codes 1..11.
let fixed_sample_rates : ReadOnlyArray[Int32] = [
  0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000,
]

///|
/// Bit depths for bit depth codes 1..7; code 3 is reserved.
let fixed_bit_depths : ReadOnlyArray[Int32] = [0, 8, 12, 0, 16, 20, 24, 32]

///|
/// Parses the coded frame or sample number: UTF-8-shaped bytes holding up to
/// 36 bits, not Unicode. The lead byte's leading 1s give the byte count;
/// continuation bytes are 10xxxxxx.
fn parse_coded_number(view : BytesView) -> (Int64, BytesView) raise FlacError {
  let (count, lead) = match view {
    [u1be(0), u7be(v), .. rest] =>
      return (v.to_uint64().reinterpret_as_int64(), rest)
    [u2be(0b10), ..] =>
      raise InvalidStream("coded number starts with a continuation byte")
    [u3be(0b110), u5be(v), ..] => (2, v)
    [u4be(0b1110), u4be(v), ..] => (3, v)
    [u5be(0b11110), u3be(v), ..] => (4, v)
    [u6be(0b111110), u2be(v), ..] => (5, v)
    [u7be(0b1111110), u1be(v), ..] => (6, v)
    [u8be(0xFE), ..] => (7, 0U)
    [u8be(0xFF), ..] => raise InvalidStream("coded number starts with 0xFF")
    _ => raise Truncated("frame header coded number")
  }
  let mut value = lead.to_uint64().reinterpret_as_int64()
  for i in 1..<count {
    match view[i:] {
      [u2be(0b10), u6be(v), ..] =>
        value = (value << 6) | v.to_uint64().reinterpret_as_int64()
      [_, ..] => raise InvalidStream("invalid coded number continuation byte")
      [] => raise Truncated("frame header coded number")
    }
  }
  (value, view[count:])
}

///|
/// The block size a block size code names (RFC 9639 section 9.1.1).
fn block_size_code(code : UInt32) -> Coded raise FlacError {
  match code {
    0 => raise InvalidStream("reserved block size code 0")
    1 => Value(192)
    2..<=5 => Value(576 << (code.reinterpret_as_int() - 2))
    6 => Ext8(scale=1, offset=1)
    7 => Ext16(scale=1, offset=1)
    _ => Value(256 << (code.reinterpret_as_int() - 8))
  }
}

///|
/// The sample rate a sample rate code names (RFC 9639 section 9.1.2).
fn sample_rate_code(code : UInt32, info : StreamInfo) -> Coded raise FlacError {
  match code {
    0 => Value(info.sample_rate)
    12 => Ext8(scale=1000, offset=0)
    13 => Ext16(scale=1, offset=0)
    14 => Ext16(scale=10, offset=0)
    15 => raise InvalidStream("forbidden sample rate code 15")
    _ => Value(fixed_sample_rates[code.reinterpret_as_int()])
  }
}

///|
/// The channel layout a channel assignment code names (RFC 9639 section 9.1.3).
fn channel_layout_code(code : UInt32) -> ChannelLayout raise FlacError {
  match code {
    0..<=7 => Independent(code.reinterpret_as_int() + 1)
    8 => LeftSide
    9 => RightSide
    10 => MidSide
    _ => raise InvalidStream("reserved channel assignment above 10")
  }
}

///|
/// The bit depth a bit depth code names (RFC 9639 section 9.1.4).
fn bit_depth_code(code : UInt32, info : StreamInfo) -> Int32 raise FlacError {
  match code {
    0 => info.bits_per_sample
    3 => raise InvalidStream("reserved bit depth code 3")
    _ => fixed_bit_depths[code.reinterpret_as_int()]
  }
}

///|
/// Parses the frame header at the start of `frame` and checks its CRC-8, and
/// returns the header and the subframes after it.
fn parse_frame_header(
  frame : BytesView,
  info : StreamInfo,
) -> (FrameHeader, BytesView) raise FlacError {
  match frame {
    [
      u14be(0x3FFE),
      u1be(0),
      u1be(variable),
      u4be(bs),
      u4be(sr),
      u4be(ch),
      u3be(ss),
      u1be(0),
      .. rest,
    ] => {
      let block_size = block_size_code(bs)
      let sample_rate = sample_rate_code(sr, info)
      let layout = channel_layout_code(ch)
      let bits_per_sample = bit_depth_code(ss, info)
      let (coded_number, rest) = parse_coded_number(rest)
      let number = if variable == 1 {
        FirstSample(coded_number)
      } else {
        Index(coded_number)
      }
      let (block_size, rest) = block_size.read(rest)
      // RFC 9639 section 9.1.6 forbids a block size of 65536 (field value
      // 65535 with code 7), since STREAMINFO's max_block_size is u(16).
      if block_size > 65535 {
        raise InvalidStream("block size 65536")
      }
      let (sample_rate, rest) = sample_rate.read(rest)
      guard rest is [u8be(stored), .. subframes] else {
        raise Truncated("frame header CRC-8")
      }
      if stored.reinterpret_as_int() != crc(covered(frame, rest), 8, 0x07) {
        raise CrcMismatch("CRC-8")
      }
      let channels = match layout {
        Independent(n) => n
        LeftSide | RightSide | MidSide => 2
      }
      // The decoded file has one rate, channel count, and bit depth, the ones
      // STREAMINFO declares (RFC 9639 section 9.1), so every frame must match them.
      guard sample_rate == info.sample_rate &&
        channels == info.channels &&
        bits_per_sample == info.bits_per_sample else {
        let stated = "\{sample_rate} Hz, \{channels} channels, \{bits_per_sample} bits"
        let declared = "\{info.sample_rate} Hz, \{info.channels} channels, \{info.bits_per_sample} bits"
        raise InvalidStream(
          "frame at byte \{frame.start_offset()} has \{stated}; STREAMINFO declares \{declared}",
        )
      }
      ({ block_size, layout, number, }, subframes)
    }
    [u14be(0x3FFE), u18be(_), ..] =>
      raise InvalidStream("nonzero reserved bit in frame header")
    [u14be(0x3FFE), ..] => raise Truncated("frame header")
    [u14be(_), ..] => raise InvalidStream("no frame sync code")
    _ => raise Truncated("frame header")
  }
}
