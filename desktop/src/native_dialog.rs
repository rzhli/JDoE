//! System file dialogs. Arguments go directly to KDE/GNOME helpers, never a shell.
use std::{
    ffi::OsString,
    io::Read,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Desktop {
    Kde,
    Gtk,
}

#[derive(Clone)]
pub struct Helper {
    pub program: PathBuf,
    pub desktop: Desktop,
}

pub struct Request {
    pub title: String,
    pub initial: PathBuf,
    pub save: bool,
    pub filters: Vec<(String, Vec<String>)>,
}

pub enum Outcome {
    Selected(PathBuf),
    Cancelled,
    Confirmed,
}

pub struct Dialog {
    child: Option<Child>,
    confirmation: bool,
    diagnostics: Option<std::thread::JoinHandle<String>>,
}

impl Helper {
    pub fn find() -> Option<Self> {
        let paths = std::env::var_os("PATH")?;
        let kde = std::env::var("XDG_CURRENT_DESKTOP")
            .unwrap_or_default()
            .to_uppercase()
            .contains("KDE");
        let choices = if kde {
            [("kdialog", Desktop::Kde), ("zenity", Desktop::Gtk)]
        } else {
            [("zenity", Desktop::Gtk), ("kdialog", Desktop::Kde)]
        };
        for (program, desktop) in choices {
            for dir in std::env::split_paths(&paths) {
                let path = dir.join(program);
                if path.is_file() {
                    return Some(Self {
                        program: path,
                        desktop,
                    });
                }
            }
        }
        None
    }

    fn base(&self, title: &str) -> Vec<OsString> {
        let mut args = vec![
            OsString::from("--title"),
            OsString::from(format!("QingFeng — {title}")),
        ];
        if self.desktop == Desktop::Kde {
            args.extend([
                "--desktopfile".into(),
                "org.qingfeng.QingFeng".into(),
                "--icon".into(),
                Path::new(env!("CARGO_MANIFEST_DIR"))
                    .join("assets/qingfeng-256.png")
                    .into_os_string(),
            ]);
        }
        args
    }

    pub fn arguments(&self, request: &Request) -> Vec<OsString> {
        let mut args = self.base(&request.title);
        match self.desktop {
            Desktop::Kde => {
                args.push(
                    if request.save {
                        "--getsavefilename"
                    } else {
                        "--getopenfilename"
                    }
                    .into(),
                );
                args.push(request.initial.clone().into_os_string());
                args.push(
                    request
                        .filters
                        .iter()
                        .map(|(name, patterns)| format!("{}|{}", patterns.join(" "), name))
                        .collect::<Vec<_>>()
                        .join("\n")
                        .into(),
                );
            }
            Desktop::Gtk => {
                args.push("--file-selection".into());
                args.push(format!("--filename={}", request.initial.display()).into());
                if request.save {
                    args.push("--save".into());
                }
                for (name, patterns) in &request.filters {
                    args.push(format!("--file-filter={name} | {}", patterns.join(" ")).into());
                }
            }
        }
        args
    }

    pub fn open(&self, request: &Request) -> Result<Dialog, String> {
        self.spawn(self.arguments(request), false)
    }

    pub fn confirm(&self, title: &str, message: &str) -> Result<Dialog, String> {
        let mut args = self.base(title);
        match self.desktop {
            Desktop::Kde => args.extend(["--warningyesno".into(), message.into()]),
            Desktop::Gtk => args.extend(["--question".into(), format!("--text={message}").into()]),
        }
        self.spawn(args, true)
    }

    fn spawn(&self, args: Vec<OsString>, confirmation: bool) -> Result<Dialog, String> {
        let mut child = Command::new(&self.program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| e.to_string())?;
        // Drain stderr independently so verbose desktop helpers cannot block.
        // Keep a bounded diagnostic for launch failures (which may also exit 1).
        let mut stderr = child.stderr.take().unwrap();
        let diagnostics = std::thread::spawn(move || {
            let mut message = Vec::new();
            let _ = stderr.by_ref().take(8192).read_to_end(&mut message);
            let _ = std::io::copy(&mut stderr, &mut std::io::sink());
            String::from_utf8_lossy(&message).trim().to_owned()
        });
        Ok(Dialog {
            child: Some(child),
            confirmation,
            diagnostics: Some(diagnostics),
        })
    }
}

impl Dialog {
    /// A single local filename is bounded by the filesystem path limit and fits
    /// in the stdout pipe. Poll without blocking the application/UI thread.
    pub fn poll(&mut self) -> Option<Result<Outcome, String>> {
        match self.child.as_mut()?.try_wait() {
            Ok(None) => None,
            Err(e) => Some(Err(e.to_string())),
            Ok(Some(_)) => Some(
                self.child
                    .take()
                    .unwrap()
                    .wait_with_output()
                    .map_err(|e| e.to_string())
                    .and_then(|output| {
                        let diagnostic = self
                            .diagnostics
                            .take()
                            .and_then(|reader| reader.join().ok())
                            .unwrap_or_default();
                        if output.status.code() == Some(1) && diagnostic.is_empty() {
                            return Ok(Outcome::Cancelled);
                        }
                        if !output.status.success() {
                            return Err(format!(
                                "System dialog exited with {}{}{}",
                                output.status,
                                if diagnostic.is_empty() { "" } else { ": " },
                                diagnostic
                            ));
                        }
                        if self.confirmation {
                            return Ok(Outcome::Confirmed);
                        }
                        let text = String::from_utf8(output.stdout)
                            .map_err(|_| "The selected filename is not UTF-8.".to_owned())?;
                        // Remove only the helper's terminator. Spaces and embedded line
                        // breaks are valid in real paths (including the bioprocess case).
                        let path = text
                            .strip_suffix("\r\n")
                            .or_else(|| text.strip_suffix('\n'))
                            .unwrap_or(&text);
                        if path.is_empty() {
                            Ok(Outcome::Cancelled)
                        } else {
                            Ok(Outcome::Selected(PathBuf::from(path)))
                        }
                    }),
            ),
        }
    }
}

impl Drop for Dialog {
    fn drop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

#[cfg(all(test, unix))]
pub(crate) fn test_helper(path: &Path, exit: u8, confirm: u8) -> (PathBuf, Helper) {
    use std::os::unix::fs::PermissionsExt;
    let dir = std::env::temp_dir().join(format!(
        "qingfeng-native-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let program = dir.join("dialog.py");
    let literal = serde_json::to_string(&path.to_string_lossy()).unwrap();
    let log = serde_json::to_string(&dir.join("calls.jsonl").to_string_lossy()).unwrap();
    std::fs::write(&program, format!("#!/usr/bin/python3\nimport sys,json\nwith open({log},'a') as f: f.write(json.dumps(sys.argv)+'\\n')\nif '--warningyesno' in sys.argv: sys.exit({confirm})\nsys.stdout.write({literal}+'\\n')\nsys.exit({exit})\n")).unwrap();
    std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
    (
        dir,
        Helper {
            program,
            desktop: Desktop::Kde,
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    #[ignore = "requires installed kdialog; QT_QPA_PLATFORM=offscreen permits headless validation"]
    fn real_kde_augmentation_dialog_accepts_arguments_and_stays_open() {
        let helper = Helper {
            program: "/usr/bin/kdialog".into(),
            desktop: Desktop::Kde,
        };
        let mut dialog = helper
            .open(&Request {
                title: "扩充设计 — 打开数据文件".into(),
                initial: Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/"),
                save: false,
                filters: vec![(
                    "数据文件".into(),
                    vec!["*.qf".into(), "*.jmp".into(), "*.csv".into()],
                )],
            })
            .unwrap();
        for _ in 0..40 {
            match dialog.poll() {
                None => {}
                Some(Err(error)) => panic!("KDE dialog failed: {error}"),
                Some(Ok(_)) => panic!("KDE dialog closed without user input"),
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
    }
    #[test]
    fn native_arguments_keep_paths_literal_and_support_both_desktops() {
        let request = Request {
            title: "选择数据".into(),
            initial: PathBuf::from("/tmp/a $(touch should-not-exist)\nquoted \"name\".jmp"),
            save: false,
            filters: vec![("Data".into(), vec!["*.jmp".into(), "*.qf".into()])],
        };
        let kde = Helper {
            program: "/usr/bin/kdialog".into(),
            desktop: Desktop::Kde,
        };
        let args = kde.arguments(&request);
        assert!(args.contains(&request.initial.clone().into_os_string()));
        assert!(args.contains(&OsString::from("*.jmp *.qf|Data")));
        assert!(args.contains(&OsString::from("org.qingfeng.QingFeng")));
        assert!(!args.contains(&OsString::from("--qwindowicon")));
        let gtk = Helper {
            program: "/usr/bin/zenity".into(),
            desktop: Desktop::Gtk,
        };
        let args = gtk.arguments(&Request {
            save: true,
            ..request
        });
        assert!(args.contains(&OsString::from("--save")));
        assert!(args.contains(&OsString::from("--file-filter=Data | *.jmp *.qf")));
    }
}
