///|
/// A place in a source, for an author to find. Lines and columns count from 1.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct TextPosition {
  /// A UTF-16 offset.
  at : Int32
  line : Int32
  column : Int32
}

///|
/// Where offset `at` of `text` is.
pub fn TextPosition::TextPosition(text : String, at : Int32) -> TextPosition {
  let (line, line_start) = for
    i in 0..<at.min(text.length())
    line = 1, line_start = 0 {
    if text[i] == '\n' {
      continue line + 1, i + 1
    }
    continue line, line_start
  } nobreak {
    (line, line_start)
  }
  { at, line, column: at - line_start + 1, }
}
