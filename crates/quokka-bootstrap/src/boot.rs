//! Bringing the system up: primitives, then the prelude.
//!
//! A Lisp that can only run what its evaluator understands is a Lisp whose
//! vocabulary is fixed by whoever wrote the evaluator. The prelude is the
//! first place that stops being true — `lisp/prelude.lisp` is interpreted at
//! boot, and from then on `defun`, `when`, `cond`, `and` and `or` exist
//! without the Rust core knowing anything about them.
//!
//! # Why the source is compiled in
//!
//! The obvious way to load a prelude is to read it from disk. That is wrong
//! here, twice over:
//!
//! - Rule 2 says the core VM crate has no host dependencies — no `std::fs`.
//!   A prelude that needs a filesystem is a prelude the browser cannot have.
//! - Rule 2 also says every commit builds for `wasm32`, where "the file next
//!   to the binary" is not a thing that exists.
//!
//! So the text is baked into the binary with [`include_str!`]. The VM carries
//! its own Lisp. Natively and in the browser it is the same bytes, which also
//! means the two cannot drift apart.
//!
//! **This is scaffolding with a demolition date.** Phase 1 saves an image, and
//! an image already contains the prelude's effects — the symbols, the macro
//! objects, the closures — so booting from an image will skip this module
//! entirely. Interpreting the prelude at every start is what you do until you
//! can save the result of having done it once. That is the same shape as the
//! bootstrap itself (see `book/src/the-bootstrap.md`): do the slow thing once,
//! keep the answer, never do it again.
//!
//! # Why it is not part of `Heap::new`
//!
//! Booting allocates, and tests of the heap and the collector want a heap with
//! nothing in it. Keeping them separate also keeps the bootstrap honest: the
//! prelude is evaluated by the same evaluator, through the same primitives,
//! that user code uses. There is no privileged path, and if the prelude needs
//! something the language cannot express, that is a fact worth finding out.

use crate::eval::eval_now;
use crate::reader::{ReadError, Reader};
use quokka_vm::error::EvalError;
use quokka_vm::heap::Mutation;
use quokka_vm::heap::ObjectType;
use quokka_vm::primitives;

/// The prelude source, compiled into the binary.
///
/// Changing `lisp/prelude.lisp` therefore forces a rebuild, which is correct:
/// it is part of the system, not configuration.
pub const PRELUDE: &str = include_str!("../../../lisp/prelude.lisp");

/// The compiler, in the order its files must be read.
///
/// **Not loaded at boot.** The prelude is interpreted every time a heap is
/// prepared, because it defines `defun` and nothing works without it. The
/// compiler is interpreted *once*, to build an image, and after that it is
/// compiled code inside that image — so making every REPL start interpret it
/// would be paying for something that start is not going to use.
///
/// Listed rather than discovered, because there is no `load` yet and the
/// order matters. `scripts/check-compiler.sh` fails if a file in
/// `lisp/compiler/` is missing from here, for the same reason
/// `check-differential.sh` exists: a source file nobody loads is worse than
/// no source file.
pub const COMPILER: &[(&str, &str)] = &[(
    "compile.lisp",
    include_str!("../../../lisp/compiler/compile.lisp"),
)];

