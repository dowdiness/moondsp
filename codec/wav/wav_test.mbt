// Black-box tests: only @wav's public API. The byte builders here are an independent implementation,
// so they and the code under test check each other; properties and examples share the builders.

///|
#derive(Debug)
priv struct WavBudgetCase {
  channels : Int32
  frames : Int32
}

///|
impl @feat.Enumerable for WavBudgetCase with fn enumerate() {
  let cases : Array[WavBudgetCase] = []
  for channels in 1..<=6 {
    for frames in 1..<=8 {
      cases.push(WavBudgetCase::{ channels, frames, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "WAV decode budget counts interleaved samples" {
  @feat.small_check_error(
    (c : WavBudgetCase) => {
      let total = c.channels * c.frames
      let samples = Array::makei(total, i => (i % 4).to_double() * 0.25)
      let bytes = @wav.encode(
        format=PcmU8,
        sample_rate=48000,
        channels=c.channels,
        samples~,
      )
      assert_eq(
        @wav.decode_with_limit(bytes, total.to_int64()).frame_count(),
        c.frames,
      )
      let err : Result[@wav.WaveFile, @wav.WavError] = Ok(
        @wav.decode_with_limit(bytes, (total - 1).to_int64()),
      ) catch {
        e => Err(e)
      }
      assert_true(err is Err(DataTooLarge))
    },
    max_size=48,
  )
}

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
  Array::makei(4, i => b(s.get_char(i).unwrap().to_int()))
}

///|
fn bytes_of(parts : Array[Array[Byte]]) -> Bytes {
  Bytes::from_iter(parts.iter().flat_map(p => p.iter()))
}

///|
/// Builds a minimal valid WAV: RIFF/RIFX + fmt + (extra chunks) + data. Extra chunks go between fmt and data.
fn build_wav(
  le~ : Bool = true,
  fmt~ : Array[Byte],
  data~ : Array[Byte],
  extras~ : Array[(String, Array[Byte])] = [],
) -> Bytes {
  let u32 = if le { le32 } else { be32 }
  let body = ascii4("WAVE")
  for (id, payload) in [("fmt ", fmt), ..extras, ("data", data)] {
    body.append(ascii4(id))
    body.append(u32(payload.length()))
    body.append(payload)
    if payload.length() % 2 == 1 {
      body.push(b(0))
    }
  }
  bytes_of([ascii4(if le { "RIFF" } else { "RIFX" }), u32(body.length()), body])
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
  [
    ..le16(tag),
    ..le16(ch),
    ..le32(rate),
    ..le32(rate * align),
    ..le16(align),
    ..le16(bits),
  ]
}

///|
/// 16-bit PCM fmt chunk in RIFX (big-endian) layout.
fn fmt_pcm16_be(ch : Int32, rate : Int32) -> Array[Byte] {
  let align = ch * 2
  [
    ..be16(1),
    ..be16(ch),
    ..be32(rate),
    ..be32(rate * align),
    ..be16(align),
    ..be16(16),
  ]
}

///|
/// The 8 little-endian bytes of a Double (independent test-side implementation).
fn f64_bytes(x : Double) -> Array[Byte] {
  let u = Double::reinterpret_as_int64(x).reinterpret_as_uint64()
  [
    ..le32(u.to_uint().reinterpret_as_int()),
    ..le32((u >> 32).to_uint().reinterpret_as_int()),
  ]
}

///|
test "decode reads PCM edge values from hand-built bytes" {
  // Values worked out from the format, independent of encode, so a bug
  // shared by encode and decode still fails here. PCM16 and float decoding
  // are covered independently by spec 4 and spec 5, respectively.
  let cases : Array[(Int32, Int32, Array[Byte], Array[Double])] = [
    // u8 is unsigned around 128
    (1, 8, [b(0), b(128), b(255)], [-1.0, 0.0, 127.0 / 128.0]),
    // 0x010000 / 2^23 and 0xFF8000 (-32768) / 2^23
    (
      1,
      24,
      [b(0x00), b(0x00), b(0x01), b(0x00), b(0x80), b(0xFF)],
      [0.0078125, -0.00390625],
    ),
    // 0x04000000 / 2^31
    (1, 32, le32(0x04000000), [0.03125]),
  ]
  for (tag, bits, data, expected) in cases {
    let f = @wav.decode(build_wav(fmt=fmt_tag(tag, 1, 8000, bits), data~))
    assert_eq(f.samples(), ReadOnlyArray::from_array(expected))
  }
}

///|
/// An EXTENSIBLE fmt chunk for mono 16-bit whose SubFormat GUID ends in `last`;
/// 0x71 makes it KSDATAFORMAT_SUBTYPE_PCM.
fn fmt_extensible_pcm16(last : Int32) -> Array[Byte] {
  [
    ..fmt_tag(0xFFFE, 1, 8000, 16),
    ..le16(22),
    ..le16(16),
    ..le32(4),
    ..le32(1),
    ..b"\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B",
    b(last),
  ]
}

///|
test "decode raises a structured error for each kind of malformed file" {
  // Keep rejection rules and error variants that spec 5's consistency check
  // cannot establish, including partial frames whose trailing bytes could be
  // silently dropped. Invalid channels and rates belong in spec 5.
  let two_bytes = [b(0), b(0)]
  let set = (fmt : Array[Byte], at : Int32, v : Int32) => {
    fmt[at] = b(v)
    fmt
  }
  let fmt_only = bytes_of([
    [..b"RIFF", ..le32(28), ..b"WAVEfmt "],
    le32(16),
    fmt_pcm16(1, 8000),
  ])
  let tiny_fmt = bytes_of([
    [..b"RIFF", ..le32(20), ..b"WAVEfmt ", ..le32(8)],
    [..le16(1), ..le16(2), ..le32(22050)],
  ])
  let overrun = bytes_of([
    [..b"RIFF", ..le32(100), ..b"WAVEdata", ..le32(1000)],
    two_bytes,
  ])
  let cases : Array[(String, Bytes, (@wav.WavError) -> Bool)] = [
    ("not RIFF", b"RIFZ\x04\x00\x00\x00WAVE", e => e is NotRiff),
    ("not WAVE", b"RIFF\x04\x00\x00\x00AVI ", e => e is NotWave),
    (
      "no fmt",
      b"RIFF\x04\x00\x00\x00WAVE",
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
  for (name, wav, expected) in cases {
    let error = try {
      let _ = @wav.decode(wav)
      None
    } catch {
      e => Some(e)
    }
    guard error is Some(e) && expected(e) else {
      fail("\{name}: wrong outcome")
    }
  }
}
