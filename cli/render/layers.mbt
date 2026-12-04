///|
priv struct Binding {
  name : String
  start : Int32
  end : Int32
  references : Array[String]
}

///|
fn is_ident(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_'
}

///|
fn skipped_end(text : String, at : Int32) -> Int32? {
  guard at < text.length() else { return None }
  if text[at] == '"' {
    let mut end_ = at + 1
    while end_ < text.length() && text[end_] != '"' {
      end_ += 1
    }
    return Some(@cmp.minimum(end_ + 1, text.length()))
  }
  guard at + 1 < text.length() && text[at] == '/' else { return None }
  if text[at + 1] == '/' {
    let mut end_ = at + 2
    while end_ < text.length() && text[end_] != '\n' {
      end_ += 1
    }
    return Some(end_)
  }
  guard text[at + 1] == '*' else { return None }
  let mut end_ = at + 2
  while end_ + 1 < text.length() &&
        !(text[end_] == '*' && text[end_ + 1] == '/') {
    end_ += 1
  }
  Some(@cmp.minimum(end_ + 2, text.length()))
}

///|
fn idents(text : String) -> Array[(String, Int32)] {
  let found = []
  let mut i = 0
  while i < text.length() {
    if skipped_end(text, i) is Some(end_) {
      i = end_
    } else if is_ident(text[i]) {
      let start = i
      while i < text.length() && is_ident(text[i]) {
        i += 1
      }
      found.push((text[start:i].to_owned(), start))
    } else {
      i += 1
    }
  }
  found
}

///|
fn statement_end(text : String, from : Int32) -> Int32 {
  let mut i = from
  while i < text.length() {
    if skipped_end(text, i) is Some(end_) {
      i = end_
    } else if text[i] == ';' {
      return i
    } else {
      i += 1
    }
  }
  text.length()
}

///|
fn bindings(text : String) -> Array[Binding] {
  let words = idents(text)
  let found : Array[Binding] = []
  for i, word in words {
    guard word.0 == "let" && i + 1 < words.length() else { continue }
    let (name, name_at) = words[i + 1]
    let mut start = name_at + name.length()
    while start < text.length() && text[start] != '=' {
      start += 1
    }
    let end_ = statement_end(text, start + 1)
    let references = words.filter(w => w.1 > start && w.1 < end_).map(w => w.0)
    found.push({ name, start: start + 1, end: end_, references, })
  }
  let names = found.map(b => b.name)
  found.map(b => {
    ..b,
    references: b.references.filter(r => names.contains(r)),
  })
}

///|
fn silence(text : String, muted : Array[Binding]) -> String {
  let out = StringBuilder()
  let mut at = 0
  for binding in muted.copy()..sort_by_key(b => b.start) {
    out.write_string(text[at:binding.start].to_owned())
    out.write_string(" s(\"~\")")
    at = binding.end
  }
  out.write_string(text[at:].to_owned())
  out.to_string()
}
