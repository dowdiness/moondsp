// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Decoding in order: metadata, then for each frame its header, subframes,
// and channel decorrelation. The decorrelation formulas (left/side,
// right/side, and mid/side's `mid' = (mid << 1) | (side & 1)`) are checked
// against ffmpeg. A side channel is bps + 1 bits wide (33 at bps 32), so
// subframes decode into Int64.

///|
/// Decoded FLAC content: interleaved samples in [-1, 1), each an integer
/// sample of `bits_per_sample` bits divided by 2^(bits_per_sample - 1).
#derive(Debug)
pub struct FlacFile {
  priv sample_rate : Int32
  priv channels : Int32
  priv bits_per_sample : Int32
  priv samples : ReadOnlyArray[Double]
}

///|
/// Sample rate in Hz.
pub fn FlacFile::sample_rate(self : FlacFile) -> Int32 {
  self.sample_rate
}

///|
/// Channel count. Samples are interleaved by channel.
pub fn FlacFile::channels(self : FlacFile) -> Int32 {
  self.channels
}

///|
/// Interleaved samples; length = frame count × channel count.
pub fn FlacFile::samples(self : FlacFile) -> ReadOnlyArray[Double] {
  self.samples
}

///|
/// The stream's bit depth, 4 to 32. Every sample is a multiple of
/// 2^-(bits_per_sample - 1).
pub fn FlacFile::bits_per_sample(self : FlacFile) -> Int32 {
  self.bits_per_sample
}

///|
/// Frame count (samples per channel).
pub fn FlacFile::frame_count(self : FlacFile) -> Int32 {
  self.samples.length() / self.channels
}

///|
/// Decodes the frame at the start of `frame` into one Int64 array per
/// channel, decorrelated, each sample checked against the bit depth, and
/// returns the data after it.
fn decode_frame(
  frame : BytesView,
  info : StreamInfo,
  remaining : Int64,
) -> (FrameHeader, Array[Array[Int64]], BytesView) raise FlacError {
  let (h, subframes) = parse_frame_header(frame, info)
  // Charge the whole block before allocating any subframe, even when
  // STREAMINFO asks us to discard part of this final block.
  guard h.block_size.to_int64() <= remaining else {
    raise InvalidStream("decoded sample count exceeds limit")
  }
  let br = BitReader(subframes)
  let n = h.block_size
  let bps = info.bits_per_sample
  // A side channel has one more bit
  let chans = match h.layout {
    Independent(count) => Array::makei(count, _ => decode_subframe(br, n, bps))
    LeftSide | MidSide => {
      let first = decode_subframe(br, n, bps)
      [first, decode_subframe(br, n, bps + 1)]
    }
    RightSide => {
      let side = decode_subframe(br, n, bps + 1)
      [side, decode_subframe(br, n, bps)]
    }
  }
  // Zero padding to a byte boundary, then the CRC-16
  while !br.is_aligned() {
    if br.read_bit() != 0 {
      raise InvalidStream("nonzero padding bit after the subframes")
    }
  }
  let after = br.rest()
  guard after is [u16be(stored), .. next] else {
    raise Truncated("frame CRC-16")
  }
  if stored.reinterpret_as_int() != crc(covered(frame, after), 16, 0x8005) {
    raise CrcMismatch("CRC-16")
  }
  match h.layout {
    Independent(_) => ()
    LeftSide => {
      let (left, side) = (chans[0], chans[1])
      for i in 0..<n {
        side[i] = left[i] - side[i]
      }
    }
    RightSide => {
      let (side, right) = (chans[0], chans[1])
      for i in 0..<n {
        side[i] = side[i] + right[i]
      }
    }
    MidSide => {
      // Mid lost its LSB, which equals the LSB of side
      let (mid, side) = (chans[0], chans[1])
      for i in 0..<n {
        let s = side[i]
        let mid2 = (mid[i] << 1) | (s & 1L)
        mid[i] = (mid2 + s) >> 1
        side[i] = (mid2 - s) >> 1
      }
    }
  }
  // A decoded sample must fit the bit depth. Prediction or decorrelation can
  // leave it, in a stream whose CRCs are correct, so decode checks every
  // sample rather than wrapping it into range.
  let hi = (1L << (bps - 1)) - 1L
  let lo = -hi - 1L
  for xs in chans {
    for v in xs {
      guard v >= lo && v <= hi else {
        raise InvalidStream("sample \{v} does not fit \{bps} bits")
      }
    }
  }
  (h, chans, next)
}

