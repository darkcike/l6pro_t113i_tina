# T113-i 多口并行烧录
#
# 唯一真相在仓库 flash_tools/，请勿直接改 Windows 分发副本。
# 本文件必须存为 UTF-8 with BOM，否则中文在非 UTF-8 系统上会乱码。

$ErrorActionPreference = 'Continue'

# 注意：PowerShell 变量名不区分大小写，$adb 和 $ADB 是同一个变量。
# 工具路径一律用 XxxExe 这种名字，避免被主循环里的局部变量（如 $adb）覆盖。
# 目录分两层：
#   $ToolDir  = tools\      程序自己的东西，工人不用管
#   $WorkDir  = 上一级        工人往这里放固件(.img)和应用包(app_upgrade.zip)
$ToolDir = $PSScriptRoot
$WorkDir = Split-Path $PSScriptRoot -Parent

Set-Location -LiteralPath $WorkDir      # 必须放在上面两行之后

$OpenixExe   = Join-Path $ToolDir 'openixcli.exe'
$AdbExe      = Join-Path $ToolDir 'adb.exe'
$AppZipPath  = $null      # 运行时在 $WorkDir 里找唯一的 .zip
$SlotCfgPath = Join-Path $ToolDir '工位配置.txt'
$LogDir = Join-Path $WorkDir 'logs'
$RtcFlagPath = '/sys/devices/platform/soc@3000000/7090000.rtc/flag'

# ============================================================
#   工具函数
# ============================================================

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# INF 可能是 UTF-16（libwdi 生成的就是）。必须用 Get-Content -Raw 读，
# findstr 对 Unicode 文件会失效，而且只打一行警告就当没找到，极隐蔽。
function Test-Env {
    $old = @(); $fel = $false; $android = $false
    Get-ChildItem (Join-Path $env:SystemRoot 'INF\oem*.inf') -ErrorAction SilentlyContinue |
        ForEach-Object {
            $c = Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue
            if ($c -match 'usbUDisc') { $old += $_.Name }
            if (($c -match 'libwdi') -and ($c -match 'EFE8')) { $fel = $true }
            if ($c -match 'VID_1F3A&PID_1010') { $android = $true }
        }
    $ghost = @(Get-PnpDevice -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like '*VID_1F3A*' } |
        Where-Object {
            ((Get-PnpDeviceProperty -InstanceId $_.InstanceId -ErrorAction SilentlyContinue |
              Where-Object { $_.KeyName -eq 'DEVPKEY_Device_Service' }).Data) -eq 'usbUDisc'
        })
    $items = @(
        [pscustomobject]@{ Name='全志旧驱动  '; Ok=($old.Count -eq 0);   Note=$(if($old.Count){"残留 $($old.Count) 个"}else{'已清除'}) }
        [pscustomobject]@{ Name='FEL WinUSB  '; Ok=$fel;                 Note=$(if($fel){'已安装'}else{'未安装'}) }
        [pscustomobject]@{ Name='Android 驱动'; Ok=$android;             Note=$(if($android){'已安装'}else{'未安装'}) }
        [pscustomobject]@{ Name='残留设备节点'; Ok=($ghost.Count -eq 0); Note=$(if($ghost.Count){"$($ghost.Count) 个"}else{'无'}) }
    )
    return [pscustomobject]@{ Ok = @($items | Where-Object { -not $_.Ok }).Count -eq 0; Items = $items }
}

function Install-Driver {
    Write-Host '  [1/4] 卸载全志旧 USB 驱动'
    $n = 0
    Get-ChildItem (Join-Path $env:SystemRoot 'INF\oem*.inf') -ErrorAction SilentlyContinue |
        ForEach-Object {
            $c = Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue
            if ($c -match 'usbUDisc') {
                Write-Host "        [卸载] $($_.Name)"
                pnputil /delete-driver $_.Name /uninstall /force | Out-Null
                $n++
            }
        }
    if ($n -eq 0) { Write-Host '        未发现全志旧驱动' }

    Write-Host '  [2/4] 清除残留设备节点'
    # 卸载驱动包不会删注册表里的设备节点。节点按 USB 端口残留，
    # 板子插回同一个口会继续套用旧绑定，问题会复发。
    $m = 0
    Get-PnpDevice -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like '*VID_1F3A*' } | ForEach-Object {
            $svc = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -ErrorAction SilentlyContinue |
                    Where-Object { $_.KeyName -eq 'DEVPKEY_Device_Service' }).Data
            if ($svc -eq 'usbUDisc') {
                Write-Host "        [清除] $($_.InstanceId)"
                pnputil /remove-device $_.InstanceId | Out-Null
                $m++
            }
        }
    if ($m -eq 0) { Write-Host '        无残留设备节点' }
    pnputil /scan-devices | Out-Null

    Write-Host '  [3/4] 安装 WinUSB 驱动与证书'
    $cer = Join-Path $ToolDir 'drivers\fel_winusb.cer'
    if (-not (Test-Path $cer)) { Write-Host "        [错误] 缺少 $cer" -ForegroundColor Red; return $false }
    certutil -addstore -f TrustedPublisher $cer | Out-Null
    certutil -addstore -f Root             $cer | Out-Null
    $inf = Get-ChildItem (Join-Path $ToolDir 'drivers\*.inf') -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $inf) { Write-Host '        [错误] drivers 下没有 .inf' -ForegroundColor Red; return $false }
    pnputil /add-driver $inf.FullName /install | Out-Null
    Write-Host '        WinUSB 驱动已安装'

    Write-Host '  [4/4] 安装 Android 驱动 (fastboot 需要)'
    $ainf = Join-Path $ToolDir 'drivers\android\android_winusb.inf'
    if (Test-Path $ainf) {
        pnputil /add-driver $ainf /install | Out-Null
        Write-Host '        Android 驱动已安装'
    } else {
        Write-Host '        未找到 android_winusb.inf，跳过'
    }
    return $true
}

