# NetControl agent launcher (PowerShell).
#
# Started by NetControl-Agent-20261225-0330.bat. It downloads the agent, unpacks
# it, finds Python, runs the agent, and writes everything it did to
# netcontrol-launcher.log next to the .bat. It never exits silently: every
# failure prints a line, shows the end of the log, and waits for a keypress.

param(
    [string]$AgentArgs = '--serve --lan',
    [switch]$NoPause
)

$ErrorActionPreference = 'Continue'
$base = 'https://mohamed8elfalaky.github.io/netcontrol'
$build = '20261225-0330'
$zip = Join-Path $env:TEMP "netcontrol-agent-$build.zip"
$root = Join-Path $env:LOCALAPPDATA "NetControl\agent-$build"
$log = $env:NC_LOG
if (-not $log) { $log = Join-Path (Get-Location).Path 'netcontrol-launcher.log' }

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

function Write-Log {
    param([string]$Text)
    try { Add-Content -Path $log -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Text) -Encoding UTF8 } catch { }
    Write-Host $Text
}

function Stop-With-Message {
    param([string]$Message)
    Write-Host ''
    Write-Host $Message -ForegroundColor Yellow
    Write-Host ''
    Write-Host 'آخر السطور من السجل:' -ForegroundColor DarkGray
    try { Get-Content -Path $log -Tail 40 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray } } catch { }
    Write-Host ''
    Write-Host "ابعتلي الملف ده: $log" -ForegroundColor Cyan
    if (-not $NoPause) { Write-Host 'اضغط Enter للخروج'; [void](Read-Host) }
    exit 1
}

Write-Log "NetControl launcher build $build"
Write-Log "log: $log"
Write-Log "powershell: $($PSVersionTable.PSVersion)"
Write-Log "localappdata: $env:LOCALAPPDATA"

# ---------------------------------------------------------------- download --
Write-Log '[1/4] downloading the agent (about 10 seconds)'
$url = "$base/netcontrol-agent-$build.zip"
$attempt = 0
$ok = $false
while ($attempt -lt 3 -and -not $ok) {
    $attempt++
    if (Test-Path $zip) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
    Write-Log ("      attempt {0} of 3: {1}" -f $attempt, $url)
    try {
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -TimeoutSec 60
        if ((Test-Path $zip) -and ((Get-Item $zip).Length -gt 100000)) {
            Write-Log ("      downloaded {0:N0} bytes" -f (Get-Item $zip).Length)
            $ok = $true
        } else {
            Write-Log '      the file came back empty or too small'
        }
    } catch {
        Write-Log "      download failed: $($_.Exception.Message)"
    }
    if (-not $ok -and $attempt -lt 3) {
        Write-Log '      waiting 6 seconds, then trying again'
        Start-Sleep -Seconds 6
    }
}
if (-not $ok) {
    Stop-With-Message 'مش قادر أنزّل الأداة بعد 3 محاولات. اتأكد من الإنترنت وجرب تاني.'
}

# ----------------------------------------------------------------- unpack --
Write-Log '[2/4] unpacking'
try {
    if (Test-Path $root) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Expand-Archive -Path $zip -DestinationPath $root -Force
} catch {
    Write-Log "      unpack failed: $($_.Exception.Message)"
    Stop-With-Message 'الملف اتنزل بس مش عارف أفكّه. جرب تاني.'
}
if (-not (Test-Path (Join-Path $root 'netcontrol\agent.py'))) {
    Write-Log '      agent.py missing after unpack'
    Stop-With-Message 'الملف اتفك بس الوكيل مش موجود جواه.'
}
Write-Log "      unpacked to $root"

# ----------------------------------------------------------------- python --
Write-Log '[3/4] finding Python'
$python = $null
foreach ($candidate in @('py -3', 'python', 'python3')) {
    $parts = $candidate.Split(' ')
    $exe = $parts[0]
    $prefix = @()
    if ($parts.Length -gt 1) { $prefix = @($parts[1]) }
    $command = Get-Command $exe -ErrorAction SilentlyContinue
    if (-not $command) {
        Write-Log "      $exe not found"
        continue
    }
    $probeArgs = @()
    $probeArgs += $prefix
    $probeArgs += @('--version')
    $output = (& $command.Source $probeArgs 2>&1 | Out-String)
    if ($output -match 'Python (\d+)\.(\d+)') {
        Write-Log "      $($command.Source) $($prefix -join ' ') -> Python $($Matches[1]).$($Matches[2])"
        $python = @{ Exe = $command.Source; Prefix = $prefix }
        break
    }
    $snippet = ($output -replace '\s+', ' ').Trim()
    if ($snippet.Length -gt 120) { $snippet = $snippet.Substring(0, 120) }
    Write-Log "      $($command.Source) rejected: $snippet"
}
if (-not $python) {
    Stop-With-Message 'بايثون مش موجود أو مش شغال. نزّل Python مجانًا من مايكروسوفت ستور وشغل الملف تاني.'
}

# -------------------------------------------------------------------- run --
Write-Log '[4/4] starting the agent'
$arguments = @()
$arguments += $python.Prefix
$arguments += @('-m', 'netcontrol.agent')
$effectiveArgs = $AgentArgs
if ($env:NC_AGENT_ARGS) { $effectiveArgs = $env:NC_AGENT_ARGS }
$effectiveArgs = $effectiveArgs -replace '"', ''
$arguments += $effectiveArgs.Split(' ')
$arguments += @('--db', (Join-Path $root 'agent.db'))
Write-Log ("      command: {0} {1}" -f $python.Exe, ($arguments -join ' '))

Push-Location $root
try {
    & $python.Exe $arguments
    $code = $LASTEXITCODE
} catch {
    $code = 1
    Write-Log "      agent threw: $($_.Exception.Message)"
} finally {
    Pop-Location
}
Write-Log "      agent exit code: $code"

if ($code -ne 0) {
    Stop-With-Message 'الوكيل وقف بمشكلة. السجل تحت فيه التفاصيل.'
}

Write-Log 'the agent stopped normally'
Write-Host ''
Write-Host "السجل: $log" -ForegroundColor DarkGray
if (-not $NoPause) { Write-Host 'اضغط Enter للخروج'; [void](Read-Host) }
