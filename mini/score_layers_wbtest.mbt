///|
test "a layer gives its code without comments, spaces and the names of lets" {
  let info = Draft(
      "let bd = /* one; */ note(\"c4  e4\")  // two\n .room(0.2); let b = bd.slow(2) + bd;\n$: b\n$: bd.fast(2) + s(\"bd  sd\")\n",
    )
    .prepare_playback()
    .unwrap()
    .info()
  let codes = info.layers().map(layer => layer.code(rename=name => "<\{name}>"))
  assert_eq(codes, [
    "note(\"c4  e4\").room(0.2)", "<bd>.slow(2)+<bd>", "<bd>.fast(2)+s(\"bd  sd\")",
  ])
  assert_eq(info.layers().map(layer => layer.definition()), [
    Some("bd"),
    Some("b"),
    None,
  ])
}