/// The tier-1 library, in the order its files must be loaded (#39).
///
/// A third body of Lisp, after the prelude and the compiler, and different
/// from both: it is **never interpreted**. The prelude and the compiler stay
/// tier 0 because the interpreter has to run them (rule 5); the library is
/// tier 1, and is loaded into the compiled world by the image's own compiler
/// once [`build_image`] has built it — so it may use tier-1 features itself.
/// `scripts/check-compiler.sh` fails if a file in `lisp/library/` is missing
/// from here.
///
/// **A file may use only what an earlier file defined, where it is used
/// while loading.** A function body may call anything, since by the time it
/// runs the whole library is there. A *macro* is different: `(push x y)` in
/// a file loaded before `setf.lisp` compiles as a call to a function named
/// `push`, silently. So a file must not use a macro, or a `setf` place, that
/// a later file defines — call the setter instead. And a function the
/// compiler itself calls (`member`, `last`) is live the moment it is
/// redefined: what its new definition calls must already exist.
///
/// **`packages.lisp` must stay last** while the Rust reader reads the library:
/// its final form adopts every symbol in the system table into a package
/// (#43), and only symbols that exist then are adopted.
pub const LIBRARY: &[(&str, &str)] = &[
    (
        "specials.lisp",
        include_str!("../../../lisp/library/specials.lisp"),
    ),
    (
        "cl-symbols.lisp",
        include_str!("../../../lisp/library/cl-symbols.lisp"),
    ),
    (
        "numbers.lisp",
        include_str!("../../../lisp/library/numbers.lisp"),
    ),
    (
        "operators.lisp",
        include_str!("../../../lisp/library/operators.lisp"),
    ),
    ("setf.lisp", include_str!("../../../lisp/library/setf.lisp")),
    (
        "lists.lisp",
        include_str!("../../../lisp/library/lists.lisp"),
    ),
    (
        "symbols.lisp",
        include_str!("../../../lisp/library/symbols.lisp"),
    ),
    (
        "sequences.lisp",
        include_str!("../../../lisp/library/sequences.lisp"),
    ),
    (
        "hash-tables.lisp",
        include_str!("../../../lisp/library/hash-tables.lisp"),
    ),
    (
        "strings.lisp",
        include_str!("../../../lisp/library/strings.lisp"),
    ),
    (
        "arrays.lisp",
        include_str!("../../../lisp/library/arrays.lisp"),
    ),
    (
        "structures.lisp",
        include_str!("../../../lisp/library/structures.lisp"),
    ),
    (
        "integers.lisp",
        include_str!("../../../lisp/library/integers.lisp"),
    ),
    (
        "floats.lisp",
        include_str!("../../../lisp/library/floats.lisp"),
    ),
    (
        "ratios.lisp",
        include_str!("../../../lisp/library/ratios.lisp"),
    ),
    (
        "random.lisp",
        include_str!("../../../lisp/library/random.lisp"),
    ),
    (
        "types.lisp",
        include_str!("../../../lisp/library/types.lisp"),
    ),
    (
        "type-algebra.lisp",
        include_str!("../../../lisp/library/type-algebra.lisp"),
    ),
    ("clos.lisp", include_str!("../../../lisp/library/clos.lisp")),
    (
        "generic-functions.lisp",
        include_str!("../../../lisp/library/generic-functions.lisp"),
    ),
    ("mop.lisp", include_str!("../../../lisp/library/mop.lisp")),
    (
        "gray-streams.lisp",
        include_str!("../../../lisp/library/gray-streams.lisp"),
    ),
    (
        "char-names.lisp",
        include_str!("../../../lisp/library/char-names.lisp"),
    ),
    (
        "reader.lisp",
        include_str!("../../../lisp/library/reader.lisp"),
    ),
    (
        "printer.lisp",
        include_str!("../../../lisp/library/printer.lisp"),
    ),
    (
        "format.lisp",
        include_str!("../../../lisp/library/format.lisp"),
    ),
    (
        "describe.lisp",
        include_str!("../../../lisp/library/describe.lisp"),
    ),
    (
        "conditions.lisp",
        include_str!("../../../lisp/library/conditions.lisp"),
    ),
    ("loop.lisp", include_str!("../../../lisp/library/loop.lisp")),
    (
        "definitions.lisp",
        include_str!("../../../lisp/library/definitions.lisp"),
    ),
    (
        "documentation.lisp",
        include_str!("../../../lisp/library/documentation.lisp"),
    ),
    (
        "frames.lisp",
        include_str!("../../../lisp/library/frames.lisp"),
    ),
    (
        "debugger.lisp",
        include_str!("../../../lisp/library/debugger.lisp"),
    ),
    (
        "threads.lisp",
        include_str!("../../../lisp/library/threads.lisp"),
    ),
    (
        "channels.lisp",
        include_str!("../../../lisp/library/channels.lisp"),
    ),
    ("time.lisp", include_str!("../../../lisp/library/time.lisp")),
    (
        "files.lisp",
        include_str!("../../../lisp/library/files.lisp"),
    ),
    ("eval.lisp", include_str!("../../../lisp/library/eval.lisp")),
    (
        "ui-records.lisp",
        include_str!("../../../lisp/library/ui-records.lisp"),
    ),
    (
        "ui-themes.lisp",
        include_str!("../../../lisp/library/ui-themes.lisp"),
    ),
    (
        "ui-viewers.lisp",
        include_str!("../../../lisp/library/ui-viewers.lisp"),
    ),
    (
        "ui-drawing.lisp",
        include_str!("../../../lisp/library/ui-drawing.lisp"),
    ),
    (
        "ui-presentations.lisp",
        include_str!("../../../lisp/library/ui-presentations.lisp"),
    ),
    (
        "ui-tables.lisp",
        include_str!("../../../lisp/library/ui-tables.lisp"),
    ),
    (
        "ui-commands.lisp",
        include_str!("../../../lisp/library/ui-commands.lisp"),
    ),
    (
        "ui-fields.lisp",
        include_str!("../../../lisp/library/ui-fields.lisp"),
    ),
    (
        "ui-layouts.lisp",
        include_str!("../../../lisp/library/ui-layouts.lisp"),
    ),
    (
        "ui-desktops.lisp",
        include_str!("../../../lisp/library/ui-desktops.lisp"),
    ),
    (
        "ui-editing.lisp",
        include_str!("../../../lisp/library/ui-editing.lisp"),
    ),
    (
        "listener.lisp",
        include_str!("../../../lisp/library/listener.lisp"),
    ),
    (
        "inspector.lisp",
        include_str!("../../../lisp/library/inspector.lisp"),
    ),
    (
        "definition-editor.lisp",
        include_str!("../../../lisp/library/definition-editor.lisp"),
    ),
    (
        "systems.lisp",
        include_str!("../../../lisp/library/systems.lisp"),
    ),
    (
        "browser.lisp",
        include_str!("../../../lisp/library/browser.lisp"),
    ),
    (
        "package-text.lisp",
        include_str!("../../../lisp/library/package-text.lisp"),
    ),
    ("help.lisp", include_str!("../../../lisp/library/help.lisp")),
    (
        "history.lisp",
        include_str!("../../../lisp/library/history.lisp"),
    ),
    (
        "debugger-viewer.lisp",
        include_str!("../../../lisp/library/debugger-viewer.lisp"),
    ),
    (
        "stores.lisp",
        include_str!("../../../lisp/library/stores.lisp"),
    ),
    (
        "kept-data.lisp",
        include_str!("../../../lisp/library/kept-data.lisp"),
    ),
    (
        "export.lisp",
        include_str!("../../../lisp/library/export.lisp"),
    ),
    (
        "file-sync.lisp",
        include_str!("../../../lisp/library/file-sync.lisp"),
    ),
    (
        "journals.lisp",
        include_str!("../../../lisp/library/journals.lisp"),
    ),
    (
        "rebuild.lisp",
        include_str!("../../../lisp/library/rebuild.lisp"),
    ),
    (
        "packages.lisp",
        include_str!("../../../lisp/library/packages.lisp"),
    ),
];

