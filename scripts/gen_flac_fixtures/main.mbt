///|
/// Frames every synthetic fixture has: more than one FLAC frame at the block
/// sizes below, and few enough to keep the generated test small.
let frame_count = 256

///|
let work_dir = "_build/flac-fixtures"

///|
let output_path = "codec/flac/encoder_crosscheck_test.mbt"

///|
let vcsl_source = "web/live/public/samples/vcsl/kalimba_g5.flac"

///|
/// One FLAC file a reference encoder writes, and what it exercises.
priv struct Fixture {
  name : String
  about : String
  /// "flac" (libFLAC's command-line encoder), "ffmpeg", or "vcsl", which
  /// re-encodes the first frames of a sample-bank recording with flac
  encoder : String
  channels : Int32
  bits : Int32
  sample_rate : Int32
  args : Array[String]
}

///|
let fixtures : Array[Fixture] = [
  {
    name: "flac_s16_stereo",
    about: "libFLAC -8 at 16 bits: LPC, stereo decorrelation, tags, seek points, padding",
    encoder: "flac",
    channels: 2,
    bits: 16,
    sample_rate: 44100,
    args: [
      "-8", "--blocksize=192", "-T", "TITLE=moondsp", "-S", "4x", "-P", "64",
    ],
  },
  {
    name: "flac_s24_lpc32",
    about: "libFLAC with 32nd-order LPC and an exhaustive model search at 24 bits",
    encoder: "flac",
    channels: 2,
    bits: 24,
    sample_rate: 96000,
    args: ["--lax", "-l", "32", "-e", "-p", "--blocksize=128"],
  },
  {
    name: "flac_s32_mid_side",
    about: "libFLAC at 32 bits with mid/side, whose side channel is 33 bits wide",
    encoder: "flac",
    channels: 2,
    bits: 32,
    sample_rate: 48000,
    args: ["--lax", "-8", "-m", "--blocksize=128"],
  },
  {
    name: "flac_s20_aiff",
    about: "libFLAC at 20 bits, mono, an uncommon sample rate",
    encoder: "flac",
    channels: 1,
    bits: 20,
    sample_rate: 37800,
    args: ["--lax", "-5", "--blocksize=128"],
  },
  {
    name: "ffmpeg_s16_left_side",
    about: "ffmpeg's encoder with left/side stereo",
    encoder: "ffmpeg",
    channels: 2,
    bits: 16,
    sample_rate: 44100,
    args: ["-ch_mode", "left_side", "-frame_size", "64"],
  },
  {
    name: "vcsl_kalimba_g5",
    about: "the first 512 samples of the sample bank's kalimba_g5, a real recording",
    encoder: "vcsl",
    channels: 1,
    bits: 16,
    sample_rate: 48000,
    args: ["-8", "--blocksize=128"],
  },
]

///|
/// A deterministic integer hash of (frame, channel), for the noise segment.
fn hash(i : Int32, c : Int32) -> UInt64 {
  let mut h = i.to_uint64() * 0x9E3779B97F4A7C15UL +
    c.to_uint64() * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 31)) * 0x94D049BB133111EBUL
  h ^ (h >> 29)
}

///|
/// Sample `i` of channel `c`. Four segments give each encoder something
/// different to code: a triangle wave (prediction), a constant (CONSTANT
/// subframes), full-scale noise (VERBATIM or escapes), and a quieter wave with
/// two zero low bits (wasted bits).
fn sample(bits : Int32, c : Int32, i : Int32) -> Int64 {
  let hi = (1L << (bits - 1)) - 1L
  let lo = -hi - 1L
  let period = 64 + 8 * c
  let t = i % period
  let tri = (2 * (2 * t - period).abs() - period).to_int64() *
    (hi / 2L) /
    period.to_int64()
  match i * 4 / frame_count {
    0 => tri
    1 => (c % 3 - 1).to_int64() * (hi / 4L)
    2 =>
      lo +
      (hash(i, c) % (hi - lo + 1L).reinterpret_as_uint64()).reinterpret_as_int64()
    _ => (tri / 2L) >> 2 << 2
  }
}

///|
/// Interleaved little-endian samples of `nbytes` bytes each, sign-extended:
/// the expected bytes in the test, and flac's raw input for whole-byte depths.
fn pcm_le(
  frames : Array[Array[Int64]],
  nbytes : Int32,
  shift~ : Int32 = 0,
) -> Bytes {
  let out = []
  for row in frames {
    for x in row {
      for b in 0..<nbytes {
        out.push(((x << shift >> (8 * b)) & 0xFFL).to_byte())
      }
    }
  }
  Bytes::from_array(out)
}

