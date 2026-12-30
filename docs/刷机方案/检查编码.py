#!/usr/bin/env python3
"""校验 flash_tools 和刷机方案目录下文件的编码是否符合约定

约定:
  .bat  -> GBK, CRLF, 无 BOM   (配合 chcp 936)
  .ps1  -> UTF-8 with BOM      (PowerShell 5.1 见到 BOM 才按 UTF-8 解码，
                                否则用系统 ANSI 代码页，中文会乱码)
  .md   -> UTF-8 with BOM      (记事本在任何系统上都能正确显示)
"""
import sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DIRS = [os.path.join(ROOT, 'flash_tools'), os.path.join(ROOT, 'docs', '刷机方案')]
BASE = ROOT
ok = True

def check_bat(path):
    global ok
    d = open(path, 'rb').read()
    name = os.path.relpath(path, BASE)
    errs = []
    if d[:3] == b'\xef\xbb\xbf':
        errs.append('含 BOM(CMD 会当成命令)')
    if b'\r\n' not in d:
        errs.append('非 CRLF 换行')
    if b'\r\r\n' in d:
        n = d.count(b'\r\r\n')
        errs.append(f'有 {n} 行是双 CR (\\r\\r\\n)，通常是反复转换换行符造成的')
    if b'\n' in d.replace(b'\r\n', b''):
        errs.append('存在裸 LF 行尾')
    try:
        t = d.decode('gbk')
        bad = t.count('锟') + t.count('�')
        if bad:
            errs.append(f'含 {bad} 处乱码字符(疑似重复转码)')
        if 'chcp 936' not in t:
            errs.append('缺少 chcp 936')
    except UnicodeDecodeError as e:
        errs.append(f'不是合法 GBK(位置 {e.start})')
    if errs:
        ok = False
        print(f'  [FAIL] {name}')
        for e in errs: print(f'         - {e}')
    else:
        print(f'  [ OK ] {name}')

def check_ps1(path):
    global ok
    d = open(path, 'rb').read()
    name = os.path.relpath(path, BASE)
    errs = []
    if d[:3] != b'\xef\xbb\xbf':
        errs.append('缺少 BOM(PowerShell 5.1 会按 ANSI 解码，中文乱码)')
    if b'\r\r\n' in d:
        n = d.count(b'\r\r\n')
        errs.append(f'有 {n} 行是双 CR')
    try:
        t = d.decode('utf-8-sig')
        if '锟' in t or '\ufffd' in t:
            errs.append('含乱码字符')
    except UnicodeDecodeError as e:
        errs.append(f'不是合法 UTF-8(位置 {e.start})')
    if errs:
        ok = False
        print(f'  [FAIL] {name}')
        for e in errs: print(f'         - {e}')
    else:
        print(f'  [ OK ] {name}')

def check_md(path):
    global ok
    d = open(path, 'rb').read()
    name = os.path.relpath(path, BASE)
    errs = []
    if d[:3] != b'\xef\xbb\xbf':
        errs.append('缺少 BOM(GBK 系统上记事本会乱码)')
    try:
        t = d.decode('utf-8-sig')
        if '锟' in t or '�' in t:
            errs.append('含乱码字符')
    except UnicodeDecodeError as e:
        errs.append(f'不是合法 UTF-8(位置 {e.start})')
    if errs:
        ok = False
        print(f'  [FAIL] {name}')
        for e in errs: print(f'         - {e}')
    else:
        print(f'  [ OK ] {name}')

print('检查 .bat (应为 GBK + CRLF + 无 BOM):')
for d in DIRS:
    for root, _, files in os.walk(d):
        for f in sorted(files):
            if f.lower().endswith('.bat'): check_bat(os.path.join(root, f))

print('\n检查 .ps1 (应为 UTF-8 with BOM):')
for d in DIRS:
    for root, _, files in os.walk(d):
        for f in sorted(files):
            if f.lower().endswith('.ps1'): check_ps1(os.path.join(root, f))

print('\n检查 .md (应为 UTF-8 with BOM):')
for d in DIRS:
    for root, _, files in os.walk(d):
        for f in sorted(files):
            if f.lower().endswith('.md'): check_md(os.path.join(root, f))

print()
if ok:
    print('全部通过')
    sys.exit(0)
else:
    print('存在问题，请修复后再交付')
    sys.exit(1)
