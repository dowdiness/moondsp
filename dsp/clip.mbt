///|
/// `sample` limited to `[-threshold, threshold]`: past either bound it is
/// that bound; otherwise, NaN included, it is unchanged.
pub fn clip_sample(sample : Float, threshold : Float) -> Float {
  if sample > threshold {
    threshold
  } else if sample < -threshold {
    -threshold
  } else {
    sample
  }
}
