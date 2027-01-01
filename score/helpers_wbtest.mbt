///|
fn test_sound(name : String) -> @palette.Sound {
  @palette.Catalog::standard().find(name[:]).unwrap_or(@palette.default_sound)
}

///|
fn span_cycles(start : Int32, end : Int32) -> @time.Span {
  @time.Span(@time.Rational::from_int(start), @time.Rational::from_int(end))
}

///|
fn test_play(name : String, pitch~ : Double = 60.0) -> PatternExpr {
  PatternExpr(Play(@palette.Note(test_sound(name), pitch~)))
}

///|
fn test_seq(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Sequence(ReadOnlyArray::from_array(items))))
}

///|
fn test_stack(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Stack(ReadOnlyArray::from_array(items))))
}

///|
fn test_scale(num : Int64, den : Int64) -> @pattern.TimeScale raise {
  @pattern.TimeScale(@time.Rational(num, den))
}
