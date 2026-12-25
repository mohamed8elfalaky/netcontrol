# NetControl Phase 1 launcher for Windows.
#
# One command:
#   powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://mohamed8elfalaky.github.io/netcontrol/run.ps1 | iex"
#
# It downloads the tool, finds a working Python interpreter, runs the read-only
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
function Write-Note($text) { Write-Host $text -ForegroundColor DarkGray }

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
$scriptPath = Join-Path $root 'discover.py'
Write-Note "      تم في: $root"

# ------------------------------------------------------------------ python --
Write-Step '[2/3] البحث عن بايثون ...'

function Get-PythonCandidates {
    # Every interpreter worth trying, most specific first. A candidate is only
    # used after its version probe actually answers.
    $list = @()
    foreach ($name in @('py', 'python', 'python3')) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($command -and $command.Source) {
            $prefix = @()
            if ($name -eq 'py') { $prefix = @('-3') }
            $list += [pscustomobject]@{ Exe = $command.Source; Prefix = $prefix; Label = $name }
        }
    }
    if ($env:CONDA_PREFIX) {
        $condaPython = Join-Path $env:CONDA_PREFIX 'python.exe'
        if (Test-Path $condaPython) {
            $list += [pscustomobject]@{ Exe = $condaPython; Prefix = @(); Label = 'conda' }
        }
    }
    $localPython = Join-Path $env:LOCALAPPDATA 'Programs\Python'
    if (Test-Path $localPython) {
        Get-ChildItem -Path $localPython -Filter 'python.exe' -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object { $list += [pscustomobject]@{ Exe = $_.FullName; Prefix = @(); Label = 'installed' } }
    }
    $seen = @{}
    $unique = @()
    foreach ($item in $list) {
        $key = $item.Exe.ToLower()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $unique += $item
        }
    }
    return $unique
}

function Test-PythonCandidate($candidate) {
    # The version is looked for anywhere in the output: conda prints a banner,
    # Windows prints warnings, and none of that means the interpreter is broken.
    if ($candidate.Exe -match '\\WindowsApps\\') {
        return [pscustomobject]@{ Ok = $false; Reason = 'Windows Store alias, not a real interpreter' }
    }
    $probeArgs = @()
    $probeArgs += $candidate.Prefix
    $probeArgs += @('-c', 'import sys; print("PYVER=%d.%d" % sys.version_info[:2])')
    $output = ''
    try {
        $output = (& $candidate.Exe $probeArgs 2>&1 | Out-String)
    } catch {
        return [pscustomobject]@{ Ok = $false; Reason = "did not run: $($_.Exception.Message)" }
    }
    $major = $null
    $minor = $null
    if ($output -match 'PYVER=(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
    } elseif ($output -match 'Python (\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
    } else {
        $snippet = ($output -replace '\s+', ' ').Trim()
        if ($snippet.Length -gt 90) { $snippet = $snippet.Substring(0, 90) + '...' }
        if ($snippet -eq '') { $snippet = '(no output)' }
        return [pscustomobject]@{ Ok = $false; Reason = "no version in output: $snippet" }
    }
    if ($major -eq 3 -and $minor -ge 8) {
        return [pscustomobject]@{ Ok = $true; Version = "3.$minor" }
    }
    return [pscustomobject]@{ Ok = $false; Reason = "Python $major.$minor is older than 3.8" }
}

$pythonInfo = $null
$candidates = Get-PythonCandidates
if (-not $candidates) {
    Write-Note '      مفيش py أو python أو python3 على PATH.'
} else {
    foreach ($candidate in $candidates) {
        $verdict = Test-PythonCandidate $candidate
        if ($verdict.Ok) {
            Write-Note "      باستخدام $($candidate.Exe)  (Python $($verdict.Version))"
            $pythonInfo = $candidate
            break
        }
        Write-Note "      مرفوض $($candidate.Exe): $($verdict.Reason)"
    }
}

# Last resort before installing anything: run the tool the way it works in his
# own shell. If this succeeds the job is done.
$ranDirectly = $false
if (-not $pythonInfo) {
    Write-Note '      بجرب python discover.py مباشرة ...'
    Push-Location $root
    try {
        & python $scriptPath
        if ($LASTEXITCODE -eq 0) {
            $ranDirectly = $true
        } else {
            Write-Note "      python discover.py خرج بكود $LASTEXITCODE"
        }
    } catch {
        Write-Note "      فشل: $($_.Exception.Message)"
    } finally {
        Pop-Location
    }
}

if (-not $pythonInfo -and -not $ranDirectly) {
    Write-Warn 'بايثون مش موجود أو مش شغال على الجهاز. تحب أركبه مجانًا من مايكروسوفت؟'
    Write-Warn 'اضغط Enter للموافقة، أو أي حاجة تانية للإلغاء.'
    $answer = Read-Host
    if ($answer -ne '') {
        Write-Warn 'تمام، من غير تثبيت. تقدر تركبه بنفسك بعدين وتشغل الأمر تاني.'
        return
    }
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        & $winget.Source install --id Python.Python.3.12 -e --silent --accept-package-agreements --accept-source-agreements
        $candidates = Get-PythonCandidates
        foreach ($candidate in $candidates) {
            $verdict = Test-PythonCandidate $candidate
            if ($verdict.Ok) {
                Write-Note "      باستخدام $($candidate.Exe)  (Python $($verdict.Version))"
                $pythonInfo = $candidate
                break
            }
        }
    }
    if (-not $pythonInfo) {
        Write-Warn 'التثبيت التلقائي مش متاح على الجهاز ده.'
        Write-Warn 'نزّل بايثون مجانًا من مايكروسوفت ستور (Python 3.12) وشغل الأمر تاني.'
        return
    }
}

# --------------------------------------------------------------------- run --
if (-not $ranDirectly) {
    Write-Step '[3/3] الفحص (حوالي 5 ثواني) ...'
    Write-Host ''
    $runArgs = @()
    $runArgs += $pythonInfo.Prefix
    $runArgs += @($scriptPath)
    Push-Location $root
    try {
        & $pythonInfo.Exe $runArgs
    } finally {
        Pop-Location
    }
}

Write-Host ''
Write-Host 'الملف اللي فيه النتيجة موجود في المجلد ده:' -ForegroundColor Cyan
Write-Host "  $root" -ForegroundColor White
Write-Host 'ابعتلي ملف الـ JSON اللي اسمه netcontrol-report-...' -ForegroundColor Cyan
try { Invoke-Item $root } catch { }
