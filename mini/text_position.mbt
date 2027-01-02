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
/// Where offset `at` of `text` is. To find many places in one text, use `TextLines`.
pub fn TextPosition::TextPosition(text : String, at : Int32) -> TextPosition {
  TextLines(text).position(at)
}

///|
/// Where each line of a text starts, in order. The first starts at 0.
priv struct TextLines {
  starts : ReadOnlyArray[Int32]
}

///|
fn TextLines::TextLines(text : String) -> TextLines {
  let starts : Array[Int32] = [0]
  for i in 0..<text.length() {
    if text[i] == '\n' {
      starts.push(i + 1)
    }
  }
  { starts: ReadOnlyArray::from_array(starts), }
}

///|
/// A place after the text is in its last line.
fn TextLines::position(self : TextLines, at : Int32) -> TextPosition {
  // Line `low` starts at or before `at`; line `high`, if there is one, after it.
  let line = for low = 0, high = self.starts.length(); high - low > 1; {
    let middle = (low + high) / 2
    if self.starts[middle] <= at {
      continue middle, high
    }
    continue low, middle
  } nobreak {
    low
  }
  { at, line: line + 1, column: at - self.starts[line] + 1, }
}
