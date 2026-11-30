// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// Subframe residuals: partitioned Rice coding. Each rule below is checked
// against ffmpeg output and hand-built frames:
// - a 2-bit coding method: 0 is Rice (4-bit parameter), 1 is Rice2 (5-bit);
// - a 4-bit partition order; each partition has its parameter, then its residuals;
// - the first partition holds (block size >> order) - predictor order samples,
//   the rest block size >> order;
// - the quotient is unary (q zeros, then a 1), the remainder has the
//   parameter's width, and values are zigzag-mapped;
// - escape: the top parameter (15 or 31) is followed by a 5-bit width, and the
//   partition stores raw two's-complement residuals.

///|
/// Inverse zigzag: even u -> u / 2, odd u -> -(u + 1) / 2.
fn zigzag_decode(u : Int64) -> Int64 {
  if (u & 1L) != 0L {
    0L - ((u >> 1) + 1L)
  } else {
    u >> 1
  }
}

///|
/// Decodes `size` Rice residuals into `xs[idx ..]` (unary quotient: q zeros, then a 1).
fn decode_rice_partition(
  br : BitReader,
  xs : Array[Int64],
  idx : Int32,
  size : Int32,
  param : Int32,
) -> Unit {
  let mut j = 0
  while j < size {
    let mut q = 0L
    while br.read_bit() == 0 {
      q += 1L
      if br.truncated {
        break
      }
    }
    let mut rem = 0L
    if param > 0 {
      rem = br.read_bits64(param)
    }
    xs[idx + j] = zigzag_decode((q << param) | rem)
    j += 1
  }
}

///|
/// Decodes a subframe's residuals into `xs[order .. block_size]`; the caller
/// has already put the warm-up samples (eff bits wide) in `xs[0 .. order]`.
fn decode_residuals(
  br : BitReader,
  xs : Array[Int64],
  block_size : Int32,
  order : Int32,
) -> Unit raise FlacError {
  if order > block_size {
    raise InvalidStream("predictor order exceeds block size")
  }
  let entropy_method = br.read_bits64(2).to_int()
  br.check()
  if entropy_method > 1 {
    raise InvalidStream("reserved residual coding method 2 or 3")
  }
  let porder = br.read_bits64(4).to_int()
  br.check()
  let parts = 1 << porder
  if block_size % parts != 0 {
    raise InvalidStream("block size is not a multiple of the partition count")
  }
  let psize = block_size >> porder
  if psize < order {
    raise InvalidStream("partition smaller than predictor order")
  }
  let param_len = if entropy_method == 0 { 4 } else { 5 }
  let escape = (1 << param_len) - 1
  let mut idx = order
  let mut p = 0
  while p < parts {
    let size = if p == 0 { psize - order } else { psize }
    let param = br.read_bits64(param_len).to_int()
    if param == escape {
      // Escape: a 5-bit width, then raw two's-complement residuals
      let raw_bits = br.read_bits64(5).to_int()
      let mut j = 0
      while j < size {
        xs[idx + j] = br.read_sample64(raw_bits)
        j += 1
      }
    } else {
      decode_rice_partition(br, xs, idx, size, param)
    }
    br.check()
    idx += size
    p += 1
  }
  if idx != block_size {
    raise InvalidStream("partitions do not cover the block")
  }
}

///|
/// FIXED prediction (order 0..4), in place, in the eff-bit domain.
fn reconstruct_fixed(
  xs : Array[Int64],
  block_size : Int32,
  order : Int32,
) -> Unit {
  let mut i = order
  while i < block_size {
    let pred = if order == 1 {
      xs[i - 1]
    } else if order == 2 {
      xs[i - 1] * 2L - xs[i - 2]
    } else if order == 3 {
      xs[i - 1] * 3L - xs[i - 2] * 3L + xs[i - 3]
    } else if order == 4 {
      xs[i - 1] * 4L - xs[i - 2] * 6L + xs[i - 3] * 4L - xs[i - 4]
    } else {
      0L
    }
    xs[i] = xs[i] + pred
    i += 1
  }
}

///|
/// LPC prediction: `x[i] = r[i] + (Σ coeff[j] * x[i-1-j]) >> shift`.
/// `shift` is the s(5) field: nonnegative shifts right arithmetically, negative
/// shifts left.
fn reconstruct_lpc(
  xs : Array[Int64],
  block_size : Int32,
  order : Int32,
  coeffs : Array[Int64],
  shift : Int32,
) -> Unit {
  let mut i = order
  while i < block_size {
    let mut acc = 0L
    for j in 0..<order {
      acc += coeffs[j] * xs[i - 1 - j]
    }
    let pred = if shift >= 0 { acc >> shift } else { acc << -shift }
    xs[i] = xs[i] + pred
    i += 1
  }
}
