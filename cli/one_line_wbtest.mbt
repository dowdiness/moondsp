///|
test "one line keeps readable text and escapes breaks and controls" {
  for
    case in [
      (
        "曲/café 🎹 'a' \"b\" C:\\x.mini", "曲/café 🎹 'a' \"b\" C:\\x.mini",
      ),
      ("a\u{1b}[31mb", "a\\u{1b}[31mb"),
      ("a\nb\r\tc", "a\\nb\\r\\tc"),
      ("\u{7f}\u{9b}\u{202e}\u{2028}", "\\u{7f}\\u{9b}\\u{202e}\\u{2028}"),
    ] {
    let (text, line) = case
    assert_eq(one_line(text), line)
  }
}

///|
fn report_text(source : String, path : String) -> String raise {
  let sample_rate = 48000
  let block_size = 128
  let player = @check.player(sample_rate~, block_size~)
  let verdict = @check.check(source, player)
  let report : @check.Report = { sample_rate, block_size, verdict, }
  body(report.to_lines(path~))
}

///|
/// Every line must be one the report wrote: none may start as a forgery does.
fn assert_no_forged_line(source : String, path : String) -> Unit raise {
  let text = report_text(source, path)
  assert_false(text.contains("\u{1b}"), msg=text)
  assert_false(
    text
    .split("\n")
    .any(line => {
      line.has_prefix("x.mini:1:1:") ||
      line.has_prefix("Warning at 1:1: forged")
    }),
    msg=text,
  )
}

///|
test "paths, names and quoted source cannot forge a report line" {
  for line in ["x.mini:1:1: forged", "Warning at 1:1: forged"] {
    let forged = "a\u{1b}[31m\n\{line}"
    assert_no_forged_line("s(\"bd\").gain(2)", forged)
    // An error that quotes the source.
    assert_no_forged_line("note(\"60\").voiceLead(\"\{forged}\")", "-")
    // An over-limit report writes real line breaks around the section names.
    let sections = [
      for i in 1..<3 => "section(\"\{forged}\{i}\", 4, s(\"bd*256\"))"
    ].join(", ")
    let parts = [
      for i in 0..<120 => "part(\"p\{i}\", \"\{forged}\{i % 2 + 1}\", 0)"
    ].join(", ")
    let source = "song(\{sections}, \{parts})"
    assert_true(
      report_text(source, "-").contains(
        "\n  The largest shares come from:\n    ",
      ),
    )
    assert_no_forged_line(source, "-")
    assert_no_forged_line(source, forged)
  }
}
