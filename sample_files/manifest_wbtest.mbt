///|
fn refused(f : () -> Unit raise ManifestError) -> Bool {
  try f() catch {
    _ => true
  } noraise {
    _ => false
  }
}

///|
test "compact manifest round-trips at exactly 1 MiB of escaped UTF-8" {
  let suffix = "音🎵\"\\.wav"
  let wire =
    #|{"samples":[{"name":"voice","file":"音🎵\"\\.wav","root":"A4","channels":"mono"}]}
  let limit = 1024 * 1024
  let file = "a".repeat(limit - @utf8.encode(wire).length()) + suffix
  let entry : Entry = {
    name: "voice",
    file: FileName(file),
    root: "A4",
    channels: Mono,
  }
  let bytes = encode_manifest([entry])
  assert_eq(bytes.length(), limit)
  guard parse_manifest(bytes) is [{ name, file: path, root, channels: Mono, }] else {
    fail("export must reopen")
  }
  assert_eq(name, "voice")
  assert_eq(path.0, file)
  assert_eq(root, "A4")
  assert_true(
    refused(() => {
      ignore(encode_manifest([{ ..entry, file: FileName(file + "x"), }]))
    }),
  )
  assert_true(refused(() => ignore(parse_manifest(bytes + b" "))))
}

///|
test "channels default to preserve and both policies round-trip explicitly" {
  let wire =
    #|{"samples":[{"name":"x","file":"x.wav","root":"A4"}]}
  assert_true(
    parse_manifest(@utf8.encode(wire)) is [{ channels: Preserve, .. }],
  )
  let mixed =
    #|{"samples":[{"name":"x","file":"x.wav","root":"A4","channels":"mono"},
    #|{"name":"y","file":"x.wav","root":"A4","channels":"preserve"}]}
  let entries = parse_manifest(@utf8.encode(mixed))
  assert_true(entries is [{ channels: Mono, .. }, { channels: Preserve, .. }])
  assert_eq(
    encode_manifest(entries),
    @utf8.encode(mixed.replace_all(old="\n", new="")),
  )
  for
    policy in [
      "null", "2", "true", "[]", "{}", "\"stereo\"", "\"Mono\"", "\"preserve \"",
      "\"mono\",\"channels\":\"preserve\"",
    ] {
    let bad =
      $|{"samples":[{"name":"x","file":"x.wav","root":"A4","channels":\{policy}}]}
    assert_true(refused(() => ignore(parse_manifest(@utf8.encode(bad)))))
  }
}

///|
test "manifest export enforces the decoder's path rules" {
  for file in ["", " \t", "a\u0000.wav"] {
    assert_true(FileName::parse(file) is None)
    let json : Json = {
      "samples": [{ "name": "voice", "file": file, "root": "A4" }],
    }
    assert_true(
      refused(() => ignore(parse_manifest(@utf8.encode(json.stringify())))),
    )
  }
}