///|
/// An AIFF file, which carries depths that are not whole bytes: big-endian,
/// left-justified in ceil(bits / 8) bytes.
fn aiff(
  frames : Array[Array[Int64]],
  bits : Int32,
  sample_rate : Int32,
) -> Bytes {
  let nbytes = (bits + 7) / 8
  let shift = 8 * nbytes - bits
  let channels = frames[0].length()
  let out : Array[Byte] = []
  let be = (v : Int64, n : Int32) => {
    for i = n - 1; i >= 0; i = i - 1 {
      out.push(((v >> (8 * i)) & 0xFFL).to_byte())
    }
  }
  let data_size = frames.length() * channels * nbytes
  out.append(b"FORM".to_array())
  be((4 + 8 + 18 + 8 + 8 + data_size).to_int64(), 4)
  out.append(b"AIFFCOMM".to_array())
  be(18, 4)
  be(channels.to_int64(), 2)
  be(frames.length().to_int64(), 4)
  be(bits.to_int64(), 2)
  // The sample rate as an 80-bit extended float: exponent, then mantissa
  let mut exponent = 16383 + 63
  let mut mantissa = sample_rate.to_uint64()
  while mantissa < 1UL << 63 {
    mantissa = mantissa << 1
    exponent -= 1
  }
  be(exponent.to_int64(), 2)
  be(mantissa.reinterpret_as_int64(), 8)
  out.append(b"SSND".to_array())
  be((8 + data_size).to_int64(), 4)
  be(0, 8)
  for row in frames {
    for x in row {
      be(x << shift, nbytes)
    }
  }
  Bytes::from_array(out)
}

///|
fn hex(bytes : Bytes) -> String {
  let buf = StringBuilder()
  for byte in bytes {
    buf.write_string(byte.to_hex())
  }
  buf.to_string()
}

///|
async fn run(program : String, args : Array[String]) -> Unit {
  let _ = @process.run(program, args)
}

///|
/// flac's arguments for `fx`: without the 8 KiB of PADDING flac writes by
/// default, unless the fixture asks for padding itself.
fn flac_args(fx : Fixture) -> Array[String] {
  if fx.args.contains("-P") {
    fx.args
  } else {
    ["--no-padding", ..fx.args]
  }
}

///|
/// Writes `fx`'s FLAC file and returns its path and the samples it encodes.
async fn encode(fx : Fixture) -> (String, Array[Array[Int64]]) {
  let base = "\{work_dir}/\{fx.name}"
  let flac = base + ".flac"
  let nbytes = (fx.bits + 7) / 8
  if fx.encoder == "vcsl" {
    let raw = base + ".s16"
    run("ffmpeg", [
      "-loglevel", "error", "-y", "-i", vcsl_source, "-af", "atrim=end_sample=512",
      "-f", "s16le", "-c:a", "pcm_s16le", raw,
    ])
    let bytes = @fs.read_binary(raw)
    let frames = Array::makei(bytes.length() / 2, i => {
      [
        ((bytes[2 * i].to_int() | (bytes[2 * i + 1].to_int() << 8)) << 16 >> 16).to_int64(),
      ]
    })
    run(
      "flac",
      [
        "-s",
        "-f",
        "--force-raw-format",
        "--endian=little",
        "--sign=signed",
        "--channels=1",
        "--bps=16",
        "--sample-rate=48000",
        ..flac_args(fx),
        "-o",
        flac,
        raw,
      ],
    )
    return (flac, frames)
  }
  let frames = Array::makei(frame_count, i => {
    Array::makei(fx.channels, c => sample(fx.bits, c, i))
  })
  if fx.encoder == "ffmpeg" {
    // ffmpeg reads 16-bit samples as s16 and 24-bit ones left-justified in s32
    let raw = base + ".raw"
    let (format, extra) = if fx.bits == 16 {
      ("s16le", [])
    } else {
      (
        "s32le",
        ["-sample_fmt", "s32", "-bits_per_raw_sample", fx.bits.to_string()],
      )
    }
    @fs.write_binary(
      raw,
      pcm_le(
        frames,
        if fx.bits == 16 {
          2
        } else {
          4
        },
        shift=if fx.bits == 16 { 0 } else { 32 - fx.bits },
      ),
    )
    run(
      "ffmpeg",
      [
        "-loglevel",
        "error",
        "-y",
        "-f",
        format,
        "-ar",
        fx.sample_rate.to_string(),
        "-ac",
        fx.channels.to_string(),
        "-i",
        raw,
        "-c:a",
        "flac",
        ..extra,
        ..fx.args,
        flac,
      ],
    )
    // ffmpeg always writes 8 KiB of PADDING; drop it to keep the test small
    run("metaflac", [
      "--remove", "--block-type=PADDING", "--dont-use-padding", flac,
    ])
  } else if fx.bits % 8 == 0 {
    let raw = base + ".raw"
    @fs.write_binary(raw, pcm_le(frames, nbytes))
    run(
      "flac",
      [
        "-s",
        "-f",
        "--force-raw-format",
        "--endian=little",
        "--sign=signed",
        "--channels=\{fx.channels}",
        "--bps=\{fx.bits}",
        "--sample-rate=\{fx.sample_rate}",
        ..flac_args(fx),
        "-o",
        flac,
        raw,
      ],
    )
  } else {
    let input = base + ".aiff"
    @fs.write_binary(input, aiff(frames, fx.bits, fx.sample_rate))
    run("flac", ["-s", "-f", ..flac_args(fx), "-o", flac, input])
  }
  (flac, frames)
}

