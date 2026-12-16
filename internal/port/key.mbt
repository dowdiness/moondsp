///|
pub using @session {type Region}

///|
#cfg(target="wasm-gc")
pub using @session {warmup_region}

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
pub(all) enum Decision {
  Accepted
  RestartRequired
  EvaluationLimit
  InvalidComparison
}

///|
pub(all) enum Publication {
  Accepted = 1
  RestartRequired = 2
  Expired = 3
  RepeatShorterThanBlock = 4
  SongEndOutOfRange = 5
  EvaluationLimit = 6
  Faulted = 7
}

///|
pub(all) struct Pair {
  base : @read.Program
  next : @read.Program
}
