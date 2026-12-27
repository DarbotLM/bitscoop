#Requires -Version 7
[CmdletBinding()]
param(
    [string] $OutputDirectory = (Join-Path $PSScriptRoot '..\dist'),
    [string] $UvArchive,
    [string] $TypeScriptArchive
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$version = (Get-Content (Join-Path $root 'VERSION') -Raw).Trim()
$uvVersion = '0.13.9'
$uvSha256 = 'edd61f7f5728a56cc62455386661860bdfc7bab65872f39b0c25bdcc1d8e1beb'
$uvCommit = '6b2d39dcc390293d51c9c0d2bbcd650f4bcbfdce'
$tsVersion = '7.0.2'
# SHA-512 from @typescript/typescript-win32-x64's npm dist.integrity.
$tsSha512 = 'd014371e40071e528b4a9d6a46f7f7494846a46b03ba107f8e0170ef982ecaa6f126a11a4b40b0fd514ef22da71e094953340246d30c47f20100a137113302e2'
$output = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$scratch = (New-Item -ItemType Directory -Path (Join-Path $output ('.build-' + [guid]::NewGuid()))).FullName
$stage = Join-Path $scratch 'BitScoop'
try {
    $null = New-Item -ItemType Directory $stage
    $files = git -C $root -c core.quotepath=false ls-files --cached --others --exclude-standard -- bin bucket lib libexec supporting buckets.json schema.json README.md LICENSE VERSION CHANGELOG.md
    if ($LASTEXITCODE) { throw 'Cannot enumerate source files for the release.' }
    foreach ($file in $files) {
        $source = Join-Path $root $file
        if (!(Test-Path -LiteralPath $source -PathType Leaf)) { continue }
        $destination = Join-Path $stage $file
        $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
        Copy-Item -LiteralPath $source -Destination $destination
    }
    if (!$UvArchive) {
        $UvArchive = Join-Path $scratch 'uv.zip'
        Invoke-WebRequest "https://github.com/astral-sh/uv/releases/download/$uvVersion/uv-x86_64-pc-windows-msvc.zip" -OutFile $UvArchive
    }
    if ((Get-FileHash -LiteralPath $UvArchive).Hash -ne $uvSha256) {
        throw "Unexpected checksum for uv $uvVersion."
    }
    $engine = Join-Path $stage 'supporting\uv'
    Expand-Archive -LiteralPath $UvArchive -DestinationPath $engine
    foreach ($license in 'LICENSE-MIT', 'LICENSE-APACHE') {
        Invoke-WebRequest "https://raw.githubusercontent.com/astral-sh/uv/$uvCommit/$license" -OutFile (Join-Path $engine $license)
    }
    if (!$TypeScriptArchive) {
        $TypeScriptArchive = Join-Path $scratch 'typescript.tgz'
        Invoke-WebRequest "https://registry.npmjs.org/@typescript/typescript-win32-x64/-/typescript-win32-x64-$tsVersion.tgz" -OutFile $TypeScriptArchive
    }
    if ((Get-FileHash -LiteralPath $TypeScriptArchive -Algorithm SHA512).Hash -ne $tsSha512) {
        throw "Unexpected checksum for TypeScript $tsVersion."
    }
    $tsEngine = (New-Item -ItemType Directory -Path (Join-Path $stage 'supporting\typescript')).FullName
    & tar.exe -xzf $TypeScriptArchive -C $tsEngine --strip-components 1
    if ($LASTEXITCODE) { throw "TypeScript package extraction failed ($LASTEXITCODE)." }

    $exe = Join-Path $stage 'bin\bitscoop.exe'
    rustc.exe --edition=2021 -C 'opt-level=3' -C 'target-feature=+crt-static' --target x86_64-pc-windows-msvc (Join-Path $root 'supporting\launcher\main.rs') -o $exe
    if ($LASTEXITCODE) { throw "Rust launcher build failed ($LASTEXITCODE)." }
    $pdb = [IO.Path]::ChangeExtension($exe, '.pdb')
    if (Test-Path -LiteralPath $pdb) { Remove-Item -LiteralPath $pdb }
    foreach ($tool in 'uv', 'uvx') {
        $actual = & $exe $tool --version
        if ($LASTEXITCODE -or "$actual" -notmatch ("^" + $tool + " " + [regex]::Escape($uvVersion) + "\b")) {
            throw "Bundled $tool failed verification: $actual"
        }
    }
    $compilerVersion = & $exe tsc --version
    if ($LASTEXITCODE -or $compilerVersion -ne "Version $tsVersion") {
        throw "Bundled TypeScript compiler failed verification: $compilerVersion"
    }
    $release = Join-Path $output "BitScoop-$version-win-x64.zip"
    $zip = Join-Path $scratch 'release.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
    Move-Item -LiteralPath $zip -Destination $release -Force
    $digest = (Get-FileHash -LiteralPath $release).Hash.ToLowerInvariant()
    "$digest  $([IO.Path]::GetFileName($release))" | Set-Content "$release.sha256" -Encoding ascii
    Get-Item -LiteralPath $release
} finally {
    if ((Split-Path $scratch -Parent) -eq $output -and (Split-Path $scratch -Leaf) -match '^\.build-[a-f0-9-]{36}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