# 解析 openixcli scan：[1] Bus 004 , Port 001, Port 001
function Get-FelDevices {
    $out = & $OpenixExe scan --backend libusb 2>$null
    $r = @()
    foreach ($l in $out) {
        if ($l -match '\[\d+\]\s*Bus\s*(\d+)\s*,\s*Port\s*(\d+)') {
            $r += [pscustomobject]@{ Bus = [int]$Matches[1]; Port = [int]$Matches[2] }
        }
    }
    return @($r | Sort-Object Bus, Port)
}

# 解析 adb devices -l，只取状态为 device 的（跳过 offline / unauthorized）
function Get-AdbTransports {
    $out = & $AdbExe devices -l 2>$null
    $r = @()
    foreach ($l in $out) {
        if ($l -match '^\S+\s+device\s' -and $l -match 'transport_id:(\d+)') { $r += [int]$Matches[1] }
    }
    return @($r)
}

# 只判断包里有没有 user_app，不解压不算 md5。
# 启动时要扫一整棵目录树，逐个解 5MB 出来太慢，先用它筛。
function Test-AppZip([string]$zipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $zip = $null
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        return [bool]($zip.Entries | Where-Object { $_.FullName -eq 'user_app' })
    } catch { return $false } finally { if ($zip) { $zip.Dispose() } }
}

# 从 zip 取出 user_app 算 md5。顺便校验包里到底有没有 user_app。
function Get-AppMd5([string]$zipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $zip = $null
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        $e = $zip.Entries | Where-Object { $_.FullName -eq 'user_app' } | Select-Object -First 1
        if (-not $e) { return $null }
        $tmp = Join-Path $env:TEMP ('t113_app_' + [guid]::NewGuid().ToString('N'))
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $tmp, $true)
        $md5 = (Get-FileHash $tmp -Algorithm MD5).Hash.ToLower()
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        return $md5
    } catch { return $null } finally { if ($zip) { $zip.Dispose() } }
}

# ============================================================
#   工位配置：把物理 USB 口和窗口行号绑死
#   没有这个，并行插入时看不出是哪一块好了。
# ============================================================