///|
async fn main {
  @fs.mkdir(work_dir, recursive=true, allow_existing=true)
  let out = StringBuilder()
  let head =
    $|// Reference-encoder cross-check: FLAC files that libFLAC's flac 1.5 and
    $|// ffmpeg wrote, embedded as hex. Generated by scripts/gen_flac_fixtures; do
    $|// not edit by hand. Regenerate with flac, metaflac, and ffmpeg on PATH:
    $|//   NEW_MOON_MOD=0 moon run scripts/gen_flac_fixtures --target native
    $|//
    $|// Each file's expected samples are the ones its encoder was given, embedded
    $|// as interleaved little-endian integers of ceil(bits / 8) bytes each. The
    $|// test packs the samples decode returns the same way and compares the bytes.
    $|
    $|///|
    $|/// Hex string → Bytes.
    $|fn bytes_of_hex(hex : String) -> Bytes {
    $|  let digit = (i : Int32) => {
    $|    let c = hex.get_char(i).unwrap().to_int()
    $|    if c <= '9'.to_int() { c - '0'.to_int() } else { (c | 0x20) - 'a'.to_int() + 10 }
    $|  }
    $|  Bytes::makei(hex.length() / 2, i => (digit(i * 2) * 16 + digit(i * 2 + 1)).to_byte())
    $|}
    $|
    $|///|
    $|fn check(
    $|  hex : String,
    $|  sample_rate~ : Int32,
    $|  channels~ : Int32,
    $|  bits~ : Int32,
    $|  pcm~ : String,
    $|) -> Unit raise {
    $|  let f = @flac.decode(bytes_of_hex(hex))
    $|  let full = (1L << (bits - 1)).to_double()
    $|  let nbytes = (bits + 7) / 8
    $|  let got = Bytes::makei(f.samples().length() * nbytes, i => {
    $|    let v = (f.samples()[i / nbytes] * full).to_int64()
    $|    ((v >> (8 * (i % nbytes))) & 0xFFL).to_byte()
    $|  })
    $|  assert_eq(
    $|    (f.sample_rate(), f.channels(), f.bits_per_sample(), got),
    $|    (sample_rate, channels, bits, bytes_of_hex(pcm)),
    $|  )
    $|}
  out.write_string(head)
  for fx in fixtures {
    let (flac, frames) = encode(fx)
    let pcm = pcm_le(frames, (fx.bits + 7) / 8)
    let case =
      $|
      $|///|
      $|/// \{fx.about}.
      $|test "encoder \{fx.name}" {
      $|  check(
      $|    "\{hex(@fs.read_binary(flac))}",
      $|    sample_rate=\{fx.sample_rate},
      $|    channels=\{fx.channels},
      $|    bits=\{fx.bits},
      $|    pcm="\{hex(pcm)}",
      $|  )
      $|}
    out.write_string(case)
  }
  @fs.write_text(output_path, out.to_string())
  // Format only this file, as moon fmt would, so regenerating gives no diff
  let _ = @process.run("moonfmt", ["-w", output_path])
  println("wrote \{output_path}")
}