/// The library's files that are the environment, a programmer's tools, and
/// not part of what a program runs on. An exported application's world
/// ([`World::Application`], #329) is built without them.
///
/// No other file may call what one of these defines: the platform reaches the
/// environment through variables that are nil without it (`%loop-start-function`
/// and its neighbours in `ui-viewers.lisp`).
/// `an_application_world_calls_nothing_it_lacks` holds that.
pub const ENVIRONMENT: &[&str] = &[
    "listener.lisp",
    "inspector.lisp",
    "definition-editor.lisp",
    "browser.lisp",
    "package-text.lisp",
    "help.lisp",
    "history.lisp",
    "debugger-viewer.lisp",
    "export.lisp",
    "file-sync.lisp",
    "journals.lisp",
    "rebuild.lisp",
];

/// What an application's world has in place of [`ENVIRONMENT`].
const APPLICATION: (&str, &str) = (
    "application.lisp",
    include_str!("../../../lisp/library/application.lisp"),
);

/// Which world the cold build makes.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum World {
    /// Quokka: the whole library, and the text of every definition in it.
    Environment,
    /// What an application is exported into: the library without the
    /// environment, and without the texts, which only the environment shows.
    Application,
}

/// The library's files WORLD is made of, in the order they are loaded.
pub fn library_of(world: World) -> Vec<(&'static str, &'static str)> {
    if world == World::Environment {
        return LIBRARY.to_vec();
    }
    let mut files: Vec<_> = LIBRARY
        .iter()
        .copied()
        .filter(|(name, _)| !ENVIRONMENT.contains(name))
        .collect();
    // Before the last file, `packages.lisp`, which gives every symbol so far
    // its package.
    files.insert(files.len() - 1, APPLICATION);
    files
}

/// Load the compiler into a heap that already has the prelude.
///
/// Separate from [`install`] on purpose: see [`COMPILER`]. A REPL does not
/// call this unless asked to; the image builder and the tests do.
pub fn install_compiler(heap: &mut quokka_vm::heap::Heap) -> Result<(), BootError> {
    for (_file, source) in COMPILER {
        load(heap, source)?;
    }
    Ok(())
}

/// How many evaluator steps one prelude form may take.
///
/// Generous, and bounded anyway. A prelude form that does not finish is a bug
/// in the prelude, and an infinite loop at boot would be hard to diagnose from
/// a browser console.
const BOOT_BUDGET: u64 = 10_000_000;

