#Requires -Version 7
[CmdletBinding()]
param([Parameter(Mandatory)][string] $Archive)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$archivePath = (Resolve-Path -LiteralPath $Archive).Path
$digest = (Get-Content -LiteralPath "$archivePath.sha256" -Raw).Split(' ')[0]
if ((Get-FileHash -LiteralPath $archivePath).Hash -ne $digest) { throw 'Release checksum mismatch.' }
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$scratch = (New-Item -ItemType Directory -Path (Join-Path $tempRoot ('bitscoop-test-' + [guid]::NewGuid()))).FullName
$environmentBackup = @{}
$environmentOverrides = @{
    BITSCOOP = "$scratch\data"
    BITSCOOP_GLOBAL = "$scratch\global"
    XDG_CONFIG_HOME = "$scratch\config"
    UV_CACHE_DIR = "$scratch\uv-cache"
    UV_PYTHON_DOWNLOADS = 'never'
    UV_OFFLINE = '1'
}

function Test-Command {
    param([string[]]$Arguments, [int]$ExitCode = 0, [string]$OutputPattern)
    $result = & $exe @Arguments 2>&1
    if ($LASTEXITCODE -ne $ExitCode -or ($OutputPattern -and ($result -join "`n") -notmatch $OutputPattern)) {
        throw "bitscoop $($Arguments -join ' ') returned $LASTEXITCODE. Expected $ExitCode, pattern '$OutputPattern'. Output: $result"
    }
}

try {
    foreach ($key in $environmentOverrides.Keys) {
        $environmentBackup[$key] = [Environment]::GetEnvironmentVariable($key)
        [Environment]::SetEnvironmentVariable($key, $environmentOverrides[$key])
    }
    $source = Join-Path $scratch 'expanded'
    $dest = Join-Path $scratch 'installed release'
    Expand-Archive -LiteralPath $archivePath -DestinationPath $source
    $installer = Join-Path $source 'bin\install.ps1'
    $exe = Join-Path $dest 'bin\bitscoop.exe'
    $version = (Get-Content -LiteralPath (Join-Path $source 'VERSION') -Raw).Trim()
    foreach ($attempt in 1..2) {
        & powershell.exe -NoProfile -File $installer -Destination $dest -NoPath
        if ($LASTEXITCODE) { throw "Installation attempt $attempt failed." }
    }
    Test-Command -Arguments '--version' -OutputPattern "^BitScoop $([regex]::Escape($version))$"
    Test-Command -Arguments 'help' -OutputPattern 'Usage: bitscoop'
    Test-Command -Arguments 'bucket','list' -OutputPattern 'bitscoop'
    Test-Command -Arguments 'cat','bitscoop/mxc' -OutputPattern 'version'
    Test-Command -Arguments 'help','mxc' -OutputPattern 'bitscoop mxc'
    Test-Command -Arguments 'help','tsc' -OutputPattern 'bitscoop tsc'
    Test-Command -Arguments 'tsc','--version' -OutputPattern '^Version 7\.0\.2$'
    $psCompilerVersion = & powershell.exe -NoProfile -File (Join-Path $dest 'bin\bitscoop.ps1') tsc --version
    if ($LASTEXITCODE -or $psCompilerVersion -ne 'Version 7.0.2') { throw 'PowerShell tsc dispatch failed.' }
    Test-Command -Arguments 'uv','--version' -OutputPattern '^uv 0\.13\.9'
    Test-Command -Arguments 'uvx','--version' -OutputPattern '^uvx 0\.13\.9'
    Test-Command -Arguments 'uv','--bad-option-for-smoke-test' -ExitCode 2
    Test-Command -Arguments 'uvx','--bad-option-for-smoke-test' -ExitCode 2
    $project = (New-Item -ItemType Directory (Join-Path $scratch 'test project')).FullName
    Push-Location -LiteralPath $project
    try {
        $config = 'project config.json'
        '{"compilerOptions":{"strict":true,"target":"es2022","outDir":"out","noEmitOnError":true},"files":["typed source.ts"]}' | Set-Content $config
        'export const answer: Promise<number> = Promise.resolve(42);' | Set-Content 'typed source.ts'
        Test-Command -Arguments 'tsc','--project',$config
        $emitted = Get-Content -Raw -LiteralPath 'out\typed source.js'
        if ($emitted -notmatch 'Promise\.resolve\(42\)') { throw 'Compiled JavaScript is missing the source expression.' }
        'export const answer: number = "invalid";' | Set-Content 'typed source.ts'
        Test-Command -Arguments 'tsc','--project',$config,'--noEmit','--pretty','false' -ExitCode 1 -OutputPattern 'TS2322'
        $python = (Get-Command python.exe -CommandType Application | Select-Object -First 1).Source
        Test-Command -Arguments 'uv','init','--bare','--no-workspace','--python',$python
        Test-Command -Arguments 'uv','lock','--python',$python
        Test-Command -Arguments 'uv','sync','--frozen','--python',$python
        Test-Command -Arguments 'uv','run','--no-sync','python','-c','import sys; print(sys.argv[1])','two words' -OutputPattern '^two words$'
        Test-Command -Arguments 'uv','run','--no-sync','python','-c','import sys; sys.exit(19)' -ExitCode 19
        Test-Command -Arguments 'uv','pip','list','--format','json' -OutputPattern '^\[\]$'
    } finally { Pop-Location }
    Write-Output "BitScoop $version installed twice. Native TypeScript compilation, error reporting, and offline uv project operations passed."
} finally {
    foreach ($key in $environmentBackup.Keys) { [Environment]::SetEnvironmentVariable($key, $environmentBackup[$key]) }
    if ([IO.Path]::GetDirectoryName($scratch) -eq $tempRoot -and [IO.Path]::GetFileName($scratch) -match '^bitscoop-test-[a-f0-9-]{36}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
