"""Build the UART0 mass-production image from a fresh set of L6 binaries."""
from pathlib import Path as P
import contextlib, time, re, zlib
import hashlib, os, shutil, struct, subprocess as sp, tempfile

base=P.cwd()
out=base/'out'
board=base/'board'
v=out/'vendor'
chip='sun8iw20p1'
boot=out/'brandy/bin'
kernel=out/'kbuild'
arch=kernel/'arch/arm/boot'
image='t113_i_linux_l6pro_uart0.img'
def addr():
    # Leave room for both the uncompressed image and the relocating decompressor.
    def symbols(elf):
        return {r[2]:int(r[0],16) for line in sp.check_output(['nm',elf],text=True).splitlines()
                if len(r:=line.split())==3 and r[2] in ('restart','reloc_code_end','__bss_start','__bss_stop')}
    z=arch/'compressed/vmlinux'
    s=symbols(z)
    k=symbols(kernel/'vmlinux')
    bss=int(next(line.split()[2] for line in sp.check_output(['objdump','-h',z],text=True).splitlines() if ' .bss ' in line),16)
    size=0x8000+(arch/'Image').stat().st_size
    a=(size+k['__bss_stop']-k['__bss_start']+0x1fffff)&~0xfffff
    b=((size+((s['reloc_code_end']-s['restart']+256)&~255))&~255)-(s['restart']&~31)
    b+=(arch/'zImage').stat().st_size+bss+4096+65536
    return max(a,(b+255)&~255)

def copy(src,name):
    shutil.copyfile(src,name)
def run(tool,*args):
    print(tool,*args,flush=True)
    sp.run([v/tool,*args],check=True)
def crlf(source,name):
    P(name).write_bytes(source.read_bytes().replace(b'\r\n',b'\n').replace(b'\n',b'\r\n'))
def pack():
    dtb=arch/'dts/board.dtb'
    offset=addr()
    sp.run(['python3',v/'bin/mkbootimg','--kernel',arch/'zImage','--board','sun8i_arm','--base','0x40000000','--kernel_offset','0x8000','--dtb',dtb,'--dtb_offset',str(offset),'--header_version','2','-o','boot.fex'],check=True)
    print('DTB offset',hex(offset))
    copy(out/'rootfs.img','rootfs.fex')
    copy(dtb,'sunxi.fex')
    for name in ['boot0_nand','boot0_sdcard','fes1','u-boot']:
        copy(boot/(name+('-' if name=='u-boot' else '_')+chip+'.bin'),name+'.fex')
    crlf(board/'sys_config.fex','sys_config.fex')
    crlf(board/'linux-5.4/sys_partition.fex','sys_partition.fex')
    crlf(board/'boot_package.cfg','boot_package.cfg')
    P('env.cfg').write_bytes(b''.join(b'\n' if x.startswith(b'#') else x for x in (board/'env.cfg').read_bytes().splitlines(True)))
    for name in ['sys_config','sys_partition']:
        run('bin/script',name+'.fex')
    copy('sys_config.bin','config.fex')
    # The empty vendor board section has one 40-byte descriptor and zero properties.
    P('board.fex').write_bytes(struct.pack('<4I32s2I',1,1024,1,2,b'empty',0,14).ljust(1024,b'\0'))
    for media,mode in [('nand','NAND'),('sdcard','SDMMC_CARD')]:
        file='boot0_'+media+'.fex'
        run('bin/update_boot0',file,'sys_config.bin',mode)
    with server():
        run('bin/update_chip','boot0_nand.fex')
        run('bin/update_chip','boot0_sdcard.fex')
    run('bin/update_dtb','sunxi.fex','4096')
    run('bin/update_uboot','-no_merge','u-boot.fex','sys_config.bin')
    run('bin/update_fes1','fes1.fex','sys_config.bin')
    run('fs/fsbuild','boot-resource.ini','split_xxxx.fex')
    run('bin/dragonsecboot','-pack','boot_package.cfg')
    run('bin/mkenvimage','-r','-p','0x00','-s','0x20000','-o','env.fex','env.cfg')
    run('bin/update_mbr','sys_partition.bin','4')
    run('bin/update_mbr','sys_partition.bin','4','sunxi_mbr.fex','dlinfo.fex','15269888','40960','0')
    for name,data in [('arisc','arisc\n'),('vmlinux','vmlinux\n'),('toc0','toc0.fex'),('toc1','toc1.fex'),('u-boot-crash','ensure u-boot-crash.fex is not empty\n')]:
        P(name+'.fex').write_text(data)
    run('dragon/dragon','image.cfg','sys_partition.fex')
