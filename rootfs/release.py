"""Validate and publish complete builds. The Linux checkout is the only source of truth."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

sdk = Path('/work/sdk')
work = Path('/work/out')
last = work / 'release'
manifest = 'firmware.sha256'


def fingerprint():
    h = hashlib.sha256(os.environ['IMAGE_ID'].encode())
    for parent, dirs, files in os.walk(sdk, onerror=raise_error):
        path = Path(parent)
        if path == sdk:
            dirs[:] = [d for d in dirs if d not in ('.git', 'target')]
        dirs.sort()
        for name in sorted(files):
            p = path / name
            h.update(str(p).encode() + b'\0')
            h.update(hashlib.sha256(p.read_bytes()).digest())
    return h.hexdigest()


def raise_error(error):
    raise error


def checked(folder):
    return (folder / manifest).is_file() and subprocess.run(
        ['sha256sum', '-c', '--status', manifest], cwd=folder).returncode == 0


def publish(folder):
    if not checked(folder):
        raise SystemExit('No valid release. Run make system-build.')
    for row in (folder / manifest).read_text().splitlines() + [' ' * 66 + manifest]:
        name = Path(row[66:])
        if name.is_absolute() or '..' in name.parts:
            raise ValueError(name)
        dest = Path('/images') / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(folder / name, dest)
    subprocess.run(['sha256sum', '-c', manifest], cwd='/images', check=True)


if sys.argv[1] != 'export':
    current = fingerprint()
    stamp = work / 'release.key'
    if stamp.is_file() and stamp.read_text() == current and checked(last):
        print('Cache hit: verified release', flush=True)
    else:
        built = work / 'published'
        if built.exists():
            shutil.rmtree(built)
        built.mkdir()
        subprocess.run(['python3', '-B', sdk / 'rootfs/run.py', 'firmware'], cwd=work,
                       env={**os.environ, 'PUBLISH_DIR': str(built)}, check=True)
        if not checked(built) or fingerprint() != current:
            raise SystemExit('Build inputs changed or invalid release, please rebuild')
        if last.exists():
            shutil.rmtree(last)
        shutil.copytree(built, last)
        stamp.write_text(current)
publish(last)
