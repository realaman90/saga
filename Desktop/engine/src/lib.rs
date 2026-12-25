//! Saga's rules decide which step is allowed next. They are written once, in `Engine/`, and the Mac
//! app runs the same script. Here it gets a small JavaScript engine of its own for each task.
//!
//! The script can't reach anything: no files, no internet, no windows and no keys. It takes and
//! gives text. Whatever it can't answer in time, or answers with an error, ends the task.

use std::fmt;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use rquickjs::function::Args;
use rquickjs::{CatchResultExt, Context, Function, Object, Runtime};

/// How long the rules may think about one message.
const PATIENCE: Duration = Duration::from_secs(5);
const MEMORY: usize = 256 << 20;
/// Well inside the 2 MB that a thread of Rust has. Windows gives a program's first thread only 1 MB,
/// so the rules don't belong there.
const STACK: usize = 1 << 20;

/// The rules refused, or the script broke. Either way nothing may be done.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Refused(pub String);

impl fmt::Display for Refused {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.0)
    }
}
impl std::error::Error for Refused {}

/// One task. Make a new one for each request, as the Mac app does.
pub struct Engine {
    context: Context,
    _runtime: Runtime,
    born: Instant,
    /// When the script has to be finished, in thousandths of a second after `born`. 0: it isn't running.
    until: Arc<AtomicU64>,
}

impl Engine {
    /// `script` is `.build/policy.js`, made by `npm run engine`.
    pub fn new(script: &str) -> Result<Self, Refused> {
        let runtime = Runtime::new().map_err(broken)?;
        runtime.set_memory_limit(MEMORY);
        runtime.set_max_stack_size(STACK);
        let born = Instant::now();
        let until = Arc::new(AtomicU64::new(0));
        let limit = until.clone();
        runtime.set_interrupt_handler(Some(Box::new(move || {
            let end = limit.load(Ordering::Relaxed);
            end != 0 && born.elapsed().as_millis() as u64 > end
        })));
        let context = Context::full(&runtime).map_err(broken)?;
        let engine = Self { context, _runtime: runtime, born, until };
        engine.timed(|| engine.context.with(|js| js.eval::<(), _>(script).catch(&js).map_err(broken)))?;
        Ok(engine)
    }

    /// Begins the task. `request` is JSON, with `platform` saying which system this is.
    pub fn start(&self, request: &str) -> Result<(), Refused> {
        self.call("start", &[request]).map(drop)
    }

    /// What the rules want next: a question for the model, a step for the app, or the end.
    pub fn take(&self) -> Result<Option<String>, Refused> {
        self.timed(|| {
            self.settle()?;
            Ok(self.call("take", &[])?.filter(|message| !message.is_empty()))
        })
    }

    /// The answer to what was taken last.
    pub fn supply(&self, answer: &str) -> Result<(), Refused> {
        self.call("supply", &[answer]).map(drop)
    }

    /// Lets the script finish what it began. `take` does this by itself.
    pub fn settle(&self) -> Result<(), Refused> {
        self.timed(|| {
            self.context.with(|js| js.drain_jobs().map_err(|_| Refused("the rules stopped".into())))?;
            Ok(())
        })
    }

    /// Calls a function of the script by name. Only text and yes or no come back.
    pub fn call(&self, name: &str, given: &[&str]) -> Result<Option<String>, Refused> {
        self.timed(|| {
            self.context.with(|js| {
                let run = || {
                    let saga: Object = js.globals().get("Saga")?;
                    let function: Function = saga.get(name)?;
                    let mut args = Args::new(js.clone(), given.len());
                    for text in given {
                        args.push_arg(*text)?;
                    }
                    let value: rquickjs::Value = function.call_arg(args)?;
                    Ok(match (value.as_string(), value.as_bool()) {
                        (Some(text), _) => Some(text.to_string()?),
                        (None, Some(yes)) => Some(yes.to_string()),
                        _ => None,
                    })
                };
                run().catch(&js).map_err(broken)
            })
        })
    }

    fn timed<T>(&self, work: impl FnOnce() -> Result<T, Refused>) -> Result<T, Refused> {
        // Already on the clock: the parts of one message share its time.
        if self.until.load(Ordering::Relaxed) != 0 {
            return work();
        }
        let end = (self.born.elapsed() + PATIENCE).as_millis() as u64;
        self.until.store(end, Ordering::Relaxed);
        let done = work();
        self.until.store(0, Ordering::Relaxed);
        // The clock is only looked at between steps of the script, and one step can be long.
        if self.born.elapsed().as_millis() as u64 > end {
            return Err(Refused("the rules took too long".into()));
        }
        done
    }
}

fn broken(error: impl fmt::Display) -> Refused {
    Refused(error.to_string())
}
