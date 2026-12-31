///|
const REFERENCE = "../docs/mini-notation.md"

///|
const COOKBOOK = "../docs/guides/live-coding-cookbook.md"

///|
const SOUNDS = "../docs/sound-notation.md"

///|
/// What a table can list, by the word for it in the comment before the table. A
/// signal's method follows `sine` and a song's follows `song`, since a pattern has
/// methods of the same names.
fn table_rows() -> Map[String, Array[(String, String)]] raise {
  let { sounds, calls, signals, .. } = @mini.vocabulary()
  let terms = (terms : Array[@mini.Term]) => {
    terms.map(term => (term.name, term.description))
  }
  let rows = {
    "signals": terms(signals),
    "marks": terms(@mini.notation_marks()),
  }
  let add = (word : String, form : String, description : String) => {
    assert_false(rows.contains(word), msg="two entries are called '\{word}'")
    rows[word] = [(form, description)]
  }
  for sound in sounds {
    add(sound.name, sound.name, sound.description)
  }
  for call in calls {
    let name = call.written_name()
    let word = match call.position {
      // What `f` takes is what follows a pattern.
      Callback => continue
      AfterSignal => "sine\{name}"
      AfterSong => "song\{name}"
      Declaration => "\{name};"
      Arrangement | Pattern | SongItem | AfterPattern => name
    }
    add(word, call.form(), call.description)
  }
  rows
}

///|
fn escaped(text : String) -> String {
  text
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
}

///|
fn unescaped(html : String) -> String {
  html
  .replace_all(old="<br>", new="\n")
  .replace_all(old="&nbsp;", new=" ")
  .replace_all(old="&lt;", new="<")
  .replace_all(old="&gt;", new=">")
  .replace_all(old="&amp;", new="&")
}

///|
fn lines(text : String) -> Array[String] {
  text.split("\n").map(line => line.to_owned()).collect()
}

///|
/// `text` with the rows of every table after `<!-- vocabulary: … -->`. Everything
/// that a table can list is in one table.
fn with_tables(text : String) -> String raise {
  let rows = table_rows()
  let lines = lines(text)
  let written = []
  for i = 0; i < lines.length(); {
    written.push(lines[i])
    guard lines[i] is [.. "<!-- vocabulary: ", .. mark] else { continue i + 1 }
    guard mark is [.. words, .. " -->"] &&
      lines.get(i + 1) is Some("<dl>" | "<dl class=\"names\">" as start) else {
      fail("\{REFERENCE}:\{i + 1}: a table does not follow this")
    }
    written.push(start)
    for word in words.split(" ") {
      guard rows.get(word.to_owned()) is Some(listed) else {
        fail(
          "\{REFERENCE}:\{i + 1}: '\{word}' is unknown or already in a table",
        )
      }
      rows.remove(word.to_owned())
      for row in listed {
        let (form, description) = row
        written.push(
          "  <dt>\{escaped(form)}</dt><dd>\{escaped(description)}</dd>",
        )
      }
    }
    let mut end = i + 2
    while lines.get(end) is Some([.. "  <dt>", ..]) {
      end += 1
    }
    guard lines.get(end) == Some("</dl>") else {
      fail("\{REFERENCE}:\{end + 1}: this is not a row of a table")
    }
    continue end
  }
  guard rows.is_empty() else {
    fail("\{REFERENCE}: in no table: \{rows.keys().join(" ")}")
  }
  written.join("\n")
}

///|
/// The scores that `text` shows whole, each with its line: the fenced ones, and the
/// paragraphs that are one piece of code. Code inside a sentence may be a fragment.
fn shown_scores(path : String, text : String) -> Array[(Int32, String)] raise {
  let scores = []
  let mut fence : (Int32, Array[String])? = None
  for i, line in lines(text) {
    match (fence, line.trim()) {
      (Some((at, score)), "```") => {
        scores.push((at, score.join("\n")))
        fence = None
      }
      (Some((_, score)), _) => score.push(line)
      (None, "```mini" | "```mini-song") => fence = Some((i + 1, []))
      (None, [.. "<p><code>", .. rest]) => {
        guard rest is [.. score, .. "</code></p>"] else {
          fail("\{path}:\{i + 1}: a score does not end on its line")
        }
        scores.push((i + 1, unescaped(score.to_owned())))
      }
      _ => ()
    }
  }
  if fence is Some((at, _)) {
    fail("\{path}:\{at}: a score does not end")
  }
  scores
}

///|
/// The calls in `html` with names in place of their arguments, as in `.fast(n)`.
fn named_calls(html : String, values : Array[String]) -> Array[String] {
  let is_name = (argument : StringView) => {
    let name = argument.strip_suffix("?").unwrap_or(argument)
    name is ['a'..<='z' | 'A'..<='Z', ..] &&
    name
    .iter()
    .all(letter => letter is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_')) &&
    !values.contains(name.to_owned())
  }
  html
  .split("<code>")
  .drop(1)
  .filter_map(piece => piece.split("</code>").head())
  .filter(code => {
    code.find("(") is Some(open) &&
    open > 0 &&
    code.find(")") is Some(close) &&
    code[close + 1:] is ("" | ";") &&
    code[open + 1:close].split(", ").all(is_name)
  })
  .map(code => code.to_owned())
  .collect()
}

///|
/// `moon test --target native cli/check --update` writes them.
async test "the tables of the reference are those of the vocabulary" (
  t : @test.Test,
) {
  t.write(with_tables(@fs.read_text(REFERENCE)))
  t.snapshot(filename=@fs.realpath(REFERENCE))
}

///|
async test "a player accepts every score that the documentation shows" {
  for page in [(REFERENCE, 20), (COOKBOOK, 20), (SOUNDS, 5)] {
    let (path, least) = page
    let scores = shown_scores(path, @fs.read_text(path))
    assert_true(scores.length() >= least, msg=path)
    for score in scores {
      let (at, text) = score
      let verdict = live(text)
      guard verdict is Accepted(_) else {
        fail(report(verdict, "\{path}:\{at}"))
      }
    }
  }
}

///|
async test "the notes of the reference name arguments as its tables do" {
  let { calls, signals, .. } = @mini.vocabulary()
  let forms = calls.map(call => call.form())
  let named = named_calls(
    @fs.read_text(REFERENCE),
    signals.map(signal => signal.name),
  )
  assert_true(named.length() > 10)
  assert_eq(named.filter(call => !forms.contains(call)), [])
}
