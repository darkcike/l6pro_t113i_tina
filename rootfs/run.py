"""Run the selected stages in a disposable Linux work tree."""
import os
import subprocess
import sys
from pathlib import Path

if os.environ.get('SDK_VOLUME_BUILD') == '1':
    from volume import cached, prepare
    prepare()
else:
    from cache import cached


def make(*args):
    subprocess.run(['make', '-j' + os.environ['JOBS'], *args], check=True)


goal = sys.argv[1]
if goal == 'check':
    make('inputs')
    for part in ('brandy', 'linux-5.4', 'l6-storage', 'l6-wifi', 'devices', 'vendor'):
        if not Path('out', part).is_dir():
            raise FileNotFoundError(part)
    sys.exit(0)

if goal in ('firmware', 'bootloaders'):
    cached('boot', ['brandy'], ['out/brandy/bin', 'out/brandy/u-boot-2018/u-boot',
                                'out/brandy/spl-pub/**/*.elf'], lambda: make('bootloaders'))

if goal in ('firmware', 'kernel', 'rootfs'):
    cached('kernel', ['linux-5.4'], [
        'out/kbuild/modules.order', 'out/kbuild/**/*.ko', 'out/kbuild/arch/arm/boot/zImage',
        'out/kbuild/arch/arm/boot/dts/board.dtb', 'out/kbuild/arch/arm/boot/Image',
        'out/kbuild/arch/arm/boot/compressed/vmlinux', 'out/kbuild/vmlinux',
    ], lambda: make('kernel'))

if goal in ('firmware', 'rootfs'):
    cached('host', ['squashfs-tools-4.6.1', 'l6-storage'], [
        'out/squashfs-tools-4.6.1/squashfs-tools/mksquashfs',
        'out/squashfs-tools-4.6.1/squashfs-tools/unsquashfs',
    ], lambda: make('host'))
    tools = 'adbd evtest tinycap tinymix tinypcminfo tinyplay tinyplay_hub'.split()
    cached('userspace', ['l6-storage', 'l6-wifi', 'devices'], [
        'out/l6-storage/root', 'out/l6-wifi/root', *['out/devices/' + x for x in tools]
    ], lambda: make('components'))
    make('firmware' if goal == 'firmware' else 'images')

make('publish', 'GOAL=' + goal)
