//! Windows console entry point for the release bundle.
use std::env;
use std::ffi::{OsStr, OsString};
use std::io;
use std::process::{self, Command};

fn run() -> io::Result<i32> {
    let executable = env::current_exe()?;
    let bin = executable.parent().expect("executable has a parent directory");
    let mut args = env::args_os().skip(1);
    let first = args.next();
    let mut child = match first.as_deref() {
        Some(name) if name == OsStr::new("tsc") => {
            Command::new(bin.join("../supporting/typescript/lib/tsc.exe"))
        }
        Some(name) if name == OsStr::new("uv") || name == OsStr::new("uvx") => {
            let mut name = OsString::from(name);
            name.push(".exe");
            Command::new(bin.join("../supporting/uv").join(name))
        }
        _ => {
            let system_root = env::var_os("SystemRoot")
                .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "SystemRoot is unset"))?;
            let powershell = std::path::PathBuf::from(system_root)
                .join("System32/WindowsPowerShell/v1.0/powershell.exe");
            let mut cmd = Command::new(powershell);
            cmd.args(["-NoLogo", "-NoProfile", "-File"]).arg(bin.join("bitscoop.ps1"));
            if let Some(arg) = first {
                cmd.arg(arg);
            }
            cmd
        }
    };
    Ok(child.args(args).status()?.code().unwrap_or(1))
}

fn main() {
    match run() {
        Ok(code) => process::exit(code),
        Err(err) => {
            eprintln!("bitscoop: {err}");
            process::exit(1);
        }
    }
}
