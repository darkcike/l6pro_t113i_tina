# T113 产线电脑环境体检
# 本文件必须只用 PowerShell 2.0 语法——Win7 自带的就是 2.0，
# 用了新语法会和主脚本一样当场报语法错，那就白查了。

$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Definition   # PS2 里没有 $PSScriptRoot

function Line($name, $value, $ok) {
    $mark = '  ? '
    $col  = 'Gray'
    if ($ok -eq 1) { $mark = ' OK '; $col = 'Green' }
    if ($ok -eq 0) { $mark = 'BAD '; $col = 'Red' }
    Write-Host ("  [" + $mark + "] " + $name.PadRight(22) + $value) -ForegroundColor $col
}

Write-Host ''
Write-Host '============================================================'
Write-Host '  T113 产线电脑环境体检'
Write-Host '============================================================'
Write-Host ''

# ---------- 1. 操作系统 ----------
$os = Get-WmiObject Win32_OperatingSystem
$caption = $os.Caption
$ver     = $os.Version
$sp      = $os.ServicePackMajorVersion
$arch    = $os.OSArchitecture
Write-Host '--- 操作系统 ---'
Line '系统版本' ($caption + '  (' + $ver + ')') 2
Line 'Service Pack' ("SP" + $sp) 2

# 64 位是硬要求：openixcli.exe 和 libusb 都是 x86-64
$is64 = 0
if ($arch -match '64') { $is64 = 1 }
if ($arch -eq $null -or $arch -eq '') {
    # 老系统上 OSArchitecture 可能为空，退回环境变量判断
    if ($env:PROCESSOR_ARCHITECTURE -match '64' -or (Test-Path 'C:\Program Files (x86)')) { $is64 = 1 }
    $arch = $env:PROCESSOR_ARCHITECTURE
}
Line '系统位数' $arch $is64
if ($is64 -ne 1) {
    Write-Host '         ↑ 烧录程序是 64 位的，32 位系统上无法运行' -ForegroundColor Red
}

# ---------- 2. PowerShell ----------
Write-Host ''
Write-Host '--- PowerShell ---'
$psv = '1.0'
if ($PSVersionTable -ne $null) { $psv = $PSVersionTable.PSVersion.ToString() }
$psMajor = 1
if ($PSVersionTable -ne $null) { $psMajor = $PSVersionTable.PSVersion.Major }
$psOk = 0
if ($psMajor -ge 5) { $psOk = 1 }
Line 'PowerShell 版本' $psv $psOk
if ($psOk -ne 1) {
    Write-Host '         ↑ 主脚本需要 5.1。Win7 SP1 可安装 WMF 5.1（微软免费提供）' -ForegroundColor Yellow
}

$ep = 'unknown'
try { $ep = (Get-ExecutionPolicy).ToString() } catch { }
Line '执行策略' $ep 2
Write-Host '         （启动器带 -ExecutionPolicy Bypass，这项不影响）' -ForegroundColor DarkGray

# ---------- 3. .NET ----------
Write-Host ''
Write-Host '--- .NET Framework ---'
$rel = 0
$k = 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full'
if (Test-Path $k) {
    $p = Get-ItemProperty $k
    if ($p.Release -ne $null) { $rel = $p.Release }
}
$netName = '未安装 4.x'
if ($rel -ge 528040) { $netName = '4.8 或更新' }
elseif ($rel -ge 461808) { $netName = '4.7.2' }
elseif ($rel -ge 460798) { $netName = '4.7' }
elseif ($rel -ge 393295) { $netName = '4.6' }
elseif ($rel -ge 379893) { $netName = '4.5.2' }
elseif ($rel -ge 378675) { $netName = '4.5.1' }
elseif ($rel -ge 378389) { $netName = '4.5' }
elseif ($rel -gt 0)      { $netName = '4.0（低于 4.5）' }
$netOk = 0
if ($rel -ge 378389) { $netOk = 1 }
Line '.NET 版本' ($netName + '  Release=' + $rel) $netOk
if ($netOk -ne 1) {
    Write-Host '         ↑ 读取应用程序包需要 .NET 4.5+' -ForegroundColor Yellow
}

