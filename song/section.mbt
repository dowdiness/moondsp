///|
#derive(Eq, Debug)
pub(all) suberror SectionBuildError {
  EmptyName
  NonPositiveLength
  EmptyLayers
  DuplicateLayer(String)
}

///|
/// One layer of a section: content with the identity playback keys it by.
pub struct SectionLayer[C] {
  priv id : @identity.SectionLayerId
  priv content : C
}

///|
pub fn[C] SectionLayer::SectionLayer(
  id~ : @identity.SectionLayerId,
  content~ : C,
) -> SectionLayer[C] {
  { id, content, }
}

///|
pub fn[C] SectionLayer::id(self : SectionLayer[C]) -> @identity.SectionLayerId {
  self.id
}

///|
pub fn[C] SectionLayer::content(self : SectionLayer[C]) -> C {
  self.content
}

///|
/// A length-bounded block of layers that a song places.
///
/// `rate` is content cycles per section cycle: at `2` the layers play twice
/// as fast inside the same section length, at `1/2` half as fast. Layers play
/// together, in order.
pub struct Section[C] {
  priv id : @identity.SectionId
  priv length_cycles : @time.Rational
  priv rate : @pattern.TimeScale
  priv layers : Array[SectionLayer[C]]
}

///|
/// A named section that plays one pattern for a whole number of cycles.
/// The name determines the section's stable id. Stack simultaneous parts with +.
pub fn[C] section(
  name : String,
  music : C,
  cycles~ : Int32 = 1,
) -> Section[C] raise SectionBuildError {
  let id = @identity.SectionId::from_name(name) catch { _ => raise EmptyName }
  Section(id~, length_cycles=@time.Rational::from_int(cycles), layers=[
    SectionLayer(id=@identity.SectionLayerId::main(), content=music),
  ])
}

///|
/// A section of `layers` lasting `length_cycles`, or `SectionBuildError` when
/// it does not last, it has no layer, or two layers
/// share an id.
pub fn[C] Section::Section(
  id~ : @identity.SectionId,
  length_cycles~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  layers~ : Array[SectionLayer[C]],
) -> Section[C] raise SectionBuildError {
  guard length_cycles.num > 0L else { raise NonPositiveLength }
  guard !layers.is_empty() else { raise EmptyLayers }
  let ids : Map[String, Bool] = Map([])
  for layer in layers {
    let id = layer.id.value()
    if ids.contains(id) {
      raise DuplicateLayer(id)
    }
    ids[id] = true
  }
  { id, length_cycles, rate, layers: layers.copy(), }
}

///|
/// This section with each layer's content turned into what `f` returns.
fn[C, D] Section::map(
  self : Section[C],
  f : (C) -> D raise?,
) -> Section[D] raise? {
  let layers : Array[SectionLayer[D]] = []
  for layer in self.layers {
    layers.push({ id: layer.id, content: f(layer.content), })
  }
  { id: self.id, length_cycles: self.length_cycles, rate: self.rate, layers, }
}

///|
pub fn[C] Section::id(self : Section[C]) -> @identity.SectionId {
  self.id
}

///|
pub fn[C] Section::length_cycles(self : Section[C]) -> @time.Rational {
  self.length_cycles
}

///|
pub fn[C] Section::rate(self : Section[C]) -> @pattern.TimeScale {
  self.rate
}

///|
pub fn[C] Section::layers(self : Section[C]) -> ArrayView[SectionLayer[C]] {
  self.layers[:]
}

///|
pub extend SectionBuildError with Debug::{to_repr}

///|
pub extend SectionBuildError with Eq::{not_equal, equal}
