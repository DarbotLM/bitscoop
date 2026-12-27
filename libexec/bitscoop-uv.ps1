# Usage: bitscoop uv [uv arguments]
# Summary: Run Astral uv to manage Python projects, environments, packages and tools
. "$PSScriptRoot\..\lib\uv.ps1"
Invoke-UvEngine -Name uv -Arguments $args
exit $LASTEXITCODE
