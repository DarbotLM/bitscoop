# Usage: bitscoop tsc [compiler options]
# Summary: Type-check and compile projects with the bundled native TypeScript compiler
$compiler = Join-Path $PSScriptRoot '..\supporting\typescript\lib\tsc.exe'
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    [Console]::Error.WriteLine('The TypeScript compiler is missing. Build or install the BitScoop Windows x64 release.')
    exit 127
}

& $compiler @args
exit $LASTEXITCODE
