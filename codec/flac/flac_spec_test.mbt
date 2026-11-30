// The specification of codec/flac, written as QuickCheck properties.
//
// Each test "spec N: ..." states one rule of the contract. The streams come
// from a FLAC writer in this file that follows RFC 9639 on its own: it picks
// frame header codes, channel decorrelation, subframe types, wasted bits,
// predictors, Rice partitions, and escapes at random, and computes the CRCs
// itself. Expected samples are the integers the writer encoded, divided by
// 2^(bits_per_sample - 1); nothing is taken from the code under test. Where
// the contract decides which FlacError a stream raises, the spec names it.
//
// 1. decode returns exactly the samples a valid stream encodes, with its
//    sample rate, channel count, and bit depth.
// 2. A change to any byte of a frame raises CrcMismatch, InvalidStream, or
//    Truncated: the CRC-8 and CRC-16 cover every byte of it.
// 3. Frames come in order: a frame whose coded number is not its place, as
//    a repeated, moved, or missing frame's is, raises InvalidStream, though
//    its CRCs are correct.
// 4. STREAMINFO's total sample count bounds the output: with it, a stream cut
//    short raises Truncated and bytes after the frames are ignored; without
//    it, a cut between frames is a shorter stream, and the frames must run
//    exactly to the end of the data.
// 5. decode is total: any bytes either raise FlacError or give a consistent
//    FlacFile, with each sample on the grid of its bit depth.
// 6. A frame that does not fit STREAMINFO raises InvalidStream, even with
//    correct CRCs: a header stating another sample rate, channel count, or bit
//    depth, or a sample outside the bit depth, which prediction or stereo
//    decorrelation can produce and decode never wraps back.
// 7. The stream head follows RFC 9639 section 8: another marker raises
//    NotFlac and a shorter one Truncated; STREAMINFO must be the first block
//    and the only one, and type 127 is forbidden (InvalidStream).
// 8. A subframe field RFC 9639 forbids raises InvalidStream: a negative LPC
//    shift, or as many wasted bits as the subframe has bits.
//
// The test "the generated streams make every RFC 9639 choice" checks that
// the writer reaches every code and coding these specs depend on.

///|
/// One frame: its samples per channel and the writer's choices for it.
priv struct Frame {
  samples : Array[Array[Int64]]
  /// 0..7 independent channels, 8 left/side, 9 side/right, 10 mid/side
  assignment : Int32
  /// Seeds the per-frame choices: header codes, subframe types, partitions.
  seed : UInt64
  /// Codes every subframe with a predictor that predicts 0, so its residuals
  /// are the samples themselves and reach the stream unchanged: FIXED order 0
  /// for Some(0), or LPC order 1 with coefficient 0 and this shift (specs 6, 8)
  zero_predictor : Int32?
  /// Codes every subframe as CONSTANT with as many wasted bits as it has bits,
  /// which RFC 9639 forbids (spec 8)
  no_bits_left : Bool
  /// The coded number the header states instead of the frame's own (spec 3)
  coded : Int64?
}

///|
/// A short form, since QuickCheck renders every case it generates: the frame's
/// size, its choices, and the first samples of each channel.
impl @debug.Debug for Frame with fn to_repr(self) {
  let heads = self.samples.map(c => c[0:@cmp.minimum(4, c.length())].to_owned())
  @debug.Repr(
    "\{self.samples[0].length()} samples, assignment \{self.assignment}, seed \{self.seed}, starting " +
    @debug.to_string(heads),
  )
}

///|
#derive(Debug)
priv struct Stream {
  sample_rate : Int32
  /// The rate frame headers state; STREAMINFO's except in spec 6
  frame_rate : Int32
  channels : Int32
  bits : Int32
  /// The bit depth frame headers state; `bits` except in spec 6
  frame_bits : Int32
  variable : Bool
  frames : Array[Frame]
  total_known : Bool
  /// PADDING and reserved-type blocks before the frames
  extra_blocks : Int32
}

///|
fn Stream::frame_count(self : Stream) -> Int32 {
  let mut n = 0
  for f in self.frames {
    n += f.samples[0].length()
  }
  n
}

///|
/// The stream at no more than 30 bits, each sample shifted right to fit, so a
/// side channel's residuals of up to 31 bits fit an escaped partition.
fn Stream::narrowed(self : Stream) -> Stream {
  let bits = @cmp.minimum(self.bits, 30)
  let frames = self.frames.map(f => {
    ..f,
    samples: f.samples.map(c => c.map(x => x >> (self.bits - bits))),
  })
  { ..self, bits, frame_bits: bits, frames, }
}

///|
/// The samples decode must return: interleaved, each integer / 2^(bits - 1).
fn Stream::expected(self : Stream) -> Array[Double] {
  let full = (1L << (self.bits - 1)).to_double()
  let out = []
  for f in self.frames {
    for i in 0..<f.samples[0].length() {
      for c in 0..<self.channels {
        out.push(f.samples[c][i].to_double() / full)
      }
    }
  }
  out
}

