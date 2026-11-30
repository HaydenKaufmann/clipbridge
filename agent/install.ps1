# Installs the ClipBridge agent on Windows, and starts it now and at login.
#
#   irm https://github.com/HaydenKaufmann/clipbridge/releases/latest/download/install.ps1 | iex
#
# Each release carries this script, so it always matches the binaries next to it.
# Downloads the latest release, checks it against the release's SHA256SUMS,
# puts it in %LOCALAPPDATA%\ClipBridge and runs `clipbridge-agent install`.
# No administrator rights needed. Run it again to update.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$repo = 'HaydenKaufmann/clipbridge'
$base = "https://github.com/$repo/releases/latest/download"
$asset = 'clipbridge-agent-windows-x86_64.exe'
$dir = Join-Path $env:LOCALAPPDATA 'ClipBridge'
$exe = Join-Path $dir 'clipbridge-agent.exe'

if (-not [Environment]::Is64BitOperatingSystem) { throw 'clipbridge: the agent needs 64-bit Windows' }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("clipbridge-" + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    Write-Host 'clipbridge: downloading the agent for Windows...'
    foreach ($name in @($asset, 'SHA256SUMS')) {
        try {
            Invoke-WebRequest -UseBasicParsing -Uri "$base/$name" -OutFile (Join-Path $tmp $name)
        } catch {
            $status = $_.Exception.Response.StatusCode.value__
            if ($status -eq 404) { throw "clipbridge: there's no agent release for Windows yet. See https://github.com/$repo/releases" }
            throw "clipbridge: downloading $name failed: $($_.Exception.Message)"
        }
    }

    $expected = Get-Content (Join-Path $tmp 'SHA256SUMS') |
        ForEach-Object { $f = $_ -split '\s+'; if ($f[1] -eq $asset -or $f[1] -eq "*$asset") { $f[0] } } |
        Select-Object -First 1
    $actual = (Get-FileHash -Algorithm SHA256 (Join-Path $tmp $asset)).Hash.ToLower()
    if (-not $expected -or $expected.ToLower() -ne $actual) { throw 'clipbridge: checksum mismatch; not installing' }

    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    # Stop the running copy first, so the file can be replaced and the new one takes over.
    if (Test-Path $exe) {
        & $exe uninstall | Out-Null
        Start-Sleep -Seconds 1
    }
    Copy-Item -Force (Join-Path $tmp $asset) $exe

    & $exe install | Out-Host
    Write-Host "clipbridge: installed $(& $exe version | Out-String)".Trim()
} finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
