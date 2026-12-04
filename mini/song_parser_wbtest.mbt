///|
fn outline_of(text : String) -> Array[PartOutline]? {
  let draft = Draft(text) catch { _ => return None }
  draft
  .check_playback_within(calibrated_window())
  .map(playable => playable.outline())
  .to_option()
}

///|
fn gen_name() -> @cqc.Generator[String] {
  @cqc.elements(["a", "Z", "0", "_", "-", ":", ".", " ", "é", "😀", "/", "%"])
  .array_with_size(3)
  .map(parts => parts.join(""))
}

///|
test "prop: a song's outline names each part and its section as the source wrote them, in time order" {
  let gen = gen_name()
    .array_with_size(2)
    .zip(@cqc.int_range(1, 4).array_with_size(2))
    .zip(@cqc.elements([false, true]))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let ((labels, lengths), with_id) = t
      guard labels[0] != labels[1] else { return true }
      let sections = lengths
        .mapi((i, n) => "section(\"s\{i}\",\{n},note(\"60\"))")
        .join(",")
      let parts = labels
        .mapi((i, label) => {
          let section = "s\{1 - i}"
          if with_id {
            "part_id(\"id\{i}\",\"\{label}\",\"\{section}\")"
          } else {
            "part(\"\{label}\",\"\{section}\")"
          }
        })
        .join(",")
      let text = "song(\{sections},\{parts})"
      let outline = outline_of(text)
      let first = @pattern.Rational::from_int(lengths[1])
      let end_ = first + @pattern.Rational::from_int(lengths[0])
      outline.map(parts => parts.map(p => (p.name, p.section, p.span))) ==
      Some([
        (
          labels[0],
          "s1",
          @pattern.TimeSpan(@pattern.Rational::from_int(0), first),
        ),
        (labels[1], "s0", @pattern.TimeSpan(first, end_)),
      ])
    }),
    max_success=300,
  )
}

///|
test "prop: a pattern plays with an empty outline, and an unparsable source does not play" {
  @qc.quick_check(
    @qc.forall(
      @cqc.elements(["note(\"60\")", "s(\"bd\"", "song(", "s(\"bd sd\")"]),
      text => {
        let outline = outline_of(text)
        match outline {
          Some([]) => !text.has_prefix("song") && text.has_suffix(")")
          None => !text.has_suffix(")")
          _ => false
        }
      },
    ),
    max_success=20,
  )
}
