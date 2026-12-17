//! The UI owns Rust values only. All Julia values stay rooted on the jlrs thread.
use crate::{
    model::Reply,
    native_bridge,
    payload::{FromValue, Value as Payload},
};
use jlrs::memory::gc::Gc;
use jlrs::memory::target::unrooted::Unrooted;
use jlrs::prelude::*;
use jlrs::runtime::handle::with_stack::{StackHandle, WithStack};
use std::{
    sync::{Arc, OnceLock, mpsc},
    thread,
};

/// Enter a Julia GC-safe region while blocking in Rust (e.g. waiting for UI requests),
/// so background Julia threads (such as optional backend preload) can collect garbage
/// without deadlocking. Leaves the GC-safe region on drop, even across panics.
struct GcSafeGuard(i8);
impl GcSafeGuard {
    unsafe fn enter() -> Self {
        Self(unsafe { Unrooted::gc_safe_enter() })
    }
}
impl Drop for GcSafeGuard {
    fn drop(&mut self) {
        unsafe { Unrooted::gc_safe_leave(self.0) };
    }
}

fn gc_safe_recv<T>(rx: &mpsc::Receiver<T>) -> Result<T, mpsc::RecvError> {
    let _guard = unsafe { GcSafeGuard::enter() };
    rx.recv()
}

/// Start from the verified desktop system image (layered app image preferred,
/// falling back to the dependency image) when the launcher names one.
/// Anything else starts from Julia's own default image.
fn with_system_image(builder: Builder) -> Builder {
    let image = std::env::var_os("QF_SYSIMAGE").filter(|path| !path.is_empty());
    let julia = std::env::var_os("JLRS_JULIA_DIR").filter(|path| !path.is_empty());
    let (Some(image), Some(julia)) = (image, julia) else {
        return builder;
    };
    let binaries = std::path::PathBuf::from(julia).join("bin");
    // The image is built by scripts/sysimage/ from this project's own files;
    // a missing file leaves the builder unchanged.
    match unsafe { builder.image(binaries, std::path::PathBuf::from(&image)) } {
        Ok(builder) => {
            if std::env::var_os("QF_STARTUP_TIMING").is_some() {
                eprintln!("[startup] system image: {}", image.to_string_lossy());
            }
            builder
        }
        Err(builder) => builder,
    }
}

fn dispatch_request(stack: &mut StackHandle<'_>, payload: &Payload) -> Result<Reply, String> {
    stack.scope(|mut frame| {
        let started = std::time::Instant::now();
        let module = Module::main(&frame)
            .submodule(&mut frame, "QingFeng")
            .map_err(|e| e.to_string())?;
        let object_type = module
            .global(&mut frame, "DesktopObject")
            .map_err(|e| e.to_string())?;
        let request = native_bridge::to_julia(&mut frame, object_type, payload, 0)?;
        let dispatch = module
            .global(&mut frame, "desktop_dispatch")
            .map_err(|e| e.to_string())?;
        let prepared = std::time::Instant::now();
        // Fixed Julia entry point; native parameters stay rooted until all result data
        // has been copied into owned Rust structures. No Julia values cross threads.
        let value = unsafe { dispatch.call(&mut frame, [request]) }
            .map_err(|e| format!("Julia dispatch: {e:?}"))?;
        let dispatched = std::time::Instant::now();
        let reply = Reply::from_value(native_bridge::from_julia(
            &mut frame,
            object_type,
            value,
            0,
        )?);
        if std::env::var_os("QF_REQUEST_TIMING").is_some() {
            eprintln!(
                "[request] {} prepare={:.3}s julia={:.3}s response={:.3}s total={:.3}s",
                payload["op"].as_str().unwrap_or(""),
                prepared.duration_since(started).as_secs_f64(),
                dispatched.duration_since(prepared).as_secs_f64(),
                dispatched.elapsed().as_secs_f64(),
                started.elapsed().as_secs_f64()
            );
        }
        reply
    })
}

