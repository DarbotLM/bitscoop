#Requires -Version 7
[CmdletBinding()]
param(
    [Parameter(Position=0)][ValidateSet('Build','Test','Version')][string] $Action = 'Version',
    [string] $UvArchive,
    [string] $TypeScriptArchive
)

$version = (Get-Content -LiteralPath "$PSScriptRoot\..\VERSION" -Raw).Trim()
switch ($Action) {
    'Build' { & "$PSScriptRoot\Build-Release.ps1" -UvArchive $UvArchive -TypeScriptArchive $TypeScriptArchive }
    'Test' { & "$PSScriptRoot\Test-Release.ps1" -Archive "$PSScriptRoot\..\dist\BitScoop-$version-win-x64.zip" }
    'Version' { "BitScoop $version" }
}
