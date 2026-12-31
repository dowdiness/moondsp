///|
let manifest : Bytes = b"{\"samples\":[{\"name\":\"air\",\"file\":\"a.wav\",\"root\":\"A4\",\"channels\":\"mono\"}]}"

///|
fn wav(channels : Int32, level : (Int32) -> Double) -> Bytes raise {
  @wav.encode(
    format=PcmI16,
    sample_rate=24000,
    channels~,
    samples=Array::makei(2400 * channels, level),
  )
}

///|
test "a manifest gives the name, the file, the root and the channels" {
  let entries = @sample_files.parse_manifest(manifest)
  let both = wav(2, i => if i % 2 == 0 { 0.75 } else { 0.25 })
  let loaded = @sample_files.load(entries, path => {
    assert_eq(path, "a.wav")
    both
  })
  let added = @palette.Catalog::standard().add_recording(
    "air",
    both,
    root="69",
    channels=Mono,
  )
  assert_eq(loaded, added)
  let play = catalog => {
    @render.audio(@mini.compile("s(\"air\")", catalog~)).samples
  }
  let mean = @palette.Catalog::standard().add_recording(
    "air",
    wav(1, _ => 0.5),
    root="A4",
  )
  assert_eq(play(loaded), play(mean))
}

///|
test "what cannot be loaded names its sample" {
  let entries = @sample_files.parse_manifest(manifest)
  let taken = @palette.Catalog::standard().declare_sample("air", root="A4")
  try @sample_files.load(entries, _ => b"", catalog=taken) catch {
    Rejected(RejectedName("air", DuplicateName("air"))) => ()
    error => raise error
  } noraise {
    _ => fail("took an existing name")
  }
  try @sample_files.load(entries, _ => fail("offline")) catch {
    Unreadable("air", path, _) as error => {
      assert_eq(path.0, "a.wav")
      assert_true("\{error}".contains("offline"))
    }
    error => raise error
  } noraise {
    _ => fail("ignored an unreadable file")
  }
}