fn trigger_preload(stack: &mut StackHandle<'_>, all: bool, timing: bool) -> Result<(), String> {
    stack.scope(|mut frame| {
        let started = std::time::Instant::now();
        let expr = if all {
            "string(QingFeng.desktop_preload!(all = true))"
        } else {
            "string(QingFeng.desktop_preload!())"
        };
        let result = unsafe { Value::eval_string(&mut frame, expr) };
        if all && result.is_err() {
            return Err("An optional back end failed to load during preparation.".into());
        }
        if timing {
            match result.map(|value| value.unbox::<String>()) {
                Ok(Ok(Ok(packages))) => eprintln!(
                    "[startup] background preload: {packages} ({:.3}s)",
                    started.elapsed().as_secs_f64()
                ),
                _ => eprintln!(
                    "[startup] background preload: unavailable ({:.3}s)",
                    started.elapsed().as_secs_f64()
                ),
            }
        }
        Ok(())
    })
}

fn load_qf(
    stack: &mut StackHandle<'_>,
    started: std::time::Instant,
    timing: bool,
) -> Result<(), String> {
    if timing {
        eprintln!(
            "[startup] Julia/jlrs runtime: {:.3}s",
            started.elapsed().as_secs_f64()
        );
    }
    let loaded = std::time::Instant::now();
    // The launcher sets JULIA_PROJECT before any threads or Julia are started.
    stack.scope(|mut frame| {
        unsafe { Value::eval_string(&mut frame, "using QingFeng") }
            .map_err(|e| format!("Failed to load QingFeng: {e:?}"))?;
        Ok::<(), String>(())
    })?;
    if timing {
        eprintln!(
            "[startup] using QingFeng: {:.3}s",
            loaded.elapsed().as_secs_f64()
        );
    }
    Ok(())
}

pub struct Event {
    pub op: String,
    pub result: Result<Reply, String>,
}

type Waker = Arc<OnceLock<Box<dyn Fn() + Send + Sync>>>;

pub struct Engine {
    requests: mpsc::Sender<Payload>,
    pub events: mpsc::Receiver<Event>,
    waker: Waker,
}

impl Engine {
    #[cfg(test)]
    pub(crate) fn mock() -> (Self, mpsc::Receiver<Payload>, mpsc::Sender<Event>) {
        let (requests, received) = mpsc::channel();
        let (events, replies) = mpsc::channel();
        (
            Self {
                requests,
                events: replies,
                waker: Waker::default(),
            },
            received,
            events,
        )
    }

    pub fn start() -> (Self, thread::JoinHandle<()>) {
        let (requests, rx) = mpsc::channel::<Payload>();
        let (tx, events) = mpsc::channel();
        let waker = Waker::default();
        let wake = waker.clone();
        let handle = thread::spawn(move || {
            // Results are shown on the frame they arrive, not on the next poll.
            let wake = move || {
                if let Some(wake) = wake.get() {
                    wake();
                }
            };
            let run = || -> Result<(), String> {
                let started = std::time::Instant::now();
                let timing = std::env::var_os("QF_STARTUP_TIMING").is_some();
                let prepare_optional = std::env::var_os("QF_PREPARE_OPTIONAL").is_some();
                let mut julia = with_system_image(
                    Builder::new()
                        .install_jlrs(jlrs::InstallJlrsCore::No)
                        .n_threads(2),
                )
                .start_local()
                .map_err(|e| e.to_string())?;

                julia.with_stack(|mut stack| -> Result<(), String> {
                    load_qf(&mut stack, started, timing)?;
                    if prepare_optional {
                        // Cache preparation loads every optional back end before answering
                        // so their caches exist and any load failure aborts preparation.
                        trigger_preload(&mut stack, true, timing)?;
                    }
                    let mut preloaded = prepare_optional;
                    let mut next_request = gc_safe_recv(&rx).ok();
                    // Serial dispatch makes the Julia Session single-owner even when UI events arrive rapidly.
                    while let Some(request) = next_request {
                        let op = request["op"].as_str().unwrap_or("").to_owned();
                        let result = dispatch_request(&mut stack, &request);
                        if tx.send(Event { op, result }).is_err() {
                            break;
                        }
                        wake();
                        // Drain immediately queued requests before triggering preload so
                        // startup commands (e.g. a queued New/Open or --startup-check) never wait.
                        next_request = match rx.try_recv() {
                            Ok(req) => Some(req),
                            Err(mpsc::TryRecvError::Disconnected) => None,
                            Err(mpsc::TryRecvError::Empty) => {
                                if !preloaded {
                                    preloaded = true;
                                    let _ = trigger_preload(&mut stack, false, timing);
                                }
                                gc_safe_recv(&rx).ok()
                            }
                        };
                    }
                    Ok(())
                })
            };
            if let Err(error) = run() {
                let _ = tx.send(Event {
                    op: "init".into(),
                    result: Err(error),
                });
                wake();
            }
        });
        (
            Self {
                requests,
                events,
                waker,
            },
            handle,
        )
    }

