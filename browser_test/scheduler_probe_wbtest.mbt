///|
fn scheduler_probe_peak_for_test(block_size : Int32) -> Double {
  for i in 0..<block_size; peak = 0.0 {
    let left = player_left_sample(i).abs()
    let right = player_right_sample(i).abs()
    let sample_peak = if left > right { left } else { right }
    continue if sample_peak > peak { sample_peak } else { peak }
  } nobreak {
    peak
  }
}

///|
test "scheduler probe triangle and sine synth templates render note patterns" {
  let block_size = 128
  assert_true(player_init(48000.0, block_size))
  assert_true(player_process())
  let triangle_peak = scheduler_probe_peak_for_test(block_size)
  assert_true(triangle_peak > 0.0)

  assert_true(player_init_sine(48000.0, block_size))
  assert_true(player_process())
  let sine_peak = scheduler_probe_peak_for_test(block_size)
  assert_true(sine_peak > 0.0)
  assert_true((sine_peak - triangle_peak).abs() > 0.0)
}