/// How many steps the cold build runs before the heap may collect.
///
/// Two thousand, as a host would give, except under GC torture, which
/// collects and verifies the whole heap at the end of every slice. The
/// build has grown with the library to several hundred million steps, and
/// since the system's definitions keep their text (#151) the heap it
/// collects is over five megabytes; at two thousand a slice one torture
/// build took about 25 minutes, and the check made four of them. Fifty
/// thousand is still thousands of collections at arbitrary points, which is
/// what torture is for; the rebuild tests chose the same for the same reason
/// (`SLICE` in `tests/differential.rs`).
const BOOT_SLICE: u64 = if quokka_vm::heap::TORTURE {
    50_000
} else {
    2_000
};

/// Something went wrong before the system was usable.
///
/// A value rather than a panic, like [`ReadError`], and for the same reason —
/// but unlike a reader error this one is not recoverable: a half-booted system
/// has some of the prelude and not the rest. Callers report it and stop.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BootError {
    /// The prelude did not parse.
    Read(ReadError),
    /// A built image still contains interpreted code: closures or macros
    /// whose bodies are not compiled. See [`build_image`].
    Interpreted {
        /// How many.
        count: usize,
        /// The symbols whose function cell holds one.
        names: Vec<String>,
    },
    /// A prelude form signalled.
    Eval {
        /// Which form, counting from 1, so the file can be found by eye.
        form: usize,
        /// What went wrong.
        error: EvalError,
    },
    /// A form of a library file signalled while the world was built. The
    /// file is named: the message used to say "prelude form" for these too,
    /// and a number with no file is a long hunt through forty files.
    Library {
        /// The file, as `boot::LIBRARY` names it.
        file: &'static str,
        /// Which form of it, counting from 1.
        form: usize,
        /// What went wrong.
        error: EvalError,
    },
}

impl core::fmt::Display for BootError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            BootError::Read(e) => write!(f, "the prelude does not read: {e}"),
            BootError::Eval { form, error } => {
                write!(f, "prelude form {form} failed: {error}")
            }
            BootError::Library { file, form, error } => {
                write!(f, "library file {file}, form {form}, failed: {error}")
            }
            BootError::Interpreted { count, names } => write!(
                f,
                "the built image still holds {count} interpreted closures or macros{}",
                if names.is_empty() {
                    String::new()
                } else {
                    format!(", in the function cells of {}", names.join(", "))
                }
            ),
        }
    }
}

/// Read the prelude and evaluate every form, in order.
///
/// Sliced, so the collector runs during a form as well as between them —
/// see [`crate::eval::eval_forms`] and issue #32.
pub fn install(heap: &mut quokka_vm::heap::Heap) -> Result<(), BootError> {
    heap.mutate(primitives::install);
    load(heap, PRELUDE)
}

/// Load one source text, stopping at the first form that fails.
fn load(heap: &mut quokka_vm::heap::Heap, source: &str) -> Result<(), BootError> {
    let mut form_number = 0usize;
    let mut failure = None;
    let read = crate::eval::eval_forms(heap, source, BOOT_BUDGET, BOOT_SLICE, |_mc, result| {
        form_number += 1;
        match result {
            Ok(_) => true,
            Err(error) => {
                failure = Some(BootError::Eval {
                    form: form_number,
                    error,
                });
                false
            }
        }
    });
    if let Err(e) = read {
        return Err(BootError::Read(e));
    }
    match failure {
        Some(e) => Err(e),
        None => Ok(()),
    }
}

/// Install the primitives and the prelude inside an existing mutation.
///
/// The collector cannot run part-way through, so this allocates the whole
/// prelude at once. [`install`] is the one to use; this exists for callers
/// that are already inside a `mutate` and cannot get out of one.
pub fn install_in<'h>(mc: &mut Mutation<'h>) -> Result<(), BootError> {
    primitives::install(mc);
    let chars = Reader::chars_of(PRELUDE);
    let mut reader = Reader::new(&chars);
    let mut form_number = 0usize;
    loop {
        form_number += 1;
        match reader.read(mc) {
            Err(e) => return Err(BootError::Read(e)),
            Ok(None) => return Ok(()),
            Ok(Some(form)) => {
                if let Err(error) = eval_now(mc, form, BOOT_BUDGET) {
                    return Err(BootError::Eval {
                        form: form_number,
                        error,
                    });
                }
            }
        }
    }
}

/// What [`compile_source`] found in a file.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Tally {
    /// Forms handed to `compile-form`, verified, and thrown away.
    pub compiled: usize,
    /// Forms evaluated by the interpreter instead — the macro definitions.
    pub interpreted: usize,
}

