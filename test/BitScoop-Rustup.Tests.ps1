BeforeAll {
    . "$PSScriptRoot\..\lib\core.ps1"
    . "$PSScriptRoot\..\lib\rustup.ps1"
}

Describe 'rustup bucket manifests' -Tag 'BitScoop' {
    BeforeDiscovery { $names = 'rustup', 'rustup-msvc', 'rustup-gnu' }

    It '<_> persists CARGO_HOME/RUSTUP_HOME and exposes .cargo\bin' -ForEach $names {
        $m = Get-Content "$PSScriptRoot\..\bucket\$_.json" -Raw | ConvertFrom-Json
        $m.persist | Should -Be @('.cargo', '.rustup')
        $m.env_add_path | Should -Be '.cargo\bin'
        $m.env_set.CARGO_HOME | Should -Be '$persist_dir\.cargo'
        $m.env_set.RUSTUP_HOME | Should -Be '$persist_dir\.rustup'
        ($m.installer.script -join "`n") | Should -Match '--no-modify-path'
        $m.autoupdate.hash.url | Should -Be '$url.sha256'
        $m.architecture.'64bit'.url | Should -Match 'x86_64-pc-windows-msvc/rustup-init\.exe$'
        $m.architecture.arm64.url | Should -Match 'aarch64-pc-windows-msvc/rustup-init\.exe$'
    }

    It 'rustup-gnu maps arm64 to the aarch64 GNU host triple' {
        $m = Get-Content "$PSScriptRoot\..\bucket\rustup-gnu.json" -Raw | ConvertFrom-Json
        $script = $m.installer.script -join "`n"
        $script | Should -Match "'arm64' \{ 'aarch64' \}"
        $script | Should -Match 'pc-windows-gnu'
    }
}

Describe 'Get-RustupApp' -Tag 'BitScoop' {
    BeforeEach {
        Mock persistdir { "$TestDrive\$(if ($global) { 'g' } else { 'u' })\persist\$app" }
    }

    It 'returns null when no rustup flavour is installed' {
        Mock installed { $false }
        Get-RustupApp | Should -BeNullOrEmpty
    }

    It 'prefers user scope and the plain rustup app' {
        Mock installed { $true }
        $r = Get-RustupApp
        $r.App | Should -Be 'rustup'
        $r.Global | Should -BeFalse
        $r.CargoHome | Should -Be "$TestDrive\u\persist\rustup\.cargo"
        $r.RustupHome | Should -Be "$TestDrive\u\persist\rustup\.rustup"
        $r.Rustup | Should -Be "$TestDrive\u\persist\rustup\.cargo\bin\rustup.exe"
    }

    It 'finds rustup-gnu when only it is installed globally' {
        Mock installed { $app -eq 'rustup-gnu' -and $global }
        $r = Get-RustupApp
        $r.App | Should -Be 'rustup-gnu'
        $r.Global | Should -BeTrue
    }

    It 'honours an explicit scope' {
        Mock installed { $app -eq 'rustup' -and -not $global }
        Get-RustupApp -Global $true | Should -BeNullOrEmpty
    }
}

Describe 'Test-DarbotToolchainName' -Tag 'BitScoop' {
    It 'accepts darbot-<semver>' { Test-DarbotToolchainName 'darbot-1.100.0' | Should -BeTrue }
    It 'rejects upstream channels' {
        foreach ($n in 'stable', '1.100.0', 'nightly', 'darbot-1.100', 'darbot-latest') { Test-DarbotToolchainName $n | Should -BeFalse }
    }
}