// A FLAC writer, MSB first (RFC 9639)

///|
priv struct BitWriter {
  bytes : Array[Byte]
  mut acc : Int32
  mut nbits : Int32
  /// The RFC 9639 choices the writer made, for the coverage test
  choices : Map[String, Int32]
}

///|
fn BitWriter::BitWriter() -> BitWriter {
  { bytes: [], acc: 0, nbits: 0, choices: {}, }
}

///|
/// Records that the stream uses `choice`.
fn BitWriter::chose(self : BitWriter, choice : String) -> Unit {
  self.choices[choice] = self.choices.get(choice).unwrap_or(0) + 1
}

///|
/// Writes the low `n` bits of `v`, most significant first.
fn BitWriter::put(self : BitWriter, v : Int64, n : Int32) -> Unit {
  for i = n - 1; i >= 0; i = i - 1 {
    self.acc = (self.acc << 1) | ((v >> i) & 1L).to_int()
    self.nbits += 1
    if self.nbits == 8 {
      self.bytes.push(self.acc.to_byte())
      self.acc = 0
      self.nbits = 0
    }
  }
}

///|
fn BitWriter::unary(self : BitWriter, q : Int64) -> Unit {
  for _ in 0L..<q {
    self.put(0, 1)
  }
  self.put(1, 1)
}

///|
fn BitWriter::align(self : BitWriter) -> Unit {
  while self.nbits != 0 {
    self.put(0, 1)
  }
}

///|
/// The `width`-bit CRC of `bytes[start:]`: MSB first, initial 0, no final XOR.
fn crc(
  bytes : Array[Byte],
  start : Int32,
  width : Int32,
  poly : Int32,
) -> Int64 {
  let mut c = 0
  for b in bytes[start:] {
    c = c ^ (b.to_int() << (width - 8))
    for _ in 0..<8 {
      c = (c << 1) ^ (if ((c >> (width - 1)) & 1) != 0 { poly } else { 0 })
      c = c & ((1 << width) - 1)
    }
  }
  c.to_int64()
}

///|
/// Bits needed for `v` as a signed integer, 1 to 64.
fn signed_width(v : Int64) -> Int32 {
  let mut n = 1
  // At n = 64 the bounds would wrap; every Int64 fits 64 bits
  while n < 64 && (v < -(1L << (n - 1)) || v >= 1L << (n - 1)) {
    n += 1
  }
  n
}

///|
fn zigzag(r : Int64) -> Int64 {
  if r >= 0L {
    r << 1
  } else {
    (-r << 1) - 1L
  }
}

///|
/// The coded frame or sample number: UTF-8-shaped, up to 36 bits.
fn put_coded_number(w : BitWriter, v : Int64) -> Unit {
  if v < 0x80L {
    w.chose("coded number 1 byte")
    w.put(v, 8)
    return
  }
  let mut n = 2
  while v >= 1L << (7 - n + 6 * (n - 1)) {
    n += 1
  }
  w.chose("coded number \{n} bytes")
  let lead = (0xFF << (8 - n)) & 0xFF
  w.put(lead.to_int64() | (v >> (6 * (n - 1))), 8)
  for i = n - 2; i >= 0; i = i - 1 {
    w.put(0x80L | ((v >> (6 * i)) & 0x3FL), 8)
  }
}

///|
/// Writes the residual section after `order` warm-up samples: a random
/// partition order and coding method, and per partition a Rice parameter or an
/// escape to raw two's-complement values.
fn write_residuals(
  w : BitWriter,
  rs : @splitmix.RandomState,
  residual : Array[Int64],
  block_size : Int32,
  order : Int32,
) -> Unit {
  // The largest partition order the block allows
  let mut max_porder = 0
  while max_porder < 8 &&
        block_size % (1 << (max_porder + 1)) == 0 &&
        block_size >> (max_porder + 1) >= order {
    max_porder += 1
  }
  let porder = rs.next_positive_int() % (max_porder + 1)
  let rice2 = rs.next_positive_int() % 2 == 1
  let param_bits = if rice2 { 5 } else { 4 }
  let escape = (1 << param_bits) - 1
  w.chose(if rice2 { "Rice2" } else { "Rice" })
  if porder > 0 {
    w.chose("partition order above 0")
  }
  w.put(if rice2 { 1 } else { 0 }, 2)
  w.put(porder.to_int64(), 4)
  let psize = block_size >> porder
  let mut idx = order
  for p in 0..<(1 << porder) {
    let size = if p == 0 { psize - order } else { psize }
    let part = residual[idx:idx + size]
    let mut width = 0
    let mut zmax = 0L
    for r in part {
      width = @cmp.maximum(width, signed_width(r))
      zmax = @cmp.maximum(zmax, zigzag(r))
    }
    let mut zbits = 0
    while zmax >> zbits > 0L {
      zbits += 1
    }
    let param = @cmp.maximum(0, zbits - rs.next_positive_int() % 4)
    if param < escape && rs.next_positive_int() % 4 != 0 {
      w.put(param.to_int64(), param_bits)
      for r in part {
        let z = zigzag(r)
        w.unary(z >> param)
        w.put(z, param)
      }
    } else {
      // Escape: raw two's-complement residuals of a fixed width
      // Width 0 holds a partition of zeros; an empty one takes any width
      let raw = if part.length() == 0 {
        rs.next_positive_int() % 32
      } else if part.all(r => r == 0L) && rs.next_positive_int() % 2 == 0 {
        0
      } else {
        width
      }
      w.chose(if raw == 0 { "escape of width 0" } else { "escape" })
      w.put(escape.to_int64(), param_bits)
      w.put(raw.to_int64(), 5)
      for r in part {
        w.put(r, raw)
      }
    }
    idx += size
  }
}

