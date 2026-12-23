///|
test "distinct rest() nodes share one emitted silence instruction" {
  let distinct = @score.sequence(
    Array::makei(1536, i => {
      if i % 256 == 0 {
        @score.sound("bd")
      } else {
        @score.rest()
      }
    }),
  )
  let blank = @score.rest()
  let shared = @score.sequence(
    Array::makei(1536, i => {
      if i % 256 == 0 {
        @score.sound("bd")
      } else {
        blank
      }
    }),
  )
  let (distinct_compiled, _) = compile_prepared_to_score(
    PreparedScore::from_pattern(distinct),
  )
  let (shared_compiled, _) = compile_prepared_to_score(
    PreparedScore::from_pattern(shared),
  )
  assert_eq(distinct_compiled.words, shared_compiled.words)
}
