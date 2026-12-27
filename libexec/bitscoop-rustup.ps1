# Usage: bitscoop rustup <command> [args] [options]
# Summary: Manage Rust toolchains of a BitScoop-installed rustup
# Help: Runs rustup with the persisted CARGO_HOME/RUSTUP_HOME of the installed
# rustup, rustup-msvc or rustup-gnu app, so toolchains survive app updates.
#
# Commands:
#   status                       Show the rustup app, homes, default and active toolchain
#   list                         List installed toolchains
#   install <toolchain>          Install a toolchain (stable, 1.100.0, nightly-2026-11-01, ...)
#                                'darbot-<ver>' installs the pinned mirror from darbotlm/rust_cargo
#   uninstall <toolchain>        Remove a toolchain
#   default [<toolchain>]        Show or set the default toolchain
#   update [<toolchain>]         Update toolchains (and rustup itself)
#   override set <tc> | unset    Pin or unpin the toolchain for the current (or -p) directory
#   override list                List directory overrides
#   component add|remove|list    Manage components (clippy, rustfmt, rust-src, ...)
#   target add|remove|list       Manage cross-compilation targets
#   which <command>              Show the binary rustup would run for a command
#   run <toolchain> -- <cmd>     Run a command with a specific toolchain
#   mxc [-- <cmd>]               Run cargo (default: 'cargo build') inside an MXC process container
#   doctor                       Check the rustup install, PATH and MXC executor
#
# Options:
#   -g, --global                 Use the globally installed rustup app
#   -t, --target <triple>        (install) extra target(s), comma separated
#   -c, --component <name>       (install) extra component(s), comma separated
#   --profile <name>             (install) rustup profile: minimal, default, complete
#   -p, --path <dir>             (override) directory to pin, default current
#   -n, --allow-network          (mxc) allow outbound network access
#   -w, --rw <path>              (mxc) extra writable path (repeatable or comma separated)
#   -T, --toolchain <tc>         (mxc) toolchain to use inside the container
#   -d, --dry-run                (mxc) print config JSON and executor command without running
#
# Quote '--' in PowerShell to pass the command separator literally.

param($Command)

. "$PSScriptRoot\..\lib\getopt.ps1"
. "$PSScriptRoot\..\lib\json.ps1"
. "$PSScriptRoot\..\lib\manifest.ps1"
. "$PSScriptRoot\..\lib\versions.ps1"
. "$PSScriptRoot\..\lib\download.ps1"
. "$PSScriptRoot\..\lib\mxc.ps1"
. "$PSScriptRoot\..\lib\rustup.ps1"

if (!$Command) { $Command = 'status' }

$commandArgs = @()
$optionArgs = @($Args)
$separator = [Array]::IndexOf($optionArgs, '--')
if ($separator -ge 0) {
    $commandArgs = @($optionArgs | Select-Object -Skip ($separator + 1))
    $optionArgs = @($optionArgs | Select-Object -First $separator)
}
$opt, $rest, $err = getopt $optionArgs 'gt:c:p:nw:T:d' @('global', 'target=', 'component=', 'profile=', 'path=', 'allow-network', 'rw=', 'toolchain=', 'dry-run')
if ($err) { abort "bitscoop rustup: $err" }
$rest = @($rest)

$global = $opt.g -or $opt.global
$rustup = Get-RustupApp -Global $(if ($global) { $true } else { $null })
if (!$rustup -and $Command -ne 'doctor') {
    abort "rustup is not installed$(if ($global) { ' globally' }). Run 'bitscoop install rustup' (or rustup-msvc / rustup-gnu)."
}

function Split-OptList($value) { @($value -split ',' | Where-Object { $_ }) }
function Exit-Rustup([String[]] $a) {
    Invoke-Rustup -Rustup $rustup -Arguments $a
    exit $LASTEXITCODE
}

