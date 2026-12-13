///|
/// A four-byte chunk ID for an error message: printable ASCII as is, other
/// bytes escaped as \xNN, so messages never contain raw control bytes.
fn tag_at(b : Bytes, off : Int32) -> String {
  let hex = "0123456789ABCDEF"
  let buf = StringBuilder()
  for i = 0; i < 4; i = i + 1 {
    let v = b[off + i].to_int()
    if v >= 0x20 && v < 0x7F {
      buf.write_char(v.to_char().unwrap())
    } else {
      buf.write_string("\\x")
      buf.write_char(hex.get_char((v >> 4) & 0xF).unwrap())
      buf.write_char(hex.get_char(v & 0xF).unwrap())
    }
  }
  buf.to_string()
}

///|
/// Reads an unsigned 16-bit value in the container's byte order.
fn u16_at(b : Bytes, off : Int32, big : Bool) -> Int32 {
  if big {
    b[off].to_int() * 256 + b[off + 1].to_int()
  } else {
    b[off].to_int() + b[off + 1].to_int() * 256
  }
}

///|
/// Reads an unsigned 32-bit value as UInt in the container's byte order (to rebuild float bit patterns).
fn u32_uint_at(b : Bytes, off : Int32, big : Bool) -> UInt32 {
  if big {
    (b[off].to_uint() << 24) |
    (b[off + 1].to_uint() << 16) |
    (b[off + 2].to_uint() << 8) |
    b[off + 3].to_uint()
  } else {
    b[off].to_uint() |
    (b[off + 1].to_uint() << 8) |
    (b[off + 2].to_uint() << 16) |
    (b[off + 3].to_uint() << 24)
  }
}

///|
/// Reads an unsigned 24-bit value in the container's byte order.
fn u24_at(b : Bytes, off : Int32, big : Bool) -> Int32 {
  if big {
    b[off].to_int() * 65536 + b[off + 1].to_int() * 256 + b[off + 2].to_int()
  } else {
    b[off].to_int() + b[off + 1].to_int() * 256 + b[off + 2].to_int() * 65536
  }
}

///|
/// Reads a 32-bit IEEE float (rebuilt from bits, no FFI).
fn f32_at(b : Bytes, off : Int32, big : Bool) -> Double {
  Float::reinterpret_from_uint(u32_uint_at(b, off, big)).to_double()
}

///|
/// Reads a 64-bit IEEE float (rebuilt from bits, no FFI).
fn f64_at(b : Bytes, off : Int32, big : Bool) -> Double {
  let first = u32_uint_at(b, off, big).to_uint64()
  let second = u32_uint_at(b, off + 4, big).to_uint64()
  let u = if big { (first << 32) | second } else { (second << 32) | first }
  UInt64::reinterpret_as_double(u)
}

///|
/// Decodes one sample at a byte offset: PCM into [-1, 1), float as stored.
/// PCM scales by 2^(bits-1) (u8 centers on 128): an exact dyadic fraction, so decode∘encode is idempotent.
fn decode_sample_at(
  b : Bytes,
  off : Int32,
  fmt : WavSampleFormat,
  big : Bool,
) -> Double {
  match fmt {
    PcmU8 => (b[off].to_double() - 128.0) / 128.0
    PcmI16 => {
      let u = u16_at(b, off, big)
      let s = if u >= 32768 { u - 65536 } else { u }
      s.to_double() / 32768.0
    }
    PcmI24 => {
      let u = u24_at(b, off, big)
      let s = if u >= 8388608 { u - 16777216 } else { u }
      s.to_double() / 8388608.0
    }
    PcmI32 =>
      u32_uint_at(b, off, big).reinterpret_as_int().to_double() / 2147483648.0
    IeeeF32 => f32_at(b, off, big)
    IeeeF64 => f64_at(b, off, big)
  }
}

///|
/// Parses a RIFF or RIFX WAV file. Raises `WavError` for any defect, and returns
/// only files `encode` could write; see `wav_spec_test.mbt`.
pub fn decode(bytes : Bytes) -> WaveFile raise WavError {
  decode_with_limit(bytes, 2147483647L)
}

