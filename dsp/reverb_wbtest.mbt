///|
/// A sample rate candidate: mostly low rates, where rounding shortens a comb
/// delay the most relative to its length, then the common rates.
fn comb_rate(bits : UInt64) -> Double {
  let common : FixedArray[Double] = [
    1.0, 59.27, 59.28, 98.78, 8000.0, 44100.0, 48000.0, 96000.0, 192000.0,
  ]
  match bits % 3UL {
    0UL => common[((bits >> 2) % common.length().to_uint64()).to_int()]
    1UL => 1.0 + ((bits >> 2) % 1000000UL).to_double() / 1000.0
    _ => 1.0 + ((bits >> 2) % 200000UL).to_double()
  }
}

///|
/// A decay candidate: the accepted ends, values past them, and values across
/// and around the range.
fn comb_decay(bits : UInt64) -> Double {
  let edges : FixedArray[Double] = [
    0.2, 20.0, 0.0001, 0.19999999999999998, 20.000000000000004, 25.0, 1000.0, 1.0e6,
  ]
  match bits % 2UL {
    0UL => edges[((bits >> 1) % edges.length().to_uint64()).to_int()]
    _ => ((bits >> 1) % 30000001UL).to_double() / 1000000.0
  }
}

///|
test "prop: every comb of an accepted reverb feeds back by more than 0 and less than 0.999" {
  @qc.quick_check_fn(
    (bits : (UInt64, UInt64)) => {
      let sample_rate = SampleRate(comb_rate(bits.0)) catch {
        _ => return false
      }
      let reverb = StereoReverb(sample_rate, decay_seconds=comb_decay(bits.1)) catch {
        _ => return true
      }
      let in_range = (comb : ReverbComb) => {
        comb.feedback > 0.0 && comb.feedback < 0.999
      }
      reverb.left_combs.all(in_range) && reverb.right_combs.all(in_range)
    },
    max_success=1000,
  )
}

///|
test "property: only the stored reflection rounds at binary32 midpoints" {
  @qc.quick_check_fn((bits : (UInt32, UInt32, Bool)) => {
    let (index, config, negative) = bits
    let lower = (index % 8192U).reinterpret_as_int()
    let quarter = 1 + (config % 3U).reinterpret_as_int()
    let sign = if negative { -1.0 } else { 1.0 }
    let ulp = 1.0 / 8388608.0
    let input = sign *
      (1.0 + (lower.to_double() + quarter.to_double() / 4.0) * ulp)
    let upper = quarter == 3 || (quarter == 2 && lower % 2 == 1)
    let reflection = sign *
      (1.0 + (if upper { lower + 1 } else { lower }).to_double() * ulp)
    let size = 1 + (config % 17U).reinterpret_as_int()
    let damping = (index % 96U).to_double() / 100.0
    let comb = ReverbComb(size, 48000.0, 2.0, damping)
    let ap = ReverbAllpass(size)
    guard comb.tick(input) == 0.0 && ap.tick(input) == -input else {
      return false
    }
    for _ in 1..<size {
      guard comb.tick(0.0) == 0.0 && ap.tick(0.0) == 0.0 else { return false }
    }
    comb.tick(0.0) == reflection &&
    ap.tick(0.0) == reflection &&
    comb.filter_state == reflection * (1.0 - damping)
  })
}

///|
test "property: either channel overflowing resets both before the next frame" {
  let rate = SampleRate(8000.0)
  let ctx = DspContext(sample_rate=rate, block_size=512)
  let reverb = StereoReverb(rate, decay_seconds=20.0, damping=0.0)
  let fresh = StereoReverb(rate, decay_seconds=20.0, damping=0.0)
  @qc.quick_check_fn((bits : (UInt32, Bool, Bool)) => {
    let (offset, poison_left, overflow_comb) = bits
    let frame = (offset % 32U).reinterpret_as_int()
    reverb.reset()
    fresh.reset()
    let (combs, allpasses, healthy) = if poison_left {
      (reverb.left_combs, reverb.left_allpasses, reverb.right_combs)
    } else {
      (reverb.right_combs, reverb.right_allpasses, reverb.left_combs)
    }
    healthy[0].buffer[frame + 1] = 1.0
    let input = ctx.make_buffer()
    if overflow_comb {
      combs[0].buffer[frame] = 3.4e38
      input.set(frame, 3.4e38)
    } else {
      combs[0].buffer[frame] = 3.0e38
      allpasses[0].buffer[frame] = 2.0e38
    }
    input.set(frame + 1, 1.0)
    let stereo_input = ctx.make_stereo_buffer()
    let output = ctx.make_stereo_buffer()
    let fresh_output = ctx.make_stereo_buffer()
    let left = output.left()
    let right = output.right()
    let fresh_left = fresh_output.left()
    let fresh_right = fresh_output.right()
    for i in 0..<ctx.block_size() {
      stereo_input.left().set(i, input.get(i))
    }
    reverb.process(input=stereo_input.mut_view(), output=output.mut_view())
    stereo_input.left().set(frame, 0.0)
    fresh.process(input=stereo_input.mut_view(), output=fresh_output.mut_view())
    for i in 0..<ctx.block_size() {
      if i == frame {
        let (bad, good) = if poison_left {
          (left, right)
        } else {
          (right, left)
        }
        guard !bad.get(i).is_finite() && good.get(i) == 0.0 else {
          return false
        }
      } else if left.get(i) != fresh_left.get(i) ||
        right.get(i) != fresh_right.get(i) {
        return false
      }
    }
    true
  })
}