Describe 'New-RustupMxcConfig' -Tag 'BitScoop' {
    BeforeAll {
        Mock currentdir { "$TestDrive\apps\rustup\current" }
        $rustup = [pscustomobject]@{
            App = 'rustup'; Global = $false; Persist = "$TestDrive\persist\rustup"
            CargoHome = "$TestDrive\persist\rustup\.cargo"; RustupHome = "$TestDrive\persist\rustup\.rustup"
            Rustup = "$TestDrive\persist\rustup\.cargo\bin\rustup.exe"
        }
    }

    It 'denies network and keeps toolchains read-only by default' {
        $c = New-RustupMxcConfig -Rustup $rustup -CommandLine '"cargo" "build"' -WorkingDirectory "$TestDrive\proj"
        $c.version | Should -Be '1.0.0'
        $c.containment | Should -Be 'processcontainer'
        $c.network.egress.default | Should -Be 'deny'
        $c.network.ingress.default | Should -Be 'deny'
        $c.network.ingress.hostLoopback | Should -Be 'deny'
        $c.Contains('processContainer') | Should -BeFalse
        $c.filesystem.readonlyPaths | Should -Contain $rustup.RustupHome
        $c.filesystem.readonlyPaths | Should -Contain "$($rustup.CargoHome)\bin"
        $c.filesystem.readwritePaths | Should -Contain "$TestDrive\proj"
        $c.filesystem.readwritePaths | Should -Contain "$($rustup.CargoHome)\registry"
        $c.filesystem.readwritePaths | Should -Not -Contain $rustup.RustupHome
        $c.process.cwd | Should -Be "$TestDrive\proj"
        $c.process.env | Should -Contain "CARGO_HOME=$($rustup.CargoHome)"
        $c.process.env | Should -Contain "RUSTUP_HOME=$($rustup.RustupHome)"
    }

    It 'makes linked toolchains outside RUSTUP_HOME readable' {
        $ext = New-Item "$TestDrive\external-tc\bin" -ItemType Directory -Force
        $null = New-Item "$($rustup.RustupHome)\toolchains" -ItemType Directory -Force
        $null = New-Item "$($rustup.Persist)\rust_cargo" -ItemType Directory -Force
        $null = New-Item -ItemType Junction -Path "$($rustup.RustupHome)\toolchains\darbot-1.100.0" -Target $ext.Parent.FullName
        $c = New-RustupMxcConfig -Rustup $rustup -CommandLine 'x'
        $c.filesystem.readonlyPaths | Should -Contain $ext.Parent.FullName
        $c.filesystem.readonlyPaths | Should -Contain "$($rustup.Persist)\rust_cargo"
    }

    It 'passes the MSVC linker environment and roots' {
        $linkedRoot = "$TestDrive\linked-toolchain"
        $null = New-Item $linkedRoot -ItemType Directory -Force
        Mock Get-RustupLinkedToolchainDir { @($linkedRoot) }
        $msvc = [pscustomobject]@{ Vars = [ordered]@{ PATH = 'C:\VS\bin'; LIB = 'C:\VS\lib' }; Roots = @('C:\VS', 'C:\Kits') }
        $c = New-RustupMxcConfig -Rustup $rustup -CommandLine 'x' -Msvc $msvc
        $c.process.env | Should -Contain 'LIB=C:\VS\lib'
        @($c.process.env | Where-Object { $_ -like 'PATH=*' }).Count | Should -Be 1
        ($c.process.env | Where-Object { $_ -like 'PATH=*' }) | Should -BeLike '*;C:\VS\bin'
        $c.filesystem.readonlyPaths | Should -Contain $linkedRoot
        $c.filesystem.readonlyPaths | Should -Contain 'C:\VS'
        $c.filesystem.readonlyPaths | Should -Contain 'C:\Kits'
    }

    It 'grants internetClient only with -AllowNetwork' {
        $c = New-RustupMxcConfig -Rustup $rustup -CommandLine 'x' -AllowNetwork
        $c.network.egress.default | Should -Be 'allow'
        $c.processContainer.capabilities | Should -Be @('internetClient')
    }

    It 'pins the toolchain and adds extra writable paths and timeout' {
        $c = New-RustupMxcConfig -Rustup $rustup -CommandLine 'x' -Toolchain 'darbot-1.100.0' -ReadWritePath 'D:\out' -TimeoutMs 5000
        $c.process.env | Should -Contain 'RUSTUP_TOOLCHAIN=darbot-1.100.0'
        $c.filesystem.readwritePaths | Should -Contain 'D:\out'
        $c.process.timeout | Should -Be 5000
    }
}

Describe 'bitscoop rustup native commands' -Tag 'BitScoop' {
    BeforeAll {
        $source = @'
using System;
public static class RustupTestProgram
{
    public static int Main(string[] args)
    {
        Console.WriteLine("NATIVE-STDOUT:" + string.Join("|", args));
        if (args.Length > 0 && args[0] == "show") { return 21; }
        if (args.Length > 1 && args[0] == "toolchain" && args[1] == "list") { return 22; }
        if (args.Length > 1 && args[0] == "toolchain" && args[1] == "install") { return 23; }
        if (args.Length > 0 && args[0] == "run") { return 24; }
        return 25;
    }
}
'@
        $helper = "$TestDrive\native-rustup.exe"
        $sourceFile = Join-Path $TestDrive 'fake-rustup.cs'
        Set-Content -LiteralPath $sourceFile -Value $source
        $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
        & $compiler /nologo /target:exe "/out:$helper" $sourceFile
        if ($LASTEXITCODE) { throw 'Could not compile test executable.' }
        $scoopRoot = "$TestDrive\native-bitscoop"
        $rustupBin = "$scoopRoot\persist\rustup\.cargo\bin"
        $null = New-Item "$scoopRoot\apps\rustup\current", $rustupBin -ItemType Directory -Force
        '{"version":"1.0"}' | Set-Content "$scoopRoot\apps\rustup\current\scoop-manifest.json"
        Copy-Item $helper "$rustupBin\rustup.exe"
        $entry = "$PSScriptRoot\..\bin\bitscoop.ps1"
        $oldRoot = $env:SCOOP
        $env:SCOOP = $scoopRoot
    }
    AfterAll { $env:SCOOP = $oldRoot }
    BeforeDiscovery {
        $cases = @(
            @{ Command = 'status'; Arguments = @(); ExitCode = 21; Native = 'NATIVE-STDOUT:show' }
            @{ Command = 'list'; Arguments = @(); ExitCode = 22; Native = 'NATIVE-STDOUT:toolchain|list|-v' }
            @{ Command = 'install'; Arguments = @('stable'); ExitCode = 23; Native = 'NATIVE-STDOUT:toolchain|install|stable' }
            @{ Command = 'run'; Arguments = @('stable', '--', 'native-command'); ExitCode = 24; Native = 'NATIVE-STDOUT:run|stable|native-command' }
        )
    }

    It 'preserves native stdout and exit code for <Command>' -ForEach $cases {
        $output = @(& $entry rustup $Command @Arguments)
        $LASTEXITCODE | Should -Be $ExitCode
        $output | Should -Contain $Native
    }
}
