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
/// Decodes one subframe into the `block_size` samples of `xs` (Int64, since
/// a side channel at 32 bps is 33 bits wide and prediction can briefly exceed that).
fn decode_subframe(
  br : BitReader,
  xs : Array[Int64],
  block_size : Int32,
  bps : Int32,
) -> Unit raise FlacError {
  if br.read_bit() != 0 {
    raise InvalidStream("nonzero subframe padding bit")
  }
  let subframe_type = br.read_bits64(6).to_int()
  br.check()
  // Wasted bits: unary, k - 1 zeros then a 1, so k = zeros + 1
  let mut k = 0
  if br.read_bit() != 0 {
    while br.read_bit() == 0 {
      k += 1
      if br.truncated {
        break
      }
    }
    k += 1
  }
  if k > bps {
    raise InvalidStream("more wasted bits than the subframe has")
  }
  let eff = bps - k
  if subframe_type == 0 {
    // CONSTANT: one value for the whole block
    let v = br.read_sample64(eff)
    for i in 0..<block_size {
      xs[i] = v
    }
  } else if subframe_type == 1 {
    // VERBATIM: every sample stored as is
    for i in 0..<block_size {
      xs[i] = br.read_sample64(eff)
    }
  } else if subframe_type >= 8 && subframe_type <= 12 {
    // FIXED, order = type code - 8
    let order = subframe_type - 8
    if order > block_size {
      raise InvalidStream("FIXED order exceeds block size")
    }
    for i in 0..<order {
      xs[i] = br.read_sample64(eff)
    }
    decode_residuals(br, xs, block_size, order)
    reconstruct_fixed(xs, block_size, order)
  } else if subframe_type >= 32 {
    // LPC, order = low 5 bits of the type code + 1 (1..32)
    let order = (subframe_type & 31) + 1
    if order > block_size {
      raise InvalidStream("LPC order exceeds block size")
    }
    for i in 0..<order {
      xs[i] = br.read_sample64(eff)
    }
    let precision_field = br.read_bits64(4).to_int()
    if precision_field == 15 {
      // RFC 9639 Table 22: the coefficient precision field is precision - 1, and
      // "0b1111 is forbidden", so field 15 (16 bits) means an invalid stream.
      // Fields 0..14, precisions of 1 to 15 bits, are all supported.
      raise InvalidStream("forbidden LPC coefficient precision 0b1111")
    }
    let precision = precision_field + 1
    // RFC 9639 Table 22: the prediction right shift is s(5), -16..15;
    // a field of 16 or more is negative, a left shift.
    let shift_field = br.read_bits64(5).to_int()
    let shift = if shift_field >= 16 { shift_field - 32 } else { shift_field }
    let coeffs = []
    for _ in 0..<order {
      coeffs.push(br.read_sample64(precision))
    }
    decode_residuals(br, xs, block_size, order)
    reconstruct_lpc(xs, block_size, order, coeffs, shift)
  } else {
    raise InvalidStream("reserved subframe type")
  }
  br.check()
  if k > 0 {
    for i in 0..<block_size {
      xs[i] = xs[i] << k
    }
  }
}
