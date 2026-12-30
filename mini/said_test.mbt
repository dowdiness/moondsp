///|
test "a song knows what it sets each control to, in every part and shape" {
  let song = @mini.PlaybackInput::text(
    "song(section(\"a\", 1, stack(note(\"c4\").s(\"pad\").release(\"0.5 2\"), note(\"e4\").s(\"pad\").release(3).slow(4))), section(\"b\", 1, s(\"bd\").lpf(sine.range(200, 900)).every(2, room(0.4))), part(\"p\", \"a\"), part(\"q\", \"b\"))",
  ).to_song()
  assert_eq(song.range_of(Release), Some((0.5, 3.0)))
  assert_eq(song.range_of(LowpassCutoff), Some((200.0, 900.0)))
  assert_eq(song.range_of(ReverbSend), Some((0.4, 0.4)))
  assert_eq(song.range_of(Attack), None)
  assert_true(song.has_sound(@palette.pad) && song.has_sound(@palette.kick))
  assert_false(song.has_sound(@palette.snare))
}
