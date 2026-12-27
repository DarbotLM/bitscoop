# Usage: bitscoop uvx [uvx arguments]
# Summary: Run Python tools in isolated environments with Astral uvx
. "$PSScriptRoot\..\lib\uv.ps1"
Invoke-UvEngine -Name uvx -Arguments $args
exit $LASTEXITCODE