/// Compile every form of `source`, without installing any of the results.
///
/// This is the file compiler of #31, and the thing to understand about it is
/// what it deliberately does *not* do.
///
/// # Why nothing is installed
///
/// The obvious file compiler compiles a file and installs what it produces,
/// so that `(defun length ...)` leaves a *compiled* `length` behind. Doing
/// that to the prelude would break the system in the same breath, because the
/// compiler is itself interpreted Lisp and it calls `length`, `reverse`,
/// `second`, `cddr`, `member`, `append` and `apply` — all of them prelude
/// functions. Installing a compiled `length` would hand the interpreter a
/// compiled closure the first time the compiler asked how long a list was,
/// and [`crate::eval`] now refuses one, loudly, by design.
///
/// That is not a limitation to work around. It is #25's rule holding: one
/// evaluator at a time. The way out is not to install into a running
/// interpreter at all, but to compile everything, write the results into an
/// image, and start the *next* session from that image with the bytecode VM
/// already in charge. Installing therefore belongs to phase 1's step D, not
/// here.
///
/// So what this proves is narrower and still worth proving: that the compiler
/// can compile every form of a real file, and that the verifier accepts
/// everything it emits. A compiler that handles the prelude handles something
/// nobody wrote to flatter it.
///
/// # Why macros are evaluated
///
/// A `defmacro` is interpreted rather than compiled, which looks like a
/// special case and is really the same rule again. The compiler expands
/// macros while it compiles, which means it *calls* the expander — from
/// interpreted code. An expander compiled here could not be called, so the
/// next form that used the macro would fail. The expander has to exist, in
/// the interpreter, before the forms that use it are compiled.
///
/// This is the bootstrap rule, and it is the host's job only until the image
/// exists. The REPL was doing it by hand; now there is one copy.
pub fn compile_source(heap: &mut quokka_vm::heap::Heap, source: &str) -> Result<Tally, BootError> {
    let mut tally = Tally::default();
    let mut failure = None;
    let read = compile_each_in(
        heap,
        source,
        Mode::Check,
        |_, form, outcome| match outcome {
            Ok(Handled::Compiled) => {
                tally.compiled += 1;
                true
            }
            Ok(Handled::Evaluated) => {
                tally.interpreted += 1;
                true
            }
            Err(error) => {
                failure = Some(BootError::Eval { form, error });
                false
            }
        },
    );
    if let Err(e) = read {
        return Err(BootError::Read(e));
    }
    match failure {
        Some(e) => Err(e),
        None => Ok(tally),
    }
}

/// Compile each form of `source` with the bootstrap compiler and hand each
/// outcome to `each`, with the heap: for [`Handled::Compiled`] the verified
/// function is in the `Value` register, for [`Handled::Evaluated`] the
/// macro definition's value is. `each` says whether to go on.
///
/// For a host that wants to do something with each function — the
/// bootstrap REPL disassembles and runs it. The host used to carry its own
/// copy of this loop, the quoting of the form and the `defmacro` rule
/// included (#121); the comment on [`compile_source`] said "now there is
/// one copy" while there were two.
pub fn compile_each(
    heap: &mut quokka_vm::heap::Heap,
    source: &str,
    mut each: impl FnMut(&mut quokka_vm::heap::Heap, Result<Handled, EvalError>) -> bool,
) -> Result<(), ReadError> {
    compile_each_in(heap, source, Mode::Check, |heap, _, outcome| {
        each(heap, outcome)
    })
}

/// What a pass over a file did with one form.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Handled {
    /// Compiled, and the verifier accepted every function that came out.
    Compiled,
    /// A macro definition, evaluated by the interpreter instead — see
    /// [`compile_source`] for why.
    Evaluated,
}

/// What a pass over a file is for.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    /// Compile and verify, keep nothing, and evaluate each `defmacro` so the
    /// forms after it can use it — `--compile-file` and the tests.
    Check,
    /// Compile *everything*, `defmacro` included, and keep every function on
    /// `%BUILT` for [`build_image`] to run. The macros the compiler expands
    /// with already exist, interpreted, from the boot.
    Build,
}

/// The symbol whose value holds the functions pass 1 compiled, while pass 2
/// waits to run them. A global so that it is a root: the list must survive
/// the collections that compiling a hundred forms causes.
const BUILT: &str = "%BUILT";