///|
/// The residuals of a linear predictor (`x[i] - (Σ coeffs[j] * x[i-1-j]) >>
/// shift`, a negative shift shifting left), or None when one is wider than an
/// escaped partition (31 bits).
fn residuals_of(
  xs : Array[Int64],
  coeffs : Array[Int64],
  shift : Int32,
) -> Array[Int64]? {
  let out = Array::make(xs.length(), 0L)
  for i in coeffs.length()..<xs.length() {
    let mut acc = 0L
    for j, c in coeffs {
      acc += c * xs[i - 1 - j]
    }
    let r = xs[i] - (if shift >= 0 { acc >> shift } else { acc << -shift })
    guard signed_width(r) <= 31 else { return None }
    out[i] = r
  }
  Some(out)
}

///|
/// The FIXED predictors of orders 0 to 4 (RFC 9639 section 9.2.5).
let fixed_predictors : Array[Array[Int64]] = [
  [],
  [1],
  [2, -1],
  [3, -3, 1],
  [4, -6, 4, -1],
]

///|
/// Writes one subframe of `cbps` bits for the samples `xs`.
fn write_subframe(
  w : BitWriter,
  rs : @splitmix.RandomState,
  xs : Array[Int64],
  cbps : Int32,
  zero_predictor : Int32?,
) -> Unit {
  let n = xs.length()
  // Wasted bits: the trailing zeros every sample shares, up to cbps - 1
  let mut shared = cbps - 1
  for x in xs {
    let mut t = 0
    while t < shared && ((x >> t) & 1L) == 0L {
      t += 1
    }
    shared = t
  }
  let k = if zero_predictor is Some(_) {
    0
  } else {
    rs.next_positive_int() % (shared + 1)
  }
  let eff = cbps - k
  let ys = xs.map(x => x >> k)
  let constant = ys.all(y => y == ys[0])
  let choice = rs.next_positive_int() % 4
  // A predictor: its type code, coefficients, shift, and coefficient precision
  let predictor = if zero_predictor is Some(shift) {
    if shift == 0 {
      Some((8, fixed_predictors[0], 0, 0))
    } else {
      Some((32, [0L], shift, 1))
    }
  } else if choice == 2 {
    let order = rs.next_positive_int() % (@cmp.minimum(4, n) + 1)
    Some((8 + order, fixed_predictors[order], 0, 0))
  } else if choice == 3 {
    let order = 1 + rs.next_positive_int() % @cmp.minimum(32, n)
    let precision = 1 + rs.next_positive_int() % 15
    let shift = rs.next_positive_int() % 16
    let coeffs = Array::makei(order, _ => {
      (rs.next_positive_int() % (1 << precision) - (1 << (precision - 1))).to_int64()
    })
    Some((31 + order, coeffs, shift, precision))
  } else {
    None
  }
  let residual = predictor.bind(p => residuals_of(ys, p.1, p.2))
  // Type: 0 CONSTANT, 1 VERBATIM, 8 + order FIXED, 31 + order LPC
  let header_type = match (predictor, residual) {
    (Some((t, _, _, _)), Some(_)) => t
    _ if choice == 0 && constant => 0
    _ => 1
  }
  w.chose(
    match (header_type, predictor) {
      (0, _) => "CONSTANT"
      (1, _) => "VERBATIM"
      (t, _) if t < 32 => "FIXED order \{t - 8}"
      (t, _) => if t == 63 { "LPC order 32" } else { "LPC" }
    },
  )
  if k > 0 {
    w.chose("wasted bits")
  }
  w.put(0, 1)
  w.put(header_type.to_int64(), 6)
  if k > 0 {
    w.put(1, 1)
    w.unary((k - 1).to_int64())
  } else {
    w.put(0, 1)
  }
  match (header_type, predictor, residual) {
    (0, _, _) => w.put(ys[0], eff)
    (_, Some((t, coeffs, shift, precision)), Some(residual)) => {
      for i in 0..<coeffs.length() {
        w.put(ys[i], eff)
      }
      if t >= 32 {
        w.put((precision - 1).to_int64(), 4)
        w.put(shift.to_int64(), 5)
        for c in coeffs {
          w.put(c, precision)
        }
      }
      write_residuals(w, rs, residual, n, coeffs.length())
    }
    _ =>
      for y in ys {
        w.put(y, eff)
      }
  }
}