///|
/// The number the frame after one numbered `self` with `block_size` samples
/// must have.
fn FrameNumber::next(self : FrameNumber, block_size : Int32) -> FrameNumber {
  match self {
    Index(i) => Index(i + 1L)
    FirstSample(s) => FirstSample(s + block_size.to_int64())
  }
}

///|
/// Maximum total interleaved output samples `decode` will produce (32 Mi
/// samples, ~256 MiB of Double, ~5.8 minutes of 48 kHz stereo). Prevents
/// decompression-bomb OOM from repeated CONSTANT subframes.
const MAX_DECODED_SAMPLES : Int64 = 33_554_432L

///|
/// Decodes a whole FLAC stream.
///
/// - Frames follow the metadata and each other with no bytes between them;
///   decoding never skips ahead to the next sync code, so a damaged frame is an
///   error rather than missing samples.
/// - Every frame has the sample rate, channel count, and bit depth STREAMINFO
///   declares.
/// - When STREAMINFO gives the total sample count, the output has exactly
///   that many frames: fewer is `Truncated`, and bytes after the last needed
///   frame are ignored. Otherwise the frames run to the end of the data.
/// - Frames come in order, none repeated or missing: every frame has the
///   blocking strategy of the first, and its coded number is its index (fixed
///   block size) or the number of samples before it (variable block size).
pub fn decode(data : Bytes) -> FlacFile raise FlacError {
  decode_with_limit(data, MAX_DECODED_SAMPLES)
}

///|
/// Like `decode`, with a tighter budget for interleaved samples and channels.
/// The budget includes any padding samples in the final block.
pub fn decode_with_limit(
  data : Bytes,
  max_samples : Int64,
  max_channels~ : Int32 = 8,
) -> FlacFile raise FlacError {
  let (info, frames) = parse_stream_head(data[:])
  guard info.channels <= max_channels else {
    raise InvalidStream(
      "\{info.channels} channels exceed limit of \{max_channels}",
    )
  }
  let max_samples = max_samples.min(MAX_DECODED_SAMPLES)
  let channels = info.channels.to_int64()
  let max_frames = max_samples / channels
  if info.total_samples is Some(total) && total > max_frames {
    raise InvalidStream(
      "declared sample count exceeds maximum of \{max_samples}",
    )
  }
  let scale = 1.0 / (1L << (info.bits_per_sample - 1)).to_double()
  let out : Array[Double] = []
  let mut rest = frames
  let mut decoded = 0L
  // The number the next frame must have; the first frame's blocking strategy
  // decides which kind, and it must be the first
  let mut expected : FrameNumber? = None
  while (match info.total_samples {
          Some(total) => decoded < total
          None => rest.length() > 0
        }) {
    let (h, chans, next) = decode_frame(rest, info, max_frames - decoded)
    rest = next
    // CRCs cover single frames; the coded numbers show that the frames are
    // the stream's own, in order, with none repeated or missing
    let want = match (expected, h.number) {
      (Some(want), _) => want
      (None, Index(_)) => Index(0L)
      (None, FirstSample(_)) => FirstSample(0L)
    }
    guard h.number == want else {
      raise InvalidStream(
        "frame with \{h.number.describe()} where \{want.describe()} was expected",
      )
    }
    expected = Some(h.number.next(h.block_size))
    // With total_samples known, keep only that many
    let take = match info.total_samples {
      Some(total) if total - decoded < h.block_size.to_int64() =>
        (total - decoded).to_int()
      _ => h.block_size
    }
    for i in 0..<take {
      for xs in chans {
        out.push(xs[i].to_double() * scale)
      }
    }
    decoded += take.to_int64()
  }
  {
    sample_rate: info.sample_rate,
    channels: info.channels,
    bits_per_sample: info.bits_per_sample,
    samples: ReadOnlyArray::from_array(out),
  }
}
