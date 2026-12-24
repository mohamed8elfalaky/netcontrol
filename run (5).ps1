# NetControl Phase 1 launcher for Windows.
#
# One command:
#   powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://mohamed8elfalaky.github.io/netcontrol/run.ps1 | iex"
#
# It downloads the tool, makes sure Python is available, runs the read-only
# scan and shows where the report was written. Nothing is changed on the
# router and nothing is installed without a keypress.

$ErrorActionPreference = 'Stop'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$base = 'https://mohamed8elfalaky.github.io/netcontrol'
$root = Join-Path $env:LOCALAPPDATA 'NetControl'
$zipPath = Join-Path $env:TEMP 'netcontrol-phase1.zip'

function Write-Step($text) { Write-Host $text -ForegroundColor Cyan }
function Write-Warn($text) { Write-Host $text -ForegroundColor Yellow }

Write-Host ''
Write-Host '  NetControl - Phase 1  (read-only router check)' -ForegroundColor White
Write-Host '  ---------------------------------------------' -ForegroundColor DarkGray
Write-Host '  فحص الراوتر: قراءة فقط، مفيش أي تغيير في الإعدادات.' -ForegroundColor Gray
Write-Host ''

# ---------------------------------------------------------------- download --
Write-Step '[1/3] تنزيل الأداة ...'
$downloaded = $false
foreach ($url in @("$base/netcontrol.zip", 'https://raw.githubusercontent.com/mohamed8elfalaky/netcontrol/main/netcontrol.zip')) {
    try {
        Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
        $downloaded = $true
        break
    } catch {
        Write-Warn "  تعذر التنزيل من $url"
    }
}
if (-not $downloaded) {
    Write-Warn 'مش قادر أنزّل الأداة. اتأكد من الإنترنت وجرب تاني.'
    return
}

if (Test-Path $root) { Remove-Item $root -Recurse -Force }
New-Item -ItemType Directory -Path $root -Force | Out-Null
Expand-Archive -Path $zipPath -DestinationPath $root -Force
Write-Host "      تم في: $root" -ForegroundColor DarkGray

# ------------------------------------------------------------------ python --
Write-Step '[2/3] التأكد من بايثون ...'

function Find-Python {
    $candidates = @()
    $py = Get-Command py -ErrorAction SilentlyContinue
    if ($py) { $candidates += @{ Exe = $py.Source; Prefix = @('-3') } }
    $python = Get-Command python -ErrorAction SilentlyContinue
    if ($python) { $candidates += @{ Exe = $python.Source; Prefix = @() } }
    $python3 = Get-Command python3 -ErrorAction SilentlyContinue
    if ($python3) { $candidates += @{ Exe = $python3.Source; Prefix = @() } }
    $localPython = Join-Path $env:LOCALAPPDATA 'Programs\Python'
    if (Test-Path $localPython) {
        Get-ChildItem -Path $localPython -Filter 'python.exe' -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object { $candidates += @{ Exe = $_.FullName; Prefix = @() } }
    }
    foreach ($candidate in $candidates) {
        try {
            $probeArgs = @()
            $probeArgs += $candidate.Prefix
            $probeArgs += @('-c', 'import sys;print("%d.%d" % sys.version_info[:2])')
            $version = & $candidate.Exe $probeArgs 2>$null
            if ($version -match '^3\.(\d+)$' -and [int]$Matches[1] -ge 8) {
                return $candidate
            }
        } catch { }
    }
    return $null
}

$pythonInfo = Find-Python
if (-not $pythonInfo) {
    Write-Warn 'بايثون مش موجود على الجهاز. تحب أركبه مجانًا من مايكروسوفت؟'
    Write-Warn 'اضغط Enter للموافقة، أو أي حاجة تانية للإلغاء.'
    $answer = Read-Host
    if ($answer -ne '') {
        Write-Warn 'تمام، من غير تثبيت. تقدر تركبه بنفسك بعدين وتشغل الأمر تاني.'
        return
    }
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        & $winget.Source install --id Python.Python.3.12 -e --silent --accept-package-agreements --accept-source-agreements
        $pythonInfo = Find-Python
    }
    if (-not $pythonInfo) {
        Write-Warn 'التثبيت التلقائي مش متاح على الجهاز ده.'
        Write-Warn 'نزّل بايثون مجانًا من مايكروسوفت ستور (Python 3.12) وشغل الأمر تاني.'
        return
    }
}

# --------------------------------------------------------------------- run --
Write-Step '[3/3] الفحص (حوالي 5 ثواني) ...'
Write-Host ''

$runArgs = @()
$runArgs += $pythonInfo.Prefix
$runArgs += @((Join-Path $root 'discover.py'))
Push-Location $root
try {
    & $pythonInfo.Exe $runArgs
} finally {
    Pop-Location
}

Write-Host ''
Write-Host 'الملف اللي فيه النتيجة موجود في المجلد ده:' -ForegroundColor Cyan
Write-Host "  $root" -ForegroundColor White
Write-Host 'ابعتلي ملف الـ JSON اللي اسمه netcontrol-report-...' -ForegroundColor Cyan
try { Invoke-Item $root } catch { }
