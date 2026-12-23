///|
/// `text` as one line of a report. A line break or terminal control in a
/// path, name or quoted source shows as an escape, so it can neither start a
/// line of its own nor act on the terminal.
pub fn one_line(text : StringView) -> String {
  let line = StringBuilder()
  for char in text {
    if char.is_printable() {
      line.write_char(char)
    } else {
      line.write_string(char.escape(quote=false))
    }
  }
  line.to_string()
}
