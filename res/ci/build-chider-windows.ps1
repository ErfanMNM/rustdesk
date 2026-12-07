[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$PrivacyHelper
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Set-Location -LiteralPath $repo
$dist = Join-Path $repo 'dist/chider'
New-Item -ItemType Directory -Path $dist -Force | Out-Null
Start-Transcript -LiteralPath (Join-Path $dist 'build.log') -Force

function Invoke-Native {
    param([string]$Program, [string[]]$Arguments)
    & $Program @Arguments | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) {
        throw "$Program exited with $LASTEXITCODE"
    }
}

function Get-VerifiedArchive {
    param([string]$Url, [string]$Name, [string]$Sha256)
    $archive = Join-Path $env:RUNNER_TEMP $Name
    Invoke-WebRequest -Uri $Url -OutFile $archive
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Sha256) {
        throw "$Name SHA-256 mismatch"
    }
    return $archive
}

try {
    foreach ($bridge in 'src/bridge_generated.rs', 'src/bridge_generated.io.rs', 'flutter/lib/generated_bridge.dart', 'flutter/lib/generated_bridge.freezed.dart') {
        if (-not (Test-Path -LiteralPath $bridge)) { throw "Missing CI-generated bridge: $bridge" }
    }
    if (-not (Test-Path -LiteralPath $PrivacyHelper)) { throw 'Missing built privacy helper' }
    Invoke-Native -Program python -Arguments @('./build.py', '--portable', '--flutter', '--skip-portable-pack', '--hwcodec', '--vram')

    $bundle = Join-Path $repo 'flutter/build/windows/x64/runner/Release'
    $stage = Join-Path $repo 'rustdesk'
    if (Test-Path -LiteralPath $stage) { throw 'Staging folder already exists; use a clean CI checkout' }
    Copy-Item -LiteralPath $bundle -Destination $stage -Recurse
    Copy-Item -LiteralPath $PrivacyHelper -Destination (Join-Path $stage 'WindowInjection.dll')

    $usb = Get-VerifiedArchive 'https://github.com/rustdesk-org/rdev/releases/download/usbmmidd_v2/usbmmidd_v2.zip' 'usbmmidd_v2.zip' '629b51e9944762bae73948171c65d09a79595cf4c771a82ebc003fbba5b24f51'
    Expand-Archive -LiteralPath $usb -DestinationPath $stage
    Remove-Item -LiteralPath (Join-Path $stage 'usbmmidd_v2/Win32') -Recurse -Force
    foreach ($file in 'deviceinstaller64.exe', 'deviceinstaller.exe', 'usbmmidd.bat') {
        Remove-Item -LiteralPath (Join-Path $stage "usbmmidd_v2/$file") -Force
    }

    $printer = Get-VerifiedArchive 'https://github.com/rustdesk/hbb_common/releases/download/driver/rustdesk_printer_driver_v4-1.4.zip' 'rustdesk_printer_driver_v4-1.4.zip' 'c4cf4d3b48c4d9079b243edc43bb1db03b076282bc259c9f49883e9db20fa8b5'
    $adapter = Get-VerifiedArchive 'https://github.com/rustdesk/hbb_common/releases/download/driver/printer_driver_adapter.zip' 'printer_driver_adapter.zip' 'e90e5d52c8807b4c6293c78a52479338715e0bf396b1b34802777b8c452e6781'
    $drivers = Join-Path $stage 'drivers'
    New-Item -ItemType Directory -Path $drivers | Out-Null
    Expand-Archive -LiteralPath $printer -DestinationPath $drivers
    Rename-Item -LiteralPath (Join-Path $drivers 'rustdesk_printer_driver_v4-1.4') -NewName 'RustDeskPrinterDriver'
    Expand-Archive -LiteralPath $adapter -DestinationPath $stage

    $version = (Invoke-Native -Program (Join-Path $stage 'rustdesk.exe') -Arguments @('--version') | Out-String).Trim()
    $expectedVersion = [regex]::Match((Get-Content -LiteralPath 'Cargo.toml' -Raw), '(?m)^version\s*=\s*"([^"]+)"').Groups[1].Value
    if ($version -cne $expectedVersion) { throw "Payload version '$version' differs from '$expectedVersion'" }
    Rename-Item -LiteralPath (Join-Path $stage 'rustdesk.exe') -NewName 'ChiDer.exe'
    $payloadExe = Join-Path $stage 'ChiDer.exe'

    $runnerResources = @(Get-ChildItem -LiteralPath 'flutter/build/windows/x64' -Filter Runner.res -Recurse)
    if ($runnerResources.Count -gt 0) {
        Copy-Item -LiteralPath $runnerResources[0].FullName -Destination 'libs/portable/Runner.res'
    }
    # Keep the same DPI manifest adjustment as upstream's self-extracted executable.
    $manifest = (Get-Content -LiteralPath 'res/manifest.xml') | Where-Object { $_ -notmatch 'dpiAware' }
    [IO.File]::WriteAllLines((Join-Path $repo 'res/manifest.xml'), $manifest, [Text.UTF8Encoding]::new($false))
    Invoke-Native -Program python -Arguments @('-m', 'pip', 'install', '-r', 'libs/portable/requirements.txt')
    Invoke-Native -Program python -Arguments @('libs/portable/generate.py', '-f', $stage, '-o', 'libs/portable', '-e', $payloadExe)
    Copy-Item -LiteralPath 'target/release/rustdesk-portable-packer.exe' -Destination (Join-Path $dist 'ChiDer.exe')

    $exe = Get-Item -LiteralPath (Join-Path $dist 'ChiDer.exe')
    if ($exe.Length -lt 1MB) { throw 'Portable EXE is unexpectedly small' }
    if ($exe.VersionInfo.ProductName -cne 'ChiDer') { throw 'Portable EXE ProductName must be ChiDer' }
    if ($exe.VersionInfo.FileDescription -notmatch 'ChiDer') { throw 'Portable EXE FileDescription must contain ChiDer' }
    $hash = (Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  ChiDer.exe" | Set-Content -LiteralPath (Join-Path $dist 'SHA256SUMS.txt') -Encoding ascii
    $head = (Invoke-Native -Program git -Arguments @('rev-parse', 'HEAD') | Out-String).Trim()
    [ordered]@{
        source_commit = $head
        github_run_id = $env:GITHUB_RUN_ID
        github_run_attempt = $env:GITHUB_RUN_ATTEMPT
        version = $version
        architecture = 'x86_64-pc-windows-msvc'
        filename = 'ChiDer.exe'
        payload_executable = 'ChiDer.exe'
        extraction_directory = '%LOCALAPPDATA%\chider'
        bytes = $exe.Length
        sha256 = $hash
        product_name = $exe.VersionInfo.ProductName
        file_description = $exe.VersionInfo.FileDescription
        rust = (Invoke-Native -Program rustc -Arguments @('--version') | Out-String).Trim()
        flutter = (Invoke-Native -Program flutter -Arguments @('--version') | Out-String).Trim()
        signed = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dist 'build-manifest.json') -Encoding utf8
    Write-Host "Portable artifact: $($exe.FullName) ($($exe.Length) bytes) SHA256 $hash"
} finally {
    Stop-Transcript
}