function Read-Slots {
    if (-not (Test-Path $SlotCfgPath)) { return @() }
    $r = @()
    foreach ($l in (Get-Content $SlotCfgPath -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ($l -match '^\s*#' -or $l.Trim() -eq '') { continue }
        $p = $l -split '\s+'
        if ($p.Count -ge 3) {
            $r += [pscustomobject]@{ Name = $p[0]; Bus = [int]$p[1]; Port = [int]$p[2] }
        }
    }
    return @($r)
}

function Write-Slots($slots) {
    $lines = @(
        '# T113-i 工位表（程序自动生成并维护，一般不用管）',
        '# 格式：工位名<空格>Bus<空格>Port',
        '# Bus:Port 就是 USB 的物理位置，插在哪个口就固定显示在哪一行。',
        '# 新口第一次插入时会自动加进来。想给工位起个好记的名字（比如 左1 左2），',
        '# 直接改第一列即可，不要动 Bus 和 Port。'
    )
    foreach ($s in $slots) { $lines += ('{0} {1} {2}' -f $s.Name, $s.Bus, $s.Port) }
    Set-Content -LiteralPath $SlotCfgPath -Value $lines -Encoding UTF8
}

# 自动扩展工位：见到没登记过的 Bus:Port 就加一行，并按物理顺序排好存盘。
# 不需要人工标定——Bus:Port 本身就是物理定位，插在哪个口就是哪个口。
# 返回 $true 表示工位表变了（调用方需要重画表头）。
function Sync-Slots($devices) {
    # 必须先 @() 强制成数组：$script:Slots 可能是 $null（空）或单个对象（只有一项）。
    # 直接 += 的话，"标量 + 对象" 会报 op_Addition 错误并把新项静默丢掉。
    $list = @($script:Slots)
    $known = @{}
    foreach ($s in $list) { $known["$($s.Bus):$($s.Port)"] = $true }
    $added = $false
    foreach ($d in @($devices)) {
        $k = "$($d.Bus):$($d.Port)"
        if (-not $known.ContainsKey($k)) {
            $list += [pscustomobject]@{ Name = "口$($d.Bus)-$($d.Port)"; Bus = $d.Bus; Port = $d.Port }
            $known[$k] = $true
            $added = $true
        }
    }
    if ($added) {
        $script:Slots = @($list | Sort-Object Bus, Port)
        Write-Slots $script:Slots
    }
    return $added
}

# 级联 HUB 上，不同内部 HUB 的设备可能拿到相同的 port 号
# （libusb_get_port_number 返回的是"在父 HUB 上的端口号"，不是完整路径）。
# 撞号时 openixcli 只会匹配到第一个，会重复刷同一块、漏掉另一块，且不报错。
# 这种静默错误必须拦住。
function Find-DupPorts($devices) {
    $c = @{}
    foreach ($d in $devices) {
        $k = "$($d.Bus):$($d.Port)"
        if ($c.ContainsKey($k)) { $c[$k]++ } else { $c[$k] = 1 }
    }
    return @($c.Keys | Where-Object { $c[$_] -gt 1 })
}

# ============================================================
#   固定行位置的状态表
#   行号和工位绑死：某个口没插板子也留着空行，不然行会串位，
#   工人就分不清哪一行对应哪个口了。
# ============================================================

$script:HeadRows = 7      # 表头占的行数（含列标题）
$script:Slots    = @()
$script:State    = @{}    # "Bus:Port" -> @{ Text; Color; Start }
$script:CanPos   = $true  # 控制台是否支持光标定位（输出被重定向时不支持）
$script:LastErr  = @{}    # "Bus:Port" -> 失败原因（工人排查全靠它，不能吞掉）

$script:LineW = 118       # 一行铺满的显示宽度（窗口 120 列，留 2 列余量）

# 中文在控制台占两列，PadRight 数的是字符数，直接用会错位。
function Get-DispWidth([string]$t) {
    $w = 0
    foreach ($c in $t.ToCharArray()) { if ([int]$c -gt 0x1100) { $w += 2 } else { $w += 1 } }
    return $w
}
function Set-DispWidth([string]$t, [int]$w) {
    $d = Get-DispWidth $t
    if ($d -le $w) { return $t + (' ' * ($w - $d)) }
    # 超宽就按显示宽度截断
    $r = ''; $n = 0
    foreach ($c in $t.ToCharArray()) {
        $cw = if ([int]$c -gt 0x1100) { 2 } else { 1 }
        if ($n + $cw -gt $w) { break }
        $r += $c; $n += $cw
    }
    return $r + (' ' * ($w - $n))
}

# 光标定位失败不能让程序崩掉，退化成顺序打印即可。
function Set-Cursor([int]$x, [int]$y) {
    if (-not $script:CanPos) { return $false }
    try { [Console]::SetCursorPosition($x, $y); return $true }
    catch { $script:CanPos = $false; return $false }
}

function Set-SlotState([string]$key, [string]$text, [string]$color, $start = $null, [string]$note = '') {
    $script:State[$key] = @{ Text = $text; Color = $color; Start = $start; Note = $note }
}

function Write-Frame($fw, $appName, $slotCount) {
    try { Clear-Host } catch { $script:CanPos = $false }
    $bar = '=' * $script:LineW
    $dsh = '-' * $script:LineW
    Write-Host $bar
    Write-Host '  T113-i 多口并行烧录'
    Write-Host $bar
    Write-Host ("  固件: {0}      应用: {1}" -f $fw, $appName)
    Write-Host $dsh
    Write-Host ('  {0} {1} {2} {3}  {4}' -f (Set-DispWidth '工位' 12), (Set-DispWidth 'USB 口' 15), `
                                            (Set-DispWidth '状态' 12), (Set-DispWidth '耗时' 6), '说明 / 失败原因')
    for ($i = 0; $i -lt $slotCount; $i++) { Write-Host '' }
    Write-Host $dsh
    Write-Host ''
    Write-Host ''
    Write-Host '  按 Q 退出；完整日志见 logs 文件夹'
}

function Update-Rows {
    for ($i = 0; $i -lt $script:Slots.Count; $i++) {
        $s = $script:Slots[$i]
        $k = "$($s.Bus):$($s.Port)"
        $st = $script:State[$k]
        if (-not $st) { $st = @{ Text = '空'; Color = 'DarkGray'; Start = $null; Note = '' } }
        $el = ''
        if ($st.Start) { $el = '{0,4:N0}s' -f ((Get-Date) - $st.Start).TotalSeconds }
        $left = '  {0} {1} {2} {3}' -f (Set-DispWidth $s.Name 12), `
                                       (Set-DispWidth ("Bus$($s.Bus):Port$($s.Port)") 15), `
                                       (Set-DispWidth $st.Text 12), `
                                       (Set-DispWidth $el 6)
        $line = Set-DispWidth ($left + '  ' + $st.Note) $script:LineW
        if (Set-Cursor 0 ($script:HeadRows + $i)) {
            Write-Host $line -ForegroundColor $st.Color -NoNewline
        } else {
            Write-Host $line -ForegroundColor $st.Color
        }
    }
}

function Write-Foot([string]$summary, [string]$status, [string]$color = 'White') {
    $b = $script:HeadRows + $script:Slots.Count + 1
    if (Set-Cursor 0 $b) {
        Write-Host (Set-DispWidth "  $summary" $script:LineW) -NoNewline
        [void](Set-Cursor 0 ($b + 1))
        Write-Host (Set-DispWidth "  $status" $script:LineW) -ForegroundColor $color -NoNewline
        [void](Set-Cursor 0 ($b + 3))
    } else {
        Write-Host "  $summary"
        Write-Host "  $status" -ForegroundColor $color
    }
}

function Test-QuitKey {
    # 输出/输入被重定向时 KeyAvailable 会抛异常，不能让它中断主循环
    try { if (-not [Console]::KeyAvailable) { return $false } } catch { return $false }
    if ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Q') { return $true }
    }
    return $false
}

# ============================================================
#   启动：环境检查
# ============================================================

Clear-Host
Write-Host '========================================================'
Write-Host '  T113-i 多口并行烧录'
Write-Host '========================================================'
Write-Host ''

# 上次异常退出（工人直接点 X 关窗口）会留下还握着 USB 设备的 openixcli 子进程，
# 下一次烧录就会撞上 "Access denied (insufficient permissions)"，
# 而且报错完全看不出是这个原因。启动时先清干净。
$stale = @(Get-Process openixcli -ErrorAction SilentlyContinue)
if ($stale.Count -gt 0) {
    Write-Host "[清理] 发现 $($stale.Count) 个上次残留的烧录进程，正在结束..." -ForegroundColor Yellow
    foreach ($pr in $stale) { try { $pr.Kill() } catch {} }
    Start-Sleep -Seconds 2
}

foreach ($f in @($OpenixExe, $AdbExe)) {
    if (-not (Test-Path $f)) {
        Write-Host "[错误] 找不到 $([IO.Path]::GetFileName($f))" -ForegroundColor Red
        Write-Host '       请确认它和本程序在同一个文件夹'
        Read-Host '按回车退出'; exit 1
    }
}

Write-Host '[环境] 正在检查 USB 驱动...'
$env0 = Test-Env
foreach ($it in $env0.Items) {
    $c = if ($it.Ok) { 'Gray' } else { 'Yellow' }
    Write-Host ("       {0} : {1}" -f $it.Name, $it.Note) -ForegroundColor $c
}

