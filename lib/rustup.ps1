# rustup integration: locate a Scoop-managed rustup (rustup / rustup-msvc /
# rustup-gnu), run it with the app's persisted CARGO_HOME/RUSTUP_HOME, install
# pinned darbot toolchains from darbotlm/rust_cargo, and build MXC sandbox
# configs for cargo/rustc.

$script:RustupApps = @('rustup', 'rustup-msvc', 'rustup-gnu')

function Get-RustupApp {
    <# Returns @{ App; Global; Persist; CargoHome; RustupHome; Rustup } for the
       first installed rustup flavour (user scope before global), or $null. #>
    param([Nullable[bool]] $Global)
    $scopes = if ($null -ne $Global) { @([bool] $Global) } else { @($false, $true) }
    foreach ($g in $scopes) {
        foreach ($app in $script:RustupApps) {
            if (!(installed $app $g)) { continue }
            $persist = persistdir $app $g
            $cargoHome = Join-Path $persist '.cargo'
            return [pscustomobject]@{
                App        = $app
                Global     = $g
                Persist    = $persist
                CargoHome  = $cargoHome
                RustupHome = Join-Path $persist '.rustup'
                Rustup     = Join-Path $cargoHome 'bin\rustup.exe'
            }
        }
    }
    return $null
}

function Get-RustupEnvironment($Rustup) {
    [ordered]@{
        CARGO_HOME  = $Rustup.CargoHome
        RUSTUP_HOME = $Rustup.RustupHome
        PATH        = "$($Rustup.CargoHome)\bin;$env:PATH"
    }
}

