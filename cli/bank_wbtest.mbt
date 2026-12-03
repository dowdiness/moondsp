///|
async test "the built-in bank holds exactly the recordings the live workspace serves" {
  let dir = "web/live/public/samples/vcsl"
  let on_disk = Map([])
  for file in @fs.readdir(dir) {
    if file.strip_suffix(".flac") is Some(name) {
      on_disk[name.to_owned()] = @fs.read_binary("\{dir}/\{file}")
    }
  }
  assert_eq(@bank.files() == on_disk, true)
}
