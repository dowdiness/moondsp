///|
async test "a failed publish keeps what it published and removes only its own temporary files" {
  let dir = @fs.tmpdir(prefix="moondsp-publish-")
  let output = (name : String) => Output::{
    name,
    path: "\{dir}/\{name}",
    replace: false,
  }
  let (_, events) = output("mix.jsonl").stage(file => file.write(b"events"))
  let (_, wav) = output("mix.wav").stage(file => file.write(b"audio"))
  // Another program takes the second name after it was found free.
  @fs.write_text("\{dir}/mix.wav", "other")
  let staged = [events, wav]
  try publish(staged) catch {
    UsageError(message) =>
      assert_true(
        message.has_prefix("cannot write 'mix.wav': ") &&
        message.has_suffix("; already written: 'mix.jsonl'"),
        msg=message,
      )
  } noraise {
    _ => fail("replaced a file that was not there to replace")
  }
  // The published file's temporary name is free for anyone.
  @fs.write_text(events.temp, "unrelated")
  discard(staged)
  assert_eq(@fs.read_text("\{dir}/mix.jsonl"), "events")
  assert_eq(@fs.read_text("\{dir}/mix.wav"), "other")
  assert_eq(@fs.read_text(events.temp), "unrelated")
  assert_eq(@fs.readdir(dir).length(), 3)
  @fs.remove(dir, recursive=true)
}
