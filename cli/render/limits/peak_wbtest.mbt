///|
test "peak targets reject nonfinite dBFS and Float32 underflow" {
  for dbfs in [1.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0, -1000.0] {
    try PeakTarget(dbfs) catch {
      PeakTargetOutOfRange => ()
    } noraise {
      _ => fail("expected the WAV peak target \{dbfs} to be rejected")
    }
  }
}