if (-not $env0.Ok) {
    if (Test-Admin) {
        Write-Host ''
        Write-Host '[环境] 需要配置驱动，正在处理...'
        if (-not (Install-Driver)) { Read-Host '按回车退出'; exit 1 }
        $env1 = Test-Env
        if ($env1.Ok) { Write-Host '[环境] 配置完成' -ForegroundColor Green }
        else { Write-Host '[环境] 配置后自检仍未通过，建议重启电脑再试' -ForegroundColor Yellow }
    } else {
        Write-Host ''
        Write-Host '[环境] 本机尚未配置 USB 驱动，需要一次管理员权限'
        Write-Host '       接下来会弹出权限确认窗口，请点「是」'
        Write-Host '       配置只做一次，以后运行就不会再弹了'
        Start-Sleep -Seconds 3
        try {
            Start-Process powershell -Verb RunAs -ArgumentList `
                '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`""
        } catch {
            Write-Host '[错误] 未获得管理员权限' -ForegroundColor Red
            Read-Host '按回车退出'
        }
        exit 0
    }
}
Write-Host ''

# ============================================================
#   启动：固件与应用程序
# ============================================================

New-Item -ItemType Directory -Path $LogDir -Force -ErrorAction Stop | Out-Null

$imgs = @(Get-ChildItem -LiteralPath $WorkDir -Filter '*.img' -File -ErrorAction SilentlyContinue)
if ($imgs.Count -eq 0) {
    Write-Host '[错误] 未找到固件文件' -ForegroundColor Red
    Write-Host '       请把量产固件（*.img）放到本文件夹下'
    Read-Host '按回车退出'; exit 1
}
if ($imgs.Count -gt 1) {
    # 有多个固件时绝不能"挑第一个"——烧错版本是严重事故
    Write-Host "[错误] 发现 $($imgs.Count) 个固件文件，无法确定该烧哪一个：" -ForegroundColor Red
    foreach ($f in $imgs) { Write-Host "         $($f.Name)" }
    Write-Host ''
    Write-Host '       请只保留要烧录的那一个，其余的移出本文件夹。'
    Read-Host '按回车退出'; exit 1
}
$FW = $imgs[0].Name
Write-Host "[信息] 固件文件 : $FW"

