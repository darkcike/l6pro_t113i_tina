"""Build a fresh L6 filesystem. No previous rootfs is used."""
import os
import shutil
import subprocess as sp
import tempfile
from pathlib import Path as P

out = P('out').resolve()
tools = out/'squashfs-tools-4.6.1/squashfs-tools'
cross = os.environ['CROSS']
sysroot = P(sp.check_output([cross+'gcc','-print-sysroot'],text=True).strip())
assert sysroot.is_absolute() and sysroot != P('/')
release = '5.4.61'
with tempfile.TemporaryDirectory(dir=out) as tmp:
    root=P(tmp)/'root'
    root.mkdir()
    for path in ('dev etc/wifi etc/crontabs lib/firmware mnt/SDCARD mnt/UDISK mnt/app mnt/data mnt/exUDISK overlay proc rom root sys tmp usr/bin usr/share/udhcpc').split():
        (root/path).mkdir(parents=True,exist_ok=True)
    (root/'tmp').chmod(0o1777)
    for src in [out/'l6-storage/root',out/'l6-wifi/root',P('overlay')]:
        for item in src.rglob('*'):
            dest=root/item.relative_to(src)
            if dest.is_symlink() or dest.is_file():
                raise RuntimeError('Duplicate install: '+str(dest))
            if item.is_symlink():
                dest.symlink_to(os.readlink(item))
            elif item.is_dir():
                dest.mkdir(exist_ok=True,parents=True)
            else:
                dest.parent.mkdir(exist_ok=True,parents=True)
                shutil.copy2(item,dest)
                # Windows checkouts do not retain POSIX execute bits.
                if src == P('overlay'):
                    rel = item.relative_to(src).as_posix()
                    executable = rel.startswith(('bin/', 'usr/bin/', 'etc/init.d/')) or rel in {
                        'init', 'usr/share/udhcpc/default.script', 'etc/profile',
                        'etc/asound.conf', 'etc/wpa_supplicant.conf', 'etc/inittab',
                    }
                    dest.chmod(0o755 if executable else 0o644)
    for name in 'bin/adbd sbin/evtest usr/bin/tinycap usr/bin/tinymix usr/bin/tinypcminfo usr/bin/tinyplay usr/bin/tinyplay_hub'.split():
        shutil.copy2(out/'devices'/P(name).name,root/name)
        (root/name).chmod(0o755)
    for link,target in [('var','/tmp'),('rdinit','init'),('etc/mtab','/proc/mounts')]:
        (root/link).symlink_to(target)
    for soname in 'ld-linux-armhf.so.3 libc.so.6 libm.so.6 libnss_dns.so.2 libnss_files.so.2 libpthread.so.0 libresolv.so.2 librt.so.1 libgcc_s.so.1'.split():
        source = (sysroot/'lib'/soname if soname!='libgcc_s.so.1' else sysroot/'usr/lib'/soname).resolve(strict=True)
        dest = root/'lib'/source.name
        sp.run([cross+'strip','--strip-unneeded','-o',dest,source],check=True)
        dest.chmod(0o755)
        if dest.name!=soname:
            (root/'lib'/soname).symlink_to(dest.name)
    mod=root/'lib/modules'/release
    mod.mkdir(parents=True)
    for path in (out/'kbuild/modules.order').read_text().splitlines():
        sp.run([os.environ.get('KCROSS','arm-linux-gnueabihf-')+'strip','--strip-debug','-o',mod/P(path).name,out/'kbuild'/path],check=True)
    for name in ('modules.order','modules.builtin','modules.builtin.modinfo'):
        (mod/name).write_text('')
    sp.run(['depmod','-b',root,release],check=True)
    for item in mod.glob('modules.*'):
        if item.name not in ('modules.dep','modules.dep.bin'):
            item.unlink()
    print((mod/'modules.dep').read_text())
    for path in root.rglob('*'):
        if path.is_file() and not path.is_symlink() and path.read_bytes()[:4]==b'\x7fELF' and path.suffix!='.ko':
            path.chmod(0o755)
    sp.run([tools/'mksquashfs',root,out/'rootfs.squashfs','-noappend','-nopad','-all-root','-no-xattrs','-comp','lzo','-b','262144','-processors','2','-p','dev/console c 600 0 0 5 1','-no-progress'],check=True)
    raw=(out/'rootfs.squashfs').read_bytes()
    assert len(raw)<=3932160, 'Image exceeds original padded length'
    (out/'rootfs.img').write_bytes(raw.ljust(3932160,b'\0'))
    print('SquashFS bytes',len(raw),'padded bytes',3932160)

