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
/// A name says what a `let` is. Of the others, the same code is the same layer
/// wherever it is now. The rest keep their order, and are paired so that the codes
/// of the pairs have the most in common.
fn pair_layers(
  new : ArrayView[@mini.ScoreLayer],
  old : ArrayView[@mini.ScoreLayer],
) -> Array[LayerPair] {
  let old_of : Array[Int32?] = Array::make(new.length(), None)
  let is_gone = Array::make(old.length(), true)
  fn pair(i : Int32, j : Int32) -> Unit {
    old_of[i] = Some(j)
    is_gone[j] = false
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

  let code = (layer : @mini.ScoreLayer) => layer.code(rename=name => name)
  pair_same((a, b) => {
    match (a.definition(), b.definition()) {
      (Some(a), Some(b)) => a == b
      _ => a.at() is None && b.at() is None
    }
  })
  pair_same((a, b) => {
    a.at() is Some(_) && b.at() is Some(_) && code(a) == code(b)
  })
  let left = [ for i, layer in new if old_of[i] is None => (i, code(layer)) ]
  let missing = [ for j, layer in old if is_gone[j] => (j, code(layer)) ]
  for each in most_alike(left.map(l => l.1), missing.map(m => m.1)) {
    pair(left[each.0].0, missing[each.1].0)
  }
  let now : Map[String, String] = Map([])
  for i, j in old_of {
    if j is Some(j) &&
      new[i].definition() is Some(name) &&
      old[j].definition() is Some(before) {
      now[before] = name
    }
  }
  [
    ..old_of.mapi((i, j) => {
      match j {
        Some(j) => {
          let before = old[j].code(rename=name => now.get(name).unwrap_or(name))
          Both(new=i, old=j, edited=code(new[i]) != before)
        }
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
