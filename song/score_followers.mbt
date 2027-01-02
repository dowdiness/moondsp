///|
/// What `@build.CostAnalyzer::most_follower_reads` counts for these pools, or a mistake
/// where the text has an effect that they cannot go into.
fn most_follower_reads(
  analyzer : CostAnalyzer,
  at : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  effects~ : @compiled.WrittenEffects,
  catalog~ : @palette.Catalog,
) -> FixedArray[Int32] raise SongProblem {
  let tables = @build.ScoreTables(analyzer.image)
  let parts = Array::makei(tables.part_count(), i => tables.part(i))
  let pool_specs = pools.map(p => @build.PoolSpec::{
    keys: p.keys,
    has_body: p.has_body,
  })
  analyzer.most_follower_reads(
    pools=pool_specs,
    pool_of=sound => catalog.sound_at(sound).pool(),
    parts=parts.filter(part => !part.members.is_empty()),
  ) catch {
    Exhausted(limit) => raise OverLimit(Exhausted(Construction, at~, limit~))
    EffectConflict(n, pool) => {
      let { effect, at, .. } = effects.written[n]
      raise Invalid(
        Some(at),
        "'\{catalog.effects()[effect].name}' cannot follow '\{pool_label(catalog, pool)}', whose notes all ring in one body",
      )
    }
  }
}