# ---------- 4. 关键命令是否存在 ----------
Write-Host ''
Write-Host '--- 脚本依赖的命令 ---'
$cmds = @('Get-PnpDevice', 'Get-PnpDeviceProperty', 'Get-FileHash', 'Get-CimInstance', 'Start-Job')
$commandsOk = 1
foreach ($c in $cmds) {
    $has = 0
    if (Get-Command $c -ErrorAction SilentlyContinue) { $has = 1 }
    if (-not $has) { $commandsOk = 0 }
    Line $c $(if ($has -eq 1) { '有' } else { '没有' }) $has
}
Write-Host '         Get-PnpDevice 是 Windows 8 才有的，Win7 上装 WMF 也不会有' -ForegroundColor DarkGray

# ---------- 5. WMI 能不能替代（Win7 上的退路） ----------
Write-Host ''
Write-Host '--- WMI 设备枚举（Win7 上的替代方案） ---'
$wmiOk = 0
$n = 0
try {
    $all = @(Get-WmiObject Win32_PnPEntity -ErrorAction SilentlyContinue)
    $n = $all.Count
    if ($n -gt 0) { $wmiOk = 1 }
} catch { }
Line 'Win32_PnPEntity' ($n.ToString() + ' 个设备') $wmiOk
$t113 = @($all | Where-Object { $_.DeviceID -like '*VID_1F3A*' -or $_.DeviceID -like '*VID_18D1*' })
Line '  其中 T113 相关' ($t113.Count.ToString() + ' 个') 2
foreach ($d in $t113) {
    Write-Host ('         ' + $d.DeviceID) -ForegroundColor DarkGray
}

# ---------- 6. 工具能不能跑 ----------
Write-Host ''
Write-Host '--- 工具实测 ---'
$tools = Join-Path $dir 'tools'
if (-not (Test-Path $tools)) { $tools = $dir }
$repoTools = Join-Path $dir '..\..\flash_tools\tools'
if (-not (Test-Path (Join-Path $tools 'openixcli.exe')) -and (Test-Path $repoTools)) {
    $tools = $repoTools
}
$oxOk = 0
$adbOk = 0

$ox = Join-Path $tools 'openixcli.exe'
if (Test-Path $ox) {
    $out = ''
    try { $out = (& $ox --version 2>&1 | Out-String).Trim() } catch { $out = '启动失败: ' + $_.Exception.Message }
    $ok = 0
    if ($out -match '[0-9]+\.[0-9]+') { $ok = 1 }
    $oxOk = $ok
    Line 'openixcli' $out $ok
} else {
    Line 'openixcli' '未找到（把本脚本放到工具包里再跑）' 2
}

$adb = Join-Path $tools 'adb.exe'
if (Test-Path $adb) {
    $out = ''
    try { $out = ((& $adb version 2>&1 | Out-String) -split "`n")[0].Trim() } catch { $out = '启动失败: ' + $_.Exception.Message }
    $ok = 0
    if ($out -match 'Android Debug Bridge') { $ok = 1 }
    $adbOk = $ok
    Line 'adb' $out $ok
} else {
    Line 'adb' '未找到' 2
}

# ---------- 结论 ----------
Write-Host ''
Write-Host '============================================================'
if ($is64 -ne 1) {
    Write-Host '  结论：32 位系统，本方案无法使用' -ForegroundColor Red
    Write-Host '        烧录程序是 64 位的，需要重新编译 32 位版本才行。'
} elseif ($psOk -and $netOk -and $commandsOk -and $oxOk -and $adbOk) {
    Write-Host '  结论：工具和依赖检查通过，设备连接和刷写需另行验证' -ForegroundColor Green
} else {
    Write-Host '  结论：检查未通过，请核对上面的依赖项及工具路径' -ForegroundColor Yellow
}
Write-Host '============================================================'
Write-Host ''
Write-Host '把上面全部内容截图或复制回来即可。'
Write-Host ''
