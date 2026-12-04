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