fn compile_each_in<F>(
    heap: &mut quokka_vm::heap::Heap,
    source: &str,
    mode: Mode,
    mut each: F,
) -> Result<(), ReadError>
where
    F: FnMut(&mut quokka_vm::heap::Heap, usize, Result<Handled, EvalError>) -> bool,
{
    use quokka_vm::heap::Register;
    use quokka_vm::value::Value;

    /// What the reader left behind, and what to do about it.
    enum Next {
        Done,
        Unreadable(ReadError),
        /// `(compile-form 'FORM)` is in the register.
        Compile,
        /// The form itself is in the register.
        Interpret,
    }

    let chars = Reader::chars_of(source);
    let mut reader = Reader::new(&chars);
    let mut form_number = 0usize;

    loop {
        form_number += 1;
        let next = heap.mutate(|mc| match reader.read(mc) {
            Err(e) => Next::Unreadable(e),
            Ok(None) => Next::Done,
            Ok(Some(form)) => {
                if mode == Mode::Check && form.is_cons() && mc.symbol_is(mc.car(form), "DEFMACRO") {
                    mc.set_register(Register::Value, form);
                    return Next::Interpret;
                }
                // `(compile-form 'FORM)`. The quote matters: `compile-form`
                // takes the form as data, and without it the form would be
                // evaluated on the way in.
                let quoted = {
                    let quote = mc.intern("QUOTE");
                    let inner = mc.cons(form, Value::NIL);
                    mc.cons(quote, inner)
                };
                let call = {
                    let compile = mc.intern("COMPILE-FORM");
                    let args = mc.cons(quoted, Value::NIL);
                    mc.cons(compile, args)
                };
                mc.set_register(Register::Value, call);
                Next::Compile
            }
        });

        let compiling = match next {
            Next::Done => return Ok(()),
            Next::Unreadable(e) => return Err(e),
            Next::Compile => true,
            Next::Interpret => false,
        };

        // Sliced either way, so the collector runs *during* a form as well as
        // between them. Compiling allocates far more than evaluating does,
        // and #32 is what happens when it cannot — see [`crate::eval`].
        let outcome = match crate::eval::eval_sliced(heap, BOOT_BUDGET, BOOT_SLICE) {
            Err(error) => Err(error),
            Ok(()) if !compiling => Ok(Handled::Evaluated),
            // The verifier is the point. "It compiled" only means the
            // compiler did not signal; "it verifies" means the bytes are a
            // program the machine can run — no jump into the middle of an
            // instruction, no path that underflows, no constant that is not
            // there. Checking here makes a whole file a test of the
            // compiler's output and not merely of its temper.
            Ok(()) => heap.mutate(|mc| {
                let f = mc.register(Register::Value);
                if !f.is_object() || mc.header(f).object_type != ObjectType::Function {
                    return Err(EvalError::Malformed(format!(
                        "compile-form returned {}",
                        quokka_vm::printer::print(mc, f)
                    )));
                }
                quokka_vm::code::verify::function(mc, f)
                    .map_err(|e| EvalError::Malformed(format!("{e:?}")))?;
                if mode == Mode::Build {
                    let built = mc.intern(BUILT);
                    let kept = mc.slot(built, quokka_vm::heap::symbol::VALUE);
                    let kept = if kept == Value::UNBOUND {
                        Value::NIL
                    } else {
                        kept
                    };
                    let kept = mc.cons(f, kept);
                    mc.set_slot(built, quokka_vm::heap::symbol::VALUE, kept);
                }
                Ok(Handled::Compiled)
            }),
        };
        if !each(heap, form_number, outcome) {
            return Ok(());
        }
    }
}

/// What [`build_image`] did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Built {
    /// Forms compiled in pass 1 and run in pass 2.
    pub forms: usize,
}

/// The symbol the cold build hands the system's source files to the world
/// under, `(name . text)` in load order, for `%record-system-definitions`.
const SYSTEM_SOURCES: &str = "%SYSTEM-SOURCES";

/// Build a world in which **everything is compiled**: the prelude, its
/// macros, and the compiler itself (#33).
///
/// The bootstrap's last step, the one chapter 29 said could not happen in a
/// running interpreter and could happen in a heap that is about to be saved.
///
/// 1. Boot as usual: interpret the prelude and the compiler. Every function
///    and macro now exists, interpreted.
/// 2. **Pass 1**: compile every form of both, keeping each verified function.
///    `defmacro` is compiled this time; the interpreted macros from step 1
///    are what the compiler expands with meanwhile.
/// 3. **Pass 2**: run every kept function on the VM, in file order. That is
///    what installs — a compiled `(defun length ...)` stores a compiled
///    closure. Nothing interpreted runs once this begins, and file order
///    means a top-level form only calls what earlier forms have replaced.
/// 4. **The library**: the tier-1 Lisp, compiled and run by the compiler
///    pass 2 installed — the first code this world compiles for itself.
/// 5. **The system's definitions**: every system file's text handed to the
///    world, which records each definition with its text (#151).
/// 6. **Prove it**: collect, then scan the heap. Any closure or macro whose
///    body is not compiled code is a build failure naming who holds it.
///
/// Two passes rather than one because the compiler is itself interpreted Lisp
/// that calls prelude functions: installing a compiled `length` part-way
/// through pass 1 would hand the interpreter a compiled closure on the next
/// form, which it refuses.
pub fn build_image(heap: &mut quokka_vm::heap::Heap) -> Result<Built, BootError> {
    build_world(heap, World::Environment)
}

