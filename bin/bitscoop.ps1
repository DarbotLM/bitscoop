#Requires -Version 5
Set-StrictMode -Off

. "$PSScriptRoot\..\lib\core.ps1"
. "$PSScriptRoot\..\lib\buckets.ps1"
. "$PSScriptRoot\..\lib\commands.ps1"
. "$PSScriptRoot\..\lib\help.ps1"

$subCommand = $Args[0]

# for aliases where there's a local function, re-alias so the function takes precedence
$aliases = Get-Alias | Where-Object { $_.Options -notmatch 'ReadOnly|AllScope' } | ForEach-Object { $_.Name }
Get-ChildItem Function: | Where-Object -Property Name -In -Value $aliases | ForEach-Object {
    Set-Alias -Name $_.Name -Value Local:$($_.Name) -Scope Script
}

switch ($subCommand) {
    ({ $subCommand -in @($null, '-h', '--help', '/?') }) {
        exec 'help'
    }
    ({ $subCommand -in @('-v', '--version') }) {
        $version = (Get-Content -LiteralPath "$PSScriptRoot\..\VERSION" -Raw).Trim()
        Write-Output "BitScoop $version"
    }
    ({ $subCommand -in (commands) }) {
        [string[]]$arguments = $Args | Select-Object -Skip 1
        if ($subCommand -in 'uv', 'uvx', 'tsc', 'rustup', 'mxc' -and
            ($subCommand -in 'uv', 'uvx', 'tsc' -or !$arguments -or $arguments[0] -notin '-h', '--help', '/?')) {
            $global:LASTEXITCODE = 0
            exec $subCommand $arguments
            exit $LASTEXITCODE
        } elseif ($null -ne $arguments -and $arguments[0] -in @('-h', '--help', '/?')) {
            exec 'help' @($subCommand)
        } else {
            exec $subCommand $arguments
        }
    }
    default {
        warn "bitscoop: '$subCommand' isn't a bitscoop command. See 'bitscoop help'."
        exit 1
    }
}
