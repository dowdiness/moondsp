///|
test "prop: a position's line and UTF-16 column are those of the line it falls in" {
  let gen_line = @cqc.elements(["a", " ", "😀", "é", "\""]).flat_map(c => {
    @cqc.int_range(0, 6, inclusive=false).map(n => {
      [ for _ in 0..<n => c ].join("")
    })
  })
  let gen = @cqc.int_range(1, 5, inclusive=false)
    .flat_map(count => gen_line.array_with_size(count))
    .flat_map(lines => {
      @cqc.int_range(0, lines.length(), inclusive=false).flat_map(line => {
        @cqc.int_range(0, lines[line].length() + 1, inclusive=false).map(column => {
          (lines, line, column)
        })
      })
    })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (lines, line, column) = t
      let mut at = column
      for i in 0..<line {
        at += lines[i].length() + 1
      }
      TextPosition(lines.join("\n"), at) ==
      { at, line: line + 1, column: column + 1, }
    }),
    max_success=500,
  )
}
