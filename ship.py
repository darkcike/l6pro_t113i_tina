"""Send the editable tree to Linux without checking in symlinks or a source archive."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
import sys
import tarfile
import tempfile


def safe(name):
    if not name or PurePosixPath(name).is_absolute() or '..' in name.split('/') or '\\' in name:
        raise ValueError(name)
    return name


def stream(source, pipe):
    layout = json.loads((source / 'source-layout.json').read_text(encoding='utf8'))
    root = source / 'src'
    hashes = {}
    seen = set()
    with tarfile.open(fileobj=pipe, mode='w') as tar:
        def add(name, kind, mode, data=b'', target=''):
            safe(name)
            if name in seen:
                raise ValueError(f'Duplicate Linux path: {name}')
            seen.add(name)
            info = tarfile.TarInfo(name)
            info.type, info.mode, info.size, info.linkname = kind, mode, len(data), target
            # Equal source times avoid unnecessary autotools regeneration after a checkout.
            info.mtime = 1
            h = hashes.setdefault(name.split('/')[0], hashlib.sha256())
            h.update(info.tobuf())
            h.update(data)
            tar.addfile(info, io.BytesIO(data))

        for path, mode in layout['dirs'].items():
            add(path, tarfile.DIRTYPE, mode)

        def entries(folder):
            with os.scandir(folder) as scan:
                items = sorted(scan, key=lambda entry: entry.name)
            for item in items:
                if item.is_symlink():
                    raise ValueError(f'Use source-layout.json for links: {item.path}')
                if item.is_file():
                    yield Path(item.path)
                elif not item.is_dir():
                    raise ValueError(f'Unsupported source: {item.path}')
            for item in items:
                if item.is_dir():
                    yield from entries(item.path)

        # Bound read-ahead memory and keep tar ordering deterministic.
        paths = list(entries(root))
        with ThreadPoolExecutor(max_workers=8) as pool:
            for i in range(0, len(paths), 128):
                group = paths[i:i + 128]
                for f, data in zip(group, pool.map(Path.read_bytes, group)):
                    local = f.relative_to(root).as_posix()
                    name = layout['names'].get(local, local)
                    add(name, tarfile.REGTYPE, layout['modes'].get(name, 0o644), data)
        for name, target in layout['links'].items():
            add(name, tarfile.SYMTYPE, 0o777, target=target)
        fingerprints = {k: v.hexdigest() for k, v in hashes.items()}
        add('.source-hashes', tarfile.REGTYPE, 0o644, json.dumps(fingerprints).encode())


def main():
    goal = sys.argv[1]
    project = Path(__file__).resolve().parent
    source = project / 'rootfs'
    out = Path(os.environ['OUT']).resolve()
    if out == project or source / 'src' in (out, *out.parents):
        raise ValueError('OUT must be separate from the source tree')
    out.mkdir(parents=True, exist_ok=True)
    cache = project / 'target' / 'component-cache'
    cache.mkdir(parents=True, exist_ok=True)
    docker = os.environ['DOCKER']
    image = os.environ['IMAGE']
    image_id = json.loads(subprocess.check_output([docker, 'image', 'inspect', image]))[0]['Id']
    jobs = int(os.environ['JOBS'])
    if jobs < 1:
        raise ValueError('JOBS must be positive')
    # Avoid slow wslc stdin and thousands of cross-filesystem reads.
    with tempfile.TemporaryDirectory(dir=project / 'target') as tmp:
        bundle = Path(tmp) / 'work.tar'
        print('Preparing local source tree...', flush=True)
        with bundle.open('wb') as pipe:
            stream(source, pipe)
        cmd = [docker, 'run', '--rm', '--network', 'none', '-m', os.environ['MEMORY'],
               '--user', '1000:1000' if os.name == 'nt' else f'{os.getuid()}:{os.getgid()}',
               '-e', 'HOME=/tmp', '-e', f'IMAGE_ID={image_id}', '-e', f'JOBS={jobs}', '-e', 'CACHE=' + os.environ.get('CACHE', '1'),
               '-v', f'{source.as_posix()}:/input:ro', '-v', f'{project.as_posix()}/toolchain:/toolchain:ro',
               '-v', f'{out.as_posix()}:/images', '-v', f'{cache.as_posix()}:/cache',
               '-v', f'{Path(tmp).as_posix()}:/transport:ro',
               '--entrypoint', 'bash', image, '/input/container.sh', goal]
        raise SystemExit(subprocess.call(cmd))


if __name__ == '__main__':
    main()
