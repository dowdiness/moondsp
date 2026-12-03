///|
test "prop: nodes are equal exactly when their authored values are, NaN equal to NaN" {
  @qc.quick_check_fn(
    fn(input : (UInt64, UInt64, UInt32)) {
      let (first, other, pick) = input
      let value = any_double(first)
      let (a, b) = match pick % 5U {
        0U => (value, value)
        1U => (value, -value)
        2U => (value, 0.0 / 0.0)
        3U => (0.0, -0.0)
        _ => (value, any_double(other))
      }
      let same = same_value(a, b)
      (@graph.DspNode::constant(a) == @graph.DspNode::constant(b)) == same &&
      (@graph.DspNode::gain("src", a) == @graph.DspNode::gain("src", b)) == same
    },
    max_success=500,
  )
}
