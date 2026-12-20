///|
fn push_coded_number(buf : Array[Byte], value : Int32) -> Unit {
  if value < 0x80 {
    buf.push(value.to_byte())
  } else {
    buf.push((0xC0 | (value >> 6)).to_byte())
    buf.push((0x80 | (value & 0x3F)).to_byte())
  }
}

///|
/// Builds a valid 16-bit, 48 kHz FLAC stream made of CONSTANT-0 subframes.
fn build_constant_flac(
  channels~ : Int32,
  block_size~ : Int32,
  frame_count~ : Int32,
  total_samples~ : Int64,
) -> Bytes {
  let out : Array[Byte] = []
  // "fLaC" marker
  out.push(b'f')
  out.push(b'L')
  out.push(b'a')
  out.push(b'C')
  // Last metadata block (1) | STREAMINFO (0), length = 34
  out.push(0x80)
  out.push(0x00)
  out.push(0x00)
  out.push(0x22)
  // min_block_size, max_block_size (u16be each)
  out.push(((block_size >> 8) & 0xFF).to_byte())
  out.push((block_size & 0xFF).to_byte())
  out.push(((block_size >> 8) & 0xFF).to_byte())
  out.push((block_size & 0xFF).to_byte())
  // min_frame_size, max_frame_size (u24be each, 0 = unknown)
  for _ in 0..<6 {
    out.push(0x00)
  }
  // sample_rate=48000 (20b), channels-1 (3b), bits-1=15 (5b), total_samples (36b)
  let sr = 48000
  let bps_m1 = 15
  out.push(((sr >> 12) & 0xFF).to_byte())
  out.push(((sr >> 4) & 0xFF).to_byte())
  out.push(
    (((sr & 0xF) << 4) | (((channels - 1) & 0x7) << 1) | ((bps_m1 >> 4) & 0x1)).to_byte(),
  )
  out.push(
    (((bps_m1 & 0xF) << 4) | ((total_samples >> 32) & 0xFL).to_int()).to_byte(),
  )
  out.push(((total_samples >> 24) & 0xFFL).to_int().to_byte())
  out.push(((total_samples >> 16) & 0xFFL).to_int().to_byte())
  out.push(((total_samples >> 8) & 0xFFL).to_int().to_byte())
  out.push((total_samples & 0xFFL).to_int().to_byte())
  // MD5 (16 zero bytes)
  for _ in 0..<16 {
    out.push(0x00)
  }
  for idx in 0..<frame_count {
    let frame : Array[Byte] = []
    // Sync code (14b) + reserved (0) + fixed blocking strategy (0)
    frame.push(0xFF)
    frame.push(0xF8)
    // block_size code = 7 (16-bit ext), sample_rate code = 10 (48000 Hz)
    frame.push(0x7A)
    // independent channels (channels - 1), bit depth code = 4 (16-bit), reserved = 0
    frame.push((((channels - 1) << 4) | (4 << 1)).to_byte())
    push_coded_number(frame, idx)
    let bs_m1 = block_size - 1
    frame.push(((bs_m1 >> 8) & 0xFF).to_byte())
    frame.push((bs_m1 & 0xFF).to_byte())
    let hdr_bytes = Bytes::from_array(frame)
    frame.push(crc(hdr_bytes[:], 8, 0x07).to_byte())
    // Each channel: CONSTANT subframe (0x00) + 16-bit sample 0 (0x00, 0x00)
    for _ in 0..<channels {
      frame.push(0x00)
      frame.push(0x00)
      frame.push(0x00)
    }
    let body_bytes = Bytes::from_array(frame)
    let crc16 = crc(body_bytes[:], 16, 0x8005)
    frame.push(((crc16 >> 8) & 0xFF).to_byte())
    frame.push((crc16 & 0xFF).to_byte())
    for b in frame {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
test "decode_with_limit accepts stream at exact limit and rejects repeated CONSTANT overflow" {
  @cqc.check(
    (c : ExactFlacLimitCase) => {
      let channels = c.channels.0
      let block_size = c.block_size.0
      let frame_count = c.frame_count.0
      let exact_samples = channels.to_int64() *
        block_size.to_int64() *
        frame_count.to_int64()
      let exact = build_constant_flac(
        channels~,
        block_size~,
        frame_count~,
        total_samples=0L,
      )
      let decoded = decode_with_limit(exact, exact_samples)
      assert_eq(decoded.samples().length(), exact_samples.to_int())
      assert_eq(decoded.frame_count(), block_size * frame_count)
      let over = build_constant_flac(
        channels~,
        block_size~,
        frame_count=frame_count + 1,
        total_samples=0L,
      )
      let err : Result[FlacFile, FlacError] = Ok(
        decode_with_limit(over, exact_samples),
      ) catch {
        e => Err(e)
      }
      assert_true(err is Err(InvalidStream(_)))
      true
    },
    count=40,
  )
}

///|
test "decode rejects STREAMINFO declaring more samples than MAX_DECODED_SAMPLES" {
  @cqc.check(
    (c : OverDeclaredStreamCase) => {
      let channels = c.channels.0
      let extra = c.extra.0
      let declared_over = build_constant_flac(
        channels~,
        block_size=16,
        frame_count=0,
        total_samples=MAX_DECODED_SAMPLES / channels.to_int64() + extra,
      )
      let err : Result[FlacFile, FlacError] = Ok(decode(declared_over)) catch {
        e => Err(e)
      }
      assert_true(err is Err(InvalidStream(_)))
      true
    },
    count=40,
  )
}

///|
test "decode rejects CONSTANT-subframe decompression bomb without OOM" {
  @cqc.check(
    (c : DecompBombCase) => {
      let channels = c.channels.0
      let block_size = c.block_size.0
      let per_frame = channels.to_int64() * block_size.to_int64()
      let frame_count = (MAX_DECODED_SAMPLES / per_frame + 1L).to_int()
      let bomb = build_constant_flac(
        channels~,
        block_size~,
        frame_count~,
        total_samples=0L,
      )
      assert_true(bomb.length() < 8192)
      let err : Result[FlacFile, FlacError] = Ok(decode(bomb)) catch {
        e => Err(e)
      }
      assert_true(err is Err(InvalidStream(_)))
      true
    },
    count=20,
  )
}

///|
test "a tiny declared total cannot hide an oversized CONSTANT block" {
  @cqc.check(
    (c : OversizedConstantCase) => {
      let channels = c.channels.0
      let block_size = c.block_size.0
      let declared_total = c.declared_total.0
      let limit = declared_total * channels.to_int64()
      let padded = build_constant_flac(
        channels~,
        block_size~,
        frame_count=1,
        total_samples=declared_total,
      )
      let err : Result[FlacFile, FlacError] = Ok(
        decode_with_limit(padded, limit),
      ) catch {
        e => Err(e)
      }
      assert_true(err is Err(InvalidStream(_)))
      true
    },
    count=40,
  )
}

///|
#derive(Debug)
priv struct FlacChannels(Int32)

///|
impl @cqc.Arbitrary for FlacChannels with fn arbitrary(size, rs) {
  FlacChannels(@cqc.int_range(1, 8, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for FlacChannels with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => FlacChannels(v))
}

///|
#derive(Debug)
priv struct FlacChannels4To8(Int32)

///|
impl @cqc.Arbitrary for FlacChannels4To8 with fn arbitrary(size, rs) {
  FlacChannels4To8(@cqc.int_range(4, 8, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for FlacChannels4To8 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 4)
  .filter(d => d >= 0)
  .map(d => FlacChannels4To8(4 + d))
}

///|
#derive(Debug)
priv struct FlacChannels1To4(Int32)

///|
impl @cqc.Arbitrary for FlacChannels1To4 with fn arbitrary(size, rs) {
  FlacChannels1To4(@cqc.int_range(1, 4, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for FlacChannels1To4 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => FlacChannels1To4(v))
}

///|
#derive(Debug)
priv struct SmallFlacBlock(Int32)

///|
impl @cqc.Arbitrary for SmallFlacBlock with fn arbitrary(size, rs) {
  SmallFlacBlock(@cqc.int_range(16, 64, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SmallFlacBlock with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 16)
  .filter(d => d >= 0)
  .map(d => SmallFlacBlock(16 + d))
}

///|
#derive(Debug)
priv struct BombFlacBlock(Int32)

///|
impl @cqc.Arbitrary for BombFlacBlock with fn arbitrary(size, rs) {
  BombFlacBlock(@cqc.int_range(65500, 65535, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for BombFlacBlock with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 65500)
  .filter(d => d >= 0)
  .map(d => BombFlacBlock(65500 + d))
}

///|
#derive(Debug)
priv struct OversizedFlacBlock(Int32)

///|
impl @cqc.Arbitrary for OversizedFlacBlock with fn arbitrary(size, rs) {
  OversizedFlacBlock(@cqc.int_range(1024, 65535, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for OversizedFlacBlock with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1024)
  .filter(d => d >= 0)
  .map(d => OversizedFlacBlock(1024 + d))
}

///|
#derive(Debug)
priv struct SmallFlacFrames(Int32)

///|
impl @cqc.Arbitrary for SmallFlacFrames with fn arbitrary(size, rs) {
  SmallFlacFrames(@cqc.int_range(1, 4, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SmallFlacFrames with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => SmallFlacFrames(v))
}

///|
#derive(Debug)
priv struct ExtraDeclaredSamples(Int64)

///|
impl @cqc.Arbitrary for ExtraDeclaredSamples with fn arbitrary(size, rs) {
  ExtraDeclaredSamples(
    @cqc.int_range(1, 100000, inclusive=true)
    .map(v => v.to_int64())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for ExtraDeclaredSamples with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 1L)
  .map(v => ExtraDeclaredSamples(v))
}

///|
#derive(Debug)
priv struct SmallDeclaredTotal(Int64)

///|
impl @cqc.Arbitrary for SmallDeclaredTotal with fn arbitrary(size, rs) {
  SmallDeclaredTotal(
    @cqc.int_range(1, 8, inclusive=true).map(v => v.to_int64()).run(size, rs),
  )
}

///|
impl @cqc.Shrink for SmallDeclaredTotal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 1L)
  .map(v => SmallDeclaredTotal(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ExactFlacLimitCase {
  channels : FlacChannels
  block_size : SmallFlacBlock
  frame_count : SmallFlacFrames
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OverDeclaredStreamCase {
  channels : FlacChannels
  extra : ExtraDeclaredSamples
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct DecompBombCase {
  channels : FlacChannels4To8
  block_size : BombFlacBlock
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OversizedConstantCase {
  channels : FlacChannels1To4
  block_size : OversizedFlacBlock
  declared_total : SmallDeclaredTotal
}
