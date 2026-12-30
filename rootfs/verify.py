"""Inspect the packaged image independently of the build tree."""
from pathlib import Path as P
import hashlib, os, re, subprocess as sp, tempfile

def verify_atbm(module, source):
    header = source.read_text()
    for name in ('fw_code', 'fw_data'):
        match = re.search(name + r'\[\]\s*=\s*\{([^}]+)\}', header)
        if not match:
            raise ValueError(f'Missing {name} in {source}')
        data = bytes(int(x, 16) for x in re.findall(r'0x([a-fA-F0-9]{2})', match[1]))
        if not data or data not in module:
            raise ValueError(f'Installed ATBM driver does not contain {name}')
        print(f'ATBM {name}: {len(data)} bytes matched')


out=P('out').resolve()
tool=out/'squashfs-tools-4.6.1/squashfs-tools/unsquashfs'
img=out/'rootfs.img'
raw=(out/'rootfs.squashfs').read_bytes()
assert img.read_bytes()==raw.ljust(3932160,b'\0')
ls=sp.check_output([tool,'-ll',img],text=True)
(out/'listing.txt').write_text(ls)
assert re.search(r'crw-------\s+root/root\s+5,\s+1 .* /?squashfs-root/dev/console',ls)
assert not re.search('openwrt|rc.common|/opkg|libubox|libubus|libjson|jsonfilter|libnl-tiny|sysntpd',ls)
with tempfile.TemporaryDirectory(dir=out) as tmp:
    root=P(tmp)/'root'
    sp.run([tool,'-no-progress','-d',root,'-excludes',img,'dev/console'],check=True)
    report=[]
    modules=set()
    count=0
    applets=0
    for p in sorted(root.rglob('*')):
        k=str(p.relative_to(root))
        if p.is_symlink():
            target=os.readlink(p)
            if target.endswith('busybox'): applets+=1
            if not target.startswith('/'):assert p.exists(),k
        elif p.is_file():
            data=p.read_bytes()
            if data.startswith(b'#!'):
                sp.run(['/bin/bash','-n',p],check=True)
                assert not re.search(rb'\b(ubus|jsonfilter|procd|opkg|uci)\b|rc\.common|/lib/functions',data),k
            if data.startswith(b'\x7fELF'):
                count+=1
                meta=sp.check_output(['readelf','-hd',p],text=True)
                assert re.search('Machine: +ARM',meta) and not re.search('RPATH|RUNPATH',meta),k
                if p.suffix=='.ko':
                    modules.add(p.name)
                    if p.name == 'atbm603x_X_wifi_sdio.ko':
                        verify_atbm(data, out / 'linux-5.4/drivers/net/wireless/atbm/hal_apollo/firmware_lite_sdio.h')
                    assert b'vermagic=5.4.61 ' in data,k
                for dep in re.findall(r'Shared library: \[(.*?)\]',meta):
                    assert any((root/d/dep).is_file() for d in ('lib','usr/lib')),(k,dep)
            report.append(hashlib.sha256(data).hexdigest()+'  '+k)
    assert modules==set('atbm603x_X_wifi_sdio.ko sunxi_rfkill.ko sunxi_mmc_host.ko sunxi_addr.ko vf-test.ko'.split())
    assert applets==354,applets
    for k in 'init rdinit usr/share/udhcpc/default.script usr/bin/hotplug.sh bin/setusbconfig bin/adb_shell etc/init.d/rcK sbin/init bin/mount_usb bin/app_daemon bin/adbd etc/init.d/adbd etc/init.d/rcS etc/init.d/rc.final usr/sbin/wpa_supplicant usr/sbin/hostapd usr/sbin/mkfs.ubifs usr/sbin/ubinfo usr/sbin/fw_setenv usr/sbin/ubiupdatevol usr/sbin/ntpd usr/bin/tinymix sbin/evtest'.split():
        assert os.access(root/k,os.X_OK),k
    (out/'manifest.sha256').write_text('\n'.join(report)+'\n')
    print('Verified:',count,'ARM ELF,',applets,'BusyBox links,',len(report),'files,',ls.count('squashfs-root/'),'paths')
