// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Subframes: a header (1 zero bit, 6-bit type, wasted-bits flag) and four
// kinds (CONSTANT, VERBATIM, FIXED, LPC). The type codes and the wasted-bits
// count (k - 1 zeros, then a 1) are checked against ffmpeg.
// With k wasted bits, samples decode at eff = bps - k bits and are shifted left
// by k at the end.

///|
/// A subframe's coding (RFC 9639 section 9.2.1), with its predictor order.
priv enum SubframeType {
  /// One value for the whole block.
  Constant
  /// Every sample stored as is.
  Verbatim
  /// A fixed predictor of order 0..4.
  Fixed(Int32)
  /// A linear predictor of order 1..32 with stored coefficients.
  Lpc(Int32)
}

///|
/// Parses the 6-bit subframe type code.
fn read_subframe_type(br : BitReader) -> SubframeType raise FlacError {
  match br.read_bits64(6).to_int() {
    0 => Constant
    1 => Verbatim
    8..<=12 as code => Fixed(code - 8)
    32..<=63 as code => Lpc(code - 31)
    _ => raise InvalidStream("reserved subframe type")
  }
}

///|
/// Decodes one subframe of `block_size` samples at `bps` bits (Int64, since a
/// side channel at 32 bps is 33 bits wide and prediction can briefly exceed that).
fn decode_subframe(
  br : BitReader,
  block_size : Int32,
  bps : Int32,
) -> Array[Int64] raise FlacError {
  if br.read_bit() != 0 {
    raise InvalidStream("nonzero subframe padding bit")
  }
  let subframe_type = read_subframe_type(br)
  // Wasted bits: unary, k - 1 zeros then a 1, so k = zeros + 1. RFC 9639
  // section 9.2.2 requires k < bps, so the subframe keeps at least one bit.
  let mut k = 0
  if br.read_bit() != 0 {
    k = 1
    while br.read_bit() == 0 {
      k += 1
      guard k < bps else {
        raise InvalidStream("as many wasted bits as the subframe has")
      }
    }
  }
  let eff = bps - k
  let xs = match subframe_type {
    Constant => Array::make(block_size, br.read_sample64(eff))
    Verbatim => Array::makei(block_size, _ => br.read_sample64(eff))
    Fixed(order) => {
      let xs = read_warm_up(br, block_size, order, eff)
      decode_residuals(br, xs, order)
      predict(xs, fixed_coeffs[order], 0)
      xs
    }
    Lpc(order) => {
      let xs = read_warm_up(br, block_size, order, eff)
      let (coeffs, shift) = read_lpc_predictor(br, order)
      decode_residuals(br, xs, order)
      predict(xs, coeffs, shift)
      xs
    }
  }
  xs.map_in_place(x => x << k)
  xs
}

///|
/// A predicted subframe's samples, with its `order` warm-up samples read.
fn read_warm_up(
  br : BitReader,
  block_size : Int32,
  order : Int32,
  eff : Int32,
) -> Array[Int64] raise FlacError {
  if order > block_size {
    raise InvalidStream("predictor order exceeds block size")
  }
  let xs = Array::make(block_size, 0L)
  for i in 0..<order {
    xs[i] = br.read_sample64(eff)
  }
  xs
}

///|
/// Reads an LPC subframe's coefficient precision, shift, and `order`
/// coefficients.
fn read_lpc_predictor(
  br : BitReader,
  order : Int32,
) -> (Array[Int64], Int32) raise FlacError {
  let precision_field = br.read_bits64(4).to_int()
  if precision_field == 15 {
    // RFC 9639 Table 22: the coefficient precision field is precision - 1, and
    // "0b1111 is forbidden", so field 15 (16 bits) means an invalid stream.
    // Fields 0..14, precisions of 1 to 15 bits, are all supported.
    raise InvalidStream("forbidden LPC coefficient precision 0b1111")
  }
  let precision = precision_field + 1
  // RFC 9639 section 9.2.6: the prediction right shift is s(5), and a
  // negative shift is forbidden, so a field of 16 or more is invalid.
  let shift = br.read_bits64(5).to_int()
  if shift >= 16 {
    raise InvalidStream("forbidden negative LPC shift")
  }
  let coeffs = Array::makei(order, _ => br.read_sample64(precision))
  (coeffs, shift)
}
