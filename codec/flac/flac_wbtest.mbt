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
  // 2 channels * 16 samples * 2 frames = 64 interleaved samples (exact limit)
  let exact = build_constant_flac(
    channels=2,
    block_size=16,
    frame_count=2,
    total_samples=0L,
  )
  let decoded = decode_with_limit(exact, 64L)
  assert_eq(decoded.samples().length(), 64)
  assert_eq(decoded.frame_count(), 32)

  // 3 frames = 96 interleaved samples > limit of 64 -> InvalidStream
  let over = build_constant_flac(
    channels=2,
    block_size=16,
    frame_count=3,
    total_samples=0L,
  )
  let err : Result[FlacFile, FlacError] = Ok(decode_with_limit(over, 64L)) catch {
    e => Err(e)
  }
  assert_true(err is Err(InvalidStream(_)))
}

///|
test "decode rejects STREAMINFO declaring more samples than MAX_DECODED_SAMPLES" {
  let declared_over = build_constant_flac(
    channels=2,
    block_size=16,
    frame_count=0,
    total_samples=MAX_DECODED_SAMPLES / 2L + 1L,
  )
  let err : Result[FlacFile, FlacError] = Ok(decode(declared_over)) catch {
    e => Err(e)
  }
  assert_true(err is Err(InvalidStream(_)))
}

///|
test "decode rejects CONSTANT-subframe decompression bomb without OOM" {
  // 8 channels * 65535 block_size * 65 frames = 34,078,200 samples > 33,554,432
  // Encoded size is only ~2.3 KB.
  let bomb = build_constant_flac(
    channels=8,
    block_size=65535,
    frame_count=65,
    total_samples=0L,
  )
  assert_true(bomb.length() < 4096)
  let err : Result[FlacFile, FlacError] = Ok(decode(bomb)) catch { e => Err(e) }
  assert_true(err is Err(InvalidStream(_)))
}

///|
test "a tiny declared total cannot hide an oversized CONSTANT block" {
  let padded = build_constant_flac(
    channels=2,
    block_size=65535,
    frame_count=1,
    total_samples=1L,
  )
  let err : Result[FlacFile, FlacError] = Ok(decode_with_limit(padded, 2L)) catch {
    e => Err(e)
  }
  assert_true(err is Err(InvalidStream(_)))
}