# 应用程序包：递归找，按内容认。
#
# APP 那边的发布结构是「版本/品牌/语言/app_upgrade.zip」，7 个包同名不同内容：
#     3.6.3软件\中文\app_upgrade.zip
#     3.6.3软件\f\英文F\app_upgrade.zip
#     3.6.3软件\v\德文v\app_upgrade.zip   ...
# 所以不能按文件名区分，只能让工人选，并把选中的路径全程显示出来。
#
# 判定"是不是应用包"看内容而不看名字：包里根目录有 user_app 才算。
# 这样厂家的外层压缩包（3.6.3.zip）会被自动排除，不用工人先清理。
#
# 选错品牌或语言，板子照样正常启动，只是语言不对——出货后才会发现，
# 而且是整批。多个包时必须显式选择，只有一个包时自动使用。
#
# 版本升级不需要改脚本：路径是扫出来的，换成 3.6.4软件 一样能找到。
Write-Host '[信息] 正在查找应用程序包...'
$allZips = @(Get-ChildItem -LiteralPath $WorkDir -Filter '*.zip' -File -Recurse -ErrorAction SilentlyContinue)
$appPkgs = @()
foreach ($z in $allZips) {
    if (Test-AppZip $z.FullName) {
        $rel = $z.FullName.Substring($WorkDir.Length).TrimStart('\')
        $dir = Split-Path $rel -Parent
        if (-not $dir) { $dir = $z.Name }
        $appPkgs += [pscustomobject]@{ Path = $z.FullName; Rel = $rel; Dir = $dir }
    }
}
$appPkgs = @($appPkgs | Sort-Object Rel)

$HAVE_APP = ($appPkgs.Count -gt 0)
$APP_MD5  = $null
$APP_NAME = ''

if ($appPkgs.Count -eq 0) {
    Write-Host '[注意] 没有找到应用程序包，本次只烧系统不装应用' -ForegroundColor Yellow
    Write-Host '       （应用包是内含 user_app 的 zip，放在本文件夹或其子文件夹里）'
} else {
    # 版本目录是发布结构的第一层（如 3.6.3软件）。同时存在多个版本目录，
    # 多半是升级时忘了删旧的——路径里看得见版本号，但还是明确提示一下。
    $roots = @($appPkgs | ForEach-Object { ($_.Rel -split '\\')[0] } | Sort-Object -Unique)
    if ($roots.Count -gt 1) {
        Write-Host ''
        Write-Host "[注意] 本文件夹里有 $($roots.Count) 个不同的版本目录：" -ForegroundColor Yellow
        foreach ($r in $roots) { Write-Host "         $r" -ForegroundColor Yellow }
        Write-Host '       如果是升级后忘了删旧版本，请先清理，避免选错。' -ForegroundColor Yellow
    }

    if ($appPkgs.Count -eq 1) {
        $pick = $appPkgs[0]
    } else {
        Write-Host ''
        Write-Host '========================================================'
        Write-Host "  找到 $($appPkgs.Count) 个应用程序包，请选择要烧录的那一个" -ForegroundColor Yellow
        Write-Host '========================================================'
        for ($i = 0; $i -lt $appPkgs.Count; $i++) {
            Write-Host ('    {0,2}) {1}' -f ($i + 1), $appPkgs[$i].Dir)
        }
        Write-Host ''
        Write-Host '  选错品牌或语言，板子能正常启动但语言不对，出货后才会发现。' -ForegroundColor Yellow
        Write-Host '  请核对清楚再输入。'
        Write-Host ''
        $pick = $null
        while ($true) {
            $ans = Read-Host ('  输入编号 (1-' + $appPkgs.Count + ')')
            $n = 0
            if ([int]::TryParse($ans, [ref]$n) -and $n -ge 1 -and $n -le $appPkgs.Count) {
                $pick = $appPkgs[$n - 1]
                break
            }
            Write-Host '  输入无效，请重新输入。' -ForegroundColor Red
        }
        Write-Host ''
    }

    $AppZipPath = $pick.Path
    $APP_NAME   = $pick.Dir
    $APP_MD5    = Get-AppMd5 $AppZipPath
    if (-not $APP_MD5) {
        Write-Host "[错误] $($pick.Rel) 读取失败" -ForegroundColor Red
        Read-Host '按回车退出'; exit 1
    }
    Write-Host "[信息] 应用程序 : $APP_NAME  (user_app md5 $($APP_MD5.Substring(0,8))...)" -ForegroundColor Green
}

# ============================================================
#   启动：工位配置
# ============================================================

$script:Slots = @(Read-Slots)
if ($script:Slots.Count -eq 0) {
    Write-Host '[信息] 工位表为空，插入设备后会自动建立'
} else {
    Write-Host "[信息] 工位表 : $($script:Slots.Count) 个（$($script:Slots.Name -join ', ')）"
}
Start-Sleep -Seconds 2

# ============================================================
#   主循环：每个 USB 口一个独立状态机
#
#   插上就开始，各口互不等待，失败只影响自己那一行。
#
#   身份是怎么定的：
#     烧录阶段  —— Bus:Port 就是物理口，openixcli -b/-P 精确寻址
#     启动之后  —— 板子重启成 adb，transport_id 跟物理口对不上
#                  （所有板 USB 序列号都写死成 20080411，见 board.dts）
#                  所以在认领新 transport 时读一次芯片 ID（每块唯一），
#                  把 口 ↔ chipid 绑定起来，之后全程靠 chipid 找回它。
#     认领动作在主循环里串行执行，同一轮只认领一个，避免两块同时冒出来时认错。
# ============================================================

$appName = if ($HAVE_APP) { $APP_NAME } else { '无（只烧系统）' }
$totalOk = 0
$totalFail = 0
$script:Port = @{}        # "Bus:Port" -> 状态机
$script:TidChip = @{}     # transport_id -> chipid（缓存，省掉重复的 adb 调用）
$script:TidSeen = @{}     # transport_id -> 第一次出现的时刻（用来判断它是不是"刚启动的那块"）
$script:Converted = @{}   # chipid -> 已经送过 efex 的时刻（防止对同一块板反复重启）

$PHASE_TEXT = @{
    Idle='空'; Flashing='烧录中'; WaitBoot='启动中'; InstallApp='装应用'
    Rebooting='重启中'; Verify='校验中'; Done='完成'; Failed='失败'
}
$PHASE_COLOR = @{
    Idle='DarkGray'; Flashing='Yellow'; WaitBoot='Yellow'; InstallApp='Yellow'
    Rebooting='Yellow'; Verify='Yellow'; Done='Green'; Failed='Red'
}

function Get-PortState([string]$k) {
    if (-not $script:Port.ContainsKey($k)) {
        $script:Port[$k] = @{ Phase='Idle'; Job=$null; ChipId=$null; Tid=$null; OldTid=$null
                              Start=$null; Err=''; Snap=@(); Retry=0; FelSeen=$null; Rebooted=$false }
    }
    return $script:Port[$k]
}

function Set-Phase($st, [string]$phase, [string]$err = '') {
    if ($st.LogPath) {
        Add-Content -LiteralPath $st.LogPath -Encoding Unicode -Value (
            '[{0:yyyy-MM-dd HH:mm:ss}] {1} {2}' -f (Get-Date), $phase, $err)
    }
    $st.Phase = $phase
    $st.Err = $err
    $st.Start = if ($phase -in @('Done','Failed','Idle')) { $null } else { Get-Date }
}

# USB 调用可能长时间阻塞，由主循环限制初始化等待；不限制后续擦写耗时。
function Get-FlashInitTimeout($st, [string]$output) {
    $stage = ''
    $timeoutSeconds = 5
    if ($output -match 'Boot mode:') { $stage = '' }
    elseif ($output -match 'U-Boot downloaded and executed') { $stage = 'U-Boot 启动重连' }
    elseif ($output -match 'Initializing DRAM' -and $output -notmatch 'DRAM initialized successfully') {
        $stage = 'DRAM 初始化'
        $timeoutSeconds = 2
    }
    if ($st.InitStage -ne $stage) {
        $st.InitStage = $stage
        $st.InitSince = Get-Date
    }
    if ($stage -and ((Get-Date) - $st.InitSince).TotalSeconds -ge $timeoutSeconds) {
        $cause = if ($stage -eq 'DRAM 初始化') { '疑似内存故障' } else { '疑似 NAND 故障' }
        return "$cause（$stage 超时 ${timeoutSeconds}秒），请拔下故障板"
    }
    return $null
}

function Sync-Display {
    foreach ($s in $script:Slots) {
        $k = "$($s.Bus):$($s.Port)"
        $st = Get-PortState $k
        $txt = $PHASE_TEXT[$st.Phase]
        $note = if ($st.Phase -eq 'Failed') { $st.Err } else { '' }
        Set-SlotState $k $txt $PHASE_COLOR[$st.Phase] $st.Start $note
    }
    Update-Rows
}

# 读芯片唯一 ID。板子的 USB 序列号是写死的，只有它能区分不同板子。
function Get-ChipId([int]$tid) {
    if ($script:TidChip.ContainsKey($tid)) { return $script:TidChip[$tid] }
    $o = (& $AdbExe -t $tid shell 'cat /sys/class/sunxi_info/sys_info 2>/dev/null' 2>$null) -join ' '
    if ($o -match '([0-9a-fA-F]{32})') {
        $script:TidChip[$tid] = $Matches[1].ToLower()
        return $script:TidChip[$tid]
    }
    return $null
}

# 已经被某个口占用的 transport
function Get-ClaimedTids {
    $r = @()
    foreach ($k in $script:Port.Keys) {
        $t = $script:Port[$k].Tid
        if ($null -ne $t) { $r += $t }
    }
    return @($r)
}

Write-Frame $FW $appName $script:Slots.Count
Sync-Display
Write-Foot "累计   成功 $totalOk    失败 $totalFail" '等待插入设备...' 'Yellow'

while ($true) {
    if (Test-QuitKey) { break }

    $fel  = @(Get-FelDevices)
    $tids = @(Get-AdbTransports)

    # transport 没了就清掉缓存；新出现的记下时刻
    foreach ($t in @($script:TidChip.Keys)) {
        if ($tids -notcontains $t) { $script:TidChip.Remove($t) }
    }
    foreach ($t in @($script:TidSeen.Keys)) {
        if ($tids -notcontains $t) { $script:TidSeen.Remove($t) }
    }
    foreach ($t in $tids) {
        if (-not $script:TidSeen.ContainsKey($t)) { $script:TidSeen[$t] = Get-Date }
    }

    # ---------- 撞号：只让涉事的口停下，其余照跑 ----------
    $dups = @(Find-DupPorts $fel)
    foreach ($k in $dups) {
        $st = Get-PortState $k
        if ($st.Phase -ne 'Failed') {
            Set-Phase $st 'Failed' 'USB口号冲突，分不清是哪块板，请改用单层HUB'
            $totalFail++
        }
    }

    # ---------- 新口自动加行 ----------
    $fresh = @($fel | Where-Object { $dups -notcontains "$($_.Bus):$($_.Port)" })
    if (Sync-Slots $fresh) {
        Write-Frame $FW $appName $script:Slots.Count
    }

    # ---------- FEL 设备 → 起烧录 ----------
    $felKeys = @($fresh | ForEach-Object { "$($_.Bus):$($_.Port)" })
    foreach ($d in $fresh) {
        $k = "$($d.Bus):$($d.Port)"
        $st = Get-PortState $k
        if ($st.Phase -notin @('Idle','Done','Failed')) { continue }
        # 失败后保持提示；只有扫描到设备离开（FelSeen 清空）后才允许重刷。
        if ($st.Phase -in @('Done','Failed')) {
            if ($st.FelSeen) { continue }
            Set-Phase $st 'Idle'
        }
        # 落定延时：刚枚举出来的设备往往还打不开（Failed to open device），等它稳一会
        if (-not $st.FelSeen) { $st.FelSeen = Get-Date; continue }
        if (((Get-Date) - $st.FelSeen).TotalSeconds -lt 1.2) { continue }
        $st.Err = ''          # 新板子上来了，清掉上一块的失败信息
        $st.Snap = $tids          # 记下烧录前已有的 transport，之后靠差集认领
        $st.Tid = $null
        $st.ChipId = $null
        $st.LogPath = Join-Path $LogDir ('{0:yyyyMMdd-HHmmss-fff}_Bus{1}_Port{2}.log' -f (Get-Date), $d.Bus, $d.Port)
        Set-Content -LiteralPath $st.LogPath -Encoding Unicode -ErrorAction Stop -Value "Firmware: $FW`r`nUSB: $k"
        $st.InitStage = ''
        $st.InitSince = $null
        Set-Phase $st 'Flashing'
        $st.Job = Start-Job -ScriptBlock {
            param($exe, $img, $bus, $port, $dir, $log)
            Set-Location $dir
            Add-Content -LiteralPath $log -Encoding Unicode -Value "WorkerPID: $PID"
            $out = & $exe flash $img --backend libusb -b $bus -P $port -m full_erase -a reboot 2>&1 |
                Tee-Object -FilePath $log -Append
            $code = $LASTEXITCODE
            Add-Content -LiteralPath $log -Encoding Unicode -Value "ExitCode: $code"
            [pscustomobject]@{ Code = $code; Out = ($out -join "`n") }
        } -ArgumentList $OpenixExe, (Join-Path $WorkDir $FW), $d.Bus, $d.Port, $ToolDir, $st.LogPath
    }
    # 设备拔走了就清掉落定计时
    foreach ($k in @($script:Port.Keys)) {
        if ($felKeys -notcontains $k) { $script:Port[$k].FelSeen = $null }
    }

    # ---------- 烧录 job 收尾 ----------
    foreach ($k in @($script:Port.Keys)) {
        $st = $script:Port[$k]
        if ($st.Phase -ne 'Flashing' -or -not $st.Job) { continue }
        if ($st.Job.State -eq 'Running') {
            $output = Get-Content -LiteralPath $st.LogPath -Raw -ErrorAction SilentlyContinue
            $timeout = Get-FlashInitTimeout $st $output
            if ($timeout -and $output -match '(?m)^WorkerPID: (\d+)') {
                $workerId = [int]$Matches[1]
                # /T 同时结束该 job 的 openixcli 子进程，避免留下 USB 占用；不动其他工位。
                & taskkill.exe /PID $workerId /T /F 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    Stop-Job $st.Job -ErrorAction SilentlyContinue
                    Remove-Job $st.Job -Force -ErrorAction SilentlyContinue
                    $st.Job = $null
                    Set-Phase $st 'Failed' $timeout
                    $st.Retry = 0
                    $totalFail++
                }
            }
            continue
        }
        $r = Receive-Job $st.Job -ErrorAction SilentlyContinue
        Remove-Job $st.Job -Force -ErrorAction SilentlyContinue
        $st.Job = $null
        if ($r -and $r.Code -eq 0 -and $r.Out -match 'All partitions flashed successfully') {
            $st.Retry = 0       # 成功了要清零，否则这个口的下一块板重试次数不够
            Set-Phase $st 'WaitBoot'
        } else {
            $msg = '未知错误'
            if ($r -and $r.Out) {
                $ln = @($r.Out -split "`n" | Where-Object { $_ -match '\S' })
                $e = @($ln | Where-Object { $_ -match 'Error|ERRO|failed|Failed' })
                if ($e.Count) { $msg = $e[-1].Trim() } elseif ($ln.Count) { $msg = $ln[-1].Trim() }
            }
            # "打不开设备"多半是枚举竞态，重试几次通常就好
            if ($msg -match 'Access denied|insufficient permissions') {
                $msg = '设备被别的程序占用，请关掉其他烧录窗口后重试'
            }
            if ($msg -match 'open device|Access denied' -and $st.Retry -lt 3) {
                $st.Retry++
                $st.FelSeen = $null
                Set-Phase $st 'Idle'
            } else {
                if ($msg.Length -gt 72) { $msg = $msg.Substring(0, 72) }
                Set-Phase $st 'Failed' $msg
                $st.Retry = 0
                $totalFail++
            }
        }
    }

    # ---------- 认领新 transport（每轮只认一个，避免认错）----------
    $waiting = @($script:Port.Keys | Where-Object { $script:Port[$_].Phase -eq 'WaitBoot' } |
                 Sort-Object { $script:Port[$_].Start })
    if ($waiting.Count -gt 0) {
        $k = $waiting[0]
        $st = $script:Port[$k]
        $claimed = @(Get-ClaimedTids)
        # 只认"这个口烧完之后才冒出来的"连接：板子是烧完才重启的，
        # 早就在那儿的（比如工人刚插上的另一块带系统的板）不可能是它。
        $cand = @($tids | Where-Object {
            $claimed -notcontains $_ -and $st.Snap -notcontains $_ -and
            $script:TidSeen.ContainsKey($_) -and $script:TidSeen[$_] -gt $st.Start
        } | Sort-Object { $script:TidSeen[$_] })
        if ($cand.Count -gt 0) {
            $t = $cand[0]
            $st.Tid = $t
            $st.ChipId = Get-ChipId $t
            if ($HAVE_APP) {
                $st.Job = Start-Job -ScriptBlock {
                    param($adb, $zip, $tid)
                    & $adb -t $tid push $zip /tmp/app_upgrade.zip 2>&1 | Out-Null
                    # 末尾那句拉起 APP：app_daemon.ctrl 是个 FIFO，没人读时写入会永久阻塞，
                    # 所以套一层 timeout。拉不起来也不算失败，后面校验阶段会兜底重启。
                    $r = & $adb -t $tid shell "rm -rf /tmp/app_new && unzip -o /tmp/app_upgrade.zip -d /tmp/app_new >/dev/null && test -f /tmp/app_new/user_app && chmod +x /tmp/app_new/user_app && rm -rf /mnt/app && mv /tmp/app_new /mnt/app && sync && echo INSTALL-OK; timeout 5 sh -c 'echo start > /tmp/app_daemon.ctrl' >/dev/null 2>&1" 2>&1
                    [pscustomobject]@{ Ok = (($r -join '') -match 'INSTALL-OK') }
                } -ArgumentList $AdbExe, $AppZipPath, $t
                Set-Phase $st 'InstallApp'
            } else {
                Set-Phase $st 'Done'
                $totalOk++
            }
        } elseif ($st.Start -and ((Get-Date) - $st.Start).TotalSeconds -gt 90) {
            Set-Phase $st 'Failed' '烧完后系统没能启动'
            $totalFail++
        }
    }

    # ---------- 装 APP 收尾 → 重启 ----------
    foreach ($k in @($script:Port.Keys)) {
        $st = $script:Port[$k]
        if ($st.Phase -ne 'InstallApp' -or -not $st.Job) { continue }
        if ($st.Job.State -eq 'Running') { continue }
        $r = Receive-Job $st.Job -ErrorAction SilentlyContinue
        Remove-Job $st.Job -Force -ErrorAction SilentlyContinue
        $st.Job = $null
        if ($r -and $r.Ok) {
            # 装完直接校验，不重启——整机重启要 12 秒，是这条流水线上最贵的一步。
            # APP 已经由 app_daemon 的控制管道拉起（和 U 盘升级路径一致）。
            # 万一没拉起来，校验阶段会自动兜底重启一次。
            Set-Phase $st 'Verify'
        } else {
            Set-Phase $st 'Failed' "应用安装失败，检查 $APP_NAME 内是否有 user_app"
            $totalFail++
        }
    }

    # ---------- 重启后按 chipid 找回自己那块 ----------
    foreach ($k in @($script:Port.Keys)) {
        $st = $script:Port[$k]
        if ($st.Phase -ne 'Rebooting') { continue }
        $claimed = @(Get-ClaimedTids)
        foreach ($t in $tids) {
            if ($claimed -contains $t) { continue }
            if ($null -ne $st.OldTid -and $t -eq $st.OldTid) { continue }   # 还是重启前那条连接
            if ((Get-ChipId $t) -eq $st.ChipId) { $st.Tid = $t; break }
        }
        if ($st.Tid) { Set-Phase $st 'Verify' }
        elseif ($st.Start -and ((Get-Date) - $st.Start).TotalSeconds -gt 90) {
            Set-Phase $st 'Failed' '装完应用后没能启动'
            $totalFail++
        }
    }

    # ---------- 校验 ----------
    foreach ($k in @($script:Port.Keys)) {
        $st = $script:Port[$k]
        if ($st.Phase -ne 'Verify') { continue }
        $el = if ($st.Start) { ((Get-Date) - $st.Start).TotalSeconds } else { 0 }
        if ($el -lt 1) { continue }
        $m  = (& $AdbExe -t $st.Tid shell 'md5sum /mnt/app/user_app 2>/dev/null' 2>$null) -join ''
        $pr = (& $AdbExe -t $st.Tid shell 'ps | grep -v grep | grep -c user_app' 2>$null) -join ''
        if ($m -match $APP_MD5 -and $pr -match '[1-9]') {
            Set-Phase $st 'Done'
            $totalOk++
        } elseif ($el -gt 15 -and -not $st.Rebooted) {
            # 管道没能把 APP 拉起来，兜底走一次真实重启
            $st.Rebooted = $true
            $st.OldTid = $st.Tid
            & $AdbExe -t $st.Tid reboot 2>&1 | Out-Null
            $st.Tid = $null
            Set-Phase $st 'Rebooting'
        } elseif ($el -gt 60) {
            Set-Phase $st 'Failed' '应用装上了但没运行起来'
            $totalFail++
        }
    }

    # ---------- 板子拔走 → 该口回到空闲，可以接下一块 ----------
    # 只复位"完成"的口。失败的保留在屏幕上，直到该口插入新板子——
    # 否则工人拔下坏板的一瞬间，失败原因就跟着消失了，只剩一个计数器。
    foreach ($k in @($script:Port.Keys)) {
        $st = $script:Port[$k]
        if ($st.Phase -ne 'Done') { continue }
        $stillFel = $felKeys -contains $k
        $stillAdb = $false
        if ($st.ChipId) {
            foreach ($t in $tids) { if ((Get-ChipId $t) -eq $st.ChipId) { $stillAdb = $true; break } }
        } elseif ($st.Tid -and ($tids -contains $st.Tid)) { $stillAdb = $true }
        if (-not $stillFel -and -not $stillAdb) {
            $script:Port[$k] = @{ Phase='Idle'; Job=$null; ChipId=$null; Tid=$null; OldTid=$null
                                  Start=$null; Err=''; Snap=@(); Retry=0; FelSeen=$null; Rebooted=$false }
        }
    }

    # ---------- 已有系统的板子（adb 状态）→ 送进烧录模式 ----------
    # 它们的物理口要等转成 FEL 后才知道，所以这里不做定位，转过去就行。
    #
    # 早先这里是"只要有口在等启动/等重启就一律不转"，结果新插的板子最多要干等
    # 30 秒才有反应。其实"重启中"是按 chipid 精确匹配的，根本不会认错；
    # 真正要避开的只有一种：某个口正在等启动，而这条连接是它烧完之后才冒出来的
    # ——那多半就是它自己的板子，留给认领逻辑，别去转。
    $waitStarts = @($script:Port.Keys |
        Where-Object { $script:Port[$_].Phase -eq 'WaitBoot' -and $script:Port[$_].Start } |
        ForEach-Object { $script:Port[$_].Start })
    if ($tids.Count -gt 0) {
        $claimed = @(Get-ClaimedTids)
        # 只把"已完成"的板子算作不用再动。失败的要允许重插重刷，
        # 否则那块板的 chipid 会被永久拉黑，插到哪个口都不再处理。
        $ownedChips = @($script:Port.Keys |
            Where-Object { $script:Port[$_].Phase -eq 'Done' } |
            ForEach-Object { $script:Port[$_].ChipId } | Where-Object { $_ })
        foreach ($t in $tids) {
            if ($claimed -contains $t) { continue }
            $seen = if ($script:TidSeen.ContainsKey($t)) { $script:TidSeen[$t] } else { Get-Date }
            # 可能是某个口正在等的那块，留着别动
            $maybeClaim = $false
            foreach ($ws in $waitStarts) { if ($seen -gt $ws) { $maybeClaim = $true; break } }
            if ($maybeClaim) { continue }
            if (((Get-Date) - $seen).TotalSeconds -lt 3) { continue }   # 刚冒出来，等它稳一下
            $c = Get-ChipId $t
            if ($c -and ($ownedChips -contains $c)) { continue }        # 已经烧好还没拔的，别动它
            # 送过 efex 的 30 秒内不再送：万一某块板进不去 FEL（固件老、没有 RTC 标志），
            # 不加这道闸它会被每轮反复重启，永远卡在那儿。
            if ($c -and $script:Converted.ContainsKey($c) -and
                ((Get-Date) - $script:Converted[$c]).TotalSeconds -lt 30) { continue }
            if ($c) { $script:Converted[$c] = Get-Date }
            & $AdbExe -t $t shell "echo efex > $RtcFlagPath; sync" 2>&1 | Out-Null
            & $AdbExe -t $t reboot 2>&1 | Out-Null
        }
    }

    # ---------- 刷新界面 ----------
    Sync-Display
    $busy = @($script:Port.Keys | Where-Object { $script:Port[$_].Phase -notin @('Idle','Done','Failed') }).Count
    $nfail = @($script:Port.Keys | Where-Object { $script:Port[$_].Phase -eq 'Failed' }).Count
    $status = if ($busy -gt 0)  { "正在处理 $busy 台，请勿断开设备..." }
              elseif ($nfail -gt 0) { "有 $nfail 个工位失败（原因见该行右侧），拔插后重试，完整日志见 logs" }
              else { '等待插入设备（插上即自动开始，拔下换新的）' }
    $color = if ($busy -gt 0) { 'Yellow' } elseif ($nfail -gt 0) { 'Red' } else { 'Green' }
    Write-Foot "累计   成功 $totalOk    失败 $totalFail" $status $color

    Start-Sleep -Milliseconds 400
}

# 退出时把 job 和它们起的子进程都收干净。
# Remove-Job 只结束 job 的 PowerShell 宿主，openixcli 子进程未必跟着死，
# 留下来会占着 USB 设备，导致下次运行报 Access denied。
foreach ($k in @($script:Port.Keys)) {
    if ($script:Port[$k].Job) {
        Stop-Job $script:Port[$k].Job -ErrorAction SilentlyContinue
        Remove-Job $script:Port[$k].Job -Force -ErrorAction SilentlyContinue
    }
}
foreach ($pr in @(Get-Process openixcli -ErrorAction SilentlyContinue)) {
    try { $pr.Kill() } catch {}
}
[void](Set-Cursor 0 ($script:HeadRows + $script:Slots.Count + 4))
Write-Host ''
Write-Host "已退出。累计 成功 $totalOk   失败 $totalFail"
