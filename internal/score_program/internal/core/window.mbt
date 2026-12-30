///|
/// The part of time in which a node is asked for its notes. From the notes that start at
/// `from` until those that end at `until`, it goes from the side `After` until the side
/// `Before`. One moment, for which the two are the same, has the same side twice. So a
/// slice or a sound can be looked up at the start of a note, wherever that is.
///
/// A buffer has some of them for each depth, since wasm-gc would allocate each that is
/// returned.
priv struct Window {
  from : Position
  mut from_side : BoundarySide
  until : Position
  mut until_side : BoundarySide
}

///|
fn Window::Window() -> Window {
  { from: Position(), from_side: After, until: Position(), until_side: Before, }
}

///|
fn Window::copy_from(self : Window, other : Window) -> Unit {
  self.from.copy_from(other.from)
  self.from_side = other.from_side
  self.until.copy_from(other.until)
  self.until_side = other.until_side
}

///|
/// What is there at `moment`, and not what ends there.
fn Window::set_moment(self : Window, moment : Position) -> Unit {
  self.from.copy_from(moment)
  self.from_side = After
  self.until.copy_from(moment)
  self.until_side = After
}

///|
fn Window::first_cycle(self : Window) -> Int64 {
  self.from.cycle_at(self.from_side)
}

///|
fn Window::last_cycle(self : Window) -> Int64 {
  self.until.cycle_at(self.until_side)
}

///|
/// The part of `whole` that is in `cycle`, one of its cycles.
fn Window::take_cycle(self : Window, whole : Window, cycle : Int64) -> Unit {
  self.copy_from(whole)
  if cycle != whole.first_cycle() {
    self.from.set_cycle(cycle, 0L, 1L)
    self.from_side = After
  }
  if cycle != whole.last_cycle() {
    self.until.set_cycle(cycle + 1L, 0L, 1L)
    self.until_side = Before
  }
}

///|
/// Cut off what is before `num / den` in `cycle`.
fn Window::start_at(
  self : Window,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  set_boundary(self.from, cycle, num, den)
  self.from_side = After
}

///|
/// Cut off what is after `num / den` in `cycle`.
fn Window::end_at(
  self : Window,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  set_boundary(self.until, cycle, num, den)
  self.until_side = Before
}

///|
fn Window::change_rate(
  self : Window,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
) -> Unit {
  change_rate(self.from, rate_num~, rate_den~, offset~, anchor~)
  change_rate(self.until, rate_num~, rate_den~, offset~, anchor~)
}

///|
/// Mirror `other` around the middle of the cycle `anchor`. Its end becomes the start.
fn Window::set_mirrored(self : Window, other : Window, anchor~ : Int64) -> Unit {
  self.from.copy_from(other.until)
  mirror(self.from, anchor~)
  self.from_side = other.until_side.flipped()
  self.until.copy_from(other.from)
  mirror(self.until, anchor~)
  self.until_side = other.from_side.flipped()
}
