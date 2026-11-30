// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Decoding in order: metadata, then for each frame its header, subframes,
// and channel decorrelation. The decorrelation formulas (left/side,
// right/side, and mid/side's `mid' = (mid << 1) | (side & 1)`) are checked
// against ffmpeg. A side channel is bps + 1 bits wide (33 at bps 32), so
// subframes decode into Int64.
// `decode_next_block` reads one frame.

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
/// One decoded frame, decorrelated, with `block_size` samples per channel.
priv struct Block {
  block_size : Int32
  channels : Int32
  samples : Array[Array[Int32]]
}

///|
/// Decodes a frame body: one subframe per channel, zero padding to a byte
/// boundary, and the CRC-16. The reader then stands at the next frame.
fn decode_frame_body(
  br : BitReader,
  h : FrameHeader,
  temp : Array[Array[Int64]],
) -> Unit raise FlacError {
  let side_idx = if h.channel_assignment == 8 || h.channel_assignment == 10 {
    1
  } else if h.channel_assignment == 9 {
    0
  } else {
    -1
  }
  for c in 0..<h.channels {
    let cbps = if c == side_idx {
      h.bits_per_sample + 1
    } else {
      h.bits_per_sample
    }
    decode_subframe(br, temp[c], h.block_size, cbps)
  }
  // Zero padding to a byte boundary before the frame's CRC-16
  if !br.is_aligned() {
    let pad = 8 - (br.pos & 7)
    for _ in 0..<pad {
      if br.read_bit() != 0 {
        raise InvalidStream("nonzero padding bit after the subframes")
      }
    }
  }
  br.check()
  let crc_pos = br.pos >> 3
  let expect = br.read_bits64(16).to_int()
  br.check()
  let actual = crc16_range(br.data, h.start_byte, crc_pos)
  if expect != actual {
    raise CrcMismatch("CRC-16")
  }
}

///|
/// Turns the Int64 subframe channels into Int samples by the channel assignment.
fn decorrelate(
  h : FrameHeader,
  temp : Array[Array[Int64]],
) -> Array[Array[Int32]] raise FlacError {
  // A decoded sample must fit the frame's bit depth. Prediction or
  // decorrelation can leave it, in a stream whose CRCs are correct, so decode
  // checks every sample rather than wrapping it into range.
  let hi = (1L << (h.bits_per_sample - 1)) - 1L
  let lo = -hi - 1L
  fn fit(v : Int64) -> Int32 raise FlacError {
    guard v >= lo && v <= hi else {
      raise InvalidStream(
        "sample " +
        v.to_string() +
        " does not fit " +
        h.bits_per_sample.to_string() +
        " bits",
      )
    }
    v.to_int()
  }
  let out : Array[Array[Int32]] = []
  for _ in 0..<h.channels {
    out.push([])
  }
  let assign = h.channel_assignment
  if assign <= 7 {
    for c in 0..<h.channels {
      let t = temp[c]
      for i in 0..<h.block_size {
        out[c].push(fit(t[i]))
      }
    }
  } else if assign == 8 {
    // left / side
    for i in 0..<h.block_size {
      let l = temp[0][i]
      out[0].push(fit(l))
      out[1].push(fit(l - temp[1][i]))
    }
  } else if assign == 9 {
    // side / right
    for i in 0..<h.block_size {
      let r = temp[1][i]
      out[0].push(fit(temp[0][i] + r))
      out[1].push(fit(r))
    }
  } else {
    // mid/side: mid lost its LSB, which equals the LSB of side
    for i in 0..<h.block_size {
      let side = temp[1][i]
      let mid2 = (temp[0][i] << 1) | (side & 1L)
      out[0].push(fit((mid2 + side) >> 1))
      out[1].push(fit((mid2 - side) >> 1))
    }
  }
  out
}

