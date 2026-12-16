"""Check resolved production imports, including packages added below session/."""
import json
import sys
from pathlib import Path

root = 'dowdiness/moondsp/'
program = 'internal/score_program/'
session = program + 'session'
model = session + '/internal/model'
local = session + '/local'
permissions = {
    model: {session, local},
    session: {'scheduler', 'internal/port'},
    'internal/port': {'scheduler', local, 'player', 'browser/internal/playback_host'},
    program + 'internal/core': {program + name for name in ('build', 'read', 'fixture', 'arena')} | {model},
    program + 'arena': {'scripts/score_arena'},
    program + 'fixture': set(),
}

def audit(graph):
    for owner, deps in graph.items():
        for dep in deps & permissions.keys():
            if owner not in permissions[dep]:
                raise ValueError(f'{owner} cannot import {dep}')
    pending = ['scheduler']
    seen = set()
    while pending:
        package = pending.pop()
        if package in {'mini', program + 'build', local}:
            raise ValueError(f'scheduler depends on {package}')
        seen.add(package)
        pending.extend(graph[package] - seen)

packages = json.loads(Path(sys.argv[1]).read_text())['packages']
graph = {p['rel']: {d['path'].removeprefix(root) for d in p['deps']
                    if d['path'].startswith(root)}
         for p in packages if p['root'] == root[:-1]}
audit(graph)
for owner, dep in [(session + '/scope', model), ('scheduler', program + 'fixture'),
                   (session, program + 'build')]:
    try:
        audit(graph | {owner: graph.get(owner, set()) | {dep}})
    except ValueError:
        continue
    raise SystemExit(f'forbidden edge accepted: {owner} -> {dep}')