switch ($Command) {
    'status' {
        Write-Host "App:          $($rustup.App)$(if ($rustup.Global) { ' (global)' })"
        Write-Host "CARGO_HOME:   $($rustup.CargoHome)"
        Write-Host "RUSTUP_HOME:  $($rustup.RustupHome)"
        Exit-Rustup @('show')
    }
    'list' { Exit-Rustup @('toolchain', 'list', '-v') }
    'install' {
        if (!$rest.Count) { abort 'bitscoop rustup install: specify a toolchain.' }
        $targets = Split-OptList ($opt.t + ',' + $opt.target)
        $components = Split-OptList ($opt.c + ',' + $opt.component)
        foreach ($tc in $rest) {
            if (Test-DarbotToolchainName $tc) {
                Install-DarbotToolchain -Rustup $rustup -Toolchain $tc -Target $targets
                continue
            }
            $a = @('toolchain', 'install', $tc)
            if ($opt.profile) { $a += @('--profile', $opt.profile) }
            if ($targets.Count) { $a += @('--target', ($targets -join ',')) }
            if ($components.Count) { $a += @('--component', ($components -join ',')) }
            Invoke-Rustup -Rustup $rustup -Arguments $a
            if ($LASTEXITCODE) { exit $LASTEXITCODE }
        }
    }
    'uninstall' {
        if (!$rest.Count) { abort 'bitscoop rustup uninstall: specify a toolchain.' }
        Exit-Rustup (@('toolchain', 'uninstall') + $rest)
    }
    'default' { Exit-Rustup (@('default') + $rest) }
    'update' { Exit-Rustup (@('update') + $rest) }
    'override' {
        $sub = $rest[0]
        $path = if ($opt.p -or $opt.path) { Convert-Path ($opt.p + $opt.path) } else { (Get-Location).ProviderPath }
        switch ($sub) {
            'set' { if ($rest.Count -lt 2) { abort 'bitscoop rustup override set <toolchain>' }; Exit-Rustup @('override', 'set', $rest[1], '--path', $path) }
            'unset' { Exit-Rustup @('override', 'unset', '--path', $path) }
            'list' { Exit-Rustup @('override', 'list') }
            default { abort 'bitscoop rustup override set|unset|list' }
        }
    }
    { $_ -in 'component', 'target' } {
        if ($rest[0] -notin 'add', 'remove', 'list') { abort "bitscoop rustup $Command add|remove|list" }
        $a = @($Command) + $rest
        if ($rest[0] -eq 'list') { $a += '--installed' }
        if ($opt.T -or $opt.toolchain) { $a += @('--toolchain', ($opt.T + $opt.toolchain)) }
        Exit-Rustup $a
    }
    'which' {
        if (!$rest.Count) { abort 'bitscoop rustup which <command>' }
        Exit-Rustup @('which', $rest[0])
    }
    'run' {
        if (!$rest.Count -or !$commandArgs.Count) { abort "bitscoop rustup run <toolchain> -- <command> [args]" }
        Exit-Rustup (@('run', $rest[0]) + $commandArgs)
    }
    'mxc' {
        if (!$commandArgs.Count) { $commandArgs = @('cargo', 'build') }
        $readWritePaths = @()
        for ($i = 0; $i -lt $optionArgs.Count; $i++) {
            if ($optionArgs[$i] -eq '--rw' -or $optionArgs[$i] -match '^-[a-zA-Z]*w$') { $readWritePaths += $optionArgs[++$i] -split ',' }
        }
        $exe = $commandArgs[0]
        $resolved = Join-Path $rustup.CargoHome "bin\$exe$(if ($exe -notmatch '\.exe$') { '.exe' })"
        if (Test-Path -LiteralPath $resolved -PathType Leaf) { $commandArgs[0] = $resolved }
        $commandLine = ($commandArgs | ForEach-Object { '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }) -join ' '
        $config = New-RustupMxcConfig -Rustup $rustup -CommandLine $commandLine -Toolchain ($opt.T + $opt.toolchain) `
            -AllowNetwork:($opt.n -or $opt.'allow-network') -ReadWritePath $readWritePaths -Msvc (Get-MsvcEnvironment)
        $dryRun = $opt.d -or $opt.'dry-run'
        $wxc = Get-MxcExecutable
        if (!$wxc) {
            if (!$dryRun) { abort "MXC executor not found. Run 'bitscoop install mxc'." }
            $wxc = 'wxc-exec.exe'
        }
        $configFile = [System.IO.Path]::GetTempFileName()
        try {
            $json = $config | ConvertTo-Json -Depth 10
            if ($dryRun) { Write-Output $json; Write-Output "& `"$wxc`" `"$configFile`""; return }
            $json | Out-UTF8File $configFile -ErrorAction Stop
            & $wxc $configFile
            $exitCode = $LASTEXITCODE
        } finally { Remove-Item -LiteralPath $configFile -Force }
        exit $exitCode
    }
    'doctor' {
        $ok = $true
        if (!$rustup) { error 'No rustup app installed (rustup, rustup-msvc, rustup-gnu).'; exit 1 }
        foreach ($p in $rustup.Rustup, $rustup.RustupHome) {
            if (Test-Path -LiteralPath $p) { success "ok    $p" } else { error "miss  $p"; $ok = $false }
        }
        $bin = Join-Path $rustup.CargoHome 'bin'
        if (($env:PATH -split ';') -contains $bin) { success "ok    PATH contains $bin" } else { warn "PATH is missing $bin (open a new shell after install)" }
        foreach ($n in 'CARGO_HOME', 'RUSTUP_HOME') {
            $v = [Environment]::GetEnvironmentVariable($n, $(if ($rustup.Global) { 'Machine' } else { 'User' }))
            if ($v -eq $(if ($n -eq 'CARGO_HOME') { $rustup.CargoHome } else { $rustup.RustupHome })) { success "ok    $n" } else { warn "$n is '$v' (expected the persisted home)" }
        }
        if (Get-MxcExecutable) { success "ok    MXC executor: $(Get-MxcExecutable)" } else { info "MXC executor not found ('bitscoop install mxc' enables 'bitscoop rustup mxc')" }
        if (!$ok) { exit 1 }
    }
    default { my_usage; exit 1 }
}
