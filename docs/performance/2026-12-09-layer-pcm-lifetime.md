# Peak memory during CLI layer analysis

On Linux x86-64, the 12-layer native render used 62,868 KiB peak RSS when each solo was summarized before rendering the next one, versus 127,812 KiB at `32c9e4eb`. Both binaries produced byte-identical JSON for each input.

| Declared layers | Baseline peak RSS (KiB) | Per-layer aggregation (KiB) |
| ---: | ---: | ---: |
| 2 | 67,444 | 63,032 |
| 12 | 127,812 | 62,868 |

Each cell is one fresh process, measured with GNU time and `moon` 0.1.20261207 (454d7df). Both fixtures render 16 seconds at 48 kHz, stereo, in 128-frame blocks. One interleaved Float solo occupies 6,144,000 sample bytes. RSS includes the sample bank, runtime and allocator; these figures are not a heap bound or a timing benchmark.

Run the following Bash commands from the repository root at the baseline and again with per-layer aggregation, using the same fixture paths. Save the JSON separately for each revision and compare with `cmp`.

```bash
NEW_MOON_MOD=0 moon build cmd/main --target native --release
d=.amp/in/orb-backup/layer-lifetime
mkdir -p "$d"
for n in 2 12; do
  {
    for ((i=0; i<n; i++)); do echo "let v$i = s(\"bd\").gain(0.01);"; done
    echo "stack($(seq -s, 0 $((n-1)) | sed -E 's/[0-9]+/v&/g'))"
  } > "$d/$n.mini"
  /usr/bin/time -f '%M KiB' _build/native/release/build/cmd/main/main.exe \
    render --cycles 8 --tail 0 --layers --format json "$d/$n.mini" > "$d/$n.json"
done
```
