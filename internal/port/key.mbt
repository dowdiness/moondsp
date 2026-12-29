///|
enum Key {
  Access
}

///|
pub let key : Key = Access

///|
pub(all) struct Destination[T](@session.Destination[T])

///|
pub(all) struct Candidate[T](@session.BoundScore[T])

///|
pub(all) struct Comparison(@read.ScoreMatch)

///|
pub(all) struct Pair {
  base : @read.Program
  next : @read.Program
}
