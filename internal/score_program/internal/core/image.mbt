///|
/// `words` as a program. The first `prefix` are what plays, and the rest only compares.
pub fn seal(words : FixedArray[Int32], prefix : Int32) -> Program {
  if words[HEADER_KIND] == KIND_REPEATING_SONG {
    let table = words[HEADER_TABLE]
    words[HEADER_REPEAT_CEILING] = repeat_ceiling(
      score_i64(words, table),
      score_i64(words, table + 2),
      score_i64(words, prefix + 2),
      score_i64(words, prefix + 4),
    )
  }
  let table = words[HEADER_TABLE]
  let looped = words[HEADER_KIND] == KIND_LOOP
  {
    image: words,
    playable_words: prefix,
    count: if looped {
      1
    } else {
      words[table + TABLE_OCCURRENCE_COUNT]
    },
    table,
    is_pattern: looped,
    ticks: score_i64(words, prefix),
  }
}

///|
pub fn score_i64(w : FixedArray[Int32], pos : Int32) -> Int64 {
  (w[pos + 1].to_int64() << 32) | (w[pos].to_int64() & 0xffffffffL)
}
