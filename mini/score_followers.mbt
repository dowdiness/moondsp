///|
/// Same order as the Player's pool construction: sampler, then instruments.
const INSTRUMENT_BASE : Int32 = 1

///|
let pool_count : Int32 = INSTRUMENT_BASE +
  @palette.standard_instruments.length()

///|
/// What `@build.CostAnalyzer::most_follower_reads` counts for these pools, or a mistake
/// where the text has an effect that they cannot go into.
fn most_follower_reads(
  analyzer : CostAnalyzer,
  at : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  effects~ : @compiled.WrittenEffects,
  catalog~ : @palette.Catalog,
) -> FixedArray[Int32] raise SourceProblem {
  let tables = @build.ScoreTables(analyzer.words())
  let parts = Array::makei(tables.part_count(), i => tables.part(i))
  let pool_specs = pools.map(p => @build.PoolSpec::{
    keys: p.keys,
    has_body: p.has_body,
  })
  analyzer.most_follower_reads(
    pools=pool_specs,
    instrument_base=INSTRUMENT_BASE,
    parts=parts.filter(part => !part.members.is_empty()),
  ) catch {
    Exhausted => raise OverLimit(Exhausted(Construction, at))
    EffectConflict(n, pool) => {
      let { effect, at, .. } = effects.written[n]
      raise Mistake(
        at,
        "'\{catalog.effects()[effect].name}' cannot follow '\{pool_label(catalog, pool)}', whose notes all ring in one body",
      )
    }
  }
}
