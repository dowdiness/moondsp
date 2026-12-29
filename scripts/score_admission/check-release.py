"""Inspect linked functions, not package dependencies or GC type names."""
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

work = Path(sys.argv[1])


def functions(package):
    commands = subprocess.check_output(
        ['moon', 'build', package, '--target', 'wasm-gc', '--release', '--dry-run'], text=True)
    command, = (line for line in commands.splitlines() if line.startswith('moonc link-core '))
    home = os.environ.get('MOON_HOME', str(Path.home() / '.moon'))
    args = [s.replace('$MOON_HOME', home) for s in shlex.split(command)]
    output = args.index('-o') + 1
    # Reproduce the stripped binary before requesting named text from the
    # same release link. --no-strip would change code generation.
    for suffix in ('wasm', 'wat'):
        path = work / f'linked.{suffix}'
        args[output] = str(path)
        subprocess.run(args, check=True)
        if suffix == 'wasm' and path.read_bytes() != (work / f'{Path(package).name}.wasm').read_bytes():
            raise SystemExit(f'{package}: different release link')
    return re.findall(r'^\(func (\$\S+)', path.read_text(), re.MULTILINE)


local = functions('scripts/player_allocations')
browser = functions('browser')
# A method with an optional argument has a longer name, so its length is left open.
for marker in ('4mini', '15compiled__score', '5local7compile', r'6Player\d+compile', '3Cue5start'):
    if not any(re.search(marker, name) for name in local):
        raise SystemExit(f'local compiler control missing: {marker}')
if not any('12ScoreChannel6decide' in name for name in browser):
    raise SystemExit('missing live decision')
authoring = re.compile(r'moondsp(?:4mini|18browser__authoring|6player(?:3Cue|6Player(?:3cue|\d+compile))|'
                       r'8internal(?:15compiled__score|14score__program(?:5build|7session5local7compile)))')
for name in browser:
    if authoring.search(name):
        raise SystemExit(f'compiler linked into worklet: {name}')
print('ok release link: live decision without score compiler')
