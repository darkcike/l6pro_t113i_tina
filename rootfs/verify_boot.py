"""Check the ARM ABI and raw Allwinner boot files before packing."""
from pathlib import Path
import struct


def check_elf(path, float_flag):
    with path.open('rb') as f:
        header = f.read(52)
    # ELF32, little-endian ARM, EABI5. e_flags bits 9 and 10 select the PCS.
    if (header[:6] != b'\x7fELF\x01\x01' or len(header) != 52 or
            struct.unpack_from('<H', header, 18)[0] != 40 or
            struct.unpack_from('<I', header, 36)[0] & 0xff000600 != 0x05000000 | float_flag):
        raise ValueError(f'{path}: unexpected ARM ABI')


def check_spl(path, magic):
    data = path.read_bytes()
    if len(data) < 48 or len(data) % 4 or data[4:12] != magic:
        raise ValueError(f'{path}: invalid header')
    words = struct.unpack(f'<{len(data)//4}I', data)
    # The ROM checksum is the word sum with a stamp in place of the checksum.
    checksum = (sum(words) - words[3] + 0x5f0a6c39) & 0xffffffff
    if words[4] != len(data) or words[3] != checksum:
        raise ValueError(f'{path}: invalid length or checksum')


if __name__ == '__main__':
    out = Path('out')
    boot = out / 'brandy'
    check_elf(out / 'l6-storage/root/bin/busybox', 0x400)
    check_elf(out / 'kbuild/vmlinux', 0x200)
    check_elf(boot / 'u-boot-2018/u-boot', 0x200)
    stages = ['fes/fes1', 'sboot/sboot'] + [
        'nboot/boot0_' + name for name in (
            'nand', 'sdcard', 'spinor', 'mmcfastboot', 'nandfastboot',
            'mmc_car_fastboot', 'nand_car_fastboot')]
    for stage in stages:
        check_elf(boot / 'spl-pub' / (stage + '.elf'), 0x200)
        name = Path(stage).name
        check_spl(boot / 'bin' / (name + '_sun8iw20p1.bin'),
                  b'TOC0.GLH' if name == 'sboot' else b'eGON.BT0')
    print('Verified ARM ABI and 9 SPL headers, lengths and checksums')

