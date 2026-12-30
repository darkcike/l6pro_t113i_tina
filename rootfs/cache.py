"""Cache only reproducible intermediate products, keyed by sources and build recipes."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def cached(name, inputs, outputs, build):
    if os.environ.get('CACHE') != '1':
        build()
        return
    src = json.loads(Path('.source-hashes').read_text())
    digest = hashlib.sha256()
    for key in sorted(inputs):
        digest.update(key.encode() + src[key].encode())
    digest.update(os.environ['IMAGE_ID'].encode())
    base = Path(__file__).parent
    recipes = {
        'boot': ['Makefile', 'firmware.mk', 'boot-gcc10.patch', 'board/**/*'],
        'kernel': ['Makefile', 'firmware.mk', 'kernel.config', 'led-unlock.patch', 'board/**/*'],
        'host': ['Makefile'],
        'userspace': ['Makefile', 'devices.mk'],
    }
    for pattern in ['run.py', 'cache.py', 'container.sh', *recipes[name]]:
        for path in sorted(base.glob(pattern)):
            if path.is_file():
                digest.update(path.relative_to(base).as_posix().encode() + path.read_bytes())
    digest.update(Path('/toolchain/SHA256SUMS').read_bytes())
    key = digest.hexdigest()
    archive = Path('/cache') / (name + '.tar')
    if archive.exists() and subprocess.run(['tar', '--test-label', '-f', archive, key],
                                            stdout=subprocess.DEVNULL).returncode == 0:
        print(f'Cache hit: {name}', flush=True)
        subprocess.run(['tar', '-xpf', archive], check=True)
        return
    print(f'Compiling: {name}', flush=True)
    build()
    files = []
    for pattern in outputs:
        matches = sorted(Path('.').glob(pattern))
        if not matches:
            raise FileNotFoundError(pattern)
        files.extend(map(str, matches))
    with tempfile.NamedTemporaryFile(dir='/cache', delete=False) as tmp:
        tmp_path = Path(tmp.name)
    try:
        subprocess.run(['tar', '--label=' + key, '-cf', tmp_path, *files], check=True)
        tmp_path.replace(archive)
    finally:
        tmp_path.unlink(missing_ok=True)
