///|
async test "the reported version matches moon.mod" {
  let manifest = @fs.read_text("moon.mod")
  let expected = "version = \"\{VERSION}\""
  assert_true(manifest.split("\n").any(line => line.trim() == expected))
}
