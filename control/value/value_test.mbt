///|
test "absent values are equal and NaN is absent" {
  let absent = @value.ControlValue::absent()
  assert_true(absent == @value.ControlValue::absent())
  assert_true(@value.ControlValue::of(@double.not_a_number) == absent)
  assert_true(@value.ControlValue::of(0.0) != absent)
  assert_true(absent != @value.ControlValue::of(0.0))
  assert_true(@value.ControlValue::of(0.5) == @value.ControlValue::of(0.5))
  assert_true(@value.ControlValue::of(0.5) != @value.ControlValue::of(0.25))
}
