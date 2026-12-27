function Invoke-UvEngine {
    param([ValidateSet('uv', 'uvx')][string]$Name, [string[]]$Arguments)

    $exe = Join-Path $PSScriptRoot "..\supporting\uv\$Name.exe"
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {
        $tool = Get-Command "$Name.exe" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (!$tool) {
            [Console]::Error.WriteLine("Missing $Name.exe. Use the Windows release bundle or install Astral uv on PATH.")
            $global:LASTEXITCODE = 127
            return
        }
        $exe = $tool.Source
    }
    & $exe @Arguments
}