///|
/// The sample rates codes 1 to 11 name (RFC 9639 section 9.1.2).
let fixed_rates : Array[Int32] = [
  0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000,
]

///|
/// The block sizes codes 1 to 5 and 8 to 15 name (RFC 9639 section 9.1.1).
let fixed_block_sizes : Array[Int32] = [
  0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768,
]

///|
/// The bit depths codes 1 to 7 name (RFC 9639 section 9.1.4).
let fixed_bit_depths : Array[Int32] = [0, 8, 12, 0, 16, 20, 24, 32]

///|
/// Writes one frame starting at `first_sample`.
fn write_frame(
  w : BitWriter,
  s : Stream,
  f : Frame,
  index : Int32,
  first_sample : Int64,
) -> Unit {
  let rs = @splitmix.RandomState(seed=f.seed)
  let start = w.bytes.length()
  let bs = f.samples[0].length()
  // Each field: a code that names the value, or one whose extension field
  // after the coded number holds it, as (code, extension value, width)
  let pick = (options : Array[(Int32, Int32, Int32)]) => {
    options[rs.next_positive_int() % options.length()]
  }
  let named = (table : Array[Int32], v : Int32) => {
    match table.search(v) {
      Some(code) => [(code, 0, 0)]
      None => []
    }
  }
  let (bs_code, bs_ext, bs_width) = pick(
    named(fixed_block_sizes, bs) +
    (if bs <= 256 { [(6, bs - 1, 8)] } else { [] }) +
    [(7, bs - 1, 16)],
  )
  let rate = s.frame_rate
  let (sr_code, sr_ext, sr_width) = pick(
    (if rate == s.sample_rate { [(0, 0, 0)] } else { [] }) +
    named(fixed_rates, rate) +
    (if rate % 1000 == 0 && rate / 1000 <= 255 {
      [(12, rate / 1000, 8)]
    } else {
      []
    }) +
    (if rate <= 65535 { [(13, rate, 16)] } else { [] }) +
    (if rate % 10 == 0 && rate / 10 <= 65535 {
      [(14, rate / 10, 16)]
    } else {
      []
    }),
  )
  // A depth other than STREAMINFO's has to be named in the header
  let (bps_code, _, _) = pick(
    named(fixed_bit_depths, s.frame_bits) +
    (if s.frame_bits == s.bits { [(0, 0, 0)] } else { [] }),
  )
  w.chose("block size code \{bs_code}")
  w.chose("sample rate code \{sr_code}")
  w.chose("channel assignment \{f.assignment}")
  w.chose("bit depth code \{bps_code}")
  w.put(0x3FFE, 14)
  w.put(0, 1)
  w.put(if s.variable { 1 } else { 0 }, 1)
  w.put(bs_code.to_int64(), 4)
  w.put(sr_code.to_int64(), 4)
  w.put(f.assignment.to_int64(), 4)
  w.put(bps_code.to_int64(), 3)
  w.put(0, 1)
  put_coded_number(
    w,
    f.coded.unwrap_or(if s.variable { first_sample } else { index.to_int64() }),
  )
  w.put(bs_ext.to_int64(), bs_width)
  w.put(sr_ext.to_int64(), sr_width)
  w.put(crc(w.bytes, start, 8, 0x07), 8)
  // Decorrelation: side = left - right, mid = (left + right) >> 1
  let l = f.samples[0]
  for c in 0..<s.channels {
    let (xs, cbps) = match (f.assignment, c) {
      (8, 1) | (9, 0) => (l.mapi((i, x) => x - f.samples[1][i]), s.bits + 1)
      (10, 0) => (l.mapi((i, x) => (x + f.samples[1][i]) >> 1), s.bits)
      (10, 1) => (l.mapi((i, x) => x - f.samples[1][i]), s.bits + 1)
      _ => (f.samples[c], s.bits)
    }
    if f.no_bits_left {
      // Padding 0, type 0 (CONSTANT), wasted-bits flag 1, then k - 1 = cbps - 1
      w.put(0b00000001, 8)
      w.unary((cbps - 1).to_int64())
    } else {
      write_subframe(w, rs, xs, cbps, f.zero_predictor)
    }
  }
  w.align()
  w.put(crc(w.bytes, start, 16, 0x8005), 16)
}

///|
/// The encoded stream and the byte offset where each frame starts, followed by
/// the offset of its end.
fn Stream::encode(self : Stream) -> (Bytes, Array[Int32]) {
  let (w, starts) = self.write()
  (Bytes::from_array(w.bytes), starts)
}