    /// Called from the engine thread after each result is queued for the UI.
    pub fn set_waker(&self, wake: impl Fn() + Send + Sync + 'static) {
        let _ = self.waker.set(Box::new(wake));
    }

    pub fn submit(&self, request: Payload) -> Result<(), String> {
        self.requests.send(request).map_err(|_| {
            "Julia engine is unavailable. Restart QingFeng after checking the startup log.".into()
        })
    }
}

#[cfg(test)]
mod native_tests {
    use super::*;
    use crate::native;

    fn round_trip(stack: &mut StackHandle<'_>, payload: &Payload) -> Result<Payload, String> {
        stack.scope(|mut frame| {
            let module = Module::main(&frame)
                .submodule(&mut frame, "QingFeng")
                .map_err(|e| e.to_string())?;
            let object_type = module
                .global(&mut frame, "DesktopObject")
                .map_err(|e| e.to_string())?;
            let request = native_bridge::to_julia(&mut frame, object_type, payload, 0)?;
            // Keep the fully built native request alive across an explicit full collection.
            unsafe { Value::eval_string(&mut frame, "GC.gc(true)") }
                .map_err(|e| format!("{e:?}"))?;
            let pack = module
                .global(&mut frame, "_desktop_native")
                .map_err(|e| e.to_string())?;
            let response =
                unsafe { pack.call(&mut frame, [request]) }.map_err(|e| format!("{e:?}"))?;
            unsafe { Value::eval_string(&mut frame, "GC.gc(true)") }
                .map_err(|e| format!("{e:?}"))?;
            native_bridge::from_julia(&mut frame, object_type, response, 0)
        })
    }

    #[test]
    #[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
    fn native_values_survive_gc_without_text_conversion() {
        let mut julia = Builder::new()
            .install_jlrs(jlrs::InstallJlrsCore::No)
            .n_threads(2)
            .start_local()
            .unwrap();
        julia.with_stack(|mut stack| {
            load_qf(&mut stack, std::time::Instant::now(), false).unwrap();
            let rows: Vec<_> = (0..1000)
                .map(|i| native!({"id":i,"text":format!("行 {i} \"\\\n\t\0\u{1} 🧪")}))
                .collect();
            let payload = native!({"min":i64::MIN,"max":u64::MAX,"precise":9007199254740993_i64,
                "integer_array":[i64::MIN,9007199254740993_i64,i64::MAX],
                "unsigned_array":[0_u64,u64::MAX],"float_array":[-0.0,1.25,f64::INFINITY],
                "mixed":[null,true,false,1,"1"],"empty_array":[],"empty_object":{},
                "key\0suffix":"value\0suffix","rows":rows});
            for _ in 0..3 {
                let received = round_trip(&mut stack, &payload).unwrap();
                let Payload::Object(fields) = &payload else {
                    unreachable!()
                };
                for (name, expected) in fields {
                    if name == "rows" {
                        let expected = expected.as_array().unwrap();
                        let actual = received[name].as_array().unwrap();
                        assert_eq!(actual.len(), expected.len());
                        for (index, (actual, expected)) in actual.iter().zip(expected).enumerate() {
                            assert_eq!(actual, expected, "row {index}");
                        }
                    } else {
                        assert_eq!(&received[name], expected, "field {name:?}");
                    }
                }
                assert!(
                    received["float_array"][0]
                        .as_f64()
                        .unwrap()
                        .is_sign_negative()
                );
                assert_eq!(received["max"].as_u64(), Some(u64::MAX));
                assert_eq!(received["precise"].as_i64(), Some(9007199254740993));
            }
            let bad = dispatch_request(&mut stack, &native!("{\"op\":\"init\"}")).unwrap();
            assert!(!bad.ok && bad.error.contains("dictionary"));
            let good = dispatch_request(&mut stack, &native!({"op":"init"})).unwrap();
            assert!(good.ok);
            let mut deep = Payload::Null;
            for _ in 0..130 {
                deep = Payload::Array(vec![deep]);
            }
            assert!(
                round_trip(&mut stack, &deep)
                    .unwrap_err()
                    .contains("nesting")
            );
            let recovery = round_trip(&mut stack, &native!({"alive":true})).unwrap();
            assert_eq!(recovery["alive"], true);
        });
    }
}
