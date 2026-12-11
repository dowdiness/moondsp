///|
test "public graph facade smoke test covers source-facing graph API" {
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(1.0).gain(0.25, bind=@graph.ParamBind("level"))
  })
  assert_true(patch.control("level") is Some(_))
}
