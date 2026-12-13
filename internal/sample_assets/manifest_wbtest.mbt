///|
test "compact manifest round-trips at exactly 1 MiB of escaped UTF-8" {
  let suffix = "音🎵\"\\.wav"
  let wire =
    #|{"samples":[{"name":"voice","file":"音🎵\"\\.wav","root":"A4"}]}
  let limit = 1024 * 1024
  let file = "a".repeat(limit - @utf8.encode(wire).length()) + suffix
  guard encode_manifest([("voice", file, "A4")]) is Ok(bytes) else {
    fail("exact limit must fit")
  }
  assert_eq(bytes.length(), limit)
  guard parse_manifest(bytes) is Ok([{ name, file: path, root, }]) else {
    fail("export must reopen")
  }
  assert_eq(name, "voice")
  assert_eq(path.0, file)
  assert_eq(root, "A4")
  assert_true(encode_manifest([("voice", file + "x", "A4")]) is Err(_))
  assert_true(parse_manifest(bytes + b" ") is Err(_))
}

///|
test "manifest export enforces the decoder's path rules" {
  for file in ["", " \t", "a\u0000.wav"] {
    assert_true(encode_manifest([("voice", file, "A4")]) is Err(_))
    let json : Json = {
      "samples": [{ "name": "voice", "file": file, "root": "A4" }],
    }
    assert_true(parse_manifest(@utf8.encode(json.stringify())) is Err(_))
  }
}
