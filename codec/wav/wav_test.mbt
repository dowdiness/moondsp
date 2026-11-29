// Black-box tests: only @wav's public API. The byte builders here are an independent implementation,
// so they and the code under test check each other; fuzzing and error paths share the same builders.

///|
fn b(v : Int32) -> Byte {
  v.to_byte()
}

///|
fn le16(v : Int32) -> Array[Byte] {
  [b(v & 0xFF), b((v >> 8) & 0xFF)]
}

///|
fn le32(v : Int32) -> Array[Byte] {
  [b(v & 0xFF), b((v >> 8) & 0xFF), b((v >> 16) & 0xFF), b((v >> 24) & 0xFF)]
}

///|
fn be16(v : Int32) -> Array[Byte] {
  [b((v >> 8) & 0xFF), b(v & 0xFF)]
}

///|
fn be32(v : Int32) -> Array[Byte] {
  [b((v >> 24) & 0xFF), b((v >> 16) & 0xFF), b((v >> 8) & 0xFF), b(v & 0xFF)]
}

///|
fn ascii4(s : String) -> Array[Byte] {
  let out : Array[Byte] = []
  for i = 0; i < 4; i = i + 1 {
    out.push(b(s.get_char(i).unwrap().to_int()))
  }
  out
}

///|
fn bytes_of(parts : Array[Array[Byte]]) -> Bytes {
  let mut total = 0
  for p in parts {
    total = total + p.length()
  }
  let fa : FixedArray[Byte] = FixedArray::make(total, b(0))
  let mut off = 0
  for p in parts {
    for i = 0; i < p.length(); i = i + 1 {
      fa[off + i] = p[i]
    }
    off = off + p.length()
  }
  Bytes::from_array(fa)
}

///|
/// Builds a minimal valid WAV: RIFF/RIFX + fmt + (extra chunks) + data. Extra chunks go between fmt and data.
fn build_wav(
  le~ : Bool = true,
  fmt~ : Array[Byte],
  data~ : Array[Byte],
  extras~ : Array[(String, Array[Byte])] = [],
) -> Bytes {
  let mut riff_size = 4 +
    8 +
    fmt.length() +
    8 +
    data.length() +
    data.length() % 2
  for pair in extras {
    riff_size = riff_size + 8 + pair.1.length() + pair.1.length() % 2
  }
  let body : Array[Array[Byte]] = []
  body.push(ascii4(if le { "RIFF" } else { "RIFX" }))
  body.push(if le { le32(riff_size) } else { be32(riff_size) })
  body.push(ascii4("WAVE"))
  body.push(ascii4("fmt "))
  body.push(if le { le32(fmt.length()) } else { be32(fmt.length()) })
  body.push(fmt)
  for pair in extras {
    body.push(ascii4(pair.0))
    body.push(if le { le32(pair.1.length()) } else { be32(pair.1.length()) })
    body.push(pair.1)
    // Pad odd lengths with a zero byte (to build valid input)
    if pair.1.length() % 2 == 1 {
      body.push([b(0)])
    }
  }
  body.push(ascii4("data"))
  body.push(if le { le32(data.length()) } else { be32(data.length()) })
  body.push(data)
  if data.length() % 2 == 1 {
    body.push([b(0)])
  }
  bytes_of(body)
}

///|
/// fmt chunk for 16-bit PCM (little-endian).
fn fmt_pcm16(ch : Int32, rate : Int32) -> Array[Byte] {
  fmt_tag(1, ch, rate, 16)
}

///|
/// fmt chunk for any (tag, bits) (little-endian layout).
fn fmt_tag(tag : Int32, ch : Int32, rate : Int32, bits : Int32) -> Array[Byte] {
  let align = ch * (bits / 8)
  let out : Array[Byte] = []
  out.append(le16(tag))
  out.append(le16(ch))
  out.append(le32(rate))
  out.append(le32(rate * align))
  out.append(le16(align))
  out.append(le16(bits))
  out
}