///|
/// Writes the stream, and returns the writer and the frame offsets.
fn Stream::write(self : Stream) -> (BitWriter, Array[Int32]) {
  let w = BitWriter()
  w.put(0x664C6143, 32)
  let total = self.frame_count()
  let sizes = self.frames.map(f => f.samples[0].length())
  w.put(if self.extra_blocks == 0 { 0x80 } else { 0 }, 8)
  w.put(34, 24)
  w.put(sizes.fold(init=65535, @cmp.minimum).to_int64(), 16)
  w.put(sizes.fold(init=16, @cmp.maximum).to_int64(), 16)
  w.put(0, 24)
  w.put(0, 24)
  w.put(self.sample_rate.to_int64(), 20)
  w.put((self.channels - 1).to_int64(), 3)
  w.put((self.bits - 1).to_int64(), 5)
  w.put(if self.total_known { total.to_int64() } else { 0 }, 36)
  // No MD5: decode does not check it (ADR-0041)
  w.put(0, 64)
  w.put(0, 64)
  for i in 0..<self.extra_blocks {
    // PADDING, then the reserved type 100, which decoders skip
    let length = 3 * i
    w.put(
      (if i == self.extra_blocks - 1 { 0x80 } else { 0 }) |
      (if i % 2 == 0 { 1 } else { 100 }),
      8,
    )
    w.put(length.to_int64(), 24)
    for _ in 0..<length {
      w.put(if i % 2 == 0 { 0 } else { 0xFF }, 8)
    }
  }
  let starts = []
  let mut first = 0L
  for i, f in self.frames {
    starts.push(w.bytes.length())
    write_frame(w, self, f, i, first)
    first += f.samples[0].length().to_int64()
  }
  starts.push(w.bytes.length())
  (w, starts)
}

// Generators

///|
/// A channel's samples: full-range noise, small values, a constant, shared
/// trailing zeros, or the extremes of the bit depth.
fn gen_channel(
  rs : @splitmix.RandomState,
  n : Int32,
  bits : Int32,
) -> Array[Int64] {
  let lo = -(1L << (bits - 1))
  let hi = (1L << (bits - 1)) - 1L
  let range = hi - lo + 1L
  let any = () => lo + (rs.next_int64() & 0x7FFFFFFFFFFFFFFFL) % range
  match rs.next_positive_int() % 6 {
    0 => Array::makei(n, _ => any())
    1 => Array::makei(n, _ => (rs.next_positive_int() % 9 - 4).to_int64())
    2 => Array::make(n, any())
    3 => {
      let k = rs.next_positive_int() % bits
      Array::makei(n, _ => any() >> k << k)
    }
    4 =>
      Array::makei(n, _ => if rs.next_positive_int() % 2 == 0 { lo } else { hi })
    _ => {
      // A slow ramp, which the predictors code compactly
      let start = any() >> 2
      Array::makei(n, i => {
        @cmp.maximum(lo, @cmp.minimum(hi, start + i.to_int64() * 3L))
      })
    }
  }
}

///|
fn gen_stream() -> @cqc.Generator[Stream] {
  @cqc.Generator((_, rs) => {
    let bits = 4 + rs.next_positive_int() % 29
    // Now and then a large size a block size code names, up to 32768, in a
    // stream of one or two channels and two frames, the first of that size
    let large = rs.next_positive_int() % 4 == 0
    let channels = if large {
      1 + rs.next_positive_int() % 2
    } else if rs.next_positive_int() % 3 == 0 {
      1 + rs.next_positive_int() % 8
    } else {
      2
    }
    let sample_rate = match rs.next_positive_int() % 4 {
      0 => fixed_rates[1 + rs.next_positive_int() % 11]
      1 => 1 + rs.next_positive_int() % 1048575
      2 => (1 + rs.next_positive_int() % 255) * 1000
      _ => 1 + rs.next_positive_int() % 65535
    }
    let variable = rs.next_positive_int() % 2 == 0
    let fixed_size = if large {
      let sizes = [512, 1024, 2048, 2304, 4096, 4608, 8192, 16384, 32768]
      sizes[rs.next_positive_int() % sizes.length()]
    } else {
      [1, 16, 192, 256, 576, 1000, 1152][rs.next_positive_int() % 7]
    }
    // Now and then a variable stream long enough that its third frame starts
    // past 65535 samples, which takes a 4-byte coded number
    let long = variable && channels <= 2 && rs.next_positive_int() % 40 == 0
    let nframes = if long {
      3
    } else if large {
      2
    } else {
      1 + rs.next_positive_int() % 4
    }
    let frames = Array::makei(nframes, i => {
      let n = if long {
        32768 + rs.next_positive_int() % 32768
      } else if variable {
        1 +
        rs.next_positive_int() %
        (if rs.next_positive_int() % 32 == 0 { 4608 } else { 300 })
      } else if i == nframes - 1 {
        1 + rs.next_positive_int() % fixed_size
      } else {
        fixed_size
      }
      let assignment = if channels == 2 && rs.next_positive_int() % 4 != 0 {
        8 + rs.next_positive_int() % 3
      } else {
        channels - 1
      }
      {
        samples: Array::makei(channels, _ => gen_channel(rs, n, bits)),
        assignment,
        seed: rs.next_int64().reinterpret_as_uint64(),
        zero_predictor: None,
        no_bits_left: false,
        coded: None,
      }
    })
    {
      sample_rate,
      frame_rate: sample_rate,
      channels,
      bits,
      frame_bits: bits,
      variable,
      frames,
      total_known: rs.next_positive_int() % 4 != 0,
      extra_blocks: rs.next_positive_int() % 3,
    }
  })
}

