///|
test "silence before retiring the packed binding" {
  let p = test_player()
  ignore(tracked(p, "note(\"60\").pan(tri)").start())
  render_blocks(p, 2)
  assert_true(p.scheduler.active_note_count() > 0)
  p.scheduler.reset_transport()
  let out = @moondsp.StereoBuffer::filled(128)
  assert_true(p.scheduler.process(output=out.mut_view()) is Completed)
  for i in 0..<128 {
    assert_eq(out.left().get(i), 0.0)
    assert_eq(out.right().get(i), 0.0)
  }
}
