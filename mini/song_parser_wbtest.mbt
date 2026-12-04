///|
fn gen_name() -> @cqc.Generator[String] {
  @cqc.elements(["a", "Z", "0", "_", "-", ":", ".", " ", "é", "😀", "/", "%"])
  .array_with_size(3)
  .map(parts => parts.join(""))
}

///|
test "prop: a compiled song names its parts and sections as its source does" {
  @qc.quick_check(
    @qc.forall(gen_name().zip(gen_name()), t => {
      let (section, part) = t
      let text = "song(section(\"\{section}\",1,note(\"60\")),part(\"\{part}\",\"\{section}\"))"
      let compiled = PlaybackInput::text(text).lower() catch {
        _ => return false
      }
      guard compiled.material() is Song(song, _) else { return false }
      song
      .occurrences()
      .iter()
      .map(o => (part_name(o.id()), section_name(o.section().id())))
      .collect() ==
      [(Some(part), Some(section))]
    }),
    max_success=300,
  )
}

///|
test "prop: only the encoding of a name decodes, and to that name" {
  let gen_text = @cqc.elements([
      "a", ".", "e9", ".e9.", ".0.", ".E9.", ".110000.", "-", "😀",
    ])
    .array_with_size(3)
    .map(parts => parts.join(""))
  @qc.quick_check(
    @qc.forall(gen_name().zip(gen_text), t => {
      let (name, text) = t
      identity_name(identity_text(name)) == Some(name) &&
      (match identity_name(text) {
        Some(decoded) => identity_text(decoded) == text
        None => true
      })
    }),
    max_success=500,
  )
}
