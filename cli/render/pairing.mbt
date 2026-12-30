///|
/// A layer of either version, or one of each that are the same to the author, by
/// their places among the layers of their score.
priv enum LayerPair {
  Both(new~ : Int32, old~ : Int32, edited~ : Bool)
  New(Int32)
  Gone(Int32)
}

///|
/// How much of two codes has to be alike for one to be the other, edited.
const ALIKE : Double = 0.5

///|
/// Which layer was which, in the order of the new version, and then those that are
/// gone.
///
/// A name says what a `let` is. A `let` without its name is paired as the other layers
/// are: the same code is the same layer wherever it is now, and the rest keep their
/// order, and are paired so that the codes of the pairs have the most in common. All
/// `let`s come first, since a new name of one is not an edit where it is used.
fn pair_layers(
  new : ArrayView[@mini.ScoreLayer],
  old : ArrayView[@mini.ScoreLayer],
) -> Array[LayerPair] {
  let old_of : Array[Int32?] = Array::make(new.length(), None)
  let is_gone = Array::make(old.length(), true)
  // What the old version called each `let` that has another name now.
  let renamed : Map[String, String] = Map([])
  let code = (layer : @mini.ScoreLayer) => layer.code(rename=name => name)
  let old_code = (layer : @mini.ScoreLayer) => {
    layer.code(rename=name => renamed.get(name).unwrap_or(name))
  }
  fn pair(i : Int32, j : Int32) -> Unit {
    old_of[i] = Some(j)
    is_gone[j] = false
    if new[i].definition() is Some(name) &&
      old[j].definition() is Some(before) &&
      name != before {
      renamed[before] = name
    }
  }

  fn pair_same(same : (@mini.ScoreLayer, @mini.ScoreLayer) -> Bool) -> Unit {
    for i, layer in new {
      guard old_of[i] is None else { continue }
      for j, other in old {
        if is_gone[j] && same(layer, other) {
          pair(i, j)
          break
        }
      }
    }
  }

  fn pair_by_code(is_considered : (@mini.ScoreLayer) -> Bool) -> Unit {
    let has_code = (layer : @mini.ScoreLayer) => {
      layer.at() is Some(_) && is_considered(layer)
    }
    pair_same((a, b) => has_code(a) && has_code(b) && code(a) == old_code(b))
    let left = [
      for i, layer in new if old_of[i] is None && has_code(layer) => {
        (i, code(layer))
      }
    ]
    let missing = [
      for j, layer in old if is_gone[j] && has_code(layer) => {
        (j, old_code(layer))
      }
    ]
    for each in most_alike(left.map(l => l.1), missing.map(m => m.1)) {
      pair(left[each.0].0, missing[each.1].0)
    }
  }

  pair_same((a, b) => {
    match (a.definition(), b.definition()) {
      (Some(a), Some(b)) => a == b
      _ => a.at() is None && b.at() is None
    }
  })
  pair_by_code(layer => layer.definition() is Some(_))
  pair_by_code(_ => true)
  [
    ..old_of.mapi((i, j) => {
      match j {
        Some(j) => Both(new=i, old=j, edited=code(new[i]) != old_code(old[j]))
        None => New(i)
      }
    }),
    ..[
      for j, gone in is_gone if gone => Gone(j)
    ],
  ]
}

///|
/// Pairs in the order of both, with the greatest sum of how much more than `ALIKE`
/// they have in common.
fn most_alike(a : Array[String], b : Array[String]) -> Array[(Int32, Int32)] {
  let gain = a.map(x => b.map(y => likeness(x, y) - ALIKE))
  // best[i][j] is the sum for what is left from a[i] and b[j] on.
  let best = Array::makei(a.length() + 1, _ => Array::make(b.length() + 1, 0.0))
  for i = a.length() - 1; i >= 0; i = i - 1 {
    for j = b.length() - 1; j >= 0; j = j - 1 {
      best[i][j] = best[i + 1][j]
        .max(best[i][j + 1])
        .max(best[i + 1][j + 1] + gain[i][j])
    }
  }
  let pairs = []
  for i = 0, j = 0; i < a.length() && j < b.length(); {
    if best[i][j] == best[i + 1][j] {
      continue i + 1, j
    }
    if best[i][j] == best[i][j + 1] {
      continue i, j + 1
    }
    pairs.push((i, j))
    continue i + 1, j + 1
  }
  pairs
}

///|
/// The share of two texts that is in both in the same order, from 0 to 1.
fn likeness(a : String, b : String) -> Double {
  let (a, b) = (a.to_array(), b.to_array())
  guard a.length() + b.length() > 0 else { return 1.0 }
  // The length of what the start of `a` and b[:j] have in common.
  let common = Array::make(b.length() + 1, 0)
  for x in a {
    let mut before = 0
    for j, y in b {
      let above = common[j + 1]
      common[j + 1] = if x == y { before + 1 } else { above.max(common[j]) }
      before = above
    }
  }
  2.0 * common[b.length()].to_double() / (a.length() + b.length()).to_double()
}