///|
/// 16-bit PCM fmt chunk in RIFX (big-endian) layout.
fn fmt_pcm16_be(ch : Int32, rate : Int32) -> Array[Byte] {
  let align = ch * 2
  let out : Array[Byte] = []
  out.append(be16(1))
  out.append(be16(ch))
  out.append(be32(rate))
  out.append(be32(rate * align))
  out.append(be16(align))
  out.append(be16(16))
  out
}

///|
/// The 8 little-endian bytes of a Double (independent test-side implementation).
fn f64_bytes(x : Double) -> Array[Byte] {
  let u = Double::reinterpret_as_int64(x).reinterpret_as_uint64()
  let out = le32(u.to_uint().reinterpret_as_int())
  out.append(le32((u >> 32).to_uint().reinterpret_as_int()))
  out
}

///|
/// Catches @wav.WavError; returns None when nothing is raised.
fn err_of(f : () -> Unit raise @wav.WavError) -> @wav.WavError? {
  try {
    f()
    None
  } catch {
    error => Some(error)
  }
}

///|
test "decode reads each format from hand-built bytes" {
  // Values worked out from the format, independent of encode, so a bug
  // shared by encode and decode still fails here
  let f32_tenth = Float::from_double(0.1)
    .reinterpret_as_uint()
    .reinterpret_as_int()
  let cases : Array[(Int32, Int32, Array[Byte], Array[Double])] = [
    // u8 is unsigned around 128
    (1, 8, [b(0), b(128), b(255)], [-1.0, 0.0, 127.0 / 128.0]),
    (
      1,
      16,
      [..le16(16384), ..le16(-32768), ..le16(32767)],
      [0.5, -1.0, 32767.0 / 32768.0],
    ),
    // 0x010000 / 2^23 and 0xFF8000 (-32768) / 2^23
    (
      1,
      24,
      [b(0x00), b(0x00), b(0x01), b(0x00), b(0x80), b(0xFF)],
      [0.0078125, -0.00390625],
    ),
    // 0x04000000 / 2^31
    (1, 32, le32(0x04000000), [0.03125]),
    // 0x3E800000 is 0.25; float32 0.1 decodes to Float(0.1) exactly
    (
      3,
      32,
      [..le32(0x3E800000), ..le32(f32_tenth)],
      [0.25, Float::from_double(0.1).to_double()],
    ),
    (3, 64, f64_bytes(0.1), [0.1]),
  ]
  for case in cases {
    let (tag, bits, data, expected) = case
    let f = @wav.decode(build_wav(fmt=fmt_tag(tag, 1, 8000, bits), data~))
    assert_true(f.samples() == ReadOnlyArray::from_array(expected))
  }
}

///|
/// An EXTENSIBLE fmt chunk for mono 16-bit whose SubFormat GUID ends in `last`;
/// 0x71 makes it KSDATAFORMAT_SUBTYPE_PCM.
fn fmt_extensible_pcm16(last : Int32) -> Array[Byte] {
  let fmt = fmt_tag(0xFFFE, 1, 8000, 16)
  fmt.append(le16(22))
  fmt.append(le16(16))
  fmt.append(le32(4))
  fmt.append(le32(1))
  for
    v in [
      0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, last,
    ] {
    fmt.push(b(v))
  }
  fmt
}