/// [`build_image`], of either world. An application's skips step 5.
pub fn build_world(heap: &mut quokka_vm::heap::Heap, world: World) -> Result<Built, BootError> {
    use quokka_vm::heap::{symbol, Register};
    use quokka_vm::value::Value;

    install(heap)?;
    install_compiler(heap)?;

    heap.mutate(|mc| {
        let built = mc.intern(BUILT);
        mc.set_slot(built, symbol::VALUE, Value::NIL);
    });

    // Pass 1. The prelude, then the compiler, in the order they were loaded.
    let mut sources = vec![PRELUDE];
    sources.extend(COMPILER.iter().map(|(_, source)| *source));
    let mut forms = 0usize;
    for source in sources {
        let mut failure = None;
        let read = compile_each_in(
            heap,
            source,
            Mode::Build,
            |_, form, outcome| match outcome {
                Ok(_) => {
                    forms += 1;
                    true
                }
                Err(error) => {
                    failure = Some(BootError::Eval { form, error });
                    false
                }
            },
        );
        read.map_err(BootError::Read)?;
        if let Some(e) = failure {
            return Err(e);
        }
    }

    // Pass 2. The list was built by consing, so it is backwards.
    heap.mutate(|mc| {
        let built = mc.intern(BUILT);
        let mut cursor = mc.slot(built, symbol::VALUE);
        let mut in_order = Value::NIL;
        while cursor.is_cons() {
            in_order = mc.cons(mc.car(cursor), in_order);
            cursor = mc.cdr(cursor);
        }
        mc.set_slot(built, symbol::VALUE, in_order);
    });
    let mut host = quokka_vm::host::NullHost::default();
    for form in 1..=forms {
        heap.mutate(|mc| {
            let built = mc.intern(BUILT);
            let list = mc.slot(built, symbol::VALUE);
            mc.set_register(Register::Value, mc.car(list));
            mc.set_slot(built, symbol::VALUE, mc.cdr(list));
        });
        quokka_vm::vm::run_sliced(heap, BOOT_BUDGET, BOOT_SLICE, &mut host)
            .map_err(|error| BootError::Eval { form, error })?;
    }

    // The tier-1 library, compiled and run one form at a time by the
    // compiler just installed — the first code this world compiles for itself.
    for (file, source) in library_of(world) {
        let mut failure = None;
        let mut form = 0usize;
        let read = crate::boot::compile_and_run_forms(
            heap,
            source,
            BOOT_BUDGET,
            BOOT_SLICE,
            &mut host,
            |_mc, outcome| {
                form += 1;
                match outcome {
                    Ok(_) => true,
                    Err(error) => {
                        failure = Some(BootError::Library { file, form, error });
                        false
                    }
                }
            },
        );
        read.map_err(BootError::Read)?;
        if let Some(e) = failure {
            return Err(e);
        }
    }

    if world == World::Environment {
        record_system_definitions(heap, &mut host)?;
    }

    // Leave nothing of the build behind, and then look.
    heap.mutate(|mc| {
        let built = mc.intern(BUILT);
        mc.set_slot(built, symbol::VALUE, Value::UNBOUND);
        mc.set_register(Register::Value, Value::NIL);
    });
    heap.collect();
    let left = heap.interpreted_code();
    if left.count > 0 {
        return Err(BootError::Interpreted {
            count: left.count,
            names: left.names,
        });
    }
    Ok(Built { forms })
}

