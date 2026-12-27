# BitScoop 0.8.0

BitScoop is a Windows command-line application installer compatible with Scoop
buckets and manifests. The Windows x64 ZIP includes the native launcher, the TypeScript compiler, and Python tooling.

## Install the local release

Extract `BitScoop-0.8.0-win-x64.zip`, open PowerShell in the extracted
directory, and run:

```powershell
.\bin\install.ps1
```

The installer copies the already-extracted release to
`$env:LOCALAPPDATA\Programs\BitScoop\0.8.0` and adds its `bin` directory to the
current user's `PATH`. It does not download another release or replace an
existing unrelated directory.

For an explicit location or for validation without changing `PATH`:

```powershell
.\bin\install.ps1 -Destination 'C:\Tools\BitScoop\0.8.0'
.\bin\install.ps1 -Destination 'C:\Tools\BitScoop\0.8.0' -NoPath
```

Restart existing terminals after installation, or invoke the installed
`bitscoop.exe` directly:

```powershell
bitscoop bucket add main
bitscoop install 7zip
```

## Buckets and roots

Scoop-compatible buckets can be added with `bitscoop bucket add <name>` or by
URL. Existing Scoop manifests and bucket layouts remain usable; BitScoop keeps
its runtime and command additions separate from upstream Scoop.

By default, BitScoop uses a per-user data root. Set `BITSCOOP` before starting
BitScoop to select a shared root or an isolated root:

```powershell
$env:BITSCOOP = 'D:\Shared\BitScoop'          # shared across chosen sessions
$env:BITSCOOP = 'D:\Projects\MyApp\BitScoop'  # isolated from other roots
```

`SCOOP` is accepted as a legacy fallback when `BITSCOOP` is unset. New scripts
should prefer `BITSCOOP`, so BitScoop roots cannot be changed accidentally by
an existing Scoop configuration.

## Bundled tools

The x64 release includes Microsoft's native TypeScript 7.0.2 compiler and its
standard library declarations. It runs directly from BitScoop, including on
machines without Node.js or npm. Run these commands from a TypeScript project:

```powershell
bitscoop tsc --version
bitscoop tsc --project tsconfig.json --noEmit
bitscoop tsc --project tsconfig.json
```

BitScoop forwards compiler options, diagnostics, and the compiler exit code.
The release builder verifies the Windows x64 npm archive against its pinned SHA-512 digest.

The x64 bundle includes native `uv.exe` and `uvx.exe` binaries from upstream
Astral uv 0.13.9. Run them through the BitScoop launcher:

```powershell
bitscoop uv --version
bitscoop uvx <tool>
```

BitScoop also provides `bitscoop rustup` for persisted Rust toolchain,
component, target, override, and Darbot toolchain operations, and
`bitscoop mxc` for Microsoft eXecution Container (MXC) process isolation.
Install the corresponding `rustup` and `mxc` bucket apps before using those
integrations. A Rust command can use an MXC container with:

```powershell
bitscoop rustup mxc -- cargo build
```

## License

See [LICENSE](LICENSE). Bundled Astral uv license notices are under
`supporting\uv`. The TypeScript license and third-party notices are under
`supporting\typescript`.
