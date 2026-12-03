# The `moondsp` command line

```mooncram
$ moondsp() { main.exe "$@"; }
```

```mooncram
$ cd "$TESTDIR/../.."
```

## Help and version

```mooncram
$ moondsp --help
Usage: moondsp <command>

Check Mini scores without a browser.

Commands:
  check  Report whether the live editor and a player accept a score.
  help   Print help for the subcommand(s).

Options:
  -h, --help     Show help information.
  -V, --version  Show version information.
```

```mooncram
$ moondsp check --help
Usage: moondsp check [options] <file>

Report whether the live editor and a player accept a score.

Arguments:
  file  Score file, or - for standard input.

Options:
  -h, --help                   Show help information.
  --format <format>            Report format: text or json. [default: text]
  --sample-rate <sample-rate>  Sample rate of the player, in Hz. [default: 48000]
  --block-size <block-size>    Frames the player renders per block. [default: 128]
```

```mooncram
$ moondsp --version
moondsp 0.6.0
```

## Accepted scores

```mooncram
$ moondsp check examples/kalimba-garden.mini
examples/kalimba-garden.mini: ok (song, 84 bpm)
```

```mooncram
$ for score in examples/*.mini; do moondsp check "$score" > /dev/null || echo "refused: $score"; done
```

```mooncram
$ moondsp check --format json examples/kalimba-garden.mini
{"schema":1,"command":"check","path":"examples/kalimba-garden.mini","accepted":true,"format":{"sample_rate":48000,"block_size":128},"kind":"song","bpm":84}
```

```mooncram
$ echo 's("bd sd")' | moondsp check -
-: ok (pattern, 120 bpm)
```

## Refused scores

```mooncram
$ moondsp check tests/cram/fixtures/mistake.mini
tests/cram/fixtures/mistake.mini:2:33: expected separator between elements
[2]
```

```mooncram
$ moondsp check --format json tests/cram/fixtures/mistake.mini
{"schema":1,"command":"check","path":"tests/cram/fixtures/mistake.mini","accepted":false,"format":{"sample_rate":48000,"block_size":128},"stage":"draft","problem":{"kind":"mistake","at":42,"line":2,"column":33,"message":"expected separator between elements"}}
[2]
```

```mooncram
$ moondsp check tests/cram/fixtures/over-limit.mini
tests/cram/fixtures/over-limit.mini: playback arrangement exceeds the query expansion limit
[2]
```

```mooncram
$ moondsp check --format json tests/cram/fixtures/over-limit.mini
{"schema":1,"command":"check","path":"tests/cram/fixtures/over-limit.mini","accepted":false,"format":{"sample_rate":48000,"block_size":128},"stage":"draft","problem":{"kind":"over-limit","limit":"arrangement-expansion","message":"playback arrangement exceeds the query expansion limit"}}
[2]
```

## Errors

```mooncram
$ moondsp check missing.mini 2>&1 >/dev/null
error: @fs.open(): "missing.mini": No such file or directory
[1]
```

```mooncram
$ moondsp check missing.mini 2>/dev/null
[1]
```

```mooncram
$ moondsp check --format xml examples/kalimba-garden.mini 2>&1
error: invalid value 'xml' for '--format': expected text or json
[1]
```

```mooncram
$ moondsp check --block-size 0 examples/kalimba-garden.mini 2>&1
error: invalid value '0' for '--block-size': expected a positive integer
[1]
```

```mooncram
$ moondsp chek examples/kalimba-garden.mini 2>&1 | head -n 1
error: unexpected value 'chek' found; no more were expected
```

```mooncram
$ moondsp chek examples/kalimba-garden.mini 2>/dev/null
[1]
```