///|
test "decode raises a structured error for each kind of malformed file" {
  let two_bytes = [b(0), b(0)]
  let set = (fmt : Array[Byte], at : Int32, v : Int32) => {
    fmt[at] = b(v)
    fmt
  }
  let fmt_only = bytes_of([
    ascii4("RIFF"),
    le32(4 + 8 + 16),
    ascii4("WAVE"),
    ascii4("fmt "),
    le32(16),
    fmt_pcm16(1, 8000),
  ])
  let tiny_fmt = bytes_of([
    ascii4("RIFF"),
    le32(4 + 8 + 8),
    ascii4("WAVE"),
    ascii4("fmt "),
    le32(8),
    le16(1),
    le16(2),
    le32(22050),
  ])
  let overrun = bytes_of([
    ascii4("RIFF"),
    le32(100),
    ascii4("WAVE"),
    ascii4("data"),
    le32(1000),
    two_bytes,
  ])
  let cases : Array[(String, Bytes, (@wav.WavError) -> Bool)] = [
    ("empty", bytes_of([]), e => e is Truncated(_)),
    (
      "not RIFF",
      bytes_of([ascii4("RIFZ"), le32(4), ascii4("WAVE")]),
      e => e is NotRiff,
    ),
    (
      "not WAVE",
      bytes_of([ascii4("RIFF"), le32(4), ascii4("AVI ")]),
      e => e is NotWave,
    ),
    (
      "no fmt",
      bytes_of([ascii4("RIFF"), le32(4), ascii4("WAVE")]),
      e => e is InvalidFormat("no fmt chunk"),
    ),
    ("no data", fmt_only, e => e is InvalidFormat("no data chunk")),
    ("fmt too small", tiny_fmt, e => e is InvalidFormat(_)),
    ("chunk past the end", overrun, e => e is Truncated(_)),
    (
      "unknown format tag",
      build_wav(fmt=fmt_tag(7, 1, 8000, 16), data=two_bytes),
      e => e is UnsupportedFormat(tag=7, bits=16),
    ),
    (
      "zero channels",
      build_wav(fmt=fmt_tag(1, 0, 8000, 16), data=two_bytes),
      e => e is InvalidFormat(_),
    ),
    (
      "sample rate 0",
      build_wav(fmt=fmt_tag(1, 1, 0, 8), data=two_bytes),
      e => e is InvalidFormat(_),
    ),
    (
      // 2^31 Hz, with a byte rate that agrees: past what encode can write
      "sample rate 2^31",
      build_wav(fmt=fmt_tag(1, 1, -2147483648, 8), data=two_bytes),
      e => e is InvalidFormat(_),
    ),
    (
      "block_align disagrees",
      build_wav(fmt=set(fmt_pcm16(1, 8000), 12, 7), data=two_bytes),
      e => e is InvalidFormat(_),
    ),
    (
      "byte rate disagrees",
      build_wav(fmt=set(fmt_pcm16(1, 8000), 8, 0), data=two_bytes),
      e => e is InvalidFormat(_),
    ),
    (
      "SubFormat GUID is not PCM or float",
      build_wav(fmt=fmt_extensible_pcm16(0x70), data=two_bytes),
      e => e is UnsupportedFormat(tag=0xFFFE, bits=16),
    ),
    (
      "second fmt chunk",
      build_wav(fmt=fmt_pcm16(1, 8000), data=two_bytes, extras=[
        ("fmt ", fmt_pcm16(1, 44100)),
      ]),
      e => e is InvalidFormat("duplicate fmt chunk"),
    ),
    (
      "second data chunk",
      build_wav(fmt=fmt_pcm16(1, 8000), data=two_bytes, extras=[
        ("data", two_bytes),
      ]),
      e => e is InvalidFormat("duplicate data chunk"),
    ),
    (
      "data not frame-aligned",
      build_wav(fmt=fmt_pcm16(1, 8000), data=[b(1), b(2), b(3)]),
      e => e is InvalidFormat(_),
    ),
  ]
  for case in cases {
    let (name, wav, expected) = case
    let error = err_of(() => {
      let _ = @wav.decode(wav)
    })
    guard error is Some(e) && expected(e) else {
      fail("\{name}: wrong outcome")
    }
  }
  // The same EXTENSIBLE chunk with the PCM GUID decodes
  assert_true(
    err_of(() => {
      let _ = @wav.decode(
        build_wav(fmt=fmt_extensible_pcm16(0x71), data=two_bytes),
      )
    })
    is None,
  )
}
