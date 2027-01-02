///|
fn cycles(num : Int64, den : Int64) -> @time.Rational {
  @time.Rational(num, den)
}

///|
fn has_name(image : @layout.ScoreImage, at : Int32, name : String) -> Bool {
  Array::makei(image.name_size(at), i => image[at + i]) ==
  @layout.name_words(name)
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
    let image = writer.image()
    assert_eq(image.milli_bpm(), 96000)
    for
      i, expected in [
        delay.left_beats,
        delay.right_beats,
        delay.feedback,
        delay.damping,
        master.drive,
        master.compression,
      ] {
      assert_eq(image.written_setting(i), expected)
    }
    assert_eq(image.kind() is RepeatingSong, repeat)
    assert_eq(image.kind() is Song, !repeat)
    assert_eq(
      cycles(image.song_length_num(), image.song_length_den()),
      @time.Rational(13L, 6L),
    )
    assert_eq(image.part_count(), 3)
    for i, id in ["z", "a", ".e9."] {
      let part = image.part(i)
      assert_true(has_name(image, part.name(image), id))
      // The shorter name first: a, z, .e9.
      assert_eq(image.part_by_name([1, 0, 2][i]).0, part.0)
      let section = part.section(image)
      assert_eq(
        cycles(section.rate_num(image), section.rate_den(image)),
        @time.Rational(1L, 1L),
      )
      let written = section.pattern(image).root(image)
      assert_true(written.operation(image) is Frame)
      let sound = written.child(image, 0).sound(image)
      // The section "A " plays a drum.
      assert_eq(sound != @palette.default_sound.code(), i == 1)
      let span = playable.outline()[i].span
      assert_eq(
        cycles(part.start_num(image), part.start_den(image)),
        span.start,
      )
      assert_eq(cycles(part.end_num(image), part.end_den(image)), span.end)
    }
    let section_of = i => image.part(i).section(image).0
    assert_eq(section_of(0), section_of(2))
    assert_true(section_of(0) != section_of(1))
    assert_eq(image.part(3).0, writer.used)
  }
}

///|
test "resized fills share the section, not the occurrence clock" {
  let text = "song(section(\"a\",1,note(\"60\")),section(\"b\",1,note(\"62\")),part(\"p\",\"a\",1),part(\"q\",\"a\",4),fill(\"gap\",\"b\"))"
  let words = FixedArray::make(256, 0)
  let writer : ScoreWriter = { words, used: 0, }
  writer.write_layout(PlaybackInput::text(text).resolve())
  let image = writer.image()
  assert_eq(image.part_count(), 4)
  let first = image.part(2)
  let second = image.part(3)
  assert_eq(first.section(image).0, second.section(image).0)
  for i, part in [first, second] {
    assert_true(has_name(image, part.name(image), "gap:\{i}"))
    let (start, end) = [(0, 1), (2, 4)][i]
    assert_eq(
      cycles(part.start_num(image), part.start_den(image)),
      @time.Rational::from_int(start),
    )
    assert_eq(
      cycles(part.end_num(image), part.end_den(image)),
      @time.Rational::from_int(end),
    )
  }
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
      // Header, silence, pattern without members, section, length and count. Each p0..p127
      // needs two words for its name, its place by name, and its row.
      let required = 17 + 4 + 3 + 5 + 5 + 13 * n
      for delta in [-1, 0, 1] {
        let words = FixedArray::make(required + delta, -1)
        let writer : ScoreWriter = { words, used: 0, }
        let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
        if delta < 0 {
          guard result is Err(OverLimit(Song(Exhausted(CompiledSize, at~, ..)))) &&
            at == prefix.length() else {
            return false
          }
        } else {
          guard result is Ok(_) &&
            writer.used == required &&
            cycles(
              writer.image().song_length_num(),
              writer.image().song_length_den(),
            ) ==
            @time.Rational(n.to_int64(), 3L) else {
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
    "bpm(72);master(1);song(section(\"v\",3,s(\"bd sd hh\")),part(\"x\",\"v\")).repeat()",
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
  let image = after.image()
  assert_true(image.kind() is Pattern)
  let written = @layout.PatternTable(image.body()).root(image)
  assert_eq(written.child(image, 0).pitch(image), 62.0)
  for i in 0..<after.used {
    assert_eq(words[i], clean.words[i])
  }
}