///|
/// Shrinks toward fewer frames and shorter, quieter ones.
fn shrink_stream(s : Stream) -> Iter[Stream] {
  let out : Array[Stream] = []
  if s.frames.length() > 1 {
    out.push({ ..s, frames: s.frames[0:s.frames.length() - 1].to_owned(), })
  }
  for i, f in s.frames {
    let n = f.samples[0].length()
    if n > 1 {
      let frames = s.frames.copy()
      frames[i] = { ..f, samples: f.samples.map(c => c[0:n / 2].to_owned()), }
      out.push({ ..s, frames, })
    }
    if f.samples.any(c => c.any(x => x != 0L)) {
      let frames = s.frames.copy()
      frames[i] = { ..f, samples: f.samples.map(_ => Array::make(n, 0L)), }
      out.push({ ..s, frames, })
    }
  }
  out.iter()
}

///|
/// What decode does with some bytes.
priv enum Outcome {
  Decoded(@flac.FlacFile)
  Raised(@flac.FlacError)
}

///|
fn decode_result(bytes : Bytes) -> Outcome {
  try @flac.decode(bytes) catch {
    e => Raised(e)
  } noraise {
    file => Decoded(file)
  }
}

///|
fn samples_of(file : @flac.FlacFile) -> Array[Double] {
  file.samples().iter().collect()
}

///|
/// A stream with one byte changed by a nonzero mask, both picked at random.
fn gen_flipped() -> @cqc.Generator[(Stream, Int32, Int32)] {
  gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      (s, rs.next_positive_int(), 1 + rs.next_positive_int() % 255)
    })
  })
}

///|
fn flip(bytes : Bytes, at : Int32, mask : Int32) -> Bytes {
  let a = bytes.to_array()
  a[at] = (a[at].to_int() ^ mask).to_byte()
  Bytes::from_array(a)
}

// Properties

///|
test "spec 1: decode returns exactly the samples a valid stream encodes" {
  @qc.quick_check(
    @qc.forall_shrink(gen_stream(), shrink_stream, s => {
      guard decode_result(s.encode().0) is Decoded(file) else { return false }
      file.sample_rate() == s.sample_rate &&
      file.channels() == s.channels &&
      file.bits_per_sample() == s.bits &&
      file.frame_count() == s.frame_count() &&
      samples_of(file) == s.expected()
    }),
    max_success=300,
  )
}

///|
test "spec 2: a change to any byte of a frame makes decode raise" {
  @qc.quick_check(
    @qc.forall(gen_flipped(), t => {
      let (s, pick, mask) = t
      let (bytes, starts) = s.encode()
      let first = starts[0]
      let at = first + pick % (starts[starts.length() - 1] - first)
      decode_result(flip(bytes, at, mask))
      is Raised(
        @flac.CrcMismatch(_)
        | @flac.InvalidStream(_)
        | @flac.Truncated(_),
      )
    }),
    max_success=200,
  )
}

///|
test "spec 3: a frame numbered other than its place raises InvalidStream" {
  // A repeated, moved, or missing frame is one whose coded number is not its
  // place: its index (fixed block size) or the samples before it (variable).
  // The number is off by one, or any number of 1 to 36 bits (1 to 7 bytes).
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      (s, rs.next_positive_int(), rs.next_positive_int())
    })
  })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (s, p, q) = t
      let i = p % s.frames.length()
      let own = if s.variable {
        s.frames[0:i].fold(init=0L, (n, f) => {
          n + f.samples[0].length().to_int64()
        })
      } else {
        i.to_int64()
      }
      let coded = match q % 3 {
        0 => own + 1L
        1 if own > 0L => own - 1L
        _ => {
          let width = 1 + q / 3 % 36
          let v = (q.to_int64() * 0x9E3779B97F4A7C15L) & ((1L << width) - 1L)
          if v == own {
            v ^ 1L
          } else {
            v
          }
        }
      }
      let frames = s.frames.copy()
      frames[i] = { ..frames[i], coded: Some(coded), }
      decode_result({ ..s, frames, }.encode().0)
      is Raised(@flac.InvalidStream(_))
    }),
    max_success=200,
  )
}

