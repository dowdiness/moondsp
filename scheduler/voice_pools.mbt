///|
/// The voice pools a scheduler plays. `add` names each pool with an id that
/// routes sounds to it.
pub struct VoicePools {
  priv pools : Array[@moondsp.VoicePool[@control.Control]]
}

///|
pub fn VoicePools::VoicePools() -> VoicePools {
  { pools: [], }
}

///|
/// A pool of one `VoicePools`; only `add` makes one.
pub struct PoolId {
  priv owner : VoicePools
  priv index : Int32
}

///|
/// Add `pool` and return the id that routes sounds to it.
pub fn VoicePools::add(
  self : VoicePools,
  pool : @moondsp.VoicePool[@control.Control],
) -> PoolId {
  let index = self.pools.length()
  self.pools.push(pool)
  { owner: self, index, }
}
