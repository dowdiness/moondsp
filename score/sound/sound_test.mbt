///|
test "a sample's number is its position in all" {
  for i, sample in @sound.Sample::all() {
    assert_eq(sample.number(), i)
    assert_eq(@sound.Sample::parse(sample.name()), Some(sample))
  }
}
