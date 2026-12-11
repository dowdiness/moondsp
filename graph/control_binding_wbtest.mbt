///|
test "index_of is the slot of a key with targets, and None otherwise" {
  let target : NumericTarget = Value({ index: 0, }, name="c", min=0.0, max=1.0)
  let slots : SlotTable[String] = {
    keys: ReadOnlyArray::from_array(["a", "b", "c"]),
    rows: ReadOnlyArray::from_array([
      Some(Numeric(ReadOnlyArray::from_array([target]))),
      None,
      Some(Numeric(ReadOnlyArray::from_array([target]))),
    ]),
  }
  @debug.assert_eq(slots.index_of("a"), Some(0))
  @debug.assert_eq(slots.index_of("c"), Some(2))
  @debug.assert_eq(slots.index_of("b"), None)
  @debug.assert_eq(slots.index_of("d"), None)
}