///|
test "spec 4: STREAMINFO's total sample count bounds the output" {
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      let tail = Bytes::makei(1 + rs.next_positive_int() % 8, _ => {
        rs.next_positive_int().to_byte()
      })
      (s, rs.next_positive_int(), tail)
    })
  })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (s, pick, tail) = t
      let (bytes, starts) = s.encode()
      let end = starts[starts.length() - 1]
      // A cut between two frames, or anywhere in the frames
      let cut = if pick % 2 == 0 {
        starts[pick / 2 % (starts.length() - 1)]
      } else {
        starts[0] + pick / 2 % (end - starts[0])
      }
      let cut_result = decode_result(bytes[0:cut].to_owned())
      let cut_ok = if s.total_known || !starts.contains(cut) {
        cut_result is Raised(@flac.Truncated(_))
      } else {
        // Without a total, a cut between frames is a valid, shorter stream
        let kept = starts.search(cut).unwrap()
        let shorter = { ..s, frames: s.frames[0:kept].to_owned(), }
        cut_result is Decoded(file) && samples_of(file) == shorter.expected()
      }
      // Bytes after the frames
      let tail_result = decode_result(bytes + tail)
      let tail_ok = if s.total_known {
        tail_result is Decoded(file) && samples_of(file) == s.expected()
      } else {
        tail_result is Raised(_)
      }
      cut_ok && tail_ok
    }),
    max_success=200,
  )
}

///|
test "spec 5: decode is total" {
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      let bytes = s.encode().0.to_array()
      // Inputs the other specs do not make: STREAMINFO's fields at random, or
      // random bytes after the marker
      if rs.next_positive_int() % 2 == 0 {
        for i in 8..<42 {
          if rs.next_positive_int() % 3 == 0 {
            bytes[i] = rs.next_positive_int().to_byte()
          }
        }
      } else {
        bytes.truncate(4)
        for _ in 0..<(rs.next_positive_int() % 200) {
          bytes.push(rs.next_positive_int().to_byte())
        }
      }
      Bytes::from_array(bytes)
    })
  })
  @qc.quick_check(
    @qc.forall(gen, bytes => {
      match decode_result(bytes) {
        Raised(_) => true
        Decoded(file) => {
          let bits = file.bits_per_sample()
          let full = (1L << (bits - 1)).to_double()
          let samples = samples_of(file)
          bits >= 4 &&
          bits <= 32 &&
          file.channels() >= 1 &&
          file.channels() <= 8 &&
          file.sample_rate() >= 1 &&
          samples.length() == file.frame_count() * file.channels() &&
          samples.all(x => {
            let v = x * full
            x >= -1.0 && x < 1.0 && v == v.floor()
          })
        }
      }
    }),
    max_success=500,
  )
}

///|
test "spec 6: a frame that does not fit STREAMINFO raises InvalidStream" {
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      let pick = rs.next_positive_int() % 4
      if pick == 0 {
        // Frames state a rate their header can hold, other than STREAMINFO's
        let rate = 1 + rs.next_positive_int() % 65535
        return {
          ..s,
          frame_rate: if rate == s.sample_rate {
            rate % 65535 + 1
          } else {
            rate
          },
        }
      }
      if pick == 1 {
        // Frame headers state a channel count other than STREAMINFO's, with
        // the subframes STREAMINFO's count implies
        let c = rs.next_positive_int() % 7
        let assignment = if c >= s.channels - 1 { c + 1 } else { c }
        return { ..s, frames: s.frames.map(f => { ..f, assignment, }), }
      }
      if pick == 2 {
        // Frame headers name a bit depth other than STREAMINFO's, with
        // subframes at STREAMINFO's depth
        let named = fixed_bit_depths.filter(b => b != 0 && b != s.bits)
        return {
          ..s,
          frame_bits: named[rs.next_positive_int() % named.length()],
        }
      }
      // One sample just past the bit depth. With a stereo pair coded as a side
      // channel and another, both subframes fit their widths and only the
      // decorrelated channel does not.
      let s = s.narrowed()
      let hi = (1L << (s.bits - 1)) - 1L
      let (edge, step) = if rs.next_positive_int() % 2 == 0 {
        (hi, 1L)
      } else {
        (-hi - 1L, -1L)
      }
      let frames = s.frames.copy()
      let f = frames[0]
      let samples = f.samples.map(c => c.copy())
      let at = rs.next_positive_int() % samples[0].length()
      let assignment = if s.channels == 2 {
        [1, 8, 9, 10][rs.next_positive_int() % 4]
      } else {
        s.channels - 1
      }
      let pair = match assignment {
        // Left fits; right = left - side is just past
        8 => Some((edge, edge + step))
        // Right fits; left = side + right is just past
        9 => Some((edge + step, edge))
        // Mid = edge and side = 2 * step fit; left is just past
        10 => Some((edge + step, edge - step))
        _ => None
      }
      match pair {
        Some((l, r)) => {
          samples[0][at] = l
          samples[1][at] = r
        }
        None => samples[rs.next_positive_int() % s.channels][at] = edge + step
      }
      frames[0] = { ..f, samples, assignment, zero_predictor: Some(0), }
      { ..s, frames, }
    })
  })
  @qc.quick_check(
    @qc.forall(gen, s => {
      decode_result(s.encode().0) is Raised(@flac.InvalidStream(_))
    }),
    max_success=300,
  )
}

