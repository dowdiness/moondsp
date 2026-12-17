///|
test "a recording budgets only the parts reached before its cut" {
  // The intro ends exactly at frame 128. The next part exceeds the
  // offline work limit for a whole block.
  let song =
    #|song(section("a",1/750,s("bd")),
    #|     section("b",1,s("sd sd sd sd sd sd sd sd").fast(1000000)),
    #|     part("intro","a"),part("verse","b"))
  let parsed = @mini.parse_song(song)
  for source in [song, song + ".repeat()"] {
    // The extra frame reaches the verse without charging for a whole block.
    for frames in [128L, 129L] {
      let clip = @render.mini(source, length=Frames(frames))
      let expected = @render.music(parsed, length=Frames(frames))
      assert_eq(clip.samples(), expected.samples())
    }
    try @render.mini(source, length=Frames(256)) catch {
      InvalidSource(OverLimit(PatternExpansion(detail))) =>
        assert_eq(detail.section, Some("b"))
      e => raise e
    } noraise {
      _ => fail("the second block must still be checked")
    }
  }
}
