///|
pub const RATE : Int32 = 48000

///|
pub struct Cycles {
  count : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror NotPositive {
  NotPositive
}

///|
pub fn NotPositive::message(_ : NotPositive) -> String {
  "expected a positive integer"
}

///|
pub fn Cycles::Cycles(count : Int32) -> Cycles raise NotPositive {
  guard count > 0 else { raise NotPositive }
  { count, }
}
