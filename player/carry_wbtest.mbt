///|
test "end preserves the last rounded onset and its clock until drain or replay" {
  for offset in [254, 255, 256] {
    for replay in [false, true] {
      let p = test_player(block_size=128)
      let song = tracked(
        p,
        "song(bpm(120),section(\"a\",1/192000,note(\"60\").pan(ramp)),part(\"p\",\"a\",\{offset}/192000))",
      )
      guard song.score().source is Admitted(image) else {
        fail("compiled song")
      }
      let hits : Array[Int64] = []
      p.observe_onsets(Some((at, _) => hits.push(at)))
      ignore(song.start())
      assert_eq(p.process(), None)
      assert_eq(p.state(), if offset == 256 { Playing } else { Ended })
      assert_eq(hits.length(), if offset == 254 { 1 } else { 0 })
      if offset == 255 {
        assert_eq(@local.reader_count(image), 1)
        tracked(p, "bpm(300);silence()").replace()
        assert_eq(p.scheduler.bpm(), 120.0)
        assert_eq(p.bpm(), 300.0)
        assert_eq(@local.reader_count(image), 1)
        if replay {
          p.play()
          assert_eq(@local.reader_count(image), 0)
          assert_eq(p.scheduler.bpm(), 300.0)
        }
      }
      render_blocks(p, 2)
      if offset == 255 && replay {
        assert_eq(hits.length(), 0)
      } else {
        assert_eq(hits.length(), 1)
        assert_eq(hits[0], if offset == 254 { 127L } else { 128L })
      }
    }
  }
}