///|
test "spec 8: a subframe field RFC 9639 forbids raises InvalidStream" {
  // Section 9.2.6 forbids a negative LPC shift; the subframes predict 0, so
  // the shift changes no sample and only the rule rejects the frame. Section
  // 9.2.2 requires fewer wasted bits than the subframe has bits; with as many,
  // a CONSTANT subframe has no bits left and would otherwise decode as 0.
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      let s = s.narrowed()
      let frames = s.frames.copy()
      frames[0] = if rs.next_positive_int() % 2 == 0 {
        { ..frames[0], zero_predictor: Some(-1 - rs.next_positive_int() % 16), }
      } else {
        { ..frames[0], no_bits_left: true, }
      }
      { ..s, frames, }
    })
  })
  @qc.quick_check(
    @qc.forall(gen, s => {
      decode_result(s.encode().0) is Raised(@flac.InvalidStream(_))
    }),
    max_success=100,
  )
}

///|
test "spec 7: the stream head follows RFC 9639 section 8" {
  let gen = gen_stream().flat_map(s => {
    @cqc.Generator((_, rs) => {
      (s, rs.next_positive_int() % 5, rs.next_positive_int())
    })
  })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (s, op, r) = t
      let bytes = s.encode().0
      // The fLaC marker, then STREAMINFO's 4-byte header and 34-byte payload
      let marker = bytes[0:4].to_owned()
      let flag = bytes[4] & b'\x80'
      let not_last = Bytes::from_array([bytes[4] & b'\x7F'])
      let streaminfo = bytes[5:42].to_owned()
      let after = bytes[42:].to_owned()
      match op {
        // Another marker is not FLAC; fewer than its 4 bytes is cut short
        0 => {
          let a = bytes.to_array()
          a[r % 4] = a[r % 4] ^ (1 << (r / 4 % 8)).to_byte()
          decode_result(Bytes::from_array(a)) is Raised(@flac.NotFlac) &&
          decode_result(bytes[0:r % 4].to_owned()) is Raised(@flac.Truncated(_))
        }
        // A PADDING block before STREAMINFO, which must be first
        1 =>
          decode_result(
            marker +
            Bytes::from_array([b'\x01', 0, 0, 0]) +
            bytes[4:].to_owned(),
          )
          is Raised(@flac.InvalidStream(_))
        // A second STREAMINFO, which must be the only one
        2 =>
          decode_result(
            marker +
            not_last +
            streaminfo +
            Bytes::from_array([flag]) +
            streaminfo +
            after,
          )
          is Raised(@flac.InvalidStream(_))
        // A block of the forbidden type 127
        _ =>
          decode_result(
            marker +
            not_last +
            streaminfo +
            Bytes::from_array([flag | b'\x7F', 0, 0, 0]) +
            after,
          )
          is Raised(@flac.InvalidStream(_))
      }
    }),
    max_success=200,
  )
}

///|
/// The specs are only as strong as the streams they see, so the writer must
/// make every choice RFC 9639 gives an encoder. Coded numbers of 5 to 7 bytes
/// need streams of over two million samples; spec 3 still decodes their length.
test "the generated streams make every RFC 9639 choice" {
  let seen : Map[String, Int32] = Map([])
  for s in gen_stream().samples(count=500, seed=1) {
    for choice, n in s.write().0.choices {
      seen[choice] = seen.get(choice).unwrap_or(0) + n
    }
  }
  let required = [
    "CONSTANT", "VERBATIM", "LPC", "LPC order 32", "wasted bits", "Rice", "Rice2",
    "escape", "escape of width 0", "partition order above 0", "coded number 1 byte",
    "coded number 2 bytes", "coded number 3 bytes", "coded number 4 bytes",
  ]
  for order in 0..<=4 {
    required.push("FIXED order \{order}")
  }
  for code in 1..<=15 {
    required.push("block size code \{code}")
  }
  for code in 0..<=14 {
    required.push("sample rate code \{code}")
  }
  for code in 0..<=10 {
    required.push("channel assignment \{code}")
  }
  for code in [0, 1, 2, 4, 5, 6, 7] {
    required.push("bit depth code \{code}")
  }
  let missing = required.filter(c => !seen.contains(c))
  assert_eq(missing, [])
}
