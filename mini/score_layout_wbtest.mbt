///|
fn packed_time(words : FixedArray[Int32], at : Int32) -> @time.Rational {
  @time.Rational(read_serial(words, at), read_serial(words, at + 2))
}

///|
fn packed_id(words : FixedArray[Int32], at : Int32) -> String {
  let text = StringBuilder()
  for i in 0..<words[at] {
    let byte = (words[at + 1 + i / 4] >> (24 - 8 * (i % 4))) & 255
    text.write_char(byte.unsafe_to_char())
  }
  text.to_string()
}

///|
test "layout stores bus values, exact spans and source order separately from the ID index" {
  let settings = "bpm(96);delay(0.5,1,0.25,0.75);master(0.5,1);"
  let body = "song(section(\"A.\",3/2,note(\"60\")),section(\"A \",1/3,s(\"bd\")),part_id(\"z\",\"first\",\"A.\",2/3),part(\"a\",\"A \",1/3),part(\"é\",\"A.\",0))"
  for repeat in [false, true] {
    let text = settings + body + (if repeat { ".repeat()" } else { "" })
    let input = PlaybackInput::text(text)
    let tracked = input.resolve()
    let playable = Draft(text)
      .check_playback_within(calibrated_window())
      .unwrap().info
    let words = FixedArray::make(256, -1)
    let writer : ScoreWriter = { words, used: 0, }
    writer.write_layout(tracked)
    let delay = playable.delay()
    let master = playable.master()
    assert_eq(words[0], 96000)
    for
      i, expected in [
        delay.left_beats(),
        delay.right_beats(),
        delay.feedback(),
        delay.damping(),
        master.drive(),
        master.compression(),
      ] {
      assert_eq(read_serial(words, 2 + 2 * i), expected.reinterpret_as_int64())
    }
    assert_eq(words[14], if repeat { 2 } else { 1 })
    let table = words[15]
    assert_eq(packed_time(words, table), @time.Rational(13L, 6L))
    assert_eq(words[table + 4], 3)
    let rows = table + 8
    for i, id in ["z", "a", ".e9."] {
      let row = rows + i * 10
      assert_eq(packed_id(words, words[row]), id)
      // Shortlex: a, z, .e9.
      assert_eq(words[table + 5 + i], [1, 0, 2][i])
      let section = words[row + 1]
      assert_eq(
        packed_id(words, section + 5),
        if i == 1 {
          "section:A.20."
        } else {
          "section:A.2e."
        },
      )
      assert_eq(packed_time(words, section + 1), @time.Rational(1L, 1L))
      assert_eq(words[words[words[section]]], 10)
      assert_eq(packed_time(words, row + 2), playable.outline()[i].span.start)
      assert_eq(packed_time(words, row + 6), playable.outline()[i].span.end)
    }
    assert_eq(words[rows + 1], words[rows + 21])
    assert_true(words[rows + 1] != words[rows + 11])
    assert_eq(rows + 30, writer.used)
  }
}

///|
test "resized fills share the section, not the occurrence clock" {
  let text = "song(section(\"a\",1,note(\"60\")),section(\"b\",1,note(\"62\")),part(\"p\",\"a\",1),part(\"q\",\"a\",4),fill(\"gap\",\"b\"))"
  let words = FixedArray::make(256, 0)
  let writer : ScoreWriter = { words, used: 0, }
  writer.write_layout(PlaybackInput::text(text).resolve())
  let first = words[15] + 5 + 4 + 20
  let second = first + 10
  assert_eq(words[first + 1], words[second + 1])
  assert_eq(packed_id(words, words[first]), "gap:0")
  assert_eq(packed_id(words, words[second]), "gap:1")
  assert_eq(packed_time(words, first + 2), @time.Rational(0L, 1L))
  assert_eq(packed_time(words, first + 6), @time.Rational(1L, 1L))
  assert_eq(packed_time(words, second + 2), @time.Rational(2L, 1L))
  assert_eq(packed_time(words, second + 6), @time.Rational(4L, 1L))
}

///|
test "layout capacity charges one shared section and exactly one row per occurrence" {
  @qc.quick_check_fn_error(
    fn(size : Byte) raise {
      let n = 1 + size.to_int() % 128
      let parts = Array::makei(n, i => "part(\"p\{i}\",\"s\")")
      let prefix = "/* 🎵 */ bpm(90);"
      let text = prefix +
        "song(section(\"s\",1/3,silence()),\{parts.join(",")})"
      let tracked = PlaybackInput::text(text).resolve()
      // Settings + epoch + silence + empty material + section +
      // duration and count. Each p0..p127
      // needs two ID words, index and span row.
      let required = 16 + 2 + 4 + 4 + 9 + 5 + 13 * n
      for delta in [-1, 0, 1] {
        let words = FixedArray::make(required + delta, -1)
        let writer : ScoreWriter = { words, used: 0, }
        let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
        if delta < 0 {
          guard result is Err(OverLimit(Exhausted(CompiledSize, at))) &&
            at == prefix.length() else {
            return false
          }
        } else {
          guard result is Ok(_) &&
            writer.used == required &&
            packed_time(words, words[15]) == @time.Rational(n.to_int64(), 3L) else {
            return false
          }
          if delta > 0 && words[required] != -1 {
            return false
          }
        }
      }
      true
    },
    max_success=40,
  )
}

///|
test "pattern overwrites a repeating song with no stale settings or arrangement pointer" {
  let song = PlaybackInput::text(
    "bpm(72);master(1);song(section(\"v\",3,s(\"bd\")),part(\"x\",\"v\")).repeat()",
  ).resolve()
  let pattern = PlaybackInput::text("note(\"62\")").resolve()
  let words = FixedArray::make(128, -1)
  let before : ScoreWriter = { words, used: 0, }
  before.write_layout(song)
  let after : ScoreWriter = { words, used: 0, }
  after.write_layout(pattern)
  let clean : ScoreWriter = { words: FixedArray::make(after.used, 0), used: 0, }
  clean.write_layout(pattern)
  assert_true(after.used < before.used)
  assert_eq(words[14], 0)
  assert_eq(words[words[15]], 27)
  assert_eq(words[27], 10)
  for i in 0..<after.used {
    assert_eq(words[i], clean.words[i])
  }
}

///|
test "packed identities compare like the compiler's keys at any word boundary" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let shared = Array::make(pair.0.to_int() % 12, "p").join("")
      let suffix = ["az", "za", "é", "🎵", ".", "a", "xyzw", "xyzz"]
      let a = @identity.encode_name(shared + suffix[pair.1.to_int() % 8])
      let b = @identity.encode_name(shared + suffix[pair.1.to_int() / 8 % 8])
      let writer : ScoreWriter = { words: FixedArray::make(32, -1), used: 0, }
      let x = writer.identity(a, 0)
      let y = writer.identity(b, 0)
      let mut order = 0
      for i in 0..<(y - x) {
        order = writer.words[x + i].compare(writer.words[y + i])
        if order != 0 {
          break
        }
      }
      packed_id(writer.words, x) == a &&
      packed_id(writer.words, y) == b &&
      (order < 0) == (a < b) &&
      (order == 0) == (a == b)
    },
    max_success=100,
  )
}
