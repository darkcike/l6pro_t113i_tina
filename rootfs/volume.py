"""Run the existing L6 make targets in a persistent Linux workspace."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

sdk = Path('/work/sdk')
source = sdk / 'rootfs'
src = source / 'src'
work = Path('/work/out')
out = work / 'out'
state = work / '.state'
layout = json.loads((source / 'source-layout.json').read_bytes())
groups = {}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def discard(p):
    if p.is_symlink() or p.is_file():
        p.unlink()
    elif p.exists():
        shutil.rmtree(p)


def read(path):
    return json.loads(path.read_bytes()) if path.is_file() else {}


def save(path, value):
    temp = path.with_suffix('.tmp')
    temp.write_text(json.dumps(value, sort_keys=True))
    temp.replace(path)


def prepare():
    if Path.cwd() != work or work.is_symlink():
        raise RuntimeError('Unexpected output directory')
    tc = sdk / 'toolchain'
    subprocess.run(['sha256sum', '-c', 'SHA256SUMS'], cwd=tc, check=True)
    identity = [os.environ['IMAGE_ID'], sha(tc / 'SHA256SUMS'), sha(source / 'volume.py'),
                sha(source / 'source-layout.json'), sha(source / 'run.py')]
    if read(state / 'environment') != identity:
        for child in work.iterdir():
            discard(child)
        state.mkdir()
        print('Installing toolchain', flush=True)
        subprocess.run(['tar', 'xf', tc / 'rootfs-gcc.tar.gz'], check=True)
        save(state / 'environment', identity)
    out.mkdir(exist_ok=True)
    gcc, = work.glob('gcc-arm-*/bin')
    os.environ['PATH'] = str(gcc) + ':' + os.environ['PATH']
    for d in ('board', 'overlay'):
        discard(work / d)
        shutil.copytree(source / d, work / d)
    for p in source.iterdir():
        if p.is_file() and (p.name == 'Makefile' or p.suffix in ('.py', '.mk', '.patch', '.config')):
            shutil.copy2(p, work / p.name)
    for p in src.rglob('*'):
        if p.is_symlink():
            raise ValueError(f'Record links in source-layout.json: {p}')
        if p.is_file():
            rel = p.relative_to(src).as_posix()
            name = layout['names'].get(rel, rel)
            if name.startswith('/') or '..' in Path(name).parts:
                raise ValueError(name)
            group = groups.setdefault(name.split('/')[0], {})
            if name in group:
                raise ValueError(name)
            group[name] = [rel, sha(p)]
    if sys.argv[1] == 'firmware':
        restore('vendor')
    if sys.argv[1] == 'check':
        subprocess.run(['make', 'inputs'], check=True)
        for key in ('vendor', 'brandy', 'linux-5.4', 'devices', 'l6-storage', 'l6-wifi'):
            if key not in groups:
                raise FileNotFoundError(key)
        sys.exit(0)


def restore(key, incremental=False):
    stamp = state / ('src-' + key)
    previous = read(stamp)
    current = groups[key]
    if incremental and previous == current and (out / key).exists():
        return
    if not incremental or previous.keys() - current.keys() or not (out / key).exists():
        discard(out / key)
        previous = {}
        if key == 'linux-5.4':
            discard(out / 'modules.ok')
            discard(out / 'kbuild')
    for name, mode in layout['dirs'].items():
        if name.split('/')[0] == key:
            (out / name).mkdir(parents=True, exist_ok=True)
            (out / name).chmod(mode)
    for name, record in current.items():
        if previous.get(name) == record:
            continue
        dest = out / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src / record[0], dest)
        dest.chmod(layout['modes'].get(name, 0o644))
        if not previous:
            os.utime(dest, (1, 1))
    for name, target in layout['links'].items():
        if name.split('/')[0] == key:
            dest = out / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            if not dest.is_symlink():
                dest.symlink_to(target)
    save(stamp, current)


def cached(name, inputs, outputs, build):
    recipes = {'boot': ['firmware.mk', 'boot-gcc10.patch', 'board/**/*'],
               'kernel': ['firmware.mk', 'kernel.config', 'led-unlock.patch', 'board/**/*'],
               'userspace': ['devices.mk'], 'host': []}
    fingerprint = {'recipes': {str(p): sha(p) for pat in ['Makefile', *recipes[name]]
                               for p in source.glob(pat) if p.is_file()}}
    for key in inputs:
        fingerprint[key] = hashlib.sha256(json.dumps(groups[key], sort_keys=True).encode()).hexdigest()
    marker = state / name
    previous = read(marker)
    if previous == fingerprint and all(any(work.glob(p)) for p in outputs):
        print('Cache hit:', name, flush=True)
        return
    marker.unlink(missing_ok=True)
    print('Compiling:', name, flush=True)
    if name == 'kernel':
        led = 'linux-5.4/drivers/leds/leds-sunxi.c'
        reuse = (previous.get('recipes') == fingerprint['recipes'] and
                 read(state / 'src-linux-5.4').get(led) == groups['linux-5.4'].get(led))
        restore('linux-5.4', incremental=reuse)
    else:
        if name == 'host':
            discard(out / 'host.ok')
            discard(out / 'lzo-2.10')
        if name == 'userspace':
            for f in ('devices.ok', 'storage.ok', 'wifi.ok'):
                discard(out / f)
        for key in inputs:
            restore(key)
    build()
    for pattern in outputs:
        if not any(work.glob(pattern)):
            raise FileNotFoundError(pattern)
    save(marker, fingerprint)
