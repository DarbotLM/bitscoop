#Requires -Version 5.1
[CmdletBinding()]
param(
    [string] $Destination = (Join-Path (
        [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    ) 'Programs\BitScoop\0.8.0'),
    [switch] $NoPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$expectedVersion = '0.8.0'
$sourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath
$stagingRoot = $null
$stagingCreated = $false

function Get-AbsolutePath {
    param([Parameter(Mandatory)][string] $Path)

    $providerPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $fullPath = [IO.Path]::GetFullPath($providerPath)
    $pathRoot = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Equals($pathRoot, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath
    }
    return $fullPath.TrimEnd('\')
}

function Test-PathWithin {
    param(
        [Parameter(Mandatory)][string] $Parent,
        [Parameter(Mandatory)][string] $Child
    )

    $prefix = $Parent.TrimEnd('\') + '\'
    return $Child.Equals($Parent.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or
        $Child.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-PortablePath {
    param(
        [Parameter(Mandatory)][string] $Root,
        [Parameter(Mandatory)][string] $Path
    )

    $relative = $Path.Substring($Root.Length).TrimStart('\')
    return $relative.Replace('\', '/')
}

function Get-PayloadInventory {
    param([Parameter(Mandatory)][string] $Root)

    $items = Get-ChildItem -LiteralPath $Root -Force -Recurse
    foreach ($item in $items) {
        $reparse = [IO.FileAttributes]::ReparsePoint
        if (($item.Attributes -band $reparse) -ne 0) {
            throw "The release cannot contain a reparse point: $($item.FullName)"
        }
    }

    return @($items | Sort-Object FullName | ForEach-Object {
        [PSCustomObject]@{
            Path   = Get-PortablePath -Root $Root -Path $_.FullName
            IsFile = -not $_.PSIsContainer
            Hash   = if ($_.PSIsContainer) { $null } else { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }
    })
}

function Test-X64Image {
    param([Parameter(Mandatory)][string] $Path)

    $stream = $null
    $reader = $null
    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        $reader = [IO.BinaryReader]::new($stream)
        if ($reader.ReadUInt16() -ne 0x5a4d) { return $false }
        $stream.Position = 0x3c
        $peOffset = $reader.ReadUInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { return $false }
        return $reader.ReadUInt16() -eq 0x8664
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
        elseif ($null -ne $stream) { $stream.Dispose() }
    }
}

function Assert-Release {
    param([Parameter(Mandatory)][string] $Root)

    $versionFile = Join-Path $Root 'VERSION'
    if (!(Test-Path -LiteralPath $versionFile -PathType Leaf)) {
        throw "Invalid BitScoop release: VERSION is missing."
    }
    $actualVersion = (Get-Content -LiteralPath $versionFile -Raw).Trim()
    if ($actualVersion -ne $expectedVersion) {
        throw "Invalid BitScoop release: expected VERSION $expectedVersion, found '$actualVersion'."
    }

    $required = @(
        'bin\bitscoop.exe',
        'bin\bitscoop.ps1',
        'supporting\uv\uv.exe',
        'supporting\uv\uvx.exe',
        'supporting\typescript\lib\tsc.exe',
        'supporting\typescript\lib\lib.d.ts',
        'supporting\typescript\LICENSE',
        'supporting\typescript\NOTICE.txt',
        'buckets.json',
        'schema.json'
    )
    foreach ($relative in $required) {
        $path = Join-Path $Root $relative
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Invalid BitScoop release: $relative is missing."
        }
    }

    foreach ($relative in @('bin\bitscoop.exe', 'supporting\uv\uv.exe', 'supporting\uv\uvx.exe', 'supporting\typescript\lib\tsc.exe')) {
        if (!(Test-X64Image -Path (Join-Path $Root $relative))) {
            throw "Invalid BitScoop release: $relative is not a Windows x64 executable."
        }
    }
}

function Add-BinToUserPath {
    param([Parameter(Mandatory)][string] $Bin)

    $oldPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($oldPath -split ';' | Where-Object { $_ })
    if ($entries -notcontains $Bin) {
        $newPath = @($entries + $Bin) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    }

    $processEntries = @($env:Path -split ';' | Where-Object { $_ })
    if ($processEntries -notcontains $Bin) {
        $env:Path = @($processEntries + $Bin) -join ';'
    }
}

try {
    if ([string]::IsNullOrWhiteSpace($Destination)) {
        throw 'Destination must not be empty.'
    }
    $destinationPath = Get-AbsolutePath $Destination
    if ((Test-PathWithin -Parent $sourceRoot -Child $destinationPath) -or
        (Test-PathWithin -Parent $destinationPath -Child $sourceRoot)) {
        throw 'Destination must not contain or be contained by the extracted release.'
    }

    Assert-Release -Root $sourceRoot
    $sourceInventory = @(Get-PayloadInventory -Root $sourceRoot)
    $destinationParent = [IO.Path]::GetDirectoryName($destinationPath)
    if ([string]::IsNullOrWhiteSpace($destinationParent)) {
        throw 'Destination must include a parent directory.'
    }
    $null = New-Item -ItemType Directory -Path $destinationParent -Force

    if (Test-Path -LiteralPath $destinationPath) {
        if (!(Test-Path -LiteralPath $destinationPath -PathType Container)) {
            throw "Refusing to overwrite existing file: $destinationPath"
        }

        try {
            Assert-Release -Root $destinationPath
            $existingInventory = @(Get-PayloadInventory -Root $destinationPath)
        } catch {
            throw "Destination exists but is not a valid BitScoop $expectedVersion installation. No files were changed. $($_.Exception.Message)"
        }

        $existingMap = @{}
        foreach ($item in $existingInventory) {
            $existingMap[$item.Path] = $item
        }
        if ($existingInventory.Count -ne $sourceInventory.Count) {
            throw 'Destination contains unrelated or different files. No files were changed.'
        }
        foreach ($item in $sourceInventory) {
            if (!$existingMap.ContainsKey($item.Path) -or
                $existingMap[$item.Path].IsFile -ne $item.IsFile -or
                $existingMap[$item.Path].Hash -ne $item.Hash) {
                throw 'Destination differs from the extracted release. No files were changed.'
            }
        }
    } else {
        $stagingRoot = Join-Path $destinationParent ('.bitscoop-stage-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $stagingRoot
        $stagingCreated = $true
        foreach ($item in @(Get-ChildItem -LiteralPath $sourceRoot -Force)) {
            Copy-Item -LiteralPath $item.FullName -Destination $stagingRoot -Recurse -Force
        }
        Assert-Release -Root $stagingRoot
        $stagedInventory = @(Get-PayloadInventory -Root $stagingRoot)
        if (Compare-Object -ReferenceObject @($sourceInventory | ConvertTo-Json -Compress) `
                -DifferenceObject @($stagedInventory | ConvertTo-Json -Compress)) {
            throw 'Staged release does not match the source payload.'
        }

        [IO.Directory]::Move($stagingRoot, $destinationPath)
        $stagingCreated = $false
    }

    if (!$NoPath) {
        Add-BinToUserPath -Bin (Join-Path $destinationPath 'bin')
    }
    Write-Host "BitScoop $expectedVersion is installed at $destinationPath"
} finally {
    if ($stagingCreated -and $stagingRoot -and (Test-Path -LiteralPath $stagingRoot)) {
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}