function Invoke-Rustup {
    <# Runs rustup (or a rustup proxy such as cargo) with the app's homes. #>
    param(
        [Parameter(Mandatory = $true)] $Rustup,
        [String[]] $Arguments = @(),
        [String] $Proxy = 'rustup'
    )
    $exe = if ($Proxy -eq 'rustup') { $Rustup.Rustup } else { Join-Path $Rustup.CargoHome "bin\$Proxy.exe" }
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {
        abort "'$Proxy' not found at '$exe'. Reinstall with 'scoop install $($Rustup.App)'."
    }
    $saved = @{}
    $envVars = Get-RustupEnvironment $Rustup
    foreach ($k in $envVars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process'); [Environment]::SetEnvironmentVariable($k, $envVars[$k], 'Process') }
    try {
        & $exe @Arguments
        return $LASTEXITCODE
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process') }
    }
}

function Test-DarbotToolchainName([String] $Toolchain) { $Toolchain -match '^darbot-\d+\.\d+\.\d+$' }

function Get-RustCargoScripts {
    <# Downloads the darbotlm/rust_cargo installer scripts into Scoop's cache
       and returns the directory. #>
    param([String] $Repo = 'darbotlm/rust_cargo', [String] $Ref = 'main')
    $dir = Join-Path $cachedir "rust_cargo-$Ref"
    ensure $dir | Out-Null
    $headers = @{ 'User-Agent' = 'Scoop/1.0 (+http://scoop.sh/)'; Accept = 'application/vnd.github.raw' }
    $token = Get-GitHubToken
    if ($token) { $headers.Authorization = "Bearer $token" }
    foreach ($f in 'RustCargo.Common.ps1', 'Install-RustCargoToolchain.ps1') {
        Invoke-WebRequest -UseBasicParsing -Headers $headers -OutFile (Join-Path $dir $f) `
            -Uri "https://api.github.com/repos/$Repo/contents/scripts/$f`?ref=$Ref"
    }
    return $dir
}

function Install-DarbotToolchain {
    <# Installs a darbot-<ver> toolchain (verified mirror of the official Rust
       release, published in darbotlm/rust_cargo) and links it into this
       rustup's RUSTUP_HOME. #>
    param(
        [Parameter(Mandatory = $true)] $Rustup,
        [Parameter(Mandatory = $true)] [String] $Toolchain,
        [String[]] $Target = @(),
        [Switch] $SetDefault
    )
    $scripts = Get-RustCargoScripts
    $envVars = Get-RustupEnvironment $Rustup
    $saved = @{}
    foreach ($k in $envVars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process'); [Environment]::SetEnvironmentVariable($k, $envVars[$k], 'Process') }
    $savedHome = $env:RUST_CARGO_HOME
    $env:RUST_CARGO_HOME = Join-Path $Rustup.Persist 'rust_cargo'
    $token = Get-GitHubToken
    if ($token -and !$env:RUST_CARGO_TOKEN) { $env:RUST_CARGO_TOKEN = $token; $setToken = $true }
    try {
        & (Join-Path $scripts 'Install-RustCargoToolchain.ps1') -Toolchain $Toolchain -AdditionalTargets $Target -SetDefault:$SetDefault
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process') }
        $env:RUST_CARGO_HOME = $savedHome
        if ($setToken) { $env:RUST_CARGO_TOKEN = $null }
    }
}

function Get-RustupLinkedToolchainDir($Rustup) {
    <# Real directories behind `rustup toolchain link` entries, plus the app's
       rust_cargo home where darbot-* toolchains are installed. #>
    $out = @()
    $rc = Join-Path $Rustup.Persist 'rust_cargo'
    if (Test-Path -LiteralPath $rc) { $out += $rc }
    $tcDir = Join-Path $Rustup.RustupHome 'toolchains'
    if (Test-Path -LiteralPath $tcDir) {
        foreach ($i in Get-ChildItem -LiteralPath $tcDir -Directory -Force) {
            if ($i.LinkType -and $i.Target) {
                $t = @($i.Target)[0]
                if ($t -notlike "$tcDir*" -and $out -notcontains $t) { $out += $t }
            }
        }
    }
    return $out
}

function Get-MsvcEnvironment {
    <# Locates Visual Studio / Build Tools via vswhere and returns the
       variables vcvars64.bat sets (PATH, LIB, LIBPATH, INCLUDE, ...) plus the
       install and SDK roots, so the msvc linker works inside MXC. #>
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { return $null }
    $install = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
    if (!$install) { return $null }
    $vcvars = Join-Path $install 'VC\Auxiliary\Build\vcvars64.bat'
    if (!(Test-Path -LiteralPath $vcvars)) { return $null }
    $names = 'PATH', 'LIB', 'LIBPATH', 'INCLUDE', 'VCINSTALLDIR', 'VCToolsInstallDir', 'WindowsSdkDir', 'WindowsSDKVersion', 'UniversalCRTSdkDir'
    $vars = [ordered]@{}
    foreach ($line in (cmd.exe /d /c "`"$vcvars`" >nul 2>&1 && set")) {
        $k, $v = $line -split '=', 2
        if ($names -contains $k) { $vars[$k] = $v.TrimEnd() }
    }
    if (!$vars.Contains('LIB')) { return $null }
    $roots = @($install)
    foreach ($k in 'WindowsSdkDir', 'UniversalCRTSdkDir') {
        if ($vars.Contains($k) -and $roots -notcontains $vars[$k].TrimEnd('\')) { $roots += $vars[$k].TrimEnd('\') }
    }
    [pscustomobject]@{ Vars = $vars; Roots = $roots }
}

function New-RustupMxcConfig {
    <# MXC process-container config for running a rustup-managed command.
       Toolchains are read-only; the cargo registry/git caches, the project
       directory and TEMP are writable. Network defaults to deny (use
       -AllowNetwork for dependency fetches, or vendor crates). #>
    param(
        [Parameter(Mandatory = $true)] $Rustup,
        [Parameter(Mandatory = $true)] [String] $CommandLine,
        [String] $WorkingDirectory = (Get-Location).ProviderPath,
        [String] $Toolchain,
        [Switch] $AllowNetwork,
        [String[]] $ReadWritePath = @(),
        [ValidateRange(0, [int]::MaxValue)] [Int] $TimeoutMs = 0,
        # MSVC build environment (Get-MsvcEnvironment); $null skips it.
        $Msvc
    )
    # MXC grants apply to real directories: resolve junctioned homes first.
    $Rustup = $Rustup.PSObject.Copy()
    foreach ($p in 'CargoHome', 'RustupHome') {
        $item = Get-Item -LiteralPath $Rustup.$p -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType -and $item.Target) { $Rustup.$p = @($item.Target)[0] }
    }
    $cargoCaches = @('registry', 'git') | ForEach-Object { Join-Path $Rustup.CargoHome $_ }
    $path = "$($Rustup.CargoHome)\bin;$env:SystemRoot\System32;$env:SystemRoot"
    $processEnv = @(
        "CARGO_HOME=$($Rustup.CargoHome)"
        "RUSTUP_HOME=$($Rustup.RustupHome)"
        "TEMP=$env:TEMP"
        "TMP=$env:TEMP"
    )
    if ($Msvc) {
        foreach ($k in $Msvc.Vars.Keys) {
            if ($k -eq 'PATH') { $path += ";$($Msvc.Vars[$k])" } else { $processEnv += "$k=$($Msvc.Vars[$k])" }
        }
        $linked += @($Msvc.Roots)
    }
    $processEnv += "PATH=$path"
    if ($Toolchain) { $processEnv += "RUSTUP_TOOLCHAIN=$Toolchain" }
    # Linked toolchains (darbot-* from rust_cargo) live outside RUSTUP_HOME.
    $linked = @(Get-RustupLinkedToolchainDir $Rustup)
    $config = [ordered]@{
        version     = '1.0.0'
        containerId = 'scoop-rustup'
        containment = 'processcontainer'
        process     = [ordered]@{
            commandLine       = $CommandLine
            cwd               = $WorkingDirectory
            env               = $processEnv
            inheritDefaultEnv = $true
        }
        filesystem  = [ordered]@{
            readonlyPaths  = @((currentdir $Rustup.App $Rustup.Global), (Join-Path $Rustup.CargoHome 'bin'), $Rustup.RustupHome, $env:SystemRoot) + $linked
            readwritePaths = @($WorkingDirectory, $env:TEMP) + $cargoCaches + @($ReadWritePath | Where-Object { $_ })
        }
        network     = [ordered]@{
            egress  = @{ default = $(if ($AllowNetwork) { 'allow' } else { 'deny' }) }
            ingress = [ordered]@{ default = 'deny'; hostLoopback = 'deny' }
        }
        ui          = @{ disable = $false }
    }
    if ($AllowNetwork) { $config.processContainer = @{ capabilities = @('internetClient') } }
    if ($TimeoutMs -gt 0) { $config.process.timeout = $TimeoutMs }
    return $config
}
