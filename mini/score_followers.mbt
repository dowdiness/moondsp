///|
/// Same order as the Player's pool construction: sampler, then instruments.
const INSTRUMENT_BASE : Int32 = 1

///|
let pool_count : Int32 = INSTRUMENT_BASE +
  @palette.standard_instruments.length()

///|
/// Map `@build.CostWitness::follower_maxima` bounds back to mini diagnostics.
fn follower_maxima(
  witness : CostWitness,
  at : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  places~ : @compiled.Places,
  catalog~ : @palette.Catalog,
) -> FixedArray[Int32] raise SourceProblem {
  let words = witness.words()
  let image = ScoreImage(words)
  let parts : Array[@build.PartRoute] = []
  for part_index in 0..<image.part_count() {
    let material = image.material_for_part(part_index)
    if material.member_count(image) != 0 {
      parts.push({
        root: material.root_node(image),
        route: @build.route_root(words, material.0),
      })
    }
  }
  let pool_specs = pools.map(p => @build.PoolSpec::{
    keys: p.keys,
    has_body: p.has_body,
  })
  witness.follower_maxima(
    pools=pool_specs,
    instrument_base=INSTRUMENT_BASE,
    parts~,
  ) catch {
    Exhausted => raise OverLimit(Exhausted(Construction, at))
    PlaceConflict(n, pool) => {
      let { effect, at, .. } = places.written[n]
      raise Mistake(
        at,
        "'\{catalog.effects()[effect].name}' cannot follow '\{pool_label(catalog, pool)}', whose notes all ring in one body",
      )
    }
  }
}
