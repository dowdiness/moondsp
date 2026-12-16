///|
test "held cues stay with their owner after intervening edits at maximum tempo" {
  for other in [128, 129] {
    let a = test_player(block_size=128)
    let b = test_player(block_size=other)
    let src = @mini.PlaybackInput::text("bpm(1000); note(\"60\").fadeIn(2)")
    let old = a.compile(src)
    let second = b.compile(src)
    let change = a.compile(@mini.PlaybackInput::text("bpm(901); note(\"62\")"))
    ignore(second.start())
    ignore(old.start())
    for _ in 0..<3 {
      assert_true(b.process() is None)
    }
    let before = b.sample_position()
    for i in 1..<=12 {
      for _ in 0..<i {
        assert_true(a.process() is None)
      }
      let at = a.sample_position()
      change.replace()
      assert_eq(a.bpm(), 901.0)
      assert_eq(a.sample_position(), at)
      assert_eq(b.bpm(), 1000.0)
      old.replace()
      assert_eq(a.bpm(), 1000.0)
      assert_eq(a.sample_position(), at)
      assert_eq(b.sample_position(), before)
    }
    assert_true(a.sample_position() > before)
  }
}
