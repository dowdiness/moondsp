///|
let differ : Ref[Int32] = Ref(0)

///|
test "zz" {
  for seed in 0..<3000 {
    ignore(feedback_graph_interprets(seed) catch { _ => false })
  }
  println("differ \{differ.val}")
}
