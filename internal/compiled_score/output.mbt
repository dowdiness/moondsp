///|
pub(all) struct Request {
  window : @pattern.QueryWindow
  hz : Int32
  keys : FixedArray[FixedArray[@control.Control]]
}

///|
struct Output {
  program : @read.Program
  catalog : @sound.Catalog
}

///|
pub fn pack(program : @read.Program, catalog : @sound.Catalog) -> Output {
  { program, catalog, }
}

///|
pub fn unpack(output : Output) -> (@read.Program, @sound.Catalog) {
  (output.program, output.catalog)
}
