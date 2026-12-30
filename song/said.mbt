///|
/// What a score says somewhere in it, whether or not that is ever heard.
struct Said {
  /// The codes of its sounds.
  sounds : Set[Int32]
  /// The least and the most of each control.
  controls : Map[@control.Control, (Double, Double)]
}

///|
fn Said::Said() -> Said {
  { sounds: Set([]), controls: Map([]), }
}

///|
fn Said::add(
  self : Said,
  control : @score.ScoreControl,
  values : @score.PatternTree[@score.ControlInput],
) -> Unit {
  let count = (value : Double) => {
    for key in control.keys() {
      let (least, most) = self.controls.get(key).unwrap_or((value, value))
      self.controls[key] = (least.min(value), most.max(value))
    }
  }
  values.fold(
    leaf=input => {
      match input {
        Value(value) => count(value)
        Signal(_, low~, high~, ..) => {
          count(low)
          count(high)
        }
      }
    },
    combine=_ => (),
  )
}

///|
/// Whether the score writes `sound`.
pub fn Song::has_sound(self : Song, sound : @palette.Sound) -> Bool {
  self.said.sounds.contains(sound.code())
}

///|
/// The least and the most that the score sets `control` to, or `None` if it never does.
pub fn Song::range_of(
  self : Song,
  control : @control.Control,
) -> (Double, Double)? {
  self.said.controls.get(control)
}
