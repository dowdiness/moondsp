///|
/// Arena capacity in Float values, including pending and retired blocks.
pub const STORE_SCALARS : Int32 = 8_388_608

///|
pub const MAX_FRAMES : Int32 = 1_440_000

///|
pub const PING_SECONDS = 1.5

///|
pub const BURST_SECONDS = 0.3

///|
/// The frames a generated sample of `seconds` takes at `hz`: at least one, as
/// a sample is never empty.
pub fn frames(seconds : Double, hz : Double) -> Int32 {
  (seconds * hz).round().max(1.0).to_int()
}