///|
/// Like `decode`, checking interleaved sample and channel limits before
/// allocating the waveform.
pub fn decode_with_limit(
  bytes : Bytes,
  max_samples : Int64,
  max_channels~ : Int32 = 65535,
) -> WaveFile raise WavError {
  let total = bytes.length()
  guard total >= 12 else { raise Truncated("RIFF header") }
  let big = match bytes[0:4] {
    b"RIFF" => false
    b"RIFX" => true
    _ => raise NotRiff
  }
  guard bytes[8:12] == b"WAVE" else { raise NotWave }
  let mut pos = 12
  let mut fmt : WavSampleFormat? = None
  let mut n_channels = 0
  let mut rate = 0
  let mut declared_rate : UInt32 = 0
  let mut declared_align = 0
  let mut data_off = -1
  let mut data_len = 0
  while pos + 8 <= total {
    let id = bytes[pos:pos + 4]
    let body = pos + 8
    let size_u = u32_uint_at(bytes, pos + 4, big)
    guard size_u <= (total - body).reinterpret_as_uint() else {
      raise Truncated("chunk " + tag_at(bytes, pos))
    }
    let size = size_u.reinterpret_as_int()
    if id == b"fmt " {
      guard fmt is None else { raise InvalidFormat("duplicate fmt chunk") }
      if size < 16 {
        raise InvalidFormat("fmt chunk too small: " + size.to_string())
      }
      let mut tag = u16_at(bytes, body, big)
      n_channels = u16_at(bytes, body + 2, big)
      let rate_u = u32_uint_at(bytes, body + 4, big)
      declared_rate = u32_uint_at(bytes, body + 8, big)
      declared_align = u16_at(bytes, body + 12, big)
      let bits = u16_at(bytes, body + 14, big)
      if tag == 0xFFFE {
        // WAVE_FORMAT_EXTENSIBLE: the real format is the SubFormat GUID, which
        // for PCM and IEEE float is {tag}-0000-0010-8000-00AA00389B71
        if size < 40 {
          raise InvalidFormat(
            "extensible fmt chunk too small: " + size.to_string(),
          )
        }
        let data1 = u32_uint_at(bytes, body + 24, big)
        guard data1 <= 0xFFFFU &&
          u16_at(bytes, body + 28, big) == 0 &&
          u16_at(bytes, body + 30, big) == 0x0010 &&
          bytes[body + 32:body + 40] == b"\x80\x00\x00\xAA\x00\x38\x9B\x71" else {
          raise UnsupportedFormat(tag=0xFFFE, bits~)
        }
        tag = data1.reinterpret_as_int()
      }
      rate = rate_u.reinterpret_as_int()
      fmt = match WavSampleFormat::from_tag_bits(tag, bits) {
        Some(f) => Some(f)
        None => raise UnsupportedFormat(tag~, bits~)
      }
    } else if id == b"data" {
      guard data_off < 0 else { raise InvalidFormat("duplicate data chunk") }
      data_off = body
      data_len = size
    }
    // Chunks are even-aligned; an odd-length chunk is followed by one pad byte
    pos = body + size + size % 2
  }
  let format = match fmt {
    Some(f) => f
    None => raise InvalidFormat("no fmt chunk")
  }
  guard data_off >= 0 else { raise InvalidFormat("no data chunk") }
  let bps = format.bytes_per_sample()
  let frame_bytes = format.block_align(sample_rate=rate, channels=n_channels)
  guard declared_align == frame_bytes else {
    raise InvalidFormat(
      "block_align " +
      declared_align.to_string() +
      " is not channels × bytes per sample (" +
      frame_bytes.to_string() +
      ")",
    )
  }
  guard declared_rate.to_uint64() == rate.to_uint64() * frame_bytes.to_uint64() else {
    raise InvalidFormat(
      "byte rate " +
      declared_rate.to_string() +
      " is not sample rate × block_align",
    )
  }
  guard data_len % frame_bytes == 0 else {
    raise InvalidFormat(
      "data size " +
      data_len.to_string() +
      " not frame-aligned (" +
      frame_bytes.to_string() +
      " bytes/frame)",
    )
  }
  let n = data_len / bps
  guard n_channels <= max_channels else {
    raise InvalidFormat(
      "\{n_channels} channels exceed limit of \{max_channels}",
    )
  }
  guard n.to_int64() <= max_samples else { raise DataTooLarge }
  let samples = ReadOnlyArray::makei(n, i => {
    let x = decode_sample_at(bytes, data_off + i * bps, format, big)
    guard !x.is_nan() && !x.is_inf() else { raise NonFiniteSample(index=i) }
    x
  })
  { sample_rate: rate, channels: n_channels, samples, source_format: format, }
}