@contextlib.contextmanager
def server():
    envroot=P.cwd()/'tools/build'
    envroot.mkdir(parents=True)
    (P.cwd()/'out').mkdir()
    for path in ['tools/build/buildserver','tools/build/allwinnerdst.awlic','device/config/common/cert/default.awlic','device/config/chips/t113_i/configs/default/default.awlic']:
        dest=P.cwd()/path
        dest.parent.mkdir(exist_ok=True,parents=True)
        shutil.copy(v/path,dest)
    common=P.cwd()/'device/config/common'
    chipdir=P.cwd()/'device/config/chips/t113_i'
    shutil.copy(chipdir/'configs/default/default.awlic','default.awlic')
    cfg={'CHIP':chip,'IC':'t113_i','BOARD':'l6pro','TOP_DIR':P.cwd(),'OUT_DIR':P.cwd()/'out','COMMON_CONFIG_DIR':common,'CHIP_CONFIG_DIR':chipdir,'PACK_OUT_DIR':P.cwd(),'KERN_DIR':out/'linux-5.4'}
    cfg.update(TOOLS_DIR=P.cwd()/'tools',KERN_VER='linux-5.4',PLATFORM='linux',BOARD_CONFIG_DIR=board,ARCH='arm')
    os.environ['PWD']=str(P.cwd())
    env={'LICHEE_'+k:str(a) for k,a in cfg.items()}
    P('.buildconfig').write_text(''.join('export '+k+'='+a+'\n' for k,a in env.items()))
    os.environ.update(env)
    process=sp.Popen(['./buildserver','--path',str(P.cwd())],cwd=envroot)
    try:
        for n in range(80):
            if P('out/serversocket').exists():break
            time.sleep(.05)
        if process.poll() is not None or not P('out/serversocket').exists():
            raise RuntimeError('buildserver failed to start')
        yield
    finally:
        process.terminate()
        process.wait(timeout=5)

def check(ok, message):
    if not ok:
        raise ValueError(message)

def verify():
    img=P(image).read_bytes()
    raw=P('boot.fex').read_bytes()
    z=(arch/'zImage').read_bytes()
    dtb=(arch/'dts/board.dtb').read_bytes()
    check(raw.startswith(b'ANDROID!') and raw[2048:2048+len(z)]==z,'kernel mismatch')
    start=2048+((len(z)+2047)//2048)*2048
    check(struct.unpack_from('<IQ',raw,1648)==(len(dtb),0x40000000+addr())
          and raw[start:start+len(dtb)]==dtb,'DTB mismatch')
    env=P('env.fex').read_bytes()
    check(len(env)==131072 and zlib.crc32(env[5:])==int.from_bytes(env[:4],'little'),'env CRC')
    sizes=dict(re.findall(r'(?m)^\s*name\s*=\s*([\w-]+)\s+size\s*=\s*(\d+)',P('sys_partition.fex').read_text()))
    for name in ['boot','rootfs','env','boot-resource']:
        used=P(name+'.fex').stat().st_size
        limit=int(sizes[name])*512
        check(0<used<=limit,name+' partition overflow')
        print(name,used,'/',limit)
    for name in 'boot rootfs env boot-resource boot_package boot0_nand boot0_sdcard fes1 sunxi_mbr dlinfo'.split():
        data=P(name+'.fex').read_bytes()
        check(data and data in img,'missing image payload '+name)
    for name in ['u-boot','sunxi']:
        check(P(name+'.fex').read_bytes() in P('boot_package.fex').read_bytes(),'missing '+name)
    check(P('rootfs.fex').read_bytes()==(out/'rootfs.img').read_bytes(),'rootfs mismatch')
    copy('boot.fex',out/'boot.img')
    copy(image,out/image)
    with (out/'pack.sha256').open('w') as f:
        for path in sorted(P('.').glob('*.fex'))+[P(image)]:
            print(hashlib.sha256(path.read_bytes()).hexdigest(),path,sep='  ',file=f)
    print('Verified',image,len(img),hashlib.sha256(img).hexdigest())

if __name__=='__main__':
    with tempfile.TemporaryDirectory(dir='/tmp') as tmp:
        work=P(tmp)/'pack'
        shutil.copytree(v/'templates',work)
        os.chdir(work)
        try:
            pack()
            verify()
        finally:
            os.chdir(base)

