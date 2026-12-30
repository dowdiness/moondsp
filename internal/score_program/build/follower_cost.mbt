///|
/// Errors raised while counting what followers read.
pub suberror FollowerError {
  Exhausted
  /// An effect, by its number, and the pool whose notes cannot go into it.
  EffectConflict(Int32, Int32)
}

///|
/// What the notes of one pool can follow, and whether they all ring in one body.
pub(all) struct PoolSpec {
  keys : ReadOnlyArray[@control.Control]
  has_body : Bool
}

///|
/// The pools that can play a pattern, a bit for each. Bit 0 says that `.s` can leave a
/// note what it was, and the bits from 1 on are the pools.
priv struct Players(UInt64)

///|
let as_written : Players = Players(1UL)

///|
fn Players::of_pool(pool : Int32) -> Players {
  Players(2UL << pool)
}

///|
fn Players::union(self : Players, other : Players) -> Players {
  Players(self.0 | other.0)
}

///|
fn Players::has_as_written(self : Players) -> Bool {
  (self.0 & 1UL) != 0UL
}

///|
fn Players::has_pool(self : Players, pool : Int32) -> Bool {
  (self.0 & (2UL << pool)) != 0UL
}

///|
/// The most reads that one note of each pool costs when it follows its controls, whichever
/// way of `parts` it comes. An instrument at code n is in pool `instrument_base + n`, and
/// samples are in pool 0.
pub fn CostAnalyzer::most_follower_reads(
  self : CostAnalyzer,
  pools~ : ArrayView[PoolSpec],
  instrument_base~ : Int32,
  parts~ : ArrayView[PartTable],
) -> FixedArray[Int32] raise FollowerError {
  let image = self.image()
  let pool_count = pools.length()
  guard pool_count <= 63 else { abort("more pools than Players has bits") }
  fn charge_one() -> Unit raise FollowerError {
    guard self.remaining >= 1 else { raise Exhausted }
    self.remaining -= 1
  }
  fn pool_of(node : @layout.Node) -> Int32 {
    let sound = node.sound(image)
    if sound < 0 {
      0
    } else {
      instrument_base + sound
    }
  }
  let most = FixedArray::make(pool_count, 0)
  let known : Map[@layout.Node, Players] = Map([])
  // Those that the sounds of `node` give to notes before an `.s`.
  fn players_from(node : @layout.Node) -> Players raise FollowerError {
    charge_one()
    if known.get(node) is Some(players) {
      return players
    }
    let players = match node.operation(image) {
      Silence => as_written
      Voice => Players::of_pool(pool_of(node))
      operation => {
        // They can leave gaps.
        let mut players = if operation is (Euclid | Degrade) {
          as_written
        } else {
          Players(0UL)
        }
        for i in 0..<node.child_count(image) {
          players = players.union(players_from(node.child(image, i)))
        }
        players
      }
    }
    known[node] = players
    players
  }
  let seen : Map[(@layout.Node, Int32, UInt64), Unit] = Map([])
  fn visit(
    node : @layout.Node,
    route : @layout.Route,
    players : Players,
  ) -> Unit raise FollowerError {
    if route.0 == 0 {
      return
    }
    charge_one()
    let state = (node, route.0, players.0)
    if seen.contains(state) {
      return
    }
    seen[state] = ()
    match node.operation(image) {
      Silence => ()
      Note | Chord => {
        let players = if players.has_as_written() {
          players.union(Players::of_pool(pool_of(node)))
        } else {
          players
        }
        for i, pool in pools {
          if players.has_pool(i) {
            if @core.effect_on_route(image, route) is Some(effect) &&
              pool.has_body {
              raise EffectConflict(effect, i)
            }
            most[i] = most[i].max(
              @core.follower_read_cost(image, route, pool.keys),
            )
          }
        }
      }
      Stack | Every | Jux =>
        for i in 0..<node.child_count(image) {
          visit(node.child(image, i), route.branch(image, i), players)
        }
      Instruments => {
        let players = if players.has_as_written() {
          Players(players.0 - 1UL).union(players_from(node.child(image, 1)))
        } else {
          players
        }
        visit(node.child(image, 0), route, players)
      }
      Slice | Control => visit(node.child(image, 0), route, players)
      _ =>
        for i in 0..<node.child_count(image) {
          visit(node.child(image, i), route, players)
        }
    }
  }
  for part in parts {
    visit(Node(part.root), Route(part.route), as_written)
  }
  most
}
