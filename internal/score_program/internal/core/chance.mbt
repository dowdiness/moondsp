// What an operation does in one cycle or slot, or to one note.

///|
/// How many slots further `slot` of `cycle` reads.
fn @layout.Node::scramble_offset(
  self : @layout.Node,
  image : ScoreImage,
  cycle : Int64,
  slot : Int32,
) -> Int64 {
  let seed = self.scramble_seed(image)
  let slot = slot.to_int64()
  let draw = 2L * slot
  @clock_grid.scramble_offset(
    slot~,
    slots=self.scramble_slots(image).to_int64(),
    threshold=self.scramble_threshold(image),
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=draw + 1L),
  )
}

///|
/// Whether a `Degrade` leaves out the note that starts at `start`.
fn @layout.Node::drops(
  self : @layout.Node,
  image : ScoreImage,
  start : Position,
) -> Bool {
  @random.draw_pair_u53(
    seed=self.degrade_seed(image),
    first=start.numerator(),
    second=start.den,
  ) <
  self.degrade_threshold(image)
}

///|
/// Which child an `Every` plays in `cycle`: 1, the changed one, in each cycle that its
/// period divides.
fn @layout.Node::branch_in_cycle(
  self : @layout.Node,
  image : ScoreImage,
  cycle : Int64,
) -> Int32 {
  let period = self.every_period(image)
  if cycle % period == 0L {
    1
  } else {
    0
  }
}