///|
/// Decodes the frame that starts at the reader's position, or returns None at
/// the end of the data. Frames follow each other with nothing between them, so
/// any other bytes there are an error, never skipped.
fn decode_next_block(
  br : BitReader,
  info : StreamInfo,
) -> Block? raise FlacError {
  if br.pos >> 3 >= br.data.length() {
    return None
  }
  let h = parse_frame_header(br, info)
  let temp : Array[Array[Int64]] = []
  for _ in 0..<h.channels {
    temp.push(Array::make(h.block_size, 0L))
  }
  decode_frame_body(br, h, temp)
  Some({
    block_size: h.block_size,
    channels: h.channels,
    samples: decorrelate(h, temp),
  })
}

///|
/// When STREAMINFO records an MD5 (not all zero), checks it: samples interleaved,
/// little-endian, each sign-extended to ceil(bps / 8) bytes (RFC 9639
/// section 8.2), which covers bit depths that are not a multiple of 8.
fn verify_md5(
  info : StreamInfo,
  channels : Array[Array[Int32]],
) -> Unit raise FlacError {
  let mut has_md5 = false
  for i in 0..<info.md5.length() {
    if info.md5.unsafe_get(i).to_int() != 0 {
      has_md5 = true
    }
  }
  if !has_md5 {
    return
  }
  let bps = info.bits_per_sample
  if bps > 32 {
    return
  }
  // A sample of bps bits is sign-extended to ceil(bps / 8) bytes. Its
  // two's-complement Int is already sign-extended, so the low nbytes bytes
  // are the ones to hash; at 8, 16, 24, and 32 bits that is bps / 8 bytes.
  let nbytes = (bps + 7) / 8
  let nch = channels.length()
  if nch == 0 {
    return
  }
  let frames = channels[0].length()
  let ctx = @crypto.MD5::new()
  let buf = @buffer.Buffer()
  for f in 0..<frames {
    for c in 0..<nch {
      let v = channels[c][f]
      for i in 0..<nbytes {
        buf.write_byte(((v >> (8 * i)) & 0xFF).to_byte())
      }
    }
    if buf.length() >= 65536 {
      ctx.update(buf.to_bytes())
      buf.reset()
    }
  }
  if buf.length() > 0 {
    ctx.update(buf.to_bytes())
  }
  let fa = ctx.finalize()
  let dbuf = @buffer.Buffer()
  for i in 0..<fa.length() {
    dbuf.write_byte(fa[i])
  }
  let digest = dbuf.to_bytes()
  if !digest.equal(info.md5) {
    raise Md5Mismatch
  }
}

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
/// - When STREAMINFO records an MD5, the decoded samples must match it.
pub fn decode(data : Bytes) -> FlacFile raise FlacError {
  let meta = parse_metadata(data)
  let info = meta.stream_info
  let br = BitReader(data)
  br.seek(meta.frame_offset * 8)
  let out : Array[Array[Int32]] = []
  for _ in 0..<info.channels {
    out.push([])
  }
  let total = info.total_samples
  let mut decoded : Int64 = 0
  let mut eof = false
  while !eof {
    if total > 0 && decoded >= total {
      break
    }
    match decode_next_block(br, info) {
      None => eof = true
      Some(b) => {
        // With total_samples known, keep only that many
        let take64 = if total > 0 && decoded + b.block_size.to_int64() > total {
          total - decoded
        } else {
          b.block_size.to_int64()
        }
        let take = take64.to_int()
        for c in 0..<b.channels {
          let src = b.samples[c]
          for i in 0..<take {
            out[c].push(src[i])
          }
        }
        decoded += take64
      }
    }
  }
  if total > 0 && decoded < total {
    raise Truncated(
      "STREAMINFO declares " +
      total.to_string() +
      " samples; the frames hold " +
      decoded.to_string(),
    )
  }
  verify_md5(info, out)
  let channels = info.channels
  let scale = 1.0 / (1L << (info.bits_per_sample - 1)).to_double()
  {
    sample_rate: info.sample_rate,
    channels,
    bits_per_sample: info.bits_per_sample,
    samples: ReadOnlyArray::makei(out[0].length() * channels, i => {
      out[i % channels][i / channels].to_double() * scale
    }),
  }
}