/// The system's definitions keep their text (#151). Every system file,
/// named as the warm rebuild names it, is read again here, natively,
/// noting where each form begins and ends, and handed to the world as
/// `(name text . ((form start . end) ...))`; the world records each
/// definition's text from those places. Reading the files in the world,
/// with the Lisp reader, would add 15 seconds to every build. Every
/// symbol these forms name was made when the file was first read, so
/// reading again makes none.
fn record_system_definitions(
    heap: &mut quokka_vm::heap::Heap,
    host: &mut quokka_vm::host::NullHost,
) -> Result<(), BootError> {
    use quokka_vm::heap::symbol;
    use quokka_vm::value::Value;
    let read_again = heap.mutate(|mc| -> Result<(), crate::reader::ReadError> {
        let mut sources = Value::NIL;
        let mut files: Vec<(String, &str)> = vec![("lisp/prelude.lisp".to_string(), PRELUDE)];
        files.extend(
            COMPILER
                .iter()
                .map(|(n, t)| (format!("lisp/compiler/{n}"), *t)),
        );
        files.extend(
            LIBRARY
                .iter()
                .map(|(n, t)| (format!("lisp/library/{n}"), *t)),
        );
        for (name, text) in files.into_iter().rev() {
            let chars = crate::reader::Reader::chars_of(text);
            let mut reader = crate::reader::Reader::new(&chars);
            let mut spans = Vec::new();
            loop {
                let start = reader.position();
                match reader.read(mc)? {
                    None => break,
                    Some(form) => spans.push((form, start, reader.position())),
                }
            }
            let mut forms = Value::NIL;
            for (form, start, end) in spans.into_iter().rev() {
                // A source file's offsets are far below a fixnum's limit.
                let at = |n: usize| Value::fixnum(n as i64).unwrap_or(Value::NIL);
                let place = mc.cons(at(start), at(end));
                let span = mc.cons(form, place);
                forms = mc.cons(span, forms);
            }
            let name = mc.alloc_constant_string(&name);
            // Packed, eight characters a word: the sources are 1.3 MB.
            let text = mc.alloc_constant_string(text);
            let rest = mc.cons(text, forms);
            let source = mc.cons(name, rest);
            sources = mc.cons(source, sources);
        }
        let symbol = mc.intern(SYSTEM_SOURCES);
        mc.set_slot(symbol, symbol::VALUE, sources);
        Ok(())
    });
    read_again.map_err(BootError::Read)?;
    let mut failure = None;
    let recorded = crate::boot::compile_and_run_forms(
        heap,
        "(progn (%record-system-definitions %system-sources) (setq %system-sources nil))",
        // Linear in the library: a definition each, some 65,000 steps. It
        // was 20 times a form's budget until phase 6 step C (#301) took the
        // recording past 200 M steps; twice that leaves room to grow.
        BOOT_BUDGET * 40,
        BOOT_SLICE,
        host,
        |_mc, outcome| match outcome {
            Ok(_) => true,
            Err(error) => {
                failure = Some(BootError::Library {
                    file: "definitions.lisp",
                    form: 0,
                    error,
                });
                false
            }
        },
    );
    recorded.map_err(BootError::Read)?;
    if let Some(e) = failure {
        return Err(e);
    }
    Ok(())
}

/// Read every form in `source`, compile it with the image's own compiler,
/// run it, and hand the result to `each`.
///
/// The evaluator of a compiled image, and the bytecode VM's
/// `eval::eval_forms`. Each form is compiled by calling the compiled
/// `compile-form` through [`quokka_vm::vm::call_global`] and run with
/// [`quokka_vm::vm::run_sliced`]; the
/// interpreter is not involved at any point, which is #25's rule finally
/// true of a running system rather than of a plan (#33).
///
/// A compile error is a condition signalled inside `compile-form`, so it
/// arrives here as that form's error, like any other.
pub fn compile_and_run_forms<F>(
    heap: &mut quokka_vm::heap::Heap,
    source: &str,
    budget: u64,
    slice: u64,
    host: &mut dyn quokka_vm::host::Host,
    mut each: F,
) -> Result<(), crate::reader::ReadError>
where
    F: for<'h> FnMut(
        &mut quokka_vm::heap::Mutation<'h>,
        Result<quokka_vm::value::Value<'h>, quokka_vm::error::EvalError>,
    ) -> bool,
{
    use quokka_vm::heap::Register;
    use quokka_vm::vm::{call_global, run_sliced};
    let chars = crate::reader::Reader::chars_of(source);
    let mut reader = crate::reader::Reader::new(&chars);
    loop {
        let read = heap.mutate(|mc| match reader.read(mc) {
            Err(e) => Some(Err(e)),
            Ok(None) => None,
            Ok(Some(form)) => {
                mc.set_register(Register::Value, form);
                Some(Ok(()))
            }
        });
        match read {
            None => return Ok(()),
            Some(Err(e)) => return Err(e),
            Some(Ok(())) => {}
        }
        let outcome = call_global(heap, "COMPILE-FORM", budget, slice, host)
            .and_then(|()| run_sliced(heap, budget, slice, host));
        let carry_on = heap.mutate(|mc| {
            let result = match &outcome {
                Ok(()) => Ok(mc.register(Register::Value)),
                Err(e) => Err(e.clone()),
            };
            each(mc, result)
        });
        if !carry_on {
            return Ok(());
        }
    }
}

#[cfg(test)]
#[path = "unit/boot.rs"]
mod tests;
