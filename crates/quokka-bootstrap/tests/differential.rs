//! Differential tests: the same Lisp, four ways, all agreeing.
//!
//! Each case is an ordinary Common Lisp file in `tests/lisp/` and a baseline
//! beside it. Two different comparisons share those files:
//!
//! - **Quokka against SBCL** catches *we implemented Lisp wrong*. The SBCL leg
//!   runs in CI (`scripts/oracle.sh`) and checks the baselines independently,
//!   so a disagreement is a failing build rather than nothing at all.
//! - **Quokka native against Quokka wasm32** catches *the VM behaves
//!   differently depending on where it runs*. That is this file, run twice —
//!   once natively and once under wasmtime.
//! - **Quokka interpreted against Quokka compiled** catches *the compiler and
//!   the interpreter disagree*. Every file also runs in a compiled world — the
//!   image `boot::build_image` makes — against the same baseline (#38).
//!
//! # Why 99 unit tests do not cover this
//!
//! Every assertion in the unit tests came out of the author's head, so they
//! prove Quokka does what he *believed* Common Lisp does. The Lisp-2 bug is
//! what that is worth: the rules had been read, a chapter explaining them
//! written, and a Lisp-1 implemented anyway.
//!
//! An oracle does not share the misunderstanding. You need not know the right
//! answer — only notice the disagreement.
//!
//! # Why the files are embedded
//!
//! `include_str!` rather than reading at run time, so the test needs no file
//! system. That matters for the wasm leg, which would otherwise depend on
//! wasmtime being given the right directory, and it keeps the core VM crate's
//! tests as free of host assumptions as the crate itself.
//!
//! The cost is that a new file must be listed below. `scripts/check-differential.sh`
//! fails if one is left out, because a test file nobody runs is worse than no
//! test file.

/// Steps one file may take. Generous: the slowest case is `(down 10000)`.
const BUDGET: u64 = 5_000_000;

/// How many steps a slice runs before the heap may collect.
///
/// Two thousand, as a host would give — except under GC torture, which
/// collects *and verifies the whole heap* after every slice. A rebuild is
/// some two hundred million steps, so at two thousand a slice torture did a
/// hundred thousand full collections of a 150,000-word heap in each rebuild
/// test, and those tests were ten of the job's fourteen minutes in CI.
/// Fifty thousand a slice is still four thousand collections a rebuild, at
/// points just as arbitrary; what torture is for, a collector that loses or
/// misplaces something, does not need more.
const SLICE: u64 = if quokka_vm::heap::TORTURE {
    50_000
} else {
    2_000
};

macro_rules! differential_cases {
    ($($name:ident => $stem:literal),* $(,)?) => {
        $(
            #[test]
            fn $name() {
                let source = include_str!(concat!("../../../tests/lisp/", $stem, ".lisp"));
                let expected = include_str!(concat!("../../../tests/lisp/", $stem, ".expected"));
                let actual = quokka_bootstrap::run_forms(source, BUDGET);
                compare($stem, source, expected, &actual);
            }
        )*

        /// **The fourth leg** (#38): the same files, the same baselines, run
        /// in a *compiled* world — the image `boot::build_image` makes, where
        /// the prelude, every macro and the compiler are bytecode and every
        /// form is compiled by that compiler and run on the VM. One baseline,
        /// three implementations: interpreted Quokka, compiled Quokka, SBCL.
        ///
        /// The leg that would have caught #36's `error` drift, where the two
        /// evaluators disagreed for weeks and each passed its own tests.
        mod compiled {
            $(
                #[test]
                fn $name() {
                    let source = include_str!(concat!("../../../tests/lisp/", $stem, ".lisp"));
                    let expected = include_str!(concat!("../../../tests/lisp/", $stem, ".expected"));
                    let actual = super::run_compiled(source);
                    super::compare($stem, source, expected, &actual);
                }
            )*
        }

        /// Every file listed above, for the coverage check in
        /// `scripts/check-differential.sh`.
        #[test]
        fn every_case_is_listed() {
            let listed = [$($stem),*];
            assert!(!listed.is_empty());
        }
    };
}

differential_cases! {
    arithmetic => "arithmetic",
    lists => "lists",
    control => "control",
    functions => "functions",
    scopes => "scopes",
    control_flow => "control-flow",
    macros => "macros",
    prelude => "prelude",
    keywords => "keywords",
    lambda_lists => "lambda-lists",
    destructuring => "destructuring",
    macroexpand => "macroexpand",
    vectors => "vectors",
    hash_tables => "hash-tables",
    conditions => "conditions",
    structures => "structures",
    values => "values",
}

/// **Tier 1**: files that run compiled only (#39). Tier 1 — special
/// variables, packages, the reader in Lisp and the rest — lives in a library
/// the compiled world loads and the interpreter never learns, because the
/// interpreter stays tier 0 (rule 5). So these files have two legs, not
/// three: compiled Quokka and SBCL. Their baselines come from SBCL, through
/// `scripts/oracle.lisp`, since there is no interpreted run to take them from.
macro_rules! tier1_cases {
    ($($name:ident => $stem:literal),* $(,)?) => {
        mod tier1 {
            $(
                #[test]
                fn $name() {
                    let source = include_str!(concat!("../../../tests/lisp/", $stem, ".lisp"));
                    let expected = include_str!(concat!("../../../tests/lisp/", $stem, ".expected"));
                    let actual = super::run_compiled(source);
                    super::compare($stem, source, expected, &actual);
                }
            )*
        }
    };
}

tier1_cases! {
    slot_protocol => "slot-protocol",
    files => "files",
    loop_macro => "loop",
    random_time_documentation => "random-time-documentation",
    documentation_redefined => "documentation-redefined",
    packed_arrays => "packed-arrays",
    specials => "specials",
    read_line => "read-line",
    packages => "packages",
    reader => "reader",
    printer => "printer",
    eval => "eval",
    setf_expanders => "setf-expanders",
    special_operators => "special-operators",
    list_functions => "list-functions",
    sequence_functions => "sequence-functions",
    string_functions => "string-functions",
    format => "format",
    bignums => "bignums",
    floats => "floats",
    first_gaps => "first-gaps",
    symbol_cells => "symbol-cells",
    standard_io_syntax => "standard-io-syntax",
    compile => "compile",
    package_system => "package-system",
    package_locks => "package-locks",
    arrays => "arrays",
    small_functions => "small-functions",
    bit_fields => "bit-fields",
    reader_syntax => "reader-syntax",
    reader_packages => "reader-packages",
    hash_tables_completed => "hash-tables-completed",
    labels_and_limits => "labels-and-limits",
    defstruct_options => "defstruct-options",
    sequence_gaps => "sequence-gaps",
    condition_types => "condition-types",
    macro_lambda_lists => "macro-lambda-lists",
    nil_arrays => "nil-arrays",
    setf_functions => "setf-functions",
    list_gaps => "list-gaps",
    compiler_gaps => "compiler-gaps",
    remaining_gaps => "remaining-gaps",
    ratios => "ratios",
    toplevel_forms => "toplevel-forms",
    review_fixes => "review-fixes",
    types => "types",
    subtypep => "subtypep",
    classes => "classes",
    generic_functions => "generic-functions",
    print_object => "print-object",
    redefinition => "redefinition",
    method_combination => "method-combination",
    mop => "mop",
    gray_streams => "gray-streams",
    class_details => "class-details",
    condition_objects => "condition-objects",
    signalling => "signalling",
    machine_errors => "machine-errors",
    restarts => "restarts",
    missing_names => "missing-names",
}

/// The Lisp reader (#45) reads every source the system is built from exactly
/// as the Rust reader does, printed form for printed form.
///
/// SBCL cannot check this part. It reads backquote into its own internal
/// forms, where Quokka must expand it as `reader.rs::quasiquote` does: step F
/// compiles the compiler with the Lisp reader and expects the bytes the Rust
/// reader's reading produced, and a different expansion would change them
/// without anything being wrong. So the oracle here is the Rust reader, and
/// the input is the largest Lisp there is: the prelude, the compiler and the
/// library.
#[test]
fn the_lisp_reader_reads_the_system_as_the_rust_reader_does() {
    read_the_system_both_ways(Printer::Rust, "the two readers disagree");
}

/// The Lisp printer (#46) writes every form of the system as the Rust printer
/// does: the forms the previous test checked, now printed by `prin1` rather
/// than by `printer.rs`. Until step D switches the differential files to the
/// Lisp printer, this is the broad check on it — every symbol, string,
/// character, number and nesting the system is written in.
#[test]
fn the_lisp_printer_prints_the_system_as_the_rust_printer_does() {
    read_the_system_both_ways(Printer::Lisp, "the two printers disagree");
}

/// Read every form of the prelude, the compiler and the library with the Rust
/// reader and print it with the Rust printer; read it again with the Lisp
/// reader and print it with PRINTER; and insist the two agree.
fn read_the_system_both_ways(printer: Printer, disagree: &str) {
    use quokka_bootstrap::boot::{COMPILER, LIBRARY, PRELUDE};
    let sources = std::iter::once(("prelude.lisp", PRELUDE))
        .chain(COMPILER.iter().copied())
        .chain(LIBRARY.iter().copied());
    for (name, source) in sources {
        let by_rust = read_with_rust(source);
        // A stream over the whole file, then one `read` for each form the Rust
        // reader found, and one more that must meet the end.
        let mut program = format!(
            "(defvar *source* (make-string-input-stream {}))\n",
            lisp_string(source)
        );
        for _ in &by_rust {
            program.push_str("(read *source*)\n");
        }
        program.push_str("(read *source* nil :end)\n");
        let by_lisp = run_compiled_rust_read(&program, printer);
        let by_lisp: Vec<&str> = by_lisp.lines().skip(1).collect();
        for (i, (rust, lisp)) in by_rust.iter().zip(&by_lisp).enumerate() {
            assert_eq!(lisp, rust, "{name}, form {}: {disagree}", i + 1);
        }
        assert_eq!(
            by_lisp.len(),
            by_rust.len() + 1,
            "{name}: a different number of forms"
        );
        assert_eq!(
            by_lisp[by_rust.len()],
            "=> :END",
            "{name}: the Lisp reader did not finish"
        );
    }
}

/// Numbers the Lisp reader reads, and tokens around them that are not
/// numbers and must stay symbols. Ratios are read since #59 (they were
/// refused until then, since reading `1/2` as a symbol would have meant
/// something else once they existed); floats since step M (#17), in every
/// syntax CLHS 2.3.1 gives them.
#[test]
fn the_lisp_reader_reads_ratios_and_floats() {
    let ratios = ["1/2", "-3/4", "+10/3"];
    let floats = [
        "1.5", ".5", "-1.5e3", "1e5", "2d0", "1.e2", "+.5", "1.5s0", "1L-3",
    ];
    let symbols = [
        "1+", "1-", "e5", "1/", "/2", "1.2.3", "+.", "a1.5", "1.5e", "1e+",
    ];
    let mut program = String::new();
    for text in ratios.iter().chain(&floats) {
        program.push_str(&format!("(symbolp (read-from-string \"{text}\"))\n"));
    }
    for text in &symbols {
        program.push_str(&format!("(symbolp (read-from-string \"{text}\"))\n"));
    }
    let out = run_compiled(&program);
    let lines: Vec<&str> = out.lines().collect();
    for (text, line) in ratios.iter().zip(&lines) {
        assert_eq!(*line, "=> NIL", "{text} should read as a ratio");
    }
    let rest = &lines[ratios.len()..];
    for (text, line) in floats.iter().zip(rest) {
        assert_eq!(*line, "=> NIL", "{text} should read as a float");
    }
    for (text, line) in symbols.iter().zip(&rest[floats.len()..]) {
        assert_eq!(*line, "=> T", "{text} should read as a symbol");
    }
}

/// Reading and printing floats, against the bits (#17, decisions 5 and 6).
///
/// For three hundred doubles spread over every exponent, written in the
/// syntaxes CLHS 2.3.1 allows, the Lisp reader must produce exactly the
/// double Rust's own `{:e}` stands for — checked through
/// `integer-decode-float` against the bits — and the Lisp printer's text
/// must read back as the same double. SBCL cannot be the oracle here: the
/// values are random, so there is no baseline to keep.
#[test]
fn floats_read_exactly_and_print_back() {
    // xorshift64: a deterministic stream of bit patterns, no dependency.
    let mut state: u64 = 0x9e37_79b9_7f4a_7c15;
    let mut next = move || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        state
    };
    let mut program = String::new();
    let mut expected = Vec::new();
    while expected.len() < 300 {
        let x = f64::from_bits(next());
        if !x.is_finite() {
            continue;
        }
        let bits = x.to_bits();
        let field = ((bits >> 52) & 0x7ff) as i64;
        let fraction = (bits & ((1 << 52) - 1)) as i64;
        let (m, e) = match (field, fraction) {
            (0, 0) => (0, 0),
            (0, f) => (f, -1074),
            (field, f) => (f | (1 << 52), field - 1075),
        };
        let sign = if bits >> 63 == 0 { 1 } else { -1 };
        // `1.2345e-7` → one of `1.2345e-7`, `1.2345d-7`, `1.2345D-7`.
        let text = format!("{x:e}");
        let marker = ["e", "d", "D"][expected.len() % 3];
        let text = text.replacen('e', marker, 1);
        program.push_str(&format!(
            "(let ((x {text})) (list (multiple-value-list (integer-decode-float x)) \
             (eql x (read-from-string (prin1-to-string x)))))\n"
        ));
        expected.push(format!("=> (({m} {e} {sign}) T)"));
    }
    let out = run_compiled(&program);
    for (line, (want, form)) in out.lines().zip(expected.iter().zip(program.lines())) {
        assert_eq!(line, want, "{form}");
    }
    assert_eq!(out.lines().count(), expected.len());
}

/// Every form of SOURCE as the Rust reader reads it, printed as `run_compiled`
/// prints a result.
fn read_with_rust(source: &str) -> Vec<String> {
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 22).expect("the image loads");
    let chars = quokka_bootstrap::reader::Reader::chars_of(source);
    let mut reader = quokka_bootstrap::reader::Reader::new(&chars);
    heap.mutate(|mc| {
        let mut forms = Vec::new();
        while let Some(form) = reader.read(mc).expect("the Rust reader reads it") {
            forms.push(format!("=> {}", quokka_vm::printer::print(mc, form)));
        }
        forms
    })
}

/// TEXT as a Lisp string literal: `"` and `\` are the only escapes.
fn lisp_string(text: &str) -> String {
    let mut out = String::from("\"");
    for ch in text.chars() {
        if ch == '"' || ch == '\\' {
            out.push('\\');
        }
        out.push(ch);
    }
    out.push('"');
    out
}

/// The compiled world, built once and kept as image bytes; each file loads
/// its own copy, so no file can see what another defined.
fn compiled_image() -> &'static [u8] {
    static IMAGE: std::sync::OnceLock<Vec<u8>> = std::sync::OnceLock::new();
    IMAGE.get_or_init(|| {
        let mut heap = quokka_vm::heap::Heap::new();
        quokka_bootstrap::boot::build_image(&mut heap).unwrap_or_else(|e| panic!("{e}"));
        quokka_vm::image::save(&mut heap)
    })
}

/// The system's source as a rebuilding image asks for it (#48): by the names
/// `rebuild.lisp` uses, answered from the copies the binary embeds for the
/// cold build, which is what a host without files does.
fn embedded_sources() -> Vec<(String, &'static str)> {
    use quokka_bootstrap::boot::{COMPILER, LIBRARY, PRELUDE};
    let mut files = vec![("lisp/prelude.lisp".to_string(), PRELUDE)];
    for (name, text) in COMPILER {
        files.push((format!("lisp/compiler/{name}"), *text));
    }
    for (name, text) in LIBRARY {
        files.push((format!("lisp/library/{name}"), *text));
    }
    files
}

/// Have the world in IMAGE rebuild itself, and save what it becomes.
fn rebuild(image: &[u8]) -> Vec<u8> {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(image, 1 << 22).expect("the image loads");
    let output = std::rc::Rc::new(std::cell::RefCell::new(String::new()));
    let files: Vec<(&'static str, &'static str)> = embedded_sources()
        .into_iter()
        .map(|(name, text)| (&*Box::leak(name.into_boxed_str()), text))
        .collect();
    let mut host = SharedHost(output, files);
    let mut said = Vec::new();
    eval_source(
        &mut heap,
        "(quokka::%rebuild-world)",
        // As `quokka rebuild` gives it (`crates/quokka/src/main.rs`, #75).
        BUDGET * 400,
        SLICE,
        &mut host,
        |outcome| {
            said.push(outcome);
            true
        },
    )
    .expect("the rebuild runs");
    assert_eq!(
        said,
        [Outcome::Values(vec!["(:FORMS 3989 :REPLACED 2823)".into()])],
        "the rebuild did not finish as expected"
    );
    quokka_vm::image::save(&mut heap)
}

/// A warm rebuild keeps every class (#124): it reloads `clos.lisp` while
/// classes and instances are alive, so the bootstrap refills the classes it
/// finds, a class whose slots did not change keeps its wrapper, and an
/// instance made before the rebuild is still an instance of its class. It
/// also reloads `generic-functions.lisp`: a program's method combinations,
/// and generic functions using them or the built-in ones, still work.
#[test]
fn a_rebuild_keeps_classes_and_their_instances() {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 22).expect("the image loads");
    let output = std::rc::Rc::new(std::cell::RefCell::new(String::new()));
    let files: Vec<(&'static str, &'static str)> = embedded_sources()
        .into_iter()
        .map(|(name, text)| (&*Box::leak(name.into_boxed_str()), text))
        .collect();
    let mut host = SharedHost(output, files);
    let mut said = Vec::new();
    eval_source(
        &mut heap,
        "(defclass kept () ((a :initarg :a :reader kept-a))) \
         (defvar *i* (make-instance 'kept :a 1)) \
         (defgeneric area (s)) \
         (defmethod area ((s kept)) (* 10 (kept-a s))) \
         (defmethod print-object ((k kept) s) (write-string \"KEPT\" s)) \
         (defvar *mi* #'make-instance) \
         (defvar *w* (quokka::%class-wrapper (find-class 'standard-object))) \
         (defvar *sc* (find-class 'standard-class)) \
         (defvar *ic* (find-class 'integer)) \
         (defclass moved () ((a :initform 1))) \
         (defvar *m* (make-instance 'moved)) \
         (defclass moved () ((a :initform 1) (b :initform 2))) \
         (define-method-combination tally :operator + :identity-with-one-argument t) \
         (defgeneric tallied (s) (:method-combination tally)) \
         (defmethod tallied tally ((s kept)) 3) \
         (defmethod tallied tally ((s standard-object)) 4) \
         (define-method-combination collect () ((ms *)) \
           `(list ,@(mapcar (lambda (m) `(call-method ,m)) ms))) \
         (defgeneric collected (s) (:method-combination collect)) \
         (defmethod collected :a ((s kept)) :k) \
         (defmethod collected :b ((s standard-object)) :o) \
         (defgeneric summed (s) (:method-combination +)) \
         (defmethod summed + ((s kept)) 5) \
         (list (tallied *i*) (collected *i*) (summed *i*)) \
         (quokka::%rebuild-world) \
         (list (eq *w* (quokka::%class-wrapper (find-class 'standard-object))) \
               (eq *sc* (find-class 'standard-class)) \
               (eq *ic* (find-class 'integer)) \
               (eq (class-of (find-class 'standard-class)) (find-class 'standard-class)) \
               (kept-a *i*) (typep *i* 'kept) (slot-value (make-instance 'kept :a 2) 'a) \
               (eq *mi* #'make-instance) (area *i*) (prin1-to-string *i*) \
               (list (slot-value *m* 'a) (slot-value *m* 'b)) \
               (tallied *i*) (collected *i*) (summed *i*))",
        BUDGET * 400,
        SLICE,
        &mut host,
        |outcome| {
            said.push(outcome);
            true
        },
    )
    .expect("the forms run");
    assert_eq!(
        said.last(),
        Some(&Outcome::Values(vec![
            "(T T T T 1 T 2 T 10 \"KEPT\" (1 2) 7 (:K :O) 5)".into()
        ])),
        "{said:?}"
    );
}

/// Definitions keep their source (#55, phase 3 step C): a defining form
/// evaluated at the top level is recorded with its text, the comments
/// directly above it and at the end of its line, where it came from, and
/// the definition it replaced. Quokka's own, so not against SBCL: SBCL's
/// `function-lambda-expression` answers nil for a compiled function.
#[test]
fn definitions_keep_their_source() {
    let out = run_compiled(
        "(defun sq (x) (* x x)) \
         (quokka::definition-text (quokka::find-definition 'sq)) \
         (function-lambda-expression #'sq) \
         (quokka::%function-name #'sq) \
         (defun sq (x) (* x x x)) \
         (quokka::definition-text (first (quokka::definition-versions (quokka::find-definition 'sq)))) \
         (length (quokka::definition-versions (quokka::find-definition 'sq))) \
         (load (make-string-input-stream \";;; The file's own.

;; Doubles.
(defun twice (x) (* 2 x))
(defvar *dc* 0)   ; a counter
(defun after () 1)
\")) \
         (quokka::definition-text (quokka::find-definition 'twice)) \
         (quokka::definition-text (quokka::find-definition '*dc* :variable)) \
         (quokka::definition-text (quokka::find-definition 'after)) \
         (defmethod dm ((s string)) s) \
         (quokka::definition-kind (quokka::find-definition '(dm nil (string)) :method)) \
         (eval '(defmacro dmm (x) x)) \
         (list (quokka::definition-text (quokka::find-definition 'dmm :macro)) \
               (quokka::definition-kind (quokka::find-definition 'dmm :macro))) \
         (progn (defun in-progn-a () 1) (defun in-progn-b () 2)) \
         (mapcar (lambda (n) (not (null (quokka::find-definition n)))) '(in-progn-a in-progn-b)) \
         (function-lambda-expression #'car) \
         (subseq (quokka::definition-text (quokka::find-definition 'mapcar)) 0 13) \
         (quokka::definition-source (quokka::find-definition 'mapcar)) \
         (second (function-lambda-expression #'mapcar)) \
         (defun early (x) \"Doc.\" (declare (ignorable x)) (if x (return-from early :yes)) :no) \
         (funcall (compile nil (function-lambda-expression #'early)) t) \
         (load (make-string-input-stream (concatenate 'string \";;; head\" (string #\\Return) \"
\" (string #\\Return) \"
;; own\" (string #\\Return) \"
(defun crlf-f () 1)\" (string #\\Return) \"
\"))) \
         (quokka::definition-text (quokka::find-definition 'crlf-f)) \
         (defpackage #:dpk (:use)) \
         (defpackage \"DPK\" (:use)) \
         (length (quokka::definition-versions (quokka::find-definition \"DPK\" :package))) \
         (load (make-string-input-stream \"(defvar *bounded* 1) ; past the end\" 0 20)) \
         (quokka::definition-text (quokka::find-definition '*bounded* :variable)) \
         (third (multiple-value-list (function-lambda-expression (lambda (y) y)))) \
         (load (make-string-input-stream \"(defun nl-a () 1)
;; About nl-b.
(defun nl-b () 2)\")) \
         (list (quokka::definition-text (quokka::find-definition 'nl-a)) \
               (quokka::definition-text (quokka::find-definition 'nl-b))) \
         (handler-bind ((package-error #'continue)) \
           (load (make-string-input-stream \"(defun 1- (number) (- number 1)) ; mine\"))) \
         (mapcar #'quokka::definition-text \
                 (quokka::definition-versions (quokka::find-definition '1-)))",
    );
    assert_eq!(
        out,
        "=> SQ\n=> \"(defun sq (x) (* x x))\"\n=> (LAMBDA (X) (BLOCK SQ (* X X)))\n=> SQ\n=> SQ\n\
         => \"(defun sq (x) (* x x))\"\n=> 1\n=> T\n\
         => \";; Doubles.\n(defun twice (x) (* 2 x))\"\n\
         => \"(defvar *dc* 0)   ; a counter\"\n=> \"(defun after () 1)\"\n\
         => #<STANDARD-METHOD DM (STRING)>\n=> :METHOD\n=> DMM\n=> (NIL :MACRO)\n\
         => IN-PROGN-B\n=> (T T)\n=> NIL\n=> \"(defun mapcar\"\n\
         => \"lisp/library/lists.lisp\"\n=> (FUNCTION LIST &REST QUOKKA::MORE)\n=> EARLY\n=> :YES\n=> T\n\
         => \";; own\r\n(defun crlf-f () 1)\"\n=> #<PACKAGE \"DPK\">\n=> #<PACKAGE \"DPK\">\n=> 1\n\
         => T\n=> \"(defvar *bounded* 1)\"\n=> NIL\n=> T\n\
         => (\"(defun nl-a () 1)\" \";; About nl-b.\n(defun nl-b () 2)\")\n\
         => T\n=> (\"(defun 1- (number) (- number 1))\")\n"
    );
}

/// Quokka's own defining forms are definitions with a text (#341): until
/// then a command, a viewer and an ink were recorded without one and a
/// layout, a presentation type and its method not at all, so a package's
/// text, a commit and an export left them out. A viewer is recorded as the
/// class it is; a command is found as the function it is too; and each kind
/// that can be removed is.
#[test]
fn commands_viewers_and_layouts_are_definitions() {
    let out = run_compiled(
        "(defpackage :kinds (:use :common-lisp :quokka-ui)) \
         (in-package :kinds) \
         (load (make-string-input-stream \"(define-viewer board () ((n :initform 0)) (:title \\\"B\\\"))
;; Goes on.
(define-command (go-on :applies-to board :label \\\"On\\\") (v (how 'string))
  \\\"Go on.\\\"
  (list v how))
(define-layout desk () (:slot :main))
(define-ink +sky+ :light \\\"#cfe8f7\\\")
(define-presentation-type move () :inherit-from 'cons)
(define-presentation-method present (m (type move) stream view) (princ m stream))\")) \
         (mapcar (lambda (d) (list (quokka-debug:definition-kind d) (quokka-debug:definition-name d))) \
                 (quokka::%package-text-definitions *package*)) \
         (quokka-debug:definition-text (quokka-debug:find-definition 'go-on)) \
         (quokka-debug:definition-kind (quokka-debug:find-definition 'go-on)) \
         (function-lambda-expression #'go-on) \
         (documentation 'go-on 'function) \
         (documentation '+sky+ 'variable) \
         (defclass board (viewer) ()) \
         (length (quokka-debug:definition-versions (quokka-debug:find-definition 'board :class))) \
         (dolist (key '((go-on :command) (desk :layout) (move :presentation-type) \
                        ((present move) :presentation-method))) \
           (quokka-debug:remove-definition (first key) (second key))) \
         (list (fboundp 'go-on) (find-command 'go-on) (gethash 'desk quokka::%layouts) \
               (gethash 'move quokka::%presentation-types) \
               (quokka::%find-presentation-method 'present 'move)) \
         (handler-case (quokka-debug:remove-definition '+sky+ :ink) (error (c) (princ-to-string c))) \
         (handler-case (eval '(define-command (start-application) (v) v)) \
           (package-error () :refused))",
    );
    for text in [
        "=> ((:PACKAGE \"KINDS\") (:CLASS BOARD) (:COMMAND GO-ON) (:LAYOUT DESK) (:INK +SKY+) \
         (:PRESENTATION-TYPE MOVE) (:PRESENTATION-METHOD (PRESENT MOVE)))\n",
        "=> \";; Goes on.\n(define-command (go-on :applies-to board :label \\\"On\\\") (v (how 'string))",
        "=> :COMMAND\n=> (LAMBDA (V HOW) \"Go on.\" (BLOCK GO-ON (LIST V HOW)))\n=> \"Go on.\"\n=> NIL\n",
        "=> 1\n=> NIL\n=> (NIL NIL NIL NIL NIL)\n",
        "=> \"A ink cannot be undefined in Common Lisp, so +SKY+ stays.\"\n=> :REFUSED\n",
    ] {
        assert!(out.contains(text), "{text}\n--- not in\n{out}");
    }
}

/// The program the export tests export: two packages, one using the other
/// and named first in the system; levels that point at each other, one of
/// them held by two variables; every kind of value an export writes; and
/// two functions a macro made, which have no text of their own.
const HOP: &str = "(defpackage :hop.sound (:use :common-lisp) (:export #:beep)) \
     (defpackage :hop (:use :common-lisp :quokka-ui :quokka-stores :hop.sound)) \
     (in-package :hop.sound) \
     (defun beep (x) (* x 2)) \
     (in-package :hop) \
     (define-system :hop (:packages :hop :hop.sound) (:documentation \"A game\")) \
     (defclass level () ((name :initarg :name :accessor name) (tiles :initarg :tiles :accessor tiles) \
                         (next :initform nil :accessor next) (at-end :initform nil :accessor at-end))) \
     (defmethod make-load-form ((l level) &optional environment) \
       (make-load-form-saving-slots l :environment environment)) \
     (defmethod print-object ((l level) s) (print-unreadable-object (l s :type t) (princ (name l) s))) \
     (defmacro def-pair (a b) `(progn (defun ,a () 1) (defun ,b () 2))) \
     (def-pair one two) \
     (defvar *levels* nil) (save-with-value *levels*) \
     (defvar *current* nil) (save-with-value *current*) \
     (defvar *things* nil) (save-with-value *things*) \
     (defvar *plain* 1) \
     (setq *plain* 99) \
     (setq *levels* (list (make-instance 'level :name \"Beach\" :tiles (vector 1 2 3)) \
                          (make-instance 'level :name \"Cave\" :tiles (vector 4 5)))) \
     (setf (next (first *levels*)) (second *levels*) (next (second *levels*)) (first *levels*)) \
     (setq *current* (second *levels*)) \
     (let ((shared (list 1 2)) (table (make-hash-table :test 'equal))) \
       (setf (gethash \"k\" table) shared) \
       (setq *things* (list shared shared table #'beep (find-class 'level) (make-symbol \"G\") \
                            #\\( \"a (b\" 2.5 1/3 'level :key #*101 \
                            (make-array 3 :element-type '(unsigned-byte 8) :initial-element 7) \
                            (make-array 4 :fill-pointer 2 :adjustable t :initial-element 0) \
                            (make-array '(2 2) :initial-contents '((1 2) (3 4))) \
                            (cons 1 (make-instance 'level :name \"Pair\" :tiles nil))))) ";

/// What the exported program is asked, in the world that exported it and in
/// the one that loaded it.
const HOP_QUESTIONS: &str = "(list (mapcar #'name *levels*) (map 'list #'tiles *levels*) \
       (eq *current* (second *levels*)) (eq (next (next *current*)) *current*)) \
     (list (eq (first *things*) (second *things*)) \
           (eq (first *things*) (gethash \"k\" (third *things*))) \
           (hash-table-test (third *things*)) (eq (fourth *things*) #'beep) \
           (eq (fifth *things*) (find-class 'level)) (symbol-package (sixth *things*)) \
           (subseq *things* 6 13) (array-element-type (nth 13 *things*)) \
           (let ((v (nth 14 *things*))) \
             (list (fill-pointer v) (array-total-size v) (adjustable-array-p v))) \
           (nth 15 *things*) (name (cdr (nth 16 *things*)))) \
     (list (one) (two) (beep 4)) ";

/// What `run_compiled` prints from the answer that begins with START.
fn from<'a>(out: &'a str, start: &str) -> &'a str {
    &out[out
        .find(start)
        .unwrap_or_else(|| panic!("{start}\n--- not in\n{out}"))..]
}

/// A system exported as files and loaded in another world is the same
/// program (#329): its packages in the order they need, its definitions
/// with and without a text, and the values of the variables saved with
/// them, the same objects shared; and a variable not so marked has the
/// value its `defvar` gives it.
#[test]
fn an_exported_system_loads_in_another_world() {
    let source = format!(
        "{HOP}{HOP_QUESTIONS}(export-system :hop) \
         (mapcar (lambda (name) \
                   (list name (quokka::%image-file-text (gethash name quokka::%image-files)))) \
                 (quokka-env:image-files))"
    );
    let exported = run_compiled(&source);
    let answers = from(&exported, "=> ((\"Beach\" \"Cave\")");
    let (answers, rest) =
        answers.split_at(answers.find("=> (\"hop/system.lisp\"").expect("exported"));
    assert!(
        rest.starts_with(
            "=> (\"hop/system.lisp\" \"hop/hop.sound.lisp\" \"hop/hop.lisp\" \"hop/values.lisp\")\n"
        ),
        "{rest}"
    );
    let files = from(rest, "=> ((\"hop/hop.lisp\"").trim_start_matches("=> ");
    // The values are laid out in lines, what is shared under a name.
    for text in [
        "(let (level-1 level-2",
        "\n  (setf *levels* (list level-1 level-2))\n  (setf *current* level-2)\n",
        "(setf (slot-value level-2 'name) \\\"Cave\\\")",
        "(defun one nil 1)",
    ] {
        assert!(files.contains(text), "{text}\n--- not in\n{files}");
    }
    let loaded = run_compiled(&format!(
        "(dolist (file '{files}) (quokka::%put-image-file (first file) (second file))) \
         (load \"hop/system.lisp\") (in-package :hop) {HOP_QUESTIONS}*plain* \
         (list (system-packages :hop) (quokka-debug:definition-kind \
                 (quokka-debug:find-definition '*levels* :saved-value)))"
    ));
    assert_eq!(
        from(&loaded, "=> ((\"Beach\""),
        format!("{answers}=> 1\n=> ((#<PACKAGE \"HOP\"> #<PACKAGE \"HOP.SOUND\">) :SAVED-VALUE)\n")
    );
}

/// What the values are after loading is what they were, down to what can be
/// changed (#329): a string the program made is written so that it can be,
/// and one read from source stays a literal; and data that two variables
/// share, which needs no name of its own, is still one object.
#[test]
fn saved_values_keep_what_they_share_and_what_can_be_changed() {
    let out = run_compiled(
        "(defpackage :keep (:use :common-lisp :quokka-ui)) (in-package :keep) \
         (defvar *rows* (list (copy-seq \"#  #\") \"####\")) \
         (defvar *a* (list 1 2)) (defvar *b* (list :shares *a*)) \
         (defun text (&rest names) (quokka::%values-text names *package* (list *package*))) \
         (text '*rows*) \
         (text '*a* '*b*) \
         (let ((all (text '*rows* '*a* '*b*))) \
           (setq *rows* nil *a* nil *b* nil) \
           (load (make-string-input-stream all)) \
           (setf (char (first *rows*) 1) #\\x) \
           (list *rows* (eq *a* (second *b*)) \
                 (handler-case (setf (char (second *rows*) 1) #\\x) (error () :literal))))",
    );
    for text in [
        "(setf *rows* (list (copy-seq \\\"#  #\\\") \\\"####\\\"))",
        "(progn (setf *a* '#1=(1 2)) (setf *b* '(:shares #1#)))",
        "=> ((\"#x #\" \"####\") T :LITERAL)\n",
    ] {
        assert!(out.contains(text), "{text}\n--- not in\n{out}");
    }
}

/// Values of awkward shapes come back as they were (#329, found by the
/// review): a vector and a grid of objects held elsewhere too, more objects
/// with names than one `let` binds, a list and a vector whose own elements
/// point back at them, a list with no end, a long chain of objects, which
/// is no form a thousand levels deep, and an array with a fill pointer,
/// without what was popped off its end.
#[test]
fn saved_values_of_any_shape_come_back() {
    let out = run_compiled_within(
        compiled_image(),
        "(defpackage :shapes (:use :common-lisp :quokka-ui)) (in-package :shapes) \
         (defclass level () ((name :initarg :name :initform nil :accessor name) \
                             (next :initarg :next :initform nil :accessor next))) \
         (defmethod make-load-form ((l level) &optional environment) \
           (make-load-form-saving-slots l :environment environment)) \
         (defclass spot () ()) \
         (defmethod make-load-form ((s spot) &optional environment) environment '(make-instance 'spot)) \
         (defvar *a* nil) (defvar *b* nil) (defvar *text* nil) \
         (defun back () \
           (setq *text* (quokka::%values-text '(*a* *b*) *package* (list *package*)) *a* nil *b* nil) \
           (load (make-string-input-stream *text*))) \
         (progn (setq *b* (make-instance 'level :name 1) *a* (vector *b*)) (back) \
                (list (eq *b* (aref *a* 0)) (name *b*))) \
         (progn (setq *a* (make-array '(2 3) :initial-element (make-instance 'level :name 2)) *b* nil) (back) \
                (list (array-dimensions *a*) (eq (aref *a* 0 0) (aref *a* 1 2)) (name (aref *a* 1 1)))) \
         (progn (setq *a* (loop repeat 260 collect (make-instance 'spot)) *b* (reverse *a*)) (back) \
                (list (length *a*) (every #'eq *a* (reverse *b*)) (length (remove-duplicates *a*)))) \
         (progn (setq *a* (list (make-instance 'level) 2) *b* (vector (make-instance 'level) 3)) \
                (setf (next (first *a*)) *a* (next (aref *b* 0)) *b*) (back) \
                (list (eq (next (first *a*)) *a*) (second *a*) (eq (next (aref *b* 0)) *b*) (aref *b* 1))) \
         (progn (setq *a* (list 1 (make-instance 'level) 3) *b* nil) (setf (cdr (last *a*)) *a*) (back) \
                (list (eq (nthcdr 3 *a*) *a*) (first *a*) (third *a*))) \
         (progn (setq *a* nil *b* nil) \
                (dotimes (i 60) (setq *a* (make-instance 'level :name i :next *a*))) (back) \
                (list (do ((l *a* (next l)) (n 0 (+ n 1))) ((null l) n)) \
                      (search (make-string 40 :initial-element #\\Space) *text*))) \
         (progn (setq *a* (make-array 5 :fill-pointer 2 :adjustable t :initial-element :kept) *b* nil) \
                (setf (aref *a* 4) :popped) (back) \
                (list *a* (fill-pointer *a*) (array-total-size *a*) (adjustable-array-p *a*) \
                      (search \"POPPED\" (string-upcase *text*))))",
        BUDGET * 10,
    );
    assert_eq!(
        from(&out, "=> (T 1)\n"),
        "=> (T 1)\n=> ((2 3) T 2)\n=> (260 T 260)\n=> (T 2 T 3)\n=> (T 1 3)\n=> (60 NIL)\n\
         => (#(:KEPT :KEPT) 2 5 T NIL)\n"
    );
}

/// The files load in an order that works, and what each names is there when
/// it is read (#329, found by the review): the package `:zoo` imports from,
/// and uses the macro of, comes first though the system names it last and
/// `:zoo` does not `:use` it; a method is written with the code of its own
/// package, not of the generic function's; and a name exported after the
/// `defpackage` is exported again. `:zoo.plan` calls, for a variable's
/// value, a function that only a `defstruct` in `:zoo.kit` makes, and names
/// that package by its nickname.
#[test]
fn exported_files_load_whatever_order_they_were_written_in() {
    let exported = run_compiled(
        "(defpackage :zoo.kit (:use :common-lisp) (:nicknames :kit)) (in-package :zoo.kit) \
         (defgeneric feed (animal)) (defmacro twice (form) `(progn ,form ,form)) \
         (defun hay () :hay) (defstruct barn (doors 2)) \
         (export '(feed twice hay make-barn barn-doors)) \
         (defpackage :zoo.plan (:use :common-lisp)) (in-package :zoo.plan) \
         (defvar *barn* (zoo.kit:make-barn)) (defun doors () (kit:barn-doors *barn*)) \
         (defpackage :zoo (:use :common-lisp :quokka-ui) (:import-from :zoo.kit \"FEED\")) \
         (in-package :zoo) (define-system :zoo (:packages :zoo.plan :zoo :zoo.kit)) \
         (defclass cow () ((fed :initform 0 :accessor fed))) \
         (defmethod feed ((cow cow)) (zoo.kit:twice (incf (fed cow))) (list (fed cow) (zoo.kit:hay))) \
         (export-system :zoo) \
         (mapcar (lambda (name) \
                   (list name (quokka::%image-file-text (gethash name quokka::%image-files)))) \
                 (quokka-env:image-files))",
    );
    let written = from(&exported, "=> (\"zoo/system.lisp\"");
    assert!(
        written.starts_with(
            "=> (\"zoo/system.lisp\" \"zoo/zoo.kit.lisp\" \"zoo/zoo.plan.lisp\" \"zoo/zoo.lisp\")\n"
        ),
        "{written}"
    );
    let files = from(written, "=> ((\"zoo/").trim_start_matches("=> ");
    let loaded = run_compiled(&format!(
        "(dolist (file '{files}) (quokka::%put-image-file (first file) (second file))) \
         (load \"zoo/system.lisp\") \
         (list (zoo.kit:feed (make-instance 'zoo::cow)) (zoo.plan::doors) (package-nicknames :zoo.kit))"
    ));
    assert!(loaded.ends_with("=> ((2 :HAY) 2 (\"KIT\"))\n"), "{loaded}");
}

/// What the kinds of definition added for exports mean for the rest (#341,
/// found by the review): a program's own macro that makes one definition
/// has it recorded; the mark `save-with-value` puts beside a variable does
/// not make its name ambiguous; removing a command that has taken a
/// function's name since, by itself or by rolling back, leaves the
/// function; and an object held by a definition without a text, a private
/// one here, stops the export and is not printed into it.
#[test]
fn a_name_with_two_kinds_of_definition_keeps_the_right_one() {
    let out = run_compiled(
        "(defpackage :kinds (:use :common-lisp :quokka-ui :quokka-stores)) (in-package :kinds) \
         (define-system :kinds (:packages :kinds)) \
         (defmacro def-one (name) `(defun ,name () 1)) (def-one three) \
         (quokka-debug:definition-form (quokka-debug:find-definition 'three)) \
         (defvar *saved* 1) (save-with-value *saved*) \
         (quokka-debug:definition-kind (quokka::%definition-to-edit '*saved*)) \
         (defun both () :function) (commit-system :kinds \"one\") \
         (define-command (both) () :command) (both) \
         (progn (roll-back-system :kinds 1) (both)) \
         (define-command (both) () :command) (commit-system :kinds \"two\") \
         (defvar *since* 1) (progn (roll-back-system :kinds 2) (both)) \
         (defun both () :function-again) (progn (roll-back-system :kinds 2) (both)) \
         (eval '(progn (defun first-half () 1) (first-half))) \
         (define-command (go-on) () 2) \
         (progn (quokka-debug:remove-definition 'go-on) (fboundp 'go-on)) \
         (define-command (again) () 1) (defun again () 2) \
         (progn (quokka-debug:remove-definition 'again :command) (again)) \
         (defclass card (private-object) ()) \
         (defmethod print-object ((c card) s) (princ \"John McCarthy\" s)) \
         (eval (list 'defvar '*me* (list 'quote (make-instance 'card)))) \
         (handler-case (export-system :kinds) (export-error (c) (type-of c))) \
         (quokka-debug:remove-definition '*me* :variable) \
         (defvar *card* (make-instance 'card)) \
         (in-package :cl-user) (defvar kinds::*typed* '#.kinds::*card*) (in-package :kinds) \
         (handler-case (export-system :kinds) (export-error (c) (list (type-of c) :typed))) \
         (quokka-env:image-files) \
         (quokka-debug:remove-definition '*typed* :variable) \
         (defpackage :up (:use :common-lisp)) (define-system \"../../up\" (:packages :up)) \
         (export-system \"../../up\")",
    );
    for text in [
        "=> (DEFUN THREE NIL 1)\n",
        "=> :VARIABLE\n",
        "=> :COMMAND\n",
        "=> *SINCE*\n",
        "=> :COMMAND\n=> BOTH\n",
        "=> :COMMAND\n=> 1\n=> GO-ON\n=> NIL\n",
        "=> AGAIN\n=> AGAIN\n=> 2\n",
        "=> PRIVATE-OBJECT-EXPORTED\n",
        "=> (PRIVATE-OBJECT-EXPORTED :TYPED)\n=> NIL\n",
        "(\"_.._up/system.lisp\" ",
    ] {
        assert!(out.contains(text), "{text}\n--- not in\n{out}");
    }
}

/// What cannot be written stops an export before any file is, with the way
/// to it (#329): a closure, an instance whose class has no
/// `make-load-form`, a symbol of a package outside the system, and a
/// private object reached other than through its store. A private store is
/// written empty, and any other with what is in it, which loading does not
/// journal or let `store-undo` take out.
#[test]
fn an_export_says_what_it_cannot_write() {
    let source = format!(
        "{HOP}(defmacro why () \
           '(handler-case (export-system :hop) \
              (export-error (c) (list (type-of c) (princ-to-string c))))) \
         (setf (at-end (first *levels*)) (let ((n 1)) (lambda () n))) (why) \
         (setf (at-end (first *levels*)) nil) \
         (defclass bare () ()) \
         (setq *current* (list 1 (vector 2 (make-instance 'bare)))) (why) \
         (defpackage :elsewhere (:use)) \
         (setq *current* (list :a 'elsewhere::thing)) (why) \
         (setq *current* (make-instance 'level :name 'elsewhere::thing :tiles 1)) (why) \
         (defclass card (private-object) ((name :initarg :name :accessor name)) (:metaclass stored-class)) \
         (defmethod print-object ((c card) s) (print-unreadable-object (c s :type t) (princ (name c) s))) \
         (defvar *cards* (make-store :private t :journalled t :name '*cards*)) \
         (store-add *cards* (make-instance 'card :name \"John McCarthy\")) \
         (setq *current* (list 1 2 (first (store-items *cards*)))) (why) \
         (quokka-env:image-files) \
         (setq *current* *cards*) \
         (defun current-text () (let ((text (second (assoc \"values.lisp\" (quokka::%system-files (find-system :hop)) :test #'equal)))) \
           (subseq text (search \"(setf *current*\" text) (search \"(setf *things*\" text)))) \
         (current-text) \
         (setq *current* (make-store)) \
         (store-add *current* (make-instance 'level :name \"Kept\" :tiles 1)) \
         (current-text) \
         (defstruct player name) (defmethod object-for-export ((p player)) :somebody) \
         (let* ((*current* (list (vector (make-player :name \"Lisa\")) (list (make-player :name \"Lisa\")) \
                                 (make-array '(1 2) :initial-element (make-player :name \"Lisa\"))))) \
           (setf (cdr (last (second *current*))) (second *current*)) \
           (current-text)) \
         (let ((copy (progn (load (make-string-input-stream (concatenate (quote string) \"(in-package :hop)\" (current-text)))) *current*))) \
           (list (mapcar #'name (store-items copy)) (store-can-undo-p copy) \
                 (eq (object-store (first (store-items copy))) copy))) \
         (handler-case (eval '(save-with-value one)) (error (c) (princ-to-string c)))"
    );
    let out = run_compiled(&source);
    for text in [
        "*LEVELS* → element 0 → #<LEVEL Beach> → slot AT-END → #<function LAMBDA>\n",
        "*CURRENT* → element 1 → element 1 → #<BARE>\nthe class BARE does not say how to make one again",
        "*CURRENT* → element 1 → ELSEWHERE::THING\nit is a symbol of the package ELSEWHERE",
        "→ slot NAME → ELSEWHERE::THING\nit is a symbol of the package ELSEWHERE",
        "(PRIVATE-OBJECT-EXPORTED \"This cannot be exported:\n*CURRENT* → element 2 → #<CARD John McCarthy>\n",
        "=> #<CARD John McCarthy>\n",
        "(setf *current* (make-store :name '*cards* :journalled t :private t))",
        "=> ((\"Kept\") NIL T)\n",
        "(coerce '(:somebody) 'vector)",
        "(replace (make-array 2 :displaced-to it) (list symbol-1 symbol-1))",
        "=> \"ONE is not a variable to save with its value",
    ] {
        assert!(out.contains(text), "{text}\n--- not in\n{out}");
    }
    let files = from(&out, "(coerce '(:somebody)");
    assert!(!files.contains("Lisa"), "{files}");
    // Five refusals, and no file.
    assert!(
        out.contains("private store may hold one, and is exported empty.\")\n=> NIL\n"),
        "{out}"
    );
}

/// A definition's text (#267, found by the review after phase 5): a block
/// comment `#|...|#` is a comment like `;`, directly above a definition its
/// own and at the end of the line before the previous one's; a form the
/// reader skipped (`#+(or)`) is no part of the next definition; and a
/// system definition's text, or a journalled one, is read back with the
/// standard syntax whatever readtable and base are in force.
#[test]
fn definition_text_knows_block_comments_and_skipped_forms() {
    let out = run_compiled(
        "(load (make-string-input-stream \"(defun bc-a () 1) #| about bc-a |#
#| About bc-b. |#
(defun bc-b () 2)

#| Forgotten. |#

#+(or) (defun bc-skipped () 0)
(defun bc-c () 3)
;; About bc-d.
#| and #| nested |# more |#
(defun bc-d () 4)
#+(or) (defun bc-skipped-2 () 0) (defun bc-e () 5)
#+(or) (defun bc-skipped-3 () 0) ; the skipped one's
(defun bc-f () 6)
\")) \
         (mapcar (lambda (n) (let ((d (quokka::find-definition n))) \
                               (and d (quokka::definition-text d)))) \
                 '(bc-a bc-b bc-c bc-d bc-e bc-f bc-skipped)) \
         (load (make-string-input-stream (concatenate 'string \
                 \"#| crlf |#\" (string #\\Return) (string #\\Newline) \
                 \"(defun bc-crlf () 7)\" (string #\\Return) (string #\\Newline)))) \
         (quokka::definition-text (quokka::find-definition 'bc-crlf)) \
         (let ((*readtable* (copy-readtable nil))) \
           (setf (readtable-case *readtable*) :preserve) \
           (first (quokka::definition-form (quokka::find-definition '1+)))) \
         (let ((*read-base* 16)) \
           (equal (quokka::definition-form (quokka::find-definition 'parse-integer)) \
                  (let ((*read-base* 10)) \
                    (quokka::definition-form (quokka::find-definition 'parse-integer))))) \
         (let ((*readtable* (copy-readtable nil))) \
           (setf (readtable-case *readtable*) :preserve) \
           (quokka::%replay-definition \
            (format nil \"COMMON-LISP-USER~%(defun rp-f () 7)\"))) \
         (rp-f)",
    );
    assert_eq!(
        out,
        "=> T\n\
         => (\"(defun bc-a () 1) #| about bc-a |#\" \"#| About bc-b. |#\n(defun bc-b () 2)\" \
         \"(defun bc-c () 3)\" \";; About bc-d.\n#| and #| nested |# more |#\n(defun bc-d () 4)\" \
         \"(defun bc-e () 5)\" \"(defun bc-f () 6)\" NIL)\n\
         => T\n=> \"#| crlf |#\r\n(defun bc-crlf () 7)\"\n\
         => DEFUN\n=> T\n=> T\n=> 7\n"
    );
}

/// Cross-reference and recompilation (#55, sub-steps 2 and 3): a
/// definition knows the functions it calls and the macros it expanded;
/// redefining a macro marks what expanded it stale, and so does defining a
/// macro under a name a definition called as a function; recompiling a
/// stale definition evaluates its kept form again, keeping its text.
#[test]
fn definitions_know_their_references() {
    let out = run_compiled(
        "(defmacro xm (x) `(+ ,x 1)) \
         (defun xf (y) (xm y)) \
         (defun xg (y) (xf y)) \
         (mapcar #'quokka::definition-name (quokka::who-calls 'xf)) \
         (mapcar #'quokka::definition-name (quokka::who-macroexpands 'xm)) \
         (xf 1) \
         (defmacro xm (x) `(+ ,x 100)) \
         (list (xf 1) (mapcar #'quokka::definition-name (quokka::stale-definitions))) \
         (mapcar #'quokka::definition-name (quokka::recompile-stale-definitions)) \
         (list (xf 1) (quokka::stale-definitions)) \
         (quokka::definition-text (quokka::find-definition 'xf)) \
         (length (quokka::definition-versions (quokka::find-definition 'xf))) \
         (defun xh (y) (later-m y)) \
         (defmacro later-m (x) (list 'quote x)) \
         (mapcar #'quokka::definition-name (quokka::stale-definitions)) \
         (progn (quokka::recompile-stale-definitions) (xh 5))",
    );
    assert_eq!(
        out,
        "=> XM\n=> XF\n=> XG\n=> (XG)\n=> (XF)\n=> 2\n=> XM\n=> (2 (XF))\n=> (XF)\n\
         => (101 NIL)\n=> \"(defun xf (y) (xm y))\"\n=> 1\n=> XH\n=> LATER-M\n=> (XH)\n=> Y\n"
    );
}

/// `*debugger-hook*` is called when an error reaches the debugger, with the
/// condition and itself, and bound to nil while it runs (#125). SBCL cannot
/// be the oracle here: under `--script` its own debugger hook runs first and
/// ends the process. An unhandled error at the top level reaches the hook,
/// since the host loop offers an `abort` restart instead of catching errors.
#[test]
fn the_debugger_hook_sees_an_unhandled_error() {
    let out = run_compiled(
        "(let ((*debugger-hook* (lambda (c hook) hook (throw :dbg (list :hooked (type-of c)))))) \
           (catch :dbg (invoke-debugger (make-condition 'simple-error :format-control \"x\")))) \
         (let ((*debugger-hook* (lambda (c hook) c hook (throw :dbg (list :reached *debugger-hook*))))) \
           (catch :dbg (error \"unhandled\"))) \
         (let ((*debugger-hook* (lambda (c hook) c hook :declined))) (error \"still unhandled\")) \
         (+ 1 2)",
    );
    assert_eq!(
        out,
        "=> (:HOOKED SIMPLE-ERROR)\n=> (:REACHED NIL)\n!! error\n=> 3\n"
    );
}

/// Every frame keeps its call (#130, sub-step 1): `%frames` lists, innermost
/// first, each frame's place, its token, the function called, its
/// environment and the arguments as they were passed — before a `setq` of a parameter, and before `&key` parsing.
/// A tail call reuses its caller's frame, so the caller is gone from the
/// list; a local function is named `(flet f)` or `(labels f)`, as SBCL
/// names it, so that it is never taken for the global function `f`.
#[test]
fn frames_keep_their_calls() {
    let out = run_compiled(
        "(defun fb (z w) (setq z 0) (let ((fs (quokka::%frames))) \
           (list z (cddddr (first fs)) (cddddr (second fs)) (eq (caddr (first fs)) #'fb) \
                 (eq (caddr (second fs)) #'fa) (> (car (first fs)) (car (second fs)))))) \
         (defun fa (x y) (car (list (fb (+ x y) 'q)))) \
         (fa 1 2) \
         (defun tb (y) (car (list (mapcar #'cddddr (subseq (quokka::%frames) 0 2))))) \
         (defun ta (x) (tb (* x 10))) \
         (defun tc () (car (list (ta 1)))) \
         (tc) \
         (defun kf (a &key b) a b (cddddr (first (quokka::%frames)))) \
         (kf 1 :b 2) \
         (defun rf (&rest r) (setf (car r) :changed) (cddddr (first (quokka::%frames)))) \
         (rf 1 2 3) \
         (flet ((lf (x) x (quokka::%function-name (caddr (first (quokka::%frames)))))) (lf 1)) \
         (labels ((lg (x) x (quokka::%function-name (caddr (first (quokka::%frames)))))) (lg 1)) \
         (quokka::%function-name #'fa) \
         (flet ((two (a b) (list a b))) (handler-case (funcall #'two 1) (error () :refused)))",
    );
    assert_eq!(
        out,
        "=> FB\n=> FA\n=> (0 (3 Q) (1 2) T T T)\n=> TB\n=> TA\n=> TC\n=> ((10) NIL)\n\
         => KF\n=> (1 :B 2)\n=> RF\n=> (1 2 3)\n=> (FLET LF)\n=> (LABELS LG)\n=> FA\n=> :REFUSED\n"
    );
}

/// Lisp reads frames (#130, sub-step 2): `QUOKKA-DEBUG`'s `frames`,
/// `frame-name`, `frame-call`, and SBCL's `list-backtrace` and
/// `print-backtrace`, each starting from its caller's frame.
#[test]
fn lisp_reads_frames() {
    let out = run_compiled(
        "(defun inner2 (a) a (car (list (quokka-debug:list-backtrace :count 2)))) \
         (defun outer2 (b) (car (list (inner2 (* b 2))))) \
         (outer2 4) \
         (defun pb () (car (list (with-output-to-string (s) \
                                   (quokka-debug:print-backtrace :count 2 :stream s))))) \
         (defun pa (x) x (car (list (pb)))) \
         (pa '(1 2)) \
         (flet ((lf (x) x (car (list (quokka-debug:frame-name (first (quokka-debug:frames))))))) \
           (car (list (lf 1)))) \
         (defun (setf thing) (v x) v x \
           (car (list (quokka-debug:frame-call (first (quokka-debug:frames)))))) \
         (car (list (setf (thing 3) 4))) \
         (defun pf (x) x (car (list (prin1-to-string (first (quokka-debug:frames)))))) \
         (pf 9) \
         (length (quokka-debug:frames 1))",
    );
    assert_eq!(
        out,
        "=> INNER2\n=> OUTER2\n=> ((INNER2 8) (OUTER2 4))\n=> PB\n=> PA\n\
         => \"0: (PB)\n1: (PA (1 2))\n\"\n=> (FLET LF)\n=> (SETF THING)\n\
         => ((SETF THING) 4 3)\n=> PF\n=> \"#<QUOKKA-DEBUG:FRAME (PF 9)>\"\n=> 1\n"
    );
}

/// Retrying a frame (#130, sub-step 3), the gate's own scenario first: a
/// function errs, the handler redefines it and restarts its frame, and the
/// fixed function's value comes back to the caller. A frame is retried
/// with the arguments as first passed; a local function by its own
/// function, never the global one of the same name; returning from a frame
/// runs its cleanups and undoes its special bindings; a frame that has
/// returned cannot be unwound to, even when a later call of the same
/// function has taken its place on the stack.
#[test]
fn a_frame_can_be_retried() {
    let out = run_compiled(
        "(defun find-frame (name) \
           (find name (quokka-debug:frames) :key #'quokka-debug:frame-name :test #'equal)) \
         (defun broken (x) (error \"broken ~a\" x)) \
         (defun caller (y) (list :got (broken (* y 2)))) \
         (handler-bind ((error (lambda (c) c (eval '(defun broken (x) (+ x 1))) \
                                 (quokka-debug:restart-frame (find-frame 'broken))))) \
           (caller 5)) \
         (defvar *tries* 0) \
         (defun again (x) (setq x (+ x 100)) (incf *tries*) (if (< *tries* 2) (error \"first\") x)) \
         (handler-bind ((error (lambda (c) c (quokka-debug:restart-frame (find-frame 'again))))) \
           (list (again 1) *tries*)) \
         (defun lfn (x) x :global) \
         (let ((k 0)) \
           (flet ((lfn (x) (incf k) (if (= k 1) (error \"once\") (list :local x k)))) \
             (handler-bind ((error (lambda (c) c (quokka-debug:restart-frame (find-frame '(flet lfn)))))) \
               (car (list (lfn 7)))))) \
         (defun r1 (x) x (error \"no\")) \
         (defun r3 () (multiple-value-list (r1 1))) \
         (handler-bind ((error (lambda (c) c (quokka-debug:return-from-frame (find-frame 'r1) 1 2)))) \
           (r3)) \
         (defvar *depth* :outer) \
         (defvar *log* nil) \
         (defun deep (x) x (let ((*depth* :inner)) \
           (unwind-protect (error \"deep\") (push (list :cleanup *depth*) *log*)))) \
         (defun shallow () (list (deep 1) *depth*)) \
         (handler-bind ((error (lambda (c) c (quokka-debug:return-from-frame (find-frame 'deep) :ok)))) \
           (list (shallow) *log*)) \
         (defun keep-frame () (car (list (first (quokka-debug:frames))))) \
         (handler-case (quokka-debug:return-from-frame (keep-frame) 1) (control-error () :gone)) \
         (handler-case (quokka-debug:unwind-to-frame-and-call 5 (lambda () 1)) (type-error () :typed)) \
         (defvar *saved* nil) \
         (defun loopy (k) (if (= k 0) (setq *saved* (first (quokka-debug:frames))) \
                            (if (= k 1) (quokka-debug:return-from-frame *saved* :hijack))) k) \
         (defun twice () (list (progn (loopy 0) (loopy 1)))) \
         (handler-case (twice) (control-error () :not-the-same-call)) \
         (handler-case (quokka-debug:frames -1) (type-error () :bad-count))",
    );
    assert_eq!(
        out,
        "=> FIND-FRAME\n=> BROKEN\n=> CALLER\n=> (:GOT 11)\n=> *TRIES*\n=> AGAIN\n=> (101 2)\n\
         => LFN\n=> (:LOCAL 7 2)\n=> R1\n=> R3\n=> (1 2)\n=> *DEPTH*\n=> *LOG*\n=> DEEP\n\
         => SHALLOW\n=> ((:OK :OUTER) ((:CLEANUP :INNER)))\n=> KEEP-FRAME\n=> :GONE\n=> :TYPED\n\
         => *SAVED*\n=> LOOPY\n=> TWICE\n=> :NOT-THE-SAME-CALL\n=> :BAD-COUNT\n"
    );
}

/// The outermost frame is the host loop's, `%host-step`, whose value the
/// host reads as a step's outcome. Returning something else from it with
/// the debugger is reported, and the world carries on (#130, rule 10). A
/// list of values that is circular, or holds something other than text, is
/// such a thing too (#258).
#[test]
fn returning_from_the_host_frame_does_not_panic() {
    let out = run_compiled(
        "(quokka-debug:return-from-frame (car (last (quokka-debug:frames))) :weird) \
         (quokka-debug:return-from-frame (car (last (quokka-debug:frames))) 1 2 3) \
         (let ((answer (list :values \"a\" \"b\"))) \
           (setf (cdr (cddr answer)) (cdr answer)) \
           (quokka-debug:return-from-frame (car (last (quokka-debug:frames))) answer)) \
         (quokka-debug:return-from-frame (car (last (quokka-debug:frames))) (list :values 1)) \
         (quokka-debug:return-from-frame (car (last (quokka-debug:frames))) (list :values \"x\" \"y\")) \
         (+ 1 2)",
    );
    assert_eq!(out, "!! error\n!! error\n!! error\n!! error\n=> x\n=> 3\n");
}

/// The console can be read (#131, sub-step 1): `*standard-input*` refills
/// itself from the host a line at a time, `read` crosses lines, the
/// console output streams read as the console, and a host with nobody at
/// its console gives end of file.
#[test]
fn the_console_can_be_read() {
    let out = run_compiled_typing(
        "(list (read-line) (read-line)) \
         (read) \
         (read *query-io*) \
         (multiple-value-list (read-line nil nil :eof)) \
         (read-char t nil :none) \
         (input-stream-p *debug-io*)",
        &["first line", "second", "(a", " b)", "42", "last"],
    );
    assert_eq!(
        out,
        "first line\nsecond\n=> (\"first line\" \"second\")\n(a\n b)\n=> (A B)\n\
         42\n=> 42\nlast\n=> (\"last\" NIL)\n=> :NONE\n=> T\n"
    );
}

/// The gate of phase 3, as a person at a terminal does it (#131, sub-step
/// 2): an error opens the debugger, which shows the restarts and the frame
/// that signalled; the person looks at the stack, redefines the function
/// and retries its frame, and the form that failed returns the fixed
/// function's answer.
#[test]
fn the_debugger_fixes_and_retries() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defun broken (x) (error \"broken ~a\" x)) \
         (defun caller (y) (list :got (broken (* y 2)))) \
         (caller 5)",
        &["backtrace", "(defun broken (x) (+ x 1))", "restart-frame"],
    );
    assert_eq!(
        out,
        "=> NIL\n=> BROKEN\n=> CALLER\n\
         \ndebugger invoked on a SIMPLE-ERROR: broken 10\n\n\
         Type HELP for debugger help.\n\n\
         restarts (invokable by number or by name):\n  \
         0: [ABORT] Return to the top level.\n\n\
         0: (BROKEN 10)\n\
         0] backtrace\n0: (BROKEN 10)\n1: (CALLER 5)\n\
         0] (defun broken (x) (+ x 1))\nBROKEN\n\
         0] restart-frame\n=> (:GOT 11)\n"
    );
}

/// The debugger's other ways out (#131, sub-step 2): an error inside it
/// opens a nested level whose `abort` returns to the one before; a restart
/// is invoked by its number or its name, interactively; `return` gives a
/// frame's value; the end of the console's input aborts, and the error is
/// reported as it was before there was a debugger. Without
/// `enable-debugger`, nothing changes at all.
#[test]
fn the_debugger_has_levels_and_restarts() {
    let out = run_compiled_typing(
        "(car (list (handler-case (car 'oops) (error () :not-enabled)))) \
         (quokka-debug:enable-debugger) \
         (defun half (n) (if (evenp n) (/ n 2) (error \"odd: ~a\" n))) \
         (list (half 7)) \
         (list (half 9)) \
         (let ((v 1)) (check-type v string) v) \
         (list (half 11))",
        &[
            "(car 5)",
            "abort",
            "up",
            "return 3",
            "frame 0",
            "0",
            "store-value",
            "\"ok\"",
        ],
    );
    let banner = |what: &str, restarts: &str| {
        format!(
            "\ndebugger invoked on {what}\n\nType HELP for debugger help.\n\n\
             restarts (invokable by number or by name):\n{restarts}"
        )
    };
    let top = "  0: [ABORT] Return to the top level.\n";
    let expected = [
        "=> :NOT-ENABLED\n=> NIL\n=> HALF\n".to_string(),
        banner("a SIMPLE-ERROR: odd: 7", top),
        "\n0: (HALF 7)\n0] (car 5)\n".to_string(),
        banner(
            "a TYPE-ERROR: The value 5 is not of type LIST",
            "  0: [ABORT] Return to debug level 0.\n  1: [ABORT] Return to the top level.\n",
        ),
        "1] abort\n0] up\nThis is the bottom frame.\n0] return 3\n=> (3)\n".to_string(),
        banner("a SIMPLE-ERROR: odd: 9", top),
        "\n0: (HALF 9)\n0] frame 0\n0: (HALF 9)\n0] 0\n!! error\n".to_string(),
        banner(
            "a SIMPLE-TYPE-ERROR: The value of V is 1, which is not of type STRING.",
            "  0: [STORE-VALUE] Supply a new value for V.\n  1: [ABORT      ] Return to the top level.\n",
        ),
        // One blank line before the banner, as after every value above: the
        // extra one went when a typed line began to put the console back at
        // its first column (#146).
        "0] store-value\nEnter a form for a new value of V: \"ok\"\n=> \"ok\"\n".to_string(),
        banner("a SIMPLE-ERROR: odd: 11", top),
        "\n0: (HALF 11)\n!! error\n".to_string(),
    ]
    .concat();
    assert_eq!(out, expected);
}

/// What a debugger shows of a frame besides its call (#131, sub-step 3): a
/// method's frame is named as SBCL names it; `list-locals` shows the
/// frame's own variables, not those of the code around a closure nor names
/// the compiler made; `source` shows a definition's text as it was written.
#[test]
fn the_debugger_shows_methods_locals_and_source() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defgeneric area (s)) \
         (defmethod area ((s integer)) (let ((twice (* 2 s))) (error \"no area for ~a\" twice))) \
         (defun measure (thing &optional (scale 3)) (list (area thing) scale)) \
         (let ((outer 1)) (defun wrap (x) (list outer (measure x)))) \
         (wrap 4)",
        &[
            "bt",
            "list-locals",
            "up",
            "list-locals",
            "source",
            "up",
            "list-locals",
            "abort",
        ],
    );
    let tail = out
        .split_once("0: ((:METHOD AREA (INTEGER)) 4)\n")
        .map_or(out.as_str(), |x| x.1);
    assert_eq!(
        tail,
        "0] bt\n0: ((:METHOD AREA (INTEGER)) 4)\n1: (MEASURE 4)\n2: (WRAP 4)\n\
         0] list-locals\n  TWICE = 8\n  S = 4\n\
         0] up\n1: (MEASURE 4)\n\
         0] list-locals\n  SCALE = 3\n  THING = 4\n\
         0] source\n(defun measure (thing &optional (scale 3)) (list (area thing) scale))\n\
         0] up\n2: (WRAP 4)\n0] list-locals\n  X = 4\n\
         0] abort\n!! error\n",
        "{out}"
    );
}

/// What the review of #131 found: a method with `&optional` and `&key` is
/// named too (its declaration was moved by the lambda-list rewrite); the
/// newline after a restart's number is not left for the next read of the
/// console; a `program-error` in the form `return` evaluates opens a
/// debugger and is not reported as the command's wrong arguments, which are
/// counted; a `*debug-io*` that cannot be read does not loop; only the
/// two-way standard streams read the console.
#[test]
fn the_debugger_review_findings() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defgeneric ar (s &optional k &key)) \
         (defmethod ar ((s integer) &optional (k 2) &key (z 3)) k z (error \"no\")) \
         (list (ar 4)) \
         (list (read-line)) \
         (car (list (handler-case (let ((*debug-io* (make-string-output-stream))) (car 5)) \
                      (error () :reported)))) \
         (mapcar #'input-stream-p (list *standard-output* *error-output* *debug-io* *terminal-io*)) \
         (list (ar 5))",
        &[
            "bt", "0", "typed",
            "return (car 1 2)", "frame 1 2", "abort", "return 7",
        ],
    );
    let after = |marker: &str| out.split_once(marker).map_or("", |x| x.1).to_string();
    assert!(
        after("0] bt\n").starts_with("0: ((:METHOD AR (INTEGER)) 4)\n0] 0\n"),
        "{out}"
    );
    assert!(out.contains("!! error\ntyped\n=> (\"typed\")\n"), "{out}");
    assert!(out.contains("=> :REPORTED\n=> (NIL NIL T T)\n"), "{out}");
    let nested = after("0] return (car 1 2)\n");
    assert!(
        nested.contains("debugger invoked on a PROGRAM-ERROR"),
        "{out}"
    );
    assert!(
        nested.ends_with(
            "1] frame 1 2\nframe takes 0 to 1 arguments.\n1] abort\n0] return 7\n=> (7)\n"
        ),
        "{out}"
    );
}

/// A name that is nearly another is most often that one mistyped, and the
/// debugger offers it (#331): the defined functions, or the variables with a
/// value, a slip or two away, before the standard restarts; the same
/// spelling exported by a package not used here; and nothing for a name
/// like no other, a short one, or one given to `funcall`, where a value
/// returned would be taken for the call's. A form that failed carries on
/// with what it had worked out.
#[test]
fn the_debugger_offers_what_was_meant() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defun add-record (x) (list :added x)) \
         (defvar *record-limit* 5) \
         (list 1 (add-recrod 2)) \
         (list 1 *recrod-limit*) \
         (list 1 (open-viewer 2)) \
         (list 1 (qzxw 2)) \
         (list 1 (funcall 'add-recrod 2))",
        &["0", "0", "abort", "use-value", "#'-", "abort"],
    );
    let offers = |marker: &str| {
        out.split_once(marker)
            .and_then(|x| x.1.split_once("by name):\n"))
            .and_then(|x| x.1.split_once("0] "))
            .map_or("", |x| x.0)
            .to_string()
    };
    assert_eq!(
        offers("ADD-RECROD is undefined"),
        "  0:             Use ADD-RECORD instead.\n  \
         1: [CONTINUE ] Retry calling COMMON-LISP-USER::ADD-RECROD.\n  \
         2: [USE-VALUE] Call specified function.\n  \
         3: [ABORT    ] Return to the top level.\n",
        "{out}"
    );
    assert!(out.contains("0] 0\n=> (1 (:ADDED 2))\n"), "{out}");
    assert!(
        offers("*RECROD-LIMIT* is unbound").starts_with("  0:               Use *RECORD-LIMIT*"),
        "{out}"
    );
    assert!(out.contains("0] 0\n=> (1 5)\n"), "{out}");
    assert!(
        offers("OPEN-VIEWER is undefined").contains("Use QUOKKA-UI:OPEN-VIEWER instead."),
        "{out}"
    );
    assert!(
        offers("QZXW is undefined").starts_with("  0: [CONTINUE "),
        "{out}"
    );
    assert!(
        out.contains("Enter a form to be evaluated: #'-\n=> (1 -2)\n"),
        "{out}"
    );
    let last = out
        .rsplit_once("ADD-RECROD is undefined")
        .expect("funcall's")
        .1;
    assert!(
        last.contains("  0: [ABORT] Return to the top level.\n"),
        "{out}"
    );
}

/// A definition typed at the debugger is kept with its text, comments and
/// all, as one typed anywhere is (#331); it was kept as a form only.
/// `install` evaluates the lines after it, read in the package it names,
/// and leaves the debugger in the package it was in.
#[test]
fn a_repair_at_the_debugger_keeps_its_text() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defpackage :shop (:use :common-lisp)) \
         (defun broken (x) (error \"broken ~a\" x)) \
         (list (broken 5)) \
         (list (broken \"a\")) \
         (quokka::definition-text (quokka::find-definition 'broken)) \
         (quokka::definition-text (quokka::find-definition 'shop::price)) \
         (list (shop::price) (shop::cost))",
        &[
            "(defun broken (x) ; mended",
            "  (+ x 1))",
            "restart-frame",
            "install \"SHOP\" 3",
            "(defun price () ; in SHOP",
            "  1)",
            "(defun cost () 2)",
            "*package*",
            "install \"NOWHERE\" 1",
            "(defun lost ())",
            "abort",
            "return 0",
        ],
    );
    assert!(out.contains("0] restart-frame\n=> (6)\n"), "{out}");
    assert!(
        out.contains(
            "(defun cost () 2)\nPRICE\nCOST\n0] *package*\n#<PACKAGE \"COMMON-LISP-USER\">\n"
        ),
        "{out}"
    );
    assert!(out.contains("There is no package \"NOWHERE\"."), "{out}");
    assert!(out.contains("1] abort\n0] return 0\n=> (0)\n"), "{out}");
    assert!(
        out.ends_with(
            "=> \"(defun broken (x) ; mended\n  (+ x 1))\"\n\
             => \"(defun price () ; in SHOP\n  1)\"\n=> (1 2)\n"
        ),
        "{out}"
    );
}

/// Processes take turns (#34, step E, sub-step 1), through the machine's
/// primitives: round robin in ring order, a new process after the running
/// one; each keeps its own special bindings across switches; one told to end
/// runs its cleanups; one that never yields is preempted at the end of its
/// slice; one the machine stops with an error ends as failed and the world
/// goes on; one waiting on the console is parked while the others run.
#[test]
fn processes_take_turns() {
    let out = run_compiled_typing(
        "(defvar *log* nil) \
         (defun worker (name n) (dotimes (i n) (push (list name i) *log*) (quokka::%process-yield)) name) \
         (defun ended-p (p) (member (quokka::%process-state p) '(:finished :terminated :failed))) \
         (defun wait-for (p) (do () ((ended-p p)) (quokka::%process-yield)) (quokka::%process-state p)) \
         (let* ((a (quokka::%make-process (lambda () (worker :a 3)))) \
                (b (quokka::%make-process (lambda () (worker :b 3)))) \
                (before (list (quokka::%process-state a) \
                              (quokka::%process-main-p (quokka::%current-process)) \
                              (length (quokka::%all-processes))))) \
           (list before (wait-for a) (wait-for b) (reverse *log*) (quokka::%process-result a) \
                 (length (quokka::%all-processes)))) \
         (defvar *x* :global) \
         (let* ((seen nil) \
                (c (quokka::%make-process \
                     (lambda () (let ((*x* :c)) (quokka::%process-yield) (push (list :c *x*) seen)))))) \
           (let ((*x* :main)) (quokka::%process-yield) (wait-for c) (push (list :main *x*) seen)) \
           (list *x* (reverse seen))) \
         (let* ((cleaned nil) \
                (d (quokka::%make-process \
                     (lambda () (unwind-protect (do () (nil) (quokka::%process-yield)) (setq cleaned t)))))) \
           (quokka::%process-yield) \
           (quokka::%process-terminate d) \
           (list (wait-for d) cleaned)) \
         (let* ((count 0) \
                (spin (quokka::%make-process (lambda () (do () (nil) (setq count (+ count 1))))))) \
           (dotimes (i 3000) nil) \
           (quokka::%process-terminate spin) \
           (list (> count 0) (wait-for spin))) \
         (let ((f (quokka::%make-process (lambda () (car 5))))) \
           (list (wait-for f) (stringp (quokka::%process-result f)))) \
         (let ((g (quokka::%make-process (lambda () (read-line))))) \
           (list (wait-for g) (quokka::%process-result g))) \
         (list (quokka::%process-terminate (quokka::%current-process)) (length (quokka::%all-processes)))",
        &["typed"],
    );
    assert_eq!(
        out,
        "=> *LOG*\n=> WORKER\n=> ENDED-P\n=> WAIT-FOR\n\
         => ((:RUNNABLE T 3) :FINISHED :FINISHED ((:B 0) (:A 0) (:B 1) (:A 1) (:B 2) (:A 2)) (:A) 1)\n\
         => *X*\n=> (:GLOBAL ((:C :C) (:MAIN :MAIN)))\n\
         => (:TERMINATED T)\n\
         => (T :TERMINATED)\n\
         => (:FAILED T)\n\
         typed\n=> (:FINISHED (\"typed\" NIL))\n\
         => (NIL 1)\n"
    );
}

/// Threads, as a program uses them (#34, sub-step 2): SBCL's `sb-thread`
/// names. A thread's values come back from `join-thread`; one an error ended
/// says so on the console and gives the default or a `join-thread-error`; a
/// mutex keeps a read, a yield and a write together across three threads; a
/// wait queue hands an item from one thread to another; a terminated thread
/// ends; and three threads compiling at once, interleaved by the scheduler in
/// the middle of their compilations, each get their own compiler state.
#[test]
fn threads_share_a_world() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (let ((th (make-thread (lambda (a b) (+ a b)) :name \"adder\" :arguments '(1 2)))) \
           (list (join-thread th) (thread-name th) (thread-alive-p th))) \
         (list (thread-name (current-thread)) (eq (current-thread) (main-thread)) \
               (length (list-all-threads))) \
         (let ((th (make-thread (lambda () (error \"boom\")) :name \"doomed\"))) \
           (list (join-thread th :default :failed) \
                 (handler-case (join-thread th) (join-thread-error () :join-error)))) \
         (let* ((m (make-mutex :name \"counter\")) (n 0) \
                (ths (mapcar (lambda (k) k \
                               (make-thread (lambda () (dotimes (i 40) \
                                 (with-mutex (m) (let ((v n)) (thread-yield) (setq n (+ v 1)))))))) \
                             '(1 2 3)))) \
           (mapc #'join-thread ths) \
           (list n (mutex-owner m))) \
         (let* ((m (make-mutex)) (q (make-waitqueue)) (box nil) \
                (consumer (make-thread (lambda () (with-mutex (m) (do () (box) (condition-wait q m)) box))))) \
           (thread-yield) \
           (with-mutex (m) (setq box :item) (condition-notify q)) \
           (join-thread consumer)) \
         (let ((th (make-thread (lambda () (do () (nil) (thread-yield)))))) \
           (thread-yield) \
           (terminate-thread th) \
           (list (join-thread th :default :ended) (thread-alive-p th))) \
         (defun compile-many (k) \
           (let ((ok t)) \
             (dotimes (i 12 ok) \
               (unless (= (funcall (compile nil (list 'lambda () \
                                                      (list '+ i k (list 'length (list 'quote (make-list 30))))))) \
                          (+ i k 30)) \
                 (setq ok nil))))) \
         (mapcar #'join-thread (mapcar (lambda (k) (make-thread (lambda () (compile-many k)))) '(100 200 300))) \
         (length (list-all-threads)) \
         (let* ((m (make-mutex)) (q (make-waitqueue)) \
                (a (make-thread (lambda () (with-mutex (m) (condition-wait q m)) :a)))) \
           (do () ((quokka::waitqueue-waiters q)) (thread-yield)) \
           (terminate-thread a) \
           (join-thread a :default nil) \
           (let ((b (make-thread (lambda () (with-mutex (m) (condition-wait q m)) :b)))) \
             (do () ((find nil (quokka::waitqueue-waiters q) :key (lambda (token) (svref token 0)))) \
               (thread-yield)) \
             (with-mutex (m) (condition-notify q)) \
             (list (join-thread b) (mutex-owner m) (length (quokka::waitqueue-waiters q)))))",
    );
    assert_eq!(
        out,
        "=> T\n=> (3 \"adder\" NIL)\n=> (\"main thread\" T 1)\n\
         => (:FAILED :JOIN-ERROR)\n\
         => (120 NIL)\n=> :ITEM\n=> (:ENDED NIL)\n=> COMPILE-MANY\n=> (T T T)\n=> 1\n\
         => (:B NIL 0)\n"
    );
}

/// Waiting parks in the scheduler (#147). A hundred threads waiting on a
/// channel leave a loop its whole budget: when waiting was a loop that
/// yielded, they made it run out. Every process parked is a deadlock, and
/// the main thread is told with a `thread-deadlock`. `sleep` and every
/// `:timeout` wait on the host's timer; this host has no clock, so a timer
/// goes off as soon as nothing else can run, and the waits that time out
/// answer as SBCL's do. A waiter woken before its time gives the timer up.
#[test]
fn waiting_parks_in_the_scheduler() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defvar *ch* (make-channel)) \
         (defvar *waiters* (let ((l nil)) (dotimes (i 100 l) (push (make-thread (lambda () (receive *ch*))) l)))) \
         (progn (dotimes (k 10) (dotimes (i 20000) nil)) :finished) \
         (count-if #'thread-alive-p *waiters*) \
         (progn (dotimes (i 100) (send *ch* i)) (reduce #'+ (mapcar #'join-thread *waiters*))) \
         (handler-case (receive (make-channel)) (thread-deadlock () :deadlock)) \
         (let ((m (make-mutex))) \
           (grab-mutex m) \
           (handler-case (join-thread (make-thread (lambda () (grab-mutex m)))) \
             (thread-deadlock () :deadlock))) \
         (sleep 1/2) \
         (let ((m (make-mutex))) \
           (grab-mutex m) \
           (join-thread (make-thread (lambda () (list (grab-mutex m :timeout 0.2) :gave-up))))) \
         (let ((q (make-waitqueue)) (m (make-mutex))) \
           (with-mutex (m) (list (condition-wait q m :timeout 0.1) (eq (mutex-owner m) (current-thread))))) \
         (let ((th (make-thread (lambda () (sleep 10) :slept)))) \
           (list (join-thread th :timeout 1 :default :not-yet) (join-thread th))) \
         (let* ((ch (make-channel)) \
                (th (make-thread (lambda () (send ch :early))))) \
           (list (receive ch) (join-thread th)))",
    );
    assert_eq!(
        out,
        "=> T\n=> *CH*\n=> *WAITERS*\n=> :FINISHED\n=> 100\n=> 4950\n=> :DEADLOCK\n=> :DEADLOCK\n\
         => NIL\n=> (NIL :GAVE-UP)\n=> (NIL T)\n=> (:NOT-YET :SLEPT)\n=> (:EARLY :EARLY)\n"
    );
}

/// No notification is lost (#252). Three consumers wait for items, six
/// pollers wait with a short timeout and hand on any notification they get,
/// and a producer pushes 300 items with one `condition-notify` each. A
/// poller that timed out used to take its token out of the queue without
/// the mutex, and a slice ending inside that `remove` wrote a stale queue
/// back: tokens of waiters that had left came back and later notifications
/// were spent on them, and a poller whose token a notifier had already set
/// answered nil, so the notification it took was handed on to nobody. The
/// consumers then slept with items left in the list. SBCL consumes all 300.
/// The main thread waits until every item is consumed or a long time has
/// passed, then lets the consumers go.
#[test]
fn a_condition_notification_is_never_lost() {
    let out = run_compiled_ticking(
        "(use-package :quokka-thread) \
         (let* ((m (make-mutex)) (q (make-waitqueue)) (items nil) (consumed 0) (done nil) \
                (consumers \
                  (mapcar (lambda (k) k \
                            (make-thread \
                              (lambda () \
                                (with-mutex (m) \
                                  (do () (done) \
                                    (if items \
                                        (progn (pop items) (setq consumed (+ consumed 1))) \
                                        (condition-wait q m))))))) \
                          '(1 2 3))) \
                (pollers \
                  (mapcar (lambda (k) k \
                            (make-thread \
                              (lambda () \
                                (dotimes (i 60) \
                                  (with-mutex (m) \
                                    (when (condition-wait q m :timeout 0.001) \
                                      (condition-notify q))))))) \
                          '(1 2 3 4 5 6))) \
                (producer \
                  (make-thread \
                    (lambda () \
                      (dotimes (i 300) \
                        (with-mutex (m) (push i items) (condition-notify q)) \
                        (thread-yield)))))) \
           (join-thread producer) \
           (mapc #'join-thread pollers) \
           (do ((i 0 (+ i 1))) ((or (= consumed 300) (> i 500))) (sleep 0.001)) \
           (let ((left (length items)) (got consumed)) \
             (with-mutex (m) (setq done t) (condition-broadcast q)) \
             (mapc #'join-thread consumers) \
             (list got left)))",
    );
    assert_eq!(out, "=> T\n=> (300 0)\n");
}

/// The library's `%proper-list-p` takes a list of any length and answers
/// nil for a circular one (#255): the journals and stores ask it of what
/// they read back, and the bounded test that used to answer them in its
/// place belongs to the display.
#[test]
fn a_proper_list_is_any_length_and_never_circular() {
    let out = run_compiled(
        "(let ((long (make-list 5000)) (odd (list 1 2 3)) (even (list 1 2 3 4))) \
           (setf (cdr (last odd)) odd) \
           (setf (cdr (last even)) (cdr even)) \
           (list (quokka::%proper-list-p long) (quokka::%proper-list-p odd) \
                 (quokka::%proper-list-p even) (quokka::%proper-list-p '(1 2 . 3)) \
                 (quokka::%proper-list-p nil)))",
    );
    assert_eq!(out, "=> (T NIL NIL NIL T)\n");
}

/// LOOP checks its own variables where SBCL's compiler checks their
/// declarations (#261): the step, once, as a positive real; a variable the
/// program gave a type, when bound and after each assignment. CLHS leaves a
/// value of the wrong type undefined, so this is a Rust test and not in
/// `tests/lisp/loop.lisp`; every answer here is SBCL's. A `repeat` bounds
/// each case that ran for ever before. The forms go through `eval` with
/// warnings muffled, since a constant step of 0 warns as it expands, as in
/// SBCL.
#[test]
fn loop_checks_its_step_and_its_typed_variables() {
    let out = run_compiled(
        "(let ((h (make-hash-table))) \
           (setf (gethash 1/2 h) t) \
           (mapcar (lambda (form) \
                     (handler-case \
                         (handler-bind ((warning #'muffle-warning)) (eval form)) \
                       (type-error () :type-error))) \
                   `((loop for i from 0 to 10 by 0 repeat 5 collect i) \
                     (loop for i from 5 to 1 by -1 collect i) \
                     (let ((s 0)) (loop for i from 0 to 10 by s repeat 5 collect i)) \
                     (let ((s -2)) (loop for i from 0 to 10 by s repeat 5 collect i)) \
                     (let ((s 1/2)) (loop for i from 0 below 2 by s collect i)) \
                     (loop for i of-type float from 1 to 3 collect i) \
                     (loop for i of-type fixnum from 0 to 5/2 collect i) \
                     (loop for i of-type float from 1.0 to 3.0 by 1 collect i) \
                     (loop for i of-type (integer 0 5) from 0 to 5 collect i) \
                     (loop for i of-type (integer 0 5) from 0 below 5 collect i) \
                     (loop for i of-type fixnum downfrom 3 to 0 collect i) \
                     (loop for x of-type fixnum in '(1 1/2 3) collect x) \
                     (loop for x of-type fixnum across #(1 1/2) collect x) \
                     (loop for (a b) of-type (fixnum fixnum) in '((1 1/2)) collect a) \
                     (loop for x of-type fixnum being the hash-keys of ,h collect x) \
                     (loop for x of-type fixnum = 1 then 1/2 repeat 3 collect x) \
                     (loop with x of-type fixnum = 1/2 repeat 1 collect x) \
                     (loop with x of-type (integer 1 5) repeat 1 collect x) \
                     (loop for x of-type (integer 1 5) in '(1 6) collect x) \
                     (loop for x of-type (integer 1 5) in '(1 0) collect x) \
                     (let ((f 0)) (loop for x in '(1 2 3) by f collect x)) \
                     (loop for i from 0 below 10 by 3 collect i))))",
    );
    assert_eq!(
        out,
        "=> (:TYPE-ERROR :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR (0 1/2 1 3/2) \
         :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR (0 1 2 3 4) (3 2 1 0) \
         :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR :TYPE-ERROR \
         (0) :TYPE-ERROR (1 0) :TYPE-ERROR (0 3 6 9))\n"
    );
    // `type-of` as SBCL answers it, which is what the widening above is made of.
    let out = run_compiled("(mapcar #'type-of (list 0 1 2 -1 (expt 2 62) (- -1 (expt 2 62))))");
    assert_eq!(
        out,
        "=> (BIT BIT (INTEGER 0 4611686018427387903) FIXNUM (INTEGER 4611686018427387904) BIGNUM)\n"
    );
    let out = run_compiled(
        "(handler-case (let ((s 0)) (loop for i from 0 to 10 by s repeat 5 collect i)) \
           (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))",
    );
    assert_eq!(out, "=> (0 (AND NUMBER (REAL (0))))\n");
}

/// A displaced array has the element type it asks for, and that must be
/// the target's (#262): SBCL refuses a displacement whose upgraded element
/// type differs, and initial contents with one; `adjust-array` keeps an
/// array's element type. CLHS leaves these undefined, so they are here and
/// not in a differential file; every answer is SBCL's, measured through
/// its full `make-array` (a constant call in compiled code skips the check).
#[test]
fn a_displaced_array_has_its_targets_element_type() {
    let out = run_compiled(
        "(let ((octets (make-array 5 :element-type '(unsigned-byte 8) \
                                     :initial-contents '(1 2 3 4 5))) \
               (general (vector 'a 'b 'c 'd))) \
           (mapcar (lambda (thunk) (handler-case (funcall thunk) (error (c) (type-of c)))) \
             (list (lambda () (make-array 3 :displaced-to octets)) \
                   (lambda () (make-array 3 :element-type 'double-float :displaced-to octets)) \
                   (lambda () (make-array 3 :element-type '(unsigned-byte 8) :displaced-to general)) \
                   (lambda () (array-element-type \
                                (make-array 3 :element-type '(integer 0 200) :displaced-to octets))) \
                   (lambda () (coerce (make-array 3 :element-type '(unsigned-byte 8) \
                                                    :displaced-to octets :displaced-index-offset 1) \
                                      'list)) \
                   (lambda () (make-array 3 :displaced-to general :initial-element 0)) \
                   (lambda () (make-array 3 :displaced-to general :initial-contents '(1 2 3))) \
                   (lambda () (make-array 3 :displaced-to \"abcd\")) \
                   (lambda () (make-array 3 :element-type 'character :displaced-to \"abcd\")) \
                   (lambda () (adjust-array octets 5 :element-type t)) \
                   (lambda () (coerce (adjust-array octets 6 :element-type '(unsigned-byte 8)) 'list)) \
                   (lambda () (adjust-array (make-array 3 :adjustable t) 4 \
                                            :element-type '(unsigned-byte 8))) \
                   (lambda () (adjust-array (make-array 3 :adjustable t) 4 :displaced-to octets)) \
                   (lambda () (coerce (adjust-array (make-array 3 :adjustable t \
                                                                  :element-type '(unsigned-byte 8)) \
                                                    2 :displaced-to octets) \
                                      'list)) \
                   (lambda () (adjust-array (make-array 3 :adjustable t \
                                                          :element-type '(unsigned-byte 8)) \
                                            2 :displaced-to octets :initial-element 0)))))",
    );
    assert_eq!(
        out,
        "=> (SIMPLE-ERROR SIMPLE-ERROR SIMPLE-ERROR (UNSIGNED-BYTE 8) (2 3 4) SIMPLE-ERROR \
         SIMPLE-ERROR SIMPLE-ERROR \"abc\" SIMPLE-ERROR (1 2 3 4 5 0) SIMPLE-ERROR SIMPLE-ERROR \
         (1 2) SIMPLE-ERROR)\n"
    );
    let out = run_compiled(
        "(let ((octets (make-array 2 :element-type '(unsigned-byte 8)))) \
           (list (handler-case (make-array 1 :displaced-to octets) (error (c) (princ-to-string c))) \
                 (handler-case (adjust-array octets 2 :element-type t) \
                   (error (c) (princ-to-string c)))))",
    );
    assert_eq!(
        out,
        "=> (\"Can't displace an array of type T into another of type (UNSIGNED-BYTE 8)\" \
         \"The new element type, T, is incompatible with old type, (UNSIGNED-BYTE 8).\")\n"
    );
}

/// A cache keeps nothing worked out before a concurrent `defmethod` (#254).
/// A generic function's effective method takes thousands of steps to
/// compute, and a slice can end anywhere in them; a `defmethod` in another
/// thread then empties the cache, and the old code put the effective
/// method it had computed for the old methods into the emptied cache, where
/// it stayed. The pause after the computation stands in for a preemption:
/// the computing thread waits there until the main thread has defined the
/// new method. The second call must see it.
#[test]
fn a_generic_function_cache_keeps_nothing_from_before_a_defmethod() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defgeneric probe (x)) \
         (defmethod probe ((x t)) :base) \
         (defvar *armed* t) (defvar *paused* nil) (defvar *go* nil) \
         (let ((old (symbol-function 'quokka::%compute-effective-method))) \
           (setf (symbol-function 'quokka::%compute-effective-method) \
                 (lambda (gf args) \
                   (let ((emf (funcall old gf args))) \
                     (when (and *armed* (eq gf #'probe)) \
                       (setq *armed* nil *paused* t) \
                       (do () (*go*) (thread-yield))) \
                     emf))) \
           (let ((thread (make-thread (lambda () (probe 1))))) \
             (do () (*paused*) (thread-yield)) \
             (defmethod probe ((x integer)) (list :integer (call-next-method))) \
             (setq *go* t) \
             (join-thread thread) \
             (setf (symbol-function 'quokka::%compute-effective-method) old) \
             (list (probe 1) (probe 1))))",
    );
    assert!(
        out.ends_with("=> ((:INTEGER :BASE) (:INTEGER :BASE))\n"),
        "{out}"
    );
}

/// The same for a cache kept with the dispatch epoch (#254): a class's
/// constructor, made before an `:after` method on `initialize-instance`
/// was defined, must not be stamped with the epoch that method began.
#[test]
fn a_constructor_made_before_a_defmethod_is_not_kept() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defclass spot () ((tag :initform nil))) \
         (defvar *armed* t) (defvar *paused* nil) (defvar *go* nil) \
         (let ((old (symbol-function 'quokka::%make-constructor))) \
           (setf (symbol-function 'quokka::%make-constructor) \
                 (lambda (class) \
                   (let ((constructor (funcall old class))) \
                     (when (and *armed* (eq class (find-class 'spot))) \
                       (setq *armed* nil *paused* t) \
                       (do () (*go*) (thread-yield))) \
                     constructor))) \
           (let ((thread (make-thread (lambda () (make-instance 'spot))))) \
             (do () (*paused*) (thread-yield)) \
             (defmethod initialize-instance :after ((s spot) &key) \
               (setf (slot-value s 'tag) :after)) \
             (setq *go* t) \
             (join-thread thread) \
             (setf (symbol-function 'quokka::%make-constructor) old) \
             (slot-value (make-instance 'spot) 'tag)))",
    );
    assert!(out.ends_with("=> :AFTER\n"), "{out}");
}

/// The same for a class changed in another thread (#254). `defclass` moved
/// the epoch before it had set the new superclasses and precedence list, so
/// a call in between worked its effective method out from the old ones and
/// kept it with the new epoch. Here the main thread calls `sound` while a
/// thread redefining `pup` to have `dog` as a superclass waits inside
/// `%refinalize`; once the `defclass` has returned, `dog`'s method must
/// apply.
#[test]
fn a_class_changed_in_another_thread_is_seen() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defclass dog () ()) \
         (defclass pup () ()) \
         (defgeneric sound (x)) \
         (defmethod sound ((x t)) :none) \
         (defmethod sound ((x dog)) :woof) \
         (defvar *armed* t) (defvar *paused* nil) (defvar *go* nil) \
         (let ((old (symbol-function 'quokka::%refinalize)) (pup (make-instance 'pup))) \
           (setf (symbol-function 'quokka::%refinalize) \
                 (lambda (class) \
                   (when (and *armed* (eq class (find-class 'pup))) \
                     (setq *armed* nil *paused* t) \
                     (do () (*go*) (thread-yield))) \
                   (funcall old class))) \
           (let ((thread (make-thread (lambda () (defclass pup (dog) ()))))) \
             (do () (*paused*) (thread-yield)) \
             (sound pup) \
             (setq *go* t) \
             (join-thread thread) \
             (setf (symbol-function 'quokka::%refinalize) old) \
             (list (sound pup) (sound (make-instance 'pup)))))",
    );
    assert!(out.ends_with("=> (:WOOF :WOOF)\n"), "{out}");
}

/// No name reaches the unsupplied marker (#248). It was a symbol interned
/// as `UNSUPPLIED MARKER`, which the Lisp reader's `|...|` and `%intern`
/// could both name, and passing it made a supplied argument look
/// unsupplied: `(f (quokka::%intern "UNSUPPLIED MARKER"))` answered
/// `(5 NIL)`. Now it is a static symbol in no package, and a symbol of that
/// name is an ordinary argument like any other.
#[test]
fn no_name_reaches_the_unsupplied_marker() {
    let out = run_compiled(
        "(defun f (&optional (x 5 xp)) (list (symbolp x) xp)) \
         (f) \
         (f nil) \
         (f (quokka::%intern \"UNSUPPLIED MARKER\")) \
         (f 'quokka::|UNSUPPLIED MARKER|) \
         (defun g (&key (k 1 kp)) (list (symbolp k) kp)) \
         (g) \
         (g :k 'quokka::|UNSUPPLIED MARKER|) \
         (destructuring-bind (&optional (d 2 dp)) (list 'quokka::|UNSUPPLIED MARKER|) (list (symbolp d) dp))",
    );
    assert_eq!(
        out,
        "=> F\n=> (NIL NIL)\n=> (T T)\n=> (T T)\n=> (T T)\n\
         => G\n=> (NIL NIL)\n=> (T T)\n=> (T T)\n"
    );
}

/// A special variable has a value cell in each process that binds it (#175):
/// a new thread sees the global value, not its creator's binding; a thread's
/// binding is its own while other processes run; `setq` of a variable a
/// thread has bound changes only its binding; `makunbound` inside a binding
/// leaves the global value alone; and `progv` binds per process too.
#[test]
fn each_process_has_its_own_bindings() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defvar *x* :global) \
         (let ((*x* :main)) (list *x* (join-thread (make-thread (lambda () *x*))))) \
         (let ((th (make-thread (lambda () (let ((*x* :thread)) (thread-yield) (sleep 0) *x*))))) \
           (let ((*x* :main)) (thread-yield) (list *x* (join-thread th)))) \
         (progn (join-thread (make-thread (lambda () (let ((*x* 1)) (setq *x* 2) *x*))))) \
         *x* \
         (let ((*x* 1)) (makunbound '*x*) (boundp '*x*)) \
         *x* \
         (progv '(*x*) '(:progv) (join-thread (make-thread (lambda () (progv '(*x*) '(:inner) (symbol-value '*x*))))))",
    );
    assert_eq!(
        out,
        "=> T\n=> *X*\n=> (:MAIN :GLOBAL)\n=> (:MAIN :THREAD)\n=> 2\n=> :GLOBAL\n=> NIL\n=> :GLOBAL\n=> :INNER\n"
    );
}

/// `y-or-n-p` and `yes-or-no-p` (#146) ask on `*query-io*` until the answer
/// is one they know, in any case and with spaces around it.
#[test]
fn a_question_is_asked_until_it_is_answered() {
    let out = run_compiled_typing(
        "(y-or-n-p \"Go on, ~A?\" \"then\") (yes-or-no-p)",
        &["maybe", " Y ", "y", "No"],
    );
    assert_eq!(
        out,
        "Go on, then? (y or n) maybe\nPlease type \"y\" for yes or \"n\" for no.\n\
         Go on, then? (y or n)  Y \n=> T\n\
         (yes or no) y\nPlease type \"yes\" for yes or \"no\" for no.\n\
         (yes or no) No\n=> NIL\n"
    );
}

/// The console is the main process's (#34): a background thread's
/// `read-line` waits while the main process is busy, and reads the next line
/// only once the main process waits for it, so it never takes a line meant
/// for the main process; each thread reads into a buffer of its own.
#[test]
fn a_thread_waits_for_the_console() {
    let out = run_compiled_typing(
        "(let ((th (quokka-thread:make-thread (lambda () (read-line)) :name \"reader\"))) \
           (dotimes (i 4000) nil) \
           (let ((alive (not (null (quokka-thread:thread-alive-p th))))) \
             (list alive (quokka-thread:join-thread th)))) \
         (read-line)",
        &["for the thread", "for the main process"],
    );
    assert_eq!(
        out,
        "for the thread\n=> (T \"for the thread\")\nfor the main process\n=> \"for the main process\"\n"
    );
}

/// Channels between green threads (#34, layer 1), Go's model with Lisp
/// names: an unbuffered `send` waits until a receiver takes the value; a
/// buffered one waits only when the buffer is full; a closed channel gives
/// what it still holds and then nil and a false second value, and refuses a
/// `send`; `select` takes the first clause that can go, in the order
/// written, or its `otherwise`; `spawn-task` runs a function in a thread
/// and answers with a channel that receives its value, or re-signals its
/// error where the value is received. A Mandelbrot computed as one task a
/// row is the same as one computed row by row.
#[test]
fn channels_connect_threads() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (let* ((ch (make-channel)) \
                (th (make-thread (lambda () (send ch :hello) :sent)))) \
           (dotimes (i 5) (thread-yield)) \
           (let ((waiting (not (null (thread-alive-p th))))) \
             (list waiting (receive ch) (join-thread th)))) \
         (let* ((ch (make-channel :capacity 2)) \
                (th (make-thread (lambda () (send ch 1) (send ch 2) (send ch 3) :done)))) \
           (dotimes (i 5) (thread-yield)) \
           (let ((waiting (not (null (thread-alive-p th))))) \
             (list waiting (receive ch) (receive ch) (receive ch) (join-thread th)))) \
         (let ((ch (make-channel :capacity 3))) \
           (send ch :a) \
           (close-channel ch) \
           (list (multiple-value-list (receive ch)) (multiple-value-list (receive ch)) \
                 (channel-closed-p ch) \
                 (handler-case (send ch :b) (error () :refused)))) \
         (let ((a (make-channel :capacity 1)) (b (make-channel :capacity 1))) \
           (send b :from-b) \
           (list (select ((receive a v) (list :a v)) ((receive b v) (list :b v))) \
                 (select ((receive a v) (list :a v)) (otherwise :nothing-ready)) \
                 (select ((send a :into-a) :sent-to-a) ((receive b v) (list :b v))) \
                 (receive a))) \
         (let ((ch (make-channel))) \
           (make-thread (lambda () (send ch :late))) \
           (select ((receive ch v ok) (list v ok)))) \
         (list (receive (spawn-task #'+ 1 2)) \
               (receive (spawn-task 'list :a :b)) \
               (handler-case (receive (spawn-task (lambda () (error \"bad task\")))) \
                 (error (c) (princ-to-string c)))) \
         (defun mandel-point (cr ci limit) \
           (do ((zr 0.0d0) (zi 0.0d0) (n 0 (+ n 1))) \
               ((or (= n limit) (> (+ (* zr zr) (* zi zi)) 4.0d0)) n) \
             (let ((next (+ (- (* zr zr) (* zi zi)) cr))) \
               (setq zi (+ (* 2.0d0 zr zi) ci)) \
               (setq zr next)))) \
         (defun mandel-row (y width height limit) \
           (let ((row (make-array width))) \
             (dotimes (x width row) \
               (setf (aref row x) \
                     (mandel-point (- (* 3.0d0 (/ x (float width 1.0d0))) 2.2d0) \
                                   (- (* 2.4d0 (/ y (float height 1.0d0))) 1.2d0) limit))))) \
         (let ((rows nil) (tasks nil)) \
           (dotimes (y 12) (push (mandel-row y 32 12 30) rows)) \
           (dotimes (y 12) (push (spawn-task 'mandel-row y 32 12 30) tasks)) \
           (equalp (reverse rows) (mapcar #'receive (reverse tasks))))",
    );
    assert_eq!(
        out,
        "=> T\n=> (T :HELLO :SENT)\n=> (T 1 2 3 :DONE)\n\
         => ((:A T) (NIL NIL) T :REFUSED)\n\
         => ((:B :FROM-B) :NOTHING-READY :SENT-TO-A :INTO-A)\n\
         => (:LATE T)\n\
         => (3 (:A :B) \"bad task\")\n\
         => MANDEL-POINT\n=> MANDEL-ROW\n=> T\n"
    );
}

/// What the review of the channels found, each a test (#34): a sender
/// waiting on an unbuffered channel that is closed either delivers or is
/// refused, never both, whenever the close falls; a select that sends and a
/// select that receives meet; `try-send` never waits, not even after a
/// receiver was terminated; a terminated sender leaves no value behind; a
/// task that ends without a value is a `thread-error` at `receive`; a body's
/// value, even `:none`, is the select's, with all its values; a task's
/// channel answers nil the second time.
#[test]
fn channels_review_findings() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (let ((both 0) (ok 0) (refused 0)) \
           (dotimes (k 60) \
             (let* ((c (make-channel)) \
                    (th (make-thread (lambda () (handler-case (progn (send c :v) :ok) \
                                                    (closed-channel-error () :err)))))) \
               (thread-yield) \
               (dotimes (i k) nil) \
               (close-channel c) \
               (let ((got (receive c)) (sender (join-thread th))) \
                 (cond ((and (eq sender :err) got) (setq both (+ both 1))) \
                       ((eq sender :ok) (setq ok (+ ok 1))) \
                       (t (setq refused (+ refused 1))))))) \
           (list both (+ ok refused))) \
         (let ((c (make-channel))) \
           (make-thread (lambda () (select ((send c 1) :sent)))) \
           (select ((receive c v) v))) \
         (let* ((c (make-channel)) \
                (r (make-thread (lambda () (receive c))))) \
           (dotimes (i 3) (thread-yield)) \
           (terminate-thread r) \
           (join-thread r :default nil) \
           (list (try-send c :x) (multiple-value-list (try-receive c)))) \
         (let* ((c (make-channel)) \
                (s (make-thread (lambda () (send c :ghost))))) \
           (dotimes (i 3) (thread-yield)) \
           (terminate-thread s) \
           (join-thread s :default nil) \
           (multiple-value-list (try-receive c))) \
         (list (handler-case (receive (spawn-task (lambda () (abort)))) (thread-error () :ended)) \
               (let ((task (spawn-task #'+ 1 2))) \
                 (list (receive task) (multiple-value-list (receive task))))) \
         (let ((c (make-channel :capacity 3))) \
           (send c 1) (send c 2) \
           (list (select ((receive c v) v :none) (otherwise :other)) \
                 (multiple-value-list (select ((receive c v) (values v :second)))) \
                 (multiple-value-list (try-receive c))))",
    );
    assert_eq!(
        out,
        "=> T\n=> (0 60)\n=> 1\n=> (NIL (NIL NIL))\n=> (NIL NIL)\n\
         => (:ENDED (3 (NIL NIL)))\n=> (:NONE (2 :SECOND) (NIL NIL))\n"
    );
}

/// What the second review of the channels found (#34): ending a thread must
/// wait until it is safe. A thread ended at any of eighty moments while it
/// takes and lets go of a mutex never leaves the mutex held; a receiver ended
/// at any of forty moments while it starts to wait never takes a value with
/// it; the channels still work afterwards. An error in an operation is
/// signalled before the channels' lock is taken, so a handler may use a
/// channel; closing a channel twice is an error, as in Go; a task whose
/// channel its caller closed ends quietly.
#[test]
fn ending_a_thread_waits_until_it_is_safe() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (let ((m (make-mutex)) (held 0)) \
           (dotimes (k 80) \
             (let ((th (make-thread (lambda () (do () (nil) (with-mutex (m) (list 1))))))) \
               (thread-yield) \
               (dotimes (i k) nil) \
               (terminate-thread th) \
               (join-thread th :default nil) \
               (when (mutex-owner m) (setq held (+ held 1)) \
                 (setf (svref (quokka::mutex-cell m) 0) nil)))) \
           held) \
         (let ((lost 0)) \
           (dotimes (k 40) \
             (let* ((c (make-channel)) \
                    (r (make-thread (lambda () (receive c))))) \
               (thread-yield) \
               (dotimes (i k) nil) \
               (terminate-thread r) \
               (join-thread r :default nil) \
               (when (try-send c :v) (setq lost (+ lost 1))))) \
           lost) \
         (let ((c (make-channel :capacity 1))) (send c 1) (receive c)) \
         (let ((log (make-channel :capacity 1))) \
           (handler-case (handler-bind ((error (lambda (c) c (try-send log :seen)))) (receive 5)) \
             (type-error () (list :typed (receive log))))) \
         (let ((c (make-channel))) \
           (close-channel c) \
           (handler-case (close-channel c) (closed-channel-error () :closed-twice))) \
         (let ((ch (spawn-task (lambda () (dotimes (i 50) (thread-yield)) 1)))) \
           (close-channel ch) \
           (dotimes (i 200) (thread-yield)) \
           :quiet)",
    );
    assert_eq!(
        out,
        "=> T\n=> 0\n=> 0\n=> 1\n=> (:TYPED :SEEN)\n=> :CLOSED-TWICE\n=> :QUIET\n"
    );
}

/// A step allowance (#223): a thread that runs out of its allowance is
/// ended as `terminate-thread` ends one, cleanups and all, and is known to
/// have run out; one that finishes in time is not. Only the thread's own
/// steps count, so a thread that shares the machine with a busy one gets
/// exactly as far as one alone. A thread made under an allowance gets what
/// its maker has left, so a loop in it cannot keep its maker waiting. The
/// main process is never given one, and a count must be positive.
#[test]
fn a_step_allowance_ends_a_thread() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (let* ((cleaned (vector nil)) \
                (th (make-thread (lambda () (unwind-protect (loop) (setf (svref cleaned 0) t))))) \
                (p (quokka::thread-process th))) \
           (list (quokka::%process-allow-steps p 10000) \
                 (join-thread th :default :ended) \
                 (svref cleaned 0) \
                 (quokka::%process-allowance-spent-p p) \
                 (quokka::%process-state p))) \
         (let* ((th (make-thread (lambda () (+ 1 2)))) \
                (p (quokka::thread-process th))) \
           (quokka::%process-allow-steps p 100000) \
           (list (join-thread th) (quokka::%process-allowance-spent-p p))) \
         (flet ((count-until-ended (busy) \
                  (let* ((out (vector nil)) \
                         (th (make-thread (lambda () \
                                            (quokka::%process-allow-steps \
                                             (quokka::%current-process) 50000) \
                                            (let ((n 0)) \
                                              (unwind-protect (loop (setq n (+ n 1))) \
                                                (setf (svref out 0) n)))))) \
                         (other (when busy (make-thread (lambda () (loop (thread-yield))))))) \
                    (join-thread th :default nil) \
                    (when other (terminate-thread other) (join-thread other :default nil)) \
                    (svref out 0)))) \
           (let ((alone (count-until-ended nil)) (beside (count-until-ended t))) \
             (list (> alone 100) (= alone beside)))) \
         (let* ((inner (vector nil)) \
                (th (make-thread (lambda () \
                                   (let ((child (make-thread (lambda () (loop))))) \
                                     (setf (svref inner 0) child) \
                                     (join-thread child :default :child-ended)))))) \
           (quokka::%process-allow-steps (quokka::thread-process th) 100000) \
           (list (join-thread th :default :outer-ended) \
                 (quokka::%process-allowance-spent-p (quokka::thread-process th)) \
                 (quokka::%process-allowance-spent-p (quokka::thread-process (svref inner 0))))) \
         (list (quokka::%process-allow-steps (quokka::%current-process) 10) \
               (handler-case (quokka::%process-allow-steps (quokka::%current-process) 0) \
                 (type-error () :refused)))",
    );
    assert_eq!(
        out,
        "=> T\n=> (T :ENDED T T :TERMINATED)\n=> (3 NIL)\n=> (T T)\n\
         => (:CHILD-ENDED NIL T)\n=> (NIL :REFUSED)\n"
    );
}

/// A thread an error stopped opens the debugger too, which says which thread
/// it is; `abort` there ends that thread, and the main thread carries on.
#[test]
fn a_thread_can_be_debugged() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (let ((th (quokka-thread:make-thread (lambda () (car 'oops)) :name \"worker\"))) \
           (quokka-thread:join-thread th :default :aborted))",
        &["backtrace", "abort"],
    );
    assert!(
        out.contains("debugger invoked on a TYPE-ERROR in thread \"worker\": "),
        "{out}"
    );
    assert!(
        out.contains("  0: [ABORT] Terminate this thread.\n"),
        "{out}"
    );
    // That the thread ended is said on `*error-output*`, which a host keeps
    // apart from the session (#110).
    assert!(
        out.ends_with("0] backtrace\n0: (LAMBDA)\n0] abort\n=> :ABORTED\n"),
        "{out}"
    );
    let said = ERRORS.with(|errors| errors.borrow().clone());
    assert!(
        said.contains("; thread \"worker\" ended: The value OOPS is not of type LIST\n"),
        "{said}"
    );
}

/// A thread whose debugger waits for the console says so in one line
/// (#265): before, it waited without a word until someone joined it.
#[test]
fn a_thread_waiting_for_the_console_says_so() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defvar *bad* (quokka-thread:make-thread (lambda () (error \"boom\")) :name \"bad\")) \
         (dotimes (i 5) (quokka-thread:thread-yield)) \
         (+ 1 1)",
        &[],
    );
    assert!(out.ends_with("=> 2\n"), "{out}");
    let said = ERRORS.with(|errors| errors.borrow().clone());
    assert!(
        said.contains("; thread \"bad\" is waiting for the console: boom\n"),
        "{said}"
    );
}

/// `join-thread` as SBCL's (#265): with a default, the second value says
/// why the thread gave no values, `:abort` or `:timeout`; without one, the
/// `join-thread-error` says it in `join-thread-problem`, and in its report.
/// A random state read with `#S` is checked: four zeros, which the
/// generator cannot leave, and words that are not numbers are refused.
#[test]
fn join_thread_says_why_and_random_states_are_checked() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (multiple-value-list (join-thread (make-thread (lambda () (abort))) :default :d)) \
         (let* ((th (make-thread (lambda () (loop)))) \
                (got (multiple-value-list (join-thread th :default :d :timeout 0)))) \
           (terminate-thread th) \
           (join-thread th :default nil) \
           got) \
         (handler-case (join-thread (current-thread)) \
           (join-thread-error (c) (join-thread-problem c))) \
         (handler-case (join-thread (make-thread (lambda () (abort)))) \
           (join-thread-error (c) \
             (list (join-thread-problem c) \
                   (search \"did not return normally\" (princ-to-string c)) t))) \
         (random-state-p (read-from-string \"#S(random-state :words #(1 2 3 4))\")) \
         (handler-case (read-from-string \"#S(random-state :words #(0 0 0 0))\") \
           (type-error () :refused)) \
         (handler-case (read-from-string \"#S(random-state :words foo)\") \
           (type-error () :refused))",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[1], "=> (:D :ABORT)", "{out}");
    assert_eq!(lines[2], "=> (:D :TIMEOUT)", "{out}");
    assert_eq!(lines[3], "=> :SELF-JOIN", "{out}");
    assert!(
        lines[4].starts_with("=> (:ABORT ") && lines[4].ends_with(" T)"),
        "{out}"
    );
    assert_eq!(&lines[5..], ["=> T", "=> :REFUSED", "=> :REFUSED"], "{out}");
}

/// What only Quokka can be held to (#124): the default `#<...>` of an
/// instance, a condition and the metaobjects, which SBCL writes with an
/// address Quokka does not have.
#[test]
fn print_object_prints_metaobjects() {
    let out = run_compiled(
        "(defclass point () ((x :initarg :x))) \
         (defclass circle (point) ()) \
         (defgeneric area (s)) \
         (defmethod area ((s circle)) 1) \
         (defmethod area :around ((s point)) (call-next-method)) \
         (prin1-to-string (make-instance 'point)) \
         (prin1-to-string (list (make-instance 'circle))) \
         (prin1-to-string (find-class 'point)) \
         (prin1-to-string #'area) \
         (prin1-to-string (find-method #'area nil (list (find-class 'circle)))) \
         (prin1-to-string (find-method #'area '(:around) (list (find-class 'point)))) \
         (prin1-to-string (first (quokka::%class-slots (find-class 'point)))) \
         (handler-case (error \"x\") (error (c) (prin1-to-string c))) \
         (let ((*print-readably* t)) \
           (handler-case (prin1-to-string (make-instance 'point)) (print-not-readable () :nr))) \
         (progn (defmethod print-object ((c simple-error) s) \
                  (write-string \"[\" s) (call-next-method) (write-string \"]\" s)) :ok) \
         (handler-case (error \"y\") (error (c) (prin1-to-string c)))",
    );
    assert_eq!(
        out,
        "=> #<STANDARD-CLASS POINT>\n=> #<STANDARD-CLASS CIRCLE>\n=> #<STANDARD-GENERIC-FUNCTION AREA (0)>\n\
         => #<STANDARD-METHOD AREA (CIRCLE)>\n=> #<STANDARD-METHOD AREA :AROUND (POINT)>\n\
         => \"#<POINT>\"\n=> \"(#<CIRCLE>)\"\n=> \"#<STANDARD-CLASS POINT>\"\n\
         => \"#<STANDARD-GENERIC-FUNCTION AREA (2)>\"\n\
         => \"#<STANDARD-METHOD AREA (CIRCLE)>\"\n\
         => \"#<STANDARD-METHOD AREA :AROUND (POINT)>\"\n\
         => \"#<QUOKKA-MOP:STANDARD-EFFECTIVE-SLOT-DEFINITION X>\"\n\
         => \"#<SIMPLE-ERROR \\\"x\\\">\"\n=> :NR\n=> :OK\n=> \"[#<SIMPLE-ERROR \\\"y\\\">]\"\n"
    );
}

/// A `print-object` method on a built-in class is honoured wherever such an
/// object is printed (#124; CLHS 11.1.2.1.2 leaves it undefined, and SBCL
/// honours one on `cons` but not always one on `integer`), with
/// `call-next-method` reaching the printer's own code.
#[test]
fn print_object_on_a_built_in_class() {
    let out = run_compiled(
        "(prin1-to-string '(1 (2))) \
         (progn (defmethod print-object ((x integer) s) (write-string \"I\" s)) :ok) \
         (progn (defmethod print-object ((x cons) s) \
                  (write-string \"<\" s) (call-next-method) (write-string \">\" s)) :ok) \
         (prin1-to-string '(1 (2))) \
         (prin1-to-string (vector 3 '(4))) \
         (format nil \"~A\" 5)",
    );
    assert_eq!(
        out,
        "=> \"(1 (2))\"\n=> :OK\n=> :OK\n=> \"<(I <(I)>)>\"\n=> \"#(I <(I)>)\"\n=> \"I\"\n"
    );
}

/// `*print-circle*` still finds shared and circular tails once a program has
/// a `print-object` method on a built-in class, which sends every list
/// through `print-object` in the first pass too (#124, found in review: a
/// circular list then never finished printing).
#[test]
fn print_circle_after_a_method_on_a_built_in_class() {
    let out = run_compiled(
        "(progn (defmethod print-object ((h hash-table) s) (write-string \"TABLE\" s)) :ok) \
         (prin1-to-string (list (make-hash-table))) \
         (let* ((*print-circle* t) (x (list 1 2)) (y (list x (cdr x)))) (prin1-to-string y)) \
         (let* ((*print-circle* t) (x (list 1 2))) (setf (cdr (last x)) x) (prin1-to-string x)) \
         (let* ((*print-circle* t) (x (list 1 2))) (prin1-to-string (list x x)))",
    );
    assert_eq!(
        out,
        "=> :OK\n=> \"(TABLE)\"\n=> \"((1 . #1=(2)) #1#)\"\n=> \"#1=(1 2 . #1#)\"\n\
         => \"(#1=(1 2) #1#)\"\n"
    );
}

/// Under `*print-circle*` a structure with only the default methods is
/// walked by its slots in the first pass, as before `print-object`, not
/// printed through the generic function into a discarded stream: three
/// hundred of them fit the step budget (#124, found in review: 230 did,
/// against 350 before).
#[test]
fn print_circle_walks_plain_structures() {
    let out = run_compiled(
        "(progn (defstruct bp a b) :ok) \
         (let ((*print-circle* t) (l nil)) \
           (dotimes (i 300) (push (make-bp :a i :b (list i)) l)) \
           (< 0 (length (prin1-to-string l))))",
    );
    assert_eq!(out, "=> :OK\n=> T\n");
}

/// `describe` (#124): the text is Quokka's own, in outline what SBCL's is —
/// the object, its kind in brackets, then what that kind of object has.
#[test]
fn describe_calls_describe_object() {
    let out = run_compiled(
        "(progn (defclass dpoint () ((x :initarg :x) (y))) :ok) \
         (progn (defstruct dpos a b) :ok) \
         (with-output-to-string (s) (describe (make-instance 'dpoint :x 1) s)) \
         (with-output-to-string (s) (describe (make-dpos :a 1 :b \"b\") s)) \
         (with-output-to-string (s) (describe 5 s)) \
         (with-output-to-string (s) (describe '(1 2) s)) \
         (with-output-to-string (s) (describe \"abc\" s)) \
         (let ((s (with-output-to-string (o) (describe 'dpoint o)))) \
           (mapcar (lambda (x) (not (null x))) (list (search \"DPOINT names the standard-class #<STANDARD-CLASS DPOINT>\" s) \
                 (search \"Class precedence-list: DPOINT, STANDARD-OBJECT, T\" s) \
                 (search \"Direct superclasses: STANDARD-OBJECT\" s) \
                 (search \"No subclasses.\" s)))) \
         (defvar *dv* 3) \
         (not (null (search \"*DV* names a special variable:\" \
                            (with-output-to-string (o) (describe '*dv* o)))))",
    );
    assert_eq!(
        out,
        "=> :OK\n=> :OK\n\
         => \"#<DPOINT>\n  [standard-object]\n\nSlots with :INSTANCE allocation:\n  \
         X                              = 1\n  \
         Y                              = #<unbound slot>\n\"\n\
         => \"#S(DPOS :A 1 :B \\\"b\\\")\n  [structure-object]\n\nSlots with :INSTANCE allocation:\n  \
         A                              = 1\n  \
         B                              = \\\"b\\\"\n\"\n\
         => \"5\n  [fixnum]\n\"\n\
         => \"(1 2)\n  [list]\n\"\n\
         => \"\\\"abc\\\"\n  [simple-string]\n\nElement-type: CHARACTER\nLength: 3\n\"\n\
         => (T T T T)\n=> *DV*\n=> T\n"
    );
}

/// The library's own structures are described by their class, as SBCL
/// describes them, not as `[structure-object]`; a package by its names and
/// the packages it uses and is used by (#124).
#[test]
fn describe_names_the_library_structures() {
    let out = run_compiled(
        "(progn (defpackage :described (:use :cl) (:nicknames :dsc)) :ok) \
         (with-output-to-string (s) (describe (find-package :described) s)) \
         (let ((text (with-output-to-string (s) (describe *readtable* s)))) \
           (not (null (search \"[readtable]\" text)))) \
         (let ((text (with-output-to-string (s) (describe (make-string-output-stream) s)))) \
           (not (null (search \"[string-stream]\" text))))",
    );
    assert_eq!(
        out,
        "=> :OK\n\
         => \"#<PACKAGE \\\"DESCRIBED\\\">\n  [package]\n\nNicknames: DSC\n\
         Use-list: COMMON-LISP\nUsed-by-list: \n\"\n\
         => T\n=> T\n"
    );
}

/// An obsolete instance of a class that is not finalized just now, because
/// a redefinition named a superclass not defined yet, is brought up to the
/// layout the class was last finalized with, and reads its own slots
/// (#124, found in review: it read them through the new layout, swapped).
/// SBCL refuses the last `defclass`, so this is Quokka's alone.
#[test]
fn an_obsolete_instance_of_an_unfinalized_class() {
    let out = run_compiled(
        "(progn (defclass ra () ((x :initform :x) (y :initform :y))) :ok) \
         (defvar *ra* (make-instance 'ra)) \
         (progn (defclass ra () ((y :initform :y) (x :initform :x))) :ok) \
         (progn (defclass ra (not-defined-yet) ((y :initform :y) (x :initform :x) (z))) :ok) \
         (list (slot-value *ra* 'x) (slot-value *ra* 'y))",
    );
    assert_eq!(out, "=> :OK\n=> *RA*\n=> :OK\n=> :OK\n=> (:X :Y)\n");
}

/// `change-class` accepts a keyword that an `update-instance-for-different-class`
/// method applicable to both the previous and the new class declares (CLHS
/// 7.1.2); and the copy of a funcallable instance as it was is itself
/// funcallable, calling what the instance calls (#124, found in review).
/// SBCL 2.6.10 fails inside its own error reporting on both, so they are
/// held to CLHS here.
#[test]
fn change_class_initargs_and_funcallable_copies() {
    let out = run_compiled(
        "(progn (defclass ic0 () ()) (defclass ic2 () ((v :initform 0))) \
           (defmethod update-instance-for-different-class :after ((p ic0) (c ic2) &key extra) \
             (setf (slot-value c 'v) extra)) :ok) \
         (slot-value (change-class (make-instance 'ic0) 'ic2 :extra 3) 'v) \
         (progn (defclass fa () ((n :initarg :n)) (:metaclass quokka::funcallable-standard-class)) \
                (defclass fb () ((n :initarg :n)) (:metaclass quokka::funcallable-standard-class)) \
                (defvar *seen* nil) \
                (defmethod update-instance-for-different-class :before ((p fa) (c fb) &rest r) \
                  r (setq *seen* (list (functionp p) (funcall p 2) (slot-value p 'n)))) \
                :ok) \
         (let ((f (make-instance 'fa :n 1))) \
           (quokka::%set-funcallable-instance-function f (lambda (x) (* x 10))) \
           (change-class f 'fb) \
           (list *seen* (funcall f 3) (slot-value f 'n)))",
    );
    assert_eq!(out, "=> :OK\n=> 3\n=> :OK\n=> ((T 20 1) 30 1)\n");
}

/// C2 in #39's terms: the cold-built world, rebuilt once by itself.
fn rebuilt_image() -> &'static [u8] {
    static IMAGE: std::sync::OnceLock<Vec<u8>> = std::sync::OnceLock::new();
    IMAGE.get_or_init(|| rebuild(compiled_image()))
}

/// A rebuilt world is a whole world (#48): every differential file, tier 0
/// and tier 1, agrees with its baseline in it, as in the cold-built one.
#[test]
fn a_rebuilt_world_passes_every_differential_file() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/lisp");
    let mut checked = 0;
    for entry in std::fs::read_dir(&dir).expect("tests/lisp is there") {
        let path = entry.expect("a directory entry").path();
        if path.extension().and_then(|e| e.to_str()) != Some("lisp") {
            continue;
        }
        let stem = path
            .file_stem()
            .and_then(|s| s.to_str())
            .expect("a name")
            .to_string();
        let source = std::fs::read_to_string(&path).expect("the file reads");
        let expected =
            std::fs::read_to_string(path.with_extension("expected")).expect("a baseline");
        let actual = run_compiled_in(rebuilt_image(), &source);
        compare(&stem, &source, &expected, &actual);
        checked += 1;
    }
    assert!(
        checked >= 22,
        "only {checked} differential files were found"
    );
}

/// C3: the world rebuilt twice.
fn twice_rebuilt_image() -> &'static [u8] {
    static IMAGE: std::sync::OnceLock<Vec<u8>> = std::sync::OnceLock::new();
    IMAGE.get_or_init(|| rebuild(rebuilt_image()))
}

/// And a rebuilt world can rebuild itself again — C3 from C2 — replacing as
/// many names from as many forms.
#[test]
fn a_rebuilt_world_rebuilds_again() {
    let out = run_compiled_in(
        twice_rebuilt_image(),
        "(list (+ 1 2) (read-from-string \"cl:car\"))",
    );
    assert_eq!(out, "=> (3 CAR)\n");
}

/// Every compiled function a world holds under a name, described so that two
/// generations can be compared: `(qualified name, description)`, sorted.
fn describe_world(image: &[u8]) -> Vec<(String, String)> {
    use quokka_vm::heap::symbol;
    let mut heap = quokka_vm::image::load(image, 1 << 22).expect("the image loads");
    heap.mutate(|mc| {
        let mut out = Vec::new();
        let mut cursor = mc.system_symbols();
        while cursor.is_cons() {
            let sym = mc.car(cursor);
            cursor = mc.cdr(cursor);
            let definition = mc.slot(sym, symbol::FUNCTION);
            if definition.is_object() {
                let mut gensyms = Vec::new();
                let text = describe(mc, definition, &mut gensyms, 0);
                out.push((qualified(mc, sym, &mut Vec::new()), text));
            }
        }
        out.sort();
        out
    })
}

/// A symbol as `PACKAGE::NAME`, a keyword as `:NAME`, and an uninterned one
/// — a gensym — as `#:G` and the order it was first met in, so that two
/// generations whose gensym counters differ still describe alike.
fn qualified<'h>(
    mc: &quokka_vm::heap::Mutation<'h>,
    sym: quokka_vm::value::Value<'h>,
    gensyms: &mut Vec<quokka_vm::value::Value<'h>>,
) -> String {
    use quokka_vm::heap::symbol;
    let name = mc.symbol_name(sym);
    let home = mc.slot(sym, symbol::HOME);
    if home.is_nil() {
        let n = gensyms.iter().position(|g| *g == sym).unwrap_or_else(|| {
            gensyms.push(sym);
            gensyms.len() - 1
        });
        return format!("#:G{n}");
    }
    match home.as_fixnum() {
        Some(0) => format!("?::{name}"),
        Some(_) => format!(":{name}"),
        // A package object: a `%package` structure, whose name is slot 1.
        None => format!("{}::{name}", mc.string_to_rust(mc.slot(home, 1))),
    }
}

/// Everything about V that a compiler decided, recursively: a function's
/// code bytes, parameters, stack depth, name and constants; a closure's
/// function and environment; lists, vectors and strings by content.
fn describe<'h>(
    mc: &quokka_vm::heap::Mutation<'h>,
    v: quokka_vm::value::Value<'h>,
    gensyms: &mut Vec<quokka_vm::value::Value<'h>>,
    depth: usize,
) -> String {
    use quokka_vm::heap::ObjectType;
    if depth > 64 {
        return "#<deep>".into();
    }
    if v.is_cons() {
        let mut parts = Vec::new();
        let mut cursor = v;
        while cursor.is_cons() {
            parts.push(describe(mc, mc.car(cursor), gensyms, depth + 1));
            cursor = mc.cdr(cursor);
        }
        if !cursor.is_nil() {
            parts.push(format!(". {}", describe(mc, cursor, gensyms, depth + 1)));
        }
        return format!("({})", parts.join(" "));
    }
    if !v.is_object() {
        return quokka_vm::printer::print(mc, v);
    }
    let header = mc.header(v);
    match header.object_type {
        ObjectType::Symbol => qualified(mc, v, gensyms),
        t if t.is_string() => format!("{t:?}{}", quokka_vm::printer::print(mc, v)),
        ObjectType::Function => {
            use quokka_vm::code::function;
            let code: String = quokka_vm::code::code_bytes(mc, v)
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            format!(
                "fn[{} params={} stack={} code={} constants={}]",
                describe(mc, mc.slot(v, function::NAME), gensyms, depth + 1),
                describe(mc, mc.slot(v, function::PARAMS), gensyms, depth + 1),
                describe(mc, mc.slot(v, function::MAX_STACK), gensyms, depth + 1),
                code,
                describe(mc, mc.slot(v, function::CONSTANTS), gensyms, depth + 1),
            )
        }
        // An instance of a class (#124) is described by its class's name:
        // it is not something a compiler decided, and its slots lead into
        // the whole graph of classes and methods, which a walk bounded only
        // by depth would follow along every branch. `a_rebuilt_world_is_the_
        // same_world` still compares every word of it.
        ObjectType::StandardInstance | ObjectType::FuncallableInstance => {
            let wrapper =
                quokka_vm::instance::wrapper(mc, v).unwrap_or(quokka_vm::value::Value::NIL);
            let name = if wrapper.is_object() {
                let class = mc.slot(wrapper, 0);
                match quokka_vm::instance::slots(mc, class) {
                    Some(slots) if slots.is_object() => {
                        describe(mc, mc.slot(slots, 0), gensyms, depth + 1)
                    }
                    _ => "?".into(),
                }
            } else {
                "?".into()
            };
            format!("{:?}<{name}>", header.object_type)
        }
        t if t.slots_are_values() => {
            let slots: Vec<String> = (0..header.slots)
                .map(|i| describe(mc, mc.slot(v, i), gensyms, depth + 1))
                .collect();
            format!("{t:?}[{}]", slots.join(" "))
        }
        t => format!("{t:?}<{} raw words>", header.slots),
    }
}

/// The words of an image file: its header, then its heap.
fn image_words(image: &[u8]) -> (Vec<u64>, Vec<u64>) {
    let words: Vec<u64> = image
        .chunks_exact(8)
        .map(|c| u64::from_le_bytes(c.try_into().expect("eight bytes")))
        .collect();
    let (header, heap) = words.split_at(quokka_vm::image::HEADER_WORDS);
    (header.to_vec(), heap.to_vec())
}

/// Where in an image's header the two counters live that differ between
/// generations by design. The header is magic, version, length, checksum,
/// then the scalars in `Scalars::to_words` order — sequence first, the
/// gensym counter seventeenth. Both are confirmed against the loaded world,
/// so a reordering fails here rather than allowing the wrong word.
const CHECKSUM_WORD: usize = 3;
const SEQUENCE_WORD: usize = 4;
const GENSYM_COUNTER_WORD: usize = 4 + 16;

fn confirm_header_layout(image: &[u8]) {
    let (header, _) = image_words(image);
    let mut heap = quokka_vm::image::load(image, 1 << 22).expect("the image loads");
    assert_eq!(
        header[SEQUENCE_WORD],
        heap.sequence(),
        "the sequence word moved"
    );
    // The counter holds the last number issued, so the next gensym is one
    // more. It is the machine's own counter, which the primitive `gensym`
    // advanced until the library's `gensym` (step Y, #72) took over with
    // `*gensym-counter*`; the cold build still uses it, so it is still in
    // the header, and asked for here directly.
    let name = heap.mutate(|mc| {
        let made = mc.gensym();
        mc.symbol_name(made)
    });
    assert_eq!(
        name,
        format!("G{}", header[GENSYM_COUNTER_WORD] + 1),
        "the gensym counter word moved"
    );
}

/// The heap of a saved world, object by object: each object's first word and
/// its type, read from headers the way the collector reads them (tag `101`,
/// subtag 31 in the low byte, the type in the next, the slot count above).
/// A word that is not a header begins a two-word cons.
fn objects(heap: &[u64]) -> Vec<(usize, u8, usize)> {
    let mut out = Vec::new();
    let mut at = 0;
    while at < heap.len() {
        let word = heap[at];
        if word & 0xFF == 0xFD {
            let slots = (word >> 16) as usize;
            out.push((at, ((word >> 8) & 0xFF) as u8, slots));
            at += 1 + slots;
        } else {
            at += 2;
        }
    }
    assert_eq!(at, heap.len(), "the walk lost the object boundaries");
    out
}

/// The text of a string object at `at`: packed (eight Latin-1 bytes a word,
/// after a count) or one character a word.
fn string_at(heap: &[u64], at: usize, object_type: u8, slots: usize) -> String {
    if object_type == quokka_vm::heap::ObjectType::PackedString as u8 {
        // Bounded by the object's size: read with the other world's layout,
        // the count word may belong to something else.
        let wide = heap[at + 1] & quokka_vm::heap::PACKED_WIDE != 0;
        let raw = (heap[at + 1] & !quokka_vm::heap::PACKED_WIDE) as usize;
        if wide {
            let count = raw.min(slots.saturating_sub(1) * 4);
            return (0..count)
                .map(|i| {
                    let code = (heap[at + 2 + i / 4] >> ((i % 4) * 16)) as u16;
                    char::from_u32(u32::from(code)).unwrap_or('?')
                })
                .collect();
        }
        let count = raw.min(slots.saturating_sub(1) * 8);
        (0..count)
            .map(|i| char::from((heap[at + 2 + i / 8] >> ((i % 8) * 8)) as u8))
            .collect()
    } else {
        (0..slots)
            .filter_map(|i| char::from_u32(heap[at + 1 + i] as u32))
            .collect()
    }
}

/// Compare two saved worlds word by word, allowing only what differs between
/// generations by design: the names of uninterned symbols (gensyms), if they
/// correspond consistently, and the header's checksum, sequence number and
/// gensym counter. Returns what else differs.
fn whole_world_differences(a: &[u8], b: &[u8]) -> Vec<String> {
    use quokka_vm::heap::{symbol, ObjectType};
    let (header_a, heap_a) = image_words(a);
    let (header_b, heap_b) = image_words(b);
    let mut wrong = Vec::new();
    for (i, (x, y)) in header_a.iter().zip(&header_b).enumerate() {
        if x != y && ![CHECKSUM_WORD, SEQUENCE_WORD, GENSYM_COUNTER_WORD].contains(&i) {
            wrong.push(format!("header word {i}: {x:#x} against {y:#x}"));
        }
    }
    if heap_a.len() != heap_b.len() {
        wrong.push(format!(
            "heaps of {} and {} words",
            heap_a.len(),
            heap_b.len()
        ));
        return wrong;
    }
    // Every word of every gensym's name may differ — provided the two names
    // correspond one to one.
    let found = objects(&heap_a);
    let by_start: std::collections::HashMap<usize, (u8, usize)> =
        found.iter().map(|&(at, t, n)| (at, (t, n))).collect();
    let nil = quokka_vm::value::Value::NIL.bits();
    let mut allowed = std::collections::HashSet::new();
    let mut names: std::collections::HashMap<String, String> = std::collections::HashMap::new();
    let mut back: std::collections::HashMap<String, String> = std::collections::HashMap::new();
    for &(at, t, _) in &found {
        if t != ObjectType::Symbol as u8 || heap_a[at + 1 + symbol::HOME] != nil {
            continue;
        }
        let name_ref = heap_a[at + 1 + symbol::NAME];
        let name_at = (name_ref >> 3) as usize;
        let Some(&(nt, ns)) = by_start.get(&name_at) else {
            continue;
        };
        let (text_a, text_b) = (
            string_at(&heap_a, name_at, nt, ns),
            string_at(&heap_b, name_at, nt, ns),
        );
        if names
            .insert(text_a.clone(), text_b.clone())
            .is_some_and(|t| t != text_b)
            || back
                .insert(text_b.clone(), text_a.clone())
                .is_some_and(|t| t != text_a)
        {
            wrong.push(format!("gensym {text_a} does not correspond to one name"));
        }
        allowed.extend(name_at..=name_at + ns);
    }
    for (i, (x, y)) in heap_a.iter().zip(&heap_b).enumerate() {
        if x != y && !allowed.contains(&i) {
            wrong.push(format!("heap word {i}: {x:#x} against {y:#x}"));
        }
    }
    wrong
}

/// **The fixpoint** (#39's gate, step F). Every compiled function the
/// cold-built world holds under a name (C1, compiled by the interpreted
/// compiler) must be what the world rebuilt by itself holds (C2, compiled by
/// C1's compiled compiler), and what that rebuilds holds (C3).
#[test]
fn the_compiler_reproduces_itself() {
    let c1 = describe_world(compiled_image());
    let c2 = describe_world(rebuilt_image());
    let c3 = describe_world(twice_rebuilt_image());
    let report = |a: &[(String, String)], b: &[(String, String)], what: &str| {
        let names_a: Vec<&String> = a.iter().map(|(n, _)| n).collect();
        let names_b: Vec<&String> = b.iter().map(|(n, _)| n).collect();
        let differ: Vec<&String> = a
            .iter()
            .filter(|(n, d)| b.iter().any(|(m, e)| m == n && e != d))
            .map(|(n, _)| n)
            .collect();
        eprintln!(
            "{what}: {} and {} named functions; {} differ: {:?}",
            names_a.len(),
            names_b.len(),
            differ.len(),
            &differ[..differ.len().min(40)]
        );
        differ.len()
    };
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/fixpoint");
    let _ = std::fs::create_dir_all(&dir);
    for (file, world) in [("c1.txt", &c1), ("c2.txt", &c2), ("c3.txt", &c3)] {
        let text: Vec<String> = world.iter().map(|(n, d)| format!("{n}\n  {d}\n")).collect();
        let _ = std::fs::write(dir.join(file), text.concat());
    }
    let first = report(&c1, &c2, "C1 against C2");
    let second = report(&c2, &c3, "C2 against C3");
    assert_eq!((first, second), (0, 0), "see target/fixpoint/c*.txt");
}

/// **The fixpoint, for the whole world** (#50). C2 and C3 are the same
/// world: the same objects in the same places, word for word, except the
/// gensyms' names — a counter that only goes up — and the header's
/// checksum, sequence number and gensym counter. This sees what comparing
/// named functions cannot: code held in data, such as the readtable's reader
/// macros, every symbol, and the heap's layout.
#[test]
fn a_rebuilt_world_is_the_same_world() {
    confirm_header_layout(twice_rebuilt_image());
    let wrong = whole_world_differences(rebuilt_image(), twice_rebuilt_image());
    assert!(
        wrong.is_empty(),
        "C2 and C3 differ:\n{}",
        wrong[..wrong.len().min(20)].join("\n")
    );
}

/// The comparisons can fail: they are not passing by comparing nothing. One
/// redefined function is exactly one named function that differs, and a
/// world that has run one more form is not the same world.
#[test]
fn the_fixpoint_notices_a_change() {
    use quokka_vm::vm::eval_source;
    let mut heap = quokka_vm::image::load(rebuilt_image(), 1 << 22).expect("the image loads");
    let mut host = SharedHost(
        std::rc::Rc::new(std::cell::RefCell::new(String::new())),
        Vec::new(),
    );
    eval_source(
        &mut heap,
        // Continued, as a person who means it does (#253).
        "(handler-bind ((package-error #'continue)) \
           (eval '(defun abs (n) (if (minusp n) (- 0 n) n))))",
        BUDGET,
        SLICE,
        &mut host,
        |_| true,
    )
    .expect("the redefinition runs");
    let changed = quokka_vm::image::save(&mut heap);
    let before = describe_world(rebuilt_image());
    let after = describe_world(&changed);
    let differ: Vec<&String> = before
        .iter()
        .filter(|(n, d)| after.iter().any(|(m, e)| m == n && e != d))
        .map(|(n, _)| n)
        .collect();
    assert_eq!(differ, ["COMMON-LISP::ABS"]);
    assert!(!whole_world_differences(rebuilt_image(), &changed).is_empty());
}

/// `rebuild.lisp` names the library's files itself, since it asks the host
/// for them; it must name the same files, in the same order, as the cold
/// build loads.
#[test]
fn the_rebuild_reads_the_library_the_cold_build_loads() {
    let names: Vec<String> = quokka_bootstrap::boot::LIBRARY
        .iter()
        .map(|(name, _)| format!("\"lisp/library/{name}\""))
        .collect();
    let out = run_compiled("quokka::%library-files");
    assert_eq!(out, format!("=> ({})\n", names.join(" ")));
}

/// An exported application's world (#329) is the library without the
/// environment, so nothing in the rest may name what the environment defines:
/// a call of it would be an undefined function on someone else's computer.
/// Read from the sources, since a call is late bound and the build cannot
/// notice. Words that are also the names of variables are let through.
#[test]
fn an_application_world_calls_nothing_it_lacks() {
    use quokka_bootstrap::boot::{library_of, World, ENVIRONMENT, LIBRARY};
    let ordinary = ["HISTORY", "HELP"];
    let tokens = |form: &str| -> Vec<String> {
        // The odd pieces between quotes are strings: what a message says, and
        // the names `packages.lisp` exports.
        let code: Vec<&str> = form.split('"').step_by(2).collect();
        code.join(" ")
            .split(|c: char| c.is_whitespace() || "()'`,#".contains(c))
            .filter(|t| !t.is_empty())
            .map(str::to_string)
            .collect()
    };
    let defined = |source: &str| -> Vec<String> {
        read_with_rust(source)
            .iter()
            .map(|form| form.trim_start_matches("=> "))
            .filter(|form| form.starts_with("(DEF"))
            .filter_map(|form| tokens(form).into_iter().nth(1))
            .collect()
    };
    let runtime = library_of(World::Application);
    let kept: std::collections::HashSet<String> =
        runtime.iter().flat_map(|(_, text)| defined(text)).collect();
    let missing: std::collections::HashSet<String> = LIBRARY
        .iter()
        .filter(|(name, _)| ENVIRONMENT.contains(name))
        .flat_map(|(_, text)| defined(text))
        .filter(|name| !kept.contains(name) && !ordinary.contains(&name.as_str()))
        .collect();
    assert!(missing.contains("LISTENER") && missing.contains("%REPLAY-JOURNALS"));
    // The person's program may call any function of Common Lisp's, so none
    // may be the environment's alone.
    let standard = include_str!("../../../lisp/library/cl-symbols.lisp");
    let lost: Vec<&String> = missing
        .iter()
        .filter(|name| standard.contains(&format!("\"{name}\"")))
        .collect();
    assert!(lost.is_empty(), "Common Lisp's, and not there: {lost:?}");
    let mut named = Vec::new();
    for (file, text) in &runtime {
        for token in read_with_rust(text).iter().flat_map(|form| tokens(form)) {
            if missing.contains(&token) {
                named.push(format!("{file}: {token}"));
            }
        }
    }
    named.dedup();
    assert!(
        named.is_empty(),
        "named, and not there: {}",
        named.join(", ")
    );
}

/// `run_forms`, in a compiled world, entirely in the image's own Lisp
/// (#47): each form read by the Lisp reader in `CL-USER`, evaluated by
/// `eval` — compiled by the image's compiler and run on the VM — and printed
/// by the Lisp printer, one at a time, so a `defstruct` has run before the
/// form that uses its accessors is read, which is the order a file means. A
/// compile error is a condition, and so arrives as the form's `!! error`,
/// exactly as a deliberately malformed form errs at run time when
/// interpreted. The interpreted leg prints with the Rust printer against the
/// same baseline, so the two printers are held to one answer.
///
/// Anything a form writes to `*standard-output*` comes first, as SBCL's does
/// in the oracle's output.
fn run_compiled(source: &str) -> String {
    run_compiled_in(compiled_image(), source)
}

/// A heap that fills is a `storage-condition` the program is told of, in a
/// reserve granted for the telling (#159). It was the one failure that was
/// not a condition: the form stopped where it stood, and in the browser the
/// command loop failed with it. A handler for errors does not take it; one
/// that names it can let something go and carry on; unhandled, it is
/// reported and the world is as it was, with what filled it still there.
#[test]
fn a_full_heap_is_a_storage_condition() {
    use quokka_vm::vm::{eval_source, Outcome};
    // A small heap: the world, and room for about a million words more.
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 15).expect("the image loads");
    let mut host = quokka_vm::host::NullHost::default();
    let mut said = Vec::new();
    eval_source(
        &mut heap,
        "(defvar *keep* nil) \
         (defun fill-up () (do () (nil) (push (make-array 1000) *keep*))) \
         (fill-up) \
         (plusp (length *keep*)) \
         (setq *keep* nil) \
         (handler-case (fill-up) (error () :an-error-handler-took-it)) \
         (setq *keep* nil) \
         (handler-case (fill-up) (storage-condition () (setq *keep* nil) :handled)) \
         (handler-case (make-array most-positive-fixnum) (storage-condition () :too-large)) \
         (+ 1 2)",
        u64::MAX,
        20_000,
        &mut host,
        |outcome| {
            said.push(match outcome {
                Outcome::Values(values) => Outcome::primary(&values).to_string(),
                Outcome::Error { message, .. } => format!("; {message}"),
                Outcome::Failed(e) => format!("; failed: {e}"),
            });
            true
        },
    )
    .expect("the world reads");
    assert!(said[2].starts_with("; out of heap"), "{said:?}");
    assert_eq!(
        said[3], "T",
        "what filled the heap is still there: {said:?}"
    );
    assert!(
        said[5].starts_with("; out of heap"),
        "not an error's to catch: {said:?}"
    );
    assert_eq!(said[7], ":HANDLED", "{said:?}");
    assert_eq!(said[8], ":TOO-LARGE", "{said:?}");
    assert_eq!(said[9], "3", "{said:?}");
    heap.verify().expect("and the heap is sound");
}

/// A program that lets go of some of what it holds each time it is told the
/// heap is full is told again the next time (#250). The reserve comes back
/// as soon as the world would fit under the old limit with the reserve to
/// spare; the first rule waited for half the limit, so after a handler that
/// shed a third the second fill stopped the form with no condition.
#[test]
fn a_heap_that_fills_again_is_told_again() {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 15).expect("the image loads");
    let mut host = quokka_vm::host::NullHost::default();
    let mut said = Vec::new();
    eval_source(
        &mut heap,
        "(defvar *keep* nil) \
         (defun fill-up () (do () (nil) (push (make-array 1000) *keep*))) \
         (defun shed-a-third () (setq *keep* (subseq *keep* (floor (length *keep*) 3)))) \
         (handler-case (fill-up) (storage-condition () (shed-a-third) :first)) \
         (handler-case (fill-up) (storage-condition () (shed-a-third) :second)) \
         (handler-case (fill-up) (storage-condition () (setq *keep* nil) :third))",
        u64::MAX,
        20_000,
        &mut host,
        |outcome| {
            said.push(match outcome {
                Outcome::Values(values) => Outcome::primary(&values).to_string(),
                Outcome::Error { message, .. } => format!("; {message}"),
                Outcome::Failed(e) => format!("; failed: {e}"),
            });
            true
        },
    )
    .expect("the world reads");
    assert_eq!(&said[3..], [":FIRST", ":SECOND", ":THIRD"], "{said:?}");
    heap.verify().expect("and the heap is sound");
}

/// A special variable's cell index comes back when its symbol dies (#247).
/// Every symbol that is ever bound takes an index, and every process's
/// bindings vector has a word at it; before #247 the index was the
/// symbol's for good, so `progv` over fresh gensyms grew every vector, and
/// every saved world, by a word a symbol for ever. Now the collector
/// closes up the indices of the symbols it copied, so they run from 0 with
/// no holes, and cuts the vectors back. Freeing the dead indices alone was
/// not enough: a system special first bound mid-churn took an index past
/// thirty thousand and kept the vector that long, and this test saw the
/// world grow by 260 KB.
#[test]
fn a_dead_symbols_cell_index_is_freed() {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 22).expect("the image loads");
    let mut host = quokka_vm::host::NullHost::default();
    let before = quokka_vm::image::save(&mut heap).len();
    let churn = |heap: &mut quokka_vm::heap::Heap, host: &mut quokka_vm::host::NullHost| {
        let mut said = Vec::new();
        eval_source(
            heap,
            "(let ((n 0)) \
               (dotimes (i 100000 n) \
                 (progv (list (gensym)) (list i) (incf n))))",
            u64::MAX,
            20_000,
            host,
            |outcome| {
                said.push(match outcome {
                    Outcome::Values(values) => Outcome::primary(&values).to_string(),
                    Outcome::Error { message, .. } => format!("; {message}"),
                    Outcome::Failed(e) => format!("; failed: {e}"),
                });
                true
            },
        )
        .expect("the world reads");
        assert_eq!(said, ["100000"]);
    };
    churn(&mut heap, &mut host);
    let after = quokka_vm::image::save(&mut heap).len();
    // A hundred thousand indices kept would be 800,000 bytes in the
    // running vector alone; what is left is the compiled form and its
    // results, a few kilobytes either way.
    assert!(
        after < before + 16 * 1024,
        "the world grew from {before} to {after} bytes"
    );
    // And a second round reuses what the first freed.
    churn(&mut heap, &mut host);
    let again = quokka_vm::image::save(&mut heap).len();
    assert!(
        again < before + 16 * 1024,
        "the world grew from {before} to {again} bytes"
    );
    heap.verify().expect("and the heap is sound");
}

/// Definitions the cross-reference did not see (#184): those inside a
/// top-level `progn`, or inside what a program's own macro expands into,
/// were recorded without what they call; and a macro used as a `setf` place
/// is expanded by `setf`, not by the compiler, so nothing noted it and
/// redefining it left its user unmarked.
#[test]
fn definitions_in_a_progn_and_macros_in_places_are_cross_referenced() {
    let out = run_compiled(
        "(progn (defun p1 () (g)) (defun p2 () (p1))) \
         (list (mapcar #'quokka-debug:definition-name (quokka-debug:who-calls 'g)) \
               (mapcar #'quokka-debug:definition-name (quokka-debug:who-calls 'p1))) \
         (defmacro both () '(progn (defun m1 () 1) (defun m2 () (m1)))) \
         (both) \
         (mapcar #'quokka-debug:definition-name (quokka-debug:who-calls 'm1)) \
         (defvar *pl* (list 1 2)) \
         (defmacro w (a) (list 'car a)) \
         (defun usew () (setf (w *pl*) 5) *pl*) \
         (defmacro w (a) (list 'cadr a)) \
         (mapcar #'quokka-debug:definition-name (quokka-debug:stale-definitions)) \
         (progn (quokka-debug:recompile-stale-definitions) (usew))",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[1], "=> ((P1) (P2))", "{out}");
    assert_eq!(lines[4], "=> (M2)", "{out}");
    assert_eq!(lines[9], "=> (USEW)", "{out}");
    assert_eq!(lines[10], "=> (1 5)", "{out}");
}

/// Three definitions SBCL refuses and Quokka took (#190): a standard type
/// given another meaning, which made `(typep 1 'integer)` false for the
/// whole world; `satisfies` with no predicate; and a class name set to
/// something that is not a class.
#[test]
fn definitions_that_would_break_the_world_are_refused() {
    let out = run_compiled(
        "(list (handler-case (deftype integer () 'string) (error () :refused)) (typep 1 'integer)) \
         (deftype small () '(integer 0 9)) \
         (list (typep 5 'small) \
               (handler-case (typep 1 '(satisfies)) (error () :refused)) \
               (typep 1 '(satisfies oddp))) \
         (defclass zz () ()) \
         (list (handler-case (setf (find-class 'broken) 5) (error () :refused)) \
               (eq (setf (find-class 'yy) (find-class 'zz)) (find-class 'yy)) \
               (setf (find-class 'yy) nil) \
               (find-class 'yy nil))",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[0], "=> (:REFUSED T)", "{out}");
    assert_eq!(lines[2], "=> (T :REFUSED T)", "{out}");
    assert_eq!(lines[4], "=> (:REFUSED T NIL NIL)", "{out}");

    // And the condition each of these signals is SBCL's.
    let out = run_compiled(
        "(defmacro ty (form) \
           `(handler-case (progn ,form :no-error) \
              (error (c) (quokka::%condition-type-of c)))) \
         (defgeneric g (a)) \
         (list (ty (defmethod g (a b) 1)) \
               (ty (eval '(defgeneric zg (x &key (y 1))))) \
               (ty (eval '(defgeneric zh ((x integer))))) \
               (ty (eval '(defgeneric zi (x x)))) \
               (ty (eval '(defgeneric if (x)))) \
               (ty (eval '(defclass sn () (t)))) \
               (ty (eval '(defclass sk () (:kw)))) \
               (ty (eval '(defclass si () ((a :initarg 5))))) \
               (ty (compute-restarts 5)) \
               (ty (find-restart nil)) \
               (ty (eval '(defgeneric ok (x &optional y &key z &allow-other-keys)))))",
    );
    assert!(
        out.ends_with(
            "=> (PROGRAM-ERROR PROGRAM-ERROR PROGRAM-ERROR PROGRAM-ERROR PROGRAM-ERROR \
             PROGRAM-ERROR PROGRAM-ERROR PROGRAM-ERROR TYPE-ERROR TYPE-ERROR :NO-ERROR)\n"
        ),
        "{out}"
    );
}

/// An error at the bottom of a very deep stack still opens the debugger
/// (#177). It made a frame object for every frame, and past about twelve
/// thousand that cost more than the step budget: the error was never shown,
/// and what was typed for the debugger was evaluated as forms. It gathers
/// the innermost five hundred now.
#[test]
fn the_debugger_opens_on_a_very_deep_stack() {
    let out = run_compiled_typing(
        "(quokka-debug:enable-debugger) \
         (defun deep (n) (if (= n 0) (error \"bottom\") (+ 1 (deep (- n 1))))) \
         (deep 20000) \
         (+ 1 2)",
        &["abort"],
    );
    assert!(
        out.contains("debugger invoked on a SIMPLE-ERROR: bottom"),
        "{out}"
    );
    assert!(out.contains("0: (DEEP 0)"), "{out}");
    assert!(out.ends_with("=> 3\n"), "{out}");
}

/// A thread told to end twice still finishes the cleanup it is in (#176).
/// The machine put its end off while the innermost record on its stack was
/// an unwind's pause, and a cleanup that opened a record of its own — the
/// `dotimes` here — hid the pause: the second `terminate-thread` ended the
/// thread in the middle of its cleanup.
#[test]
fn a_cleanup_is_finished_however_often_its_thread_is_told_to_end() {
    let out = run_compiled(
        "(defvar *log* nil) \
         (defparameter *b* \
           (quokka-thread:make-thread \
             (lambda () \
               (unwind-protect (do () (nil) (quokka-thread:thread-yield)) \
                 (push :began *log*) (dotimes (i 20000)) (push :finished *log*))))) \
         (dotimes (i 10) (quokka-thread:thread-yield)) \
         (quokka-thread:terminate-thread *b*) \
         (dotimes (i 3) (quokka-thread:thread-yield)) \
         (quokka-thread:terminate-thread *b*) \
         (progn (dotimes (i 3000) (quokka-thread:thread-yield)) \
                (list (quokka-thread:thread-alive-p *b*) *log*))",
    );
    assert!(out.ends_with("=> (NIL (:FINISHED :BEGAN))\n"), "{out}");
}

/// A `defclass` that is refused leaves nothing behind (#189). A class named
/// among its own superclasses was accepted; of two classes naming each
/// other the second was refused and left the first unusable for good; and
/// a metaclass that cannot make a class — `built-in-class`, an ordinary
/// class — made one that printed and could not be instantiated.
#[test]
fn a_refused_defclass_leaves_nothing_behind() {
    let out = run_compiled(
        "(list (handler-case (defclass cyc (cyc) ()) (error () :refused)) (find-class 'cyc nil)) \
         (defclass c1 (c2) ()) \
         (handler-case (defclass c2 (c1) ()) (error () :refused)) \
         (defclass c2 () ((v :initform 7))) \
         (slot-value (make-instance 'c1) 'v) \
         (defclass k3 () ()) \
         (list (handler-case (defclass m2 () () (:metaclass built-in-class)) (error () :refused)) \
               (handler-case (defclass m4 () () (:metaclass k3)) (error () :refused)) \
               (find-class 'm2 nil) (find-class 'm4 nil)) \
         (defclass ok () ((a :initform 1))) \
         (handler-case (defclass ok (ok) ((b :initform 2))) (error () :refused)) \
         (slot-value (make-instance 'ok) 'a)",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[0], "=> (:REFUSED NIL)", "{out}");
    assert_eq!(lines[2], "=> :REFUSED", "{out}");
    assert_eq!(lines[4], "=> 7", "{out}");
    assert_eq!(lines[6], "=> (:REFUSED :REFUSED NIL NIL)", "{out}");
    assert_eq!(lines[8], "=> :REFUSED", "{out}");
    assert_eq!(lines[9], "=> 1", "{out}");
}

/// A method defined on one generic function leaves every other function's
/// cache of effective methods alone (#164); it used to empty them all. The
/// functions other things are worked out from still do: a method on
/// `initialize-instance` is seen by the next `make-instance`, though the
/// class had been found plain.
#[test]
fn a_new_method_empties_only_what_depends_on_it() {
    let out = run_compiled(
        "(defclass a () ((x :initform 1))) \
         (defgeneric g1 (o)) (defmethod g1 ((o a)) 1) \
         (defgeneric g2 (o)) \
         (defvar *a* (make-instance 'a)) \
         (g1 *a*) \
         (defmethod g2 ((o a)) 2) \
         (list (null (quokka::%gf-cache #'g1)) (g1 *a*) (g2 *a*)) \
         (defmethod g1 ((o a)) 3) \
         (g1 *a*) \
         (defvar *seen* nil) \
         (defmethod initialize-instance :after ((o a) &key) (setq *seen* t)) \
         (progn (make-instance 'a) *seen*)",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[7], "=> (NIL 1 2)", "{out}");
    assert_eq!(lines[9], "=> 3", "{out}");
    assert_eq!(lines.last(), Some(&"=> T"), "{out}");
}

/// Three faults of bookkeeping the second review found.
///
/// Recompiling what is stale does macros first and to a standstill (#184):
/// done in the order things were made, a function was recompiled before the
/// macro it used and kept that macro's old meaning. A form evaluated again
/// unchanged is no new version of its definition (#185). And a thread that
/// only yields does not cost a program its budget for asking the host
/// something (#174): 4,000 characters are written beside one.
#[test]
fn recompiling_history_and_asking_the_host_beside_a_thread() {
    let out = run_compiled(
        "(defmacro k () 1) \
         (defun x () (list (k) (m))) \
         (defmacro m () (list 'quote (list :m (k)))) \
         (defmacro k () 2) \
         (mapcar #'quokka::definition-name (quokka::recompile-stale-definitions)) \
         (list (x) (quokka::stale-definitions)) \
         (defun zz (a) (+ a 1)) \
         (defun zz (a) (+ a 1)) \
         (defun zz (a) (+ a 2)) \
         (length (quokka::definition-versions (quokka::find-definition 'zz :function))) \
         (defvar *t* (quokka-thread:make-thread \
                       (lambda () (do () (nil) (quokka-thread:thread-yield))))) \
         (let ((n 0)) (dotimes (i 4000) (write-char #\\x) (setq n (+ n 1))) (terpri) n)",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[4], "=> (M X)", "{out}");
    assert_eq!(lines[5], "=> ((2 (:M 2)) NIL)", "{out}");
    assert_eq!(lines[9], "=> 1", "{out}");
    assert_eq!(
        lines.last(),
        Some(&"=> 4000"),
        "{}",
        &out[..out.len().min(400)]
    );
}

/// An error says what it is about, and a world is not lost to a variable
/// set wrongly. The library signals `(error "message" datum)`, and its
/// reports stopped at the message: "there is no class with this name"
/// (#188). And `(setq *package* 5)` left a world in which nothing could be
/// read again, the form that would mend it included (#181); the host loop
/// now puts the reader's variables right before it reads, as SBCL does
/// `*package*`.
#[test]
fn reports_name_their_subject_and_broken_syntax_is_repaired() {
    let out = run_compiled(
        "(defclass a () ((x :initarg :x))) \
         (handler-case (find-class 'zork) (error (c) (princ-to-string c))) \
         (handler-case (make-instance 'a :y 1) (error (c) (princ-to-string c))) \
         (handler-case (typep 1 'zork) (error (c) (princ-to-string c))) \
         (handler-case (error \"plain\") (error (c) (princ-to-string c))) \
         (handler-case (error \"with ~A\" 5) (error (c) (princ-to-string c))) \
         (setq *package* 5) \
         (+ 1 2) \
         (setq *readtable* nil) \
         (package-name *package*)",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(
        lines[1], "=> \"there is no class with this name: ZORK\"",
        "{out}"
    );
    assert_eq!(
        lines[2], "=> \"an invalid initialization argument: :Y\"",
        "{out}"
    );
    assert_eq!(lines[3], "=> \"unknown type specifier: ZORK\"", "{out}");
    assert_eq!(lines[4], "=> \"plain\"", "{out}");
    assert_eq!(lines[5], "=> \"with 5\"", "{out}");
    assert_eq!(lines[7], "=> 3", "{out}");
    assert_eq!(lines.last(), Some(&"=> \"COMMON-LISP-USER\""), "{out}");
}

/// Four small faults the review after phase 4 found, each a line here.
///
/// A `with-mutex` inside another on the same mutex is refused and leaves
/// the outer one's hold alone (#183); a wait with a time limit keeps it
/// (#147; it used to wait for ever, then until #147 was refused). `call-next-method`
/// written by a macro is found (#187). A property value the page could not
/// read, or that never ends, is sent as text and cannot stop a flush (#191,
/// #192); an event with a circular list of modifiers is not walked, and
/// since the page's events are read by a reader of their own (#169), which
/// takes no `#1=`, it is no event at all.
#[test]
fn small_faults_of_the_second_review_stay_fixed() {
    let out = run_compiled(
        "(use-package :quokka-thread) \
         (defvar *m* (make-mutex)) \
         (with-mutex (*m*) \
           (list (handler-case (with-mutex (*m*) 1) (error () :refused)) \
                 (eq (mutex-owner *m*) (current-thread)))) \
         (list (mutex-owner *m*) (with-recursive-lock (*m*) (with-recursive-lock (*m*) :twice))) \
         (handler-case (grab-mutex *m* :timeout 1) (error () :refused)) \
         (defmacro cnm () '(call-next-method)) \
         (defgeneric f1 (x) (:method ((x t)) 'top)) \
         (defmethod f1 ((x integer)) (list 'int (cnm) (next-method-p))) \
         (defmethod f1 ((x fixnum)) (list 'fix (funcall #'call-next-method))) \
         (f1 1) \
         (list (quokka::%wire-value '(1 . 5)) (quokka::%wire-value :|a(b|) \
               (quokka::%wire-value :dim) (quokka::%wire-value '(1 (2 1/2) :x)) \
               (stringp (car (quokka::%wire-value '#1=(#1#))))) \
         (quokka::%parse-event \"(:key :modifiers #1=(:shift . #1#))\")",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[2], "=> (:REFUSED T)", "{out}");
    assert_eq!(lines[3], "=> (NIL :TWICE)", "{out}");
    assert_eq!(lines[4], "=> T", "{out}");
    assert_eq!(lines[9], "=> (FIX (INT TOP T))", "{out}");
    assert_eq!(
        lines[10], "=> (\"(1 . 5)\" \"a(b\" :DIM (1 (2 0.5) :X) NIL)",
        "{out}"
    );
    assert_eq!(lines[11], "=> NIL", "{out}");
}

/// A thread told to end while it waits on the host, in a region that puts
/// its end off, comes back from its call with a value (#172). Its request
/// used to be dropped, answered or not: the thread resumed with nothing
/// where the reply belonged, and the next thing popped was a slot of the
/// record below — an environment came back as `%write-console`'s value, and
/// in argument position a record slot was called as a function.
#[test]
fn a_thread_ended_while_it_asks_the_host_gets_its_answer() {
    let out = run_compiled(
        "(in-package :quokka) \
         (defvar *seen* :unset) \
         (defvar *trace* nil) \
         (defvar *go* nil) \
         (defun writer () \
           (do () (*go*) (%process-yield)) \
           (let ((%interrupts-deferred t)) \
             (push :before *trace*) \
             (setq *seen* (%write-console \".\")) \
             (push (list :one (%write-console \".\") :three) *trace*) \
             (push :end *trace*))) \
         (defparameter *th* (quokka-thread:make-thread #'writer)) \
         (progn (setq *go* t) (%process-yield) \
                (%process-terminate (thread-process *th*)) \
                (dotimes (i 3000) (%process-yield)) \
                :main-done) \
         (list (or (null *seen*) (stringp *seen*)) \
               (first *trace*) \
               (let ((call (second *trace*))) \
                 (list (first call) (or (null (second call)) (stringp (second call))) (third call))))",
    );
    assert!(
        out.ends_with("=> (T :END (:ONE T :THREE))\n"),
        "the deferred region ran to its end on sound values: {out}"
    );
}

/// A form given up at its step budget runs its cleanups first (#173). It
/// used to be dropped where it stood: the mutex below stayed held by the
/// main thread for the life of the world, and a runaway loop over a channel
/// left the channels' own lock held, so every later channel operation
/// failed. A cleanup that itself never ends is still given up.
#[test]
fn a_form_given_up_at_its_budget_runs_its_cleanups() {
    let out = run_compiled(
        "(defvar *m* (quokka-thread:make-mutex)) \
         (defvar *log* nil) \
         (quokka-thread:with-mutex (*m*) \
           (unwind-protect (do () (nil)) (push :cleaned *log*))) \
         (list *log* (quokka-thread:mutex-owner *m*)) \
         (defvar *c* (quokka::make-channel :capacity 1)) \
         (do () (nil) (quokka::try-send *c* 1) (quokka::try-receive *c*)) \
         (defvar *d* (quokka::make-channel :capacity 1)) \
         (quokka::send *d* 7) \
         (unwind-protect (do () (nil)) (do () (nil))) \
         (+ 1 2)",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines.len(), 10, "{out}");
    assert_eq!(lines[3], "=> ((:CLEANED) NIL)", "{out}");
    // Another channel: the loop may have been given up with *c* full.
    assert_eq!(lines[7], "=> 7", "the channels' lock was let go: {out}");
    assert_eq!(lines[9], "=> 3", "{out}");
    for given_up in [2, 5, 8] {
        assert!(lines[given_up].starts_with("!! "), "{out}");
    }
}

/// Two threads that intern the same new name get the same symbol (#179).
/// Looking a name up and adding it are two steps, and a thread can be
/// switched out between them; before `intern` took a lock to make a symbol,
/// three threads interning sixty names each came back with eighteen pairs
/// that were not `eq`. Slices are counted in steps, so the run is the same
/// every time and this fails if the lock goes.
#[test]
fn threads_interning_one_name_get_one_symbol() {
    let out = run_compiled(
        "(defun names (k) \
           (let (l) (dotimes (i k) (push (intern (format nil \"TYM~D\" i) :cl-user) l)) l)) \
         (let* ((threads (list (quokka-thread:make-thread (lambda () (names 60))) \
                               (quokka-thread:make-thread (lambda () (names 60))) \
                               (quokka-thread:make-thread (lambda () (names 60))))) \
                (lists (mapcar #'quokka-thread:join-thread threads)) \
                (different 0)) \
           (mapc (lambda (a b c) (unless (and (eq a b) (eq b c)) (setq different (+ different 1)))) \
                 (first lists) (second lists) (third lists)) \
           different)",
    );
    assert_eq!(out, "=> NAMES\n=> 0\n");
}

/// A read that fails without taking a character must not keep the host's
/// loop turning for ever (#180): with no readtable every read failed, at
/// the end of the input too, so the loop was never told the input had ended
/// and the terminal hung. The world gives the input up after such a read.
/// Since #181 it also mends a readtable that is not one before it reads,
/// so this input no longer reaches that guard: the forms after are read
/// and answered. A reader's error is reported in its own words, not as
/// "Aborted." (#182).
#[test]
fn a_read_that_cannot_advance_ends_the_input() {
    let out = run_compiled("(setq *readtable* nil) (+ 1 1) (+ 2 2)");
    assert!(out.ends_with("=> 2\n=> 4\n"), "{out}");
    assert!(out.lines().count() <= 3, "the loop went on: {out}");

    let out = run_compiled(") (+ 1 2)");
    assert_eq!(
        out, "!! reader-error\n=> 3\n",
        "a reader error that took its character goes on"
    );
}

/// A name external in one of Quokka's own packages is the system's as a
/// `COMMON-LISP` name is (#253); an internal one is not.
/// `tests/lisp/package-locks.lisp` has the rest, against SBCL.
#[test]
fn the_system_names_include_quokkas_own() {
    let out = run_compiled(
        "(defmacro quokka-ui:updating-output (x) x) \
         (defun quokka::%a-name-no-one-exports () 1)",
    );
    assert_eq!(
        out, "!! package-error\n=> QUOKKA::%A-NAME-NO-ONE-EXPORTS\n",
        "{out}"
    );
}

/// `COMMON-LISP-USER` uses `COMMON-LISP` and nothing else (rule 6, #268),
/// so the bare names the library's own code uses, `loop`'s `neq` and
/// `ensure-list` among them, are not accessible to a program there and
/// cannot clash with its own. SBCL's uses its extension packages too, so
/// this is Quokka's and not in a differential file, which holds the other
/// half: `COMMON-LISP` exports its 978 symbols and nothing else.
#[test]
fn cl_user_uses_only_common_lisp() {
    let out = run_compiled(
        "(mapcar #'package-name (package-use-list \"COMMON-LISP-USER\")) \
         (list (find-symbol \"NEQ\" \"COMMON-LISP-USER\") \
               (find-symbol \"ENSURE-LIST\" \"COMMON-LISP-USER\"))",
    );
    assert_eq!(out, "=> (\"COMMON-LISP\")\n=> (NIL NIL)\n");
}

thread_local! {
    /// What the world last run by `run_compiled` wrote to `*error-output*`.
    static ERRORS: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
}

/// `run_compiled`, and what the world wrote to `*error-output*` beside it.
fn run_compiled_with_errors(source: &str) -> (String, String) {
    ERRORS.with(|errors| errors.borrow_mut().clear());
    let out = run_compiled(source);
    (
        out,
        ERRORS.with(|errors| std::mem::take(&mut *errors.borrow_mut())),
    )
}

/// A definition that names a function or a variable nobody has defined is
/// warned about when its unit ends (#110): the compiler said nothing, and
/// the slip was found when the code ran. Two functions that call each other
/// draw no warning, since the unit is the whole of what the host handed
/// over; a warning can be muffled or handled like any other; and none of it
/// is in what the program printed.
#[test]
fn what_is_named_and_not_defined_is_warned_about() {
    let (out, errors) = run_compiled_with_errors(
        "(defun ok8 (x) (undefined-thing-zz x) (+ x unbound-zz)) \
         (defun even? (n) (if (= n 0) t (odd? (- n 1)))) \
         (defun odd? (n) (if (= n 0) nil (even? (- n 1)))) \
         (defvar *known* 1) \
         (defun fine (x) (+ x *known* most-positive-fixnum) (car (list x))) \
         (even? 4)",
    );
    assert!(!out.contains("WARNING"), "{out}");
    assert!(out.ends_with("=> FINE\n=> T\n"), "{out}");
    assert_eq!(
        errors,
        "WARNING: undefined function: UNDEFINED-THING-ZZ\n\
         WARNING: undefined variable: UNBOUND-ZZ\n"
    );

    // A warning is a condition like any other: handled, or muffled.
    let (out, errors) = run_compiled_with_errors(
        "(handler-case (progn (eval '(defun q2 () (nope2-zz))) (quokka::%warn-undefined)) \
           (style-warning (c) (princ-to-string c))) \
         (handler-bind ((warning #'muffle-warning)) \
           (eval '(defun q3 () (nope3-zz))) (quokka::%warn-undefined) :muffled)",
    );
    assert_eq!(out, "=> \"undefined function: NOPE2-ZZ\"\n=> :MUFFLED\n");
    assert_eq!(errors, "");
}

/// A metaclass redefined with a superclass that watches writes makes its
/// classes' instances watched from then on, in the same form too (#266).
/// The slot functions keep the wrapper of the last instance found plain,
/// and a redefinition that changes what is plain must forget it, or the
/// write after it skips the protocol. SBCL differs here: it settles a
/// class's slot functions when the class is finalized, and runs none of
/// these writes through the new method, not even for a new instance of a
/// redefined class (measured); AMOP's rule, that the methods applicable to
/// the class's class apply, is what we follow, so this is a Rust test and
/// not in `tests/lisp/slot-protocol.lisp`.
#[test]
fn a_redefined_metaclass_is_seen_at_once() {
    let out = run_compiled(
        "(use-package :quokka-mop) \
         (defclass write-watching-class (standard-class) ()) \
         (defvar *watched* nil) \
         (defmethod (setf slot-value-using-class) :before \
             (new (class write-watching-class) object slot) \
           (push new *watched*)) \
         (defclass quiet-class (standard-class) ()) \
         (defmethod validate-superclass ((class quiet-class) (super standard-class)) t) \
         (defclass quiet () ((v :initform 0 :accessor quiet-v)) (:metaclass quiet-class)) \
         (let ((q (make-instance 'quiet))) \
           (setf (quiet-v q) 1) \
           (defclass quiet-class (write-watching-class) ()) \
           (setf (quiet-v q) 2) \
           (setf (slot-value q 'v) 3) \
           (reverse *watched*))",
    );
    assert!(out.ends_with("=> (2 3)\n"), "{out}");
}

/// `subtypep`'s memo of standard specifiers has a bound (#264): a program
/// asking about `(integer 0 i)` for three thousand values of `i` grew it by
/// three thousand entries, kept for good and saved with every snapshot.
/// When it is full it is emptied, and the answers stay right. The limit is
/// bound low here so that the test asks thirty questions, not thousands.
#[test]
fn the_subtypep_memo_is_bounded() {
    let out = run_compiled(
        "(let ((quokka::%standard-subtypes-limit 10)) \
           (dotimes (i 30) (subtypep (list 'integer 0 i) 'fixnum)) \
           (list (<= (hash-table-count quokka::%standard-subtypes) 10) \
                 (multiple-value-list (subtypep '(integer 0 5) 'fixnum)) \
                 (multiple-value-list (subtypep '(integer 0 5) '(integer 1 5))) \
                 (multiple-value-list (subtypep '(integer 0 25) 'fixnum))))",
    );
    assert_eq!(out, "=> (T (T T) (NIL T) (T T))\n");
}

/// `make-array` upgrades `(unsigned-byte N)`, `(signed-byte N)` and
/// `(mod N)` without asking `subtypep`. Asking it was five questions an
/// element type, each worked out afresh once the memo was emptied (#264):
/// ansi-test's PRINT.VECTOR.2, a vector of each `(unsigned-byte 2)` to
/// `(unsigned-byte 100)`, came to fifteen million steps in a fresh world
/// and stopped passing when the memo stopped staying warm (#308). The
/// answers are the algebra's.
#[test]
fn integer_element_types_upgrade_at_once() {
    let out = run_compiled(
        "(with-standard-io-syntax \
           (loop for i from 2 to 100 \
                 for a = (make-array '(0) :element-type `(unsigned-byte ,i)) \
                 for s = (write-to-string a :readably nil :array t :pretty nil) \
                 unless (string= s \"#()\") collect (list i s))) \
         (mapcar #'upgraded-array-element-type \
                 '((unsigned-byte 1) (unsigned-byte 2) (unsigned-byte 8) (unsigned-byte 9) \
                   (unsigned-byte *) (signed-byte 1) (signed-byte 8) (signed-byte *) \
                   (mod 1) (mod 2) (mod 3) (mod 256) (mod 257))) \
         (loop for i in '(1 2 3 4 8 9 255 256 257 1000) \
               always (equal (upgraded-array-element-type (list 'mod i)) \
                             (upgraded-array-element-type (list 'integer 0 (- i 1))))) \
         (loop for i in '(1 2 3 7 8 9 16 20) \
               always (and (equal (upgraded-array-element-type (list 'unsigned-byte i)) \
                                  (upgraded-array-element-type (list 'integer 0 (- (expt 2 i) 1)))) \
                           (equal (upgraded-array-element-type (list 'signed-byte i)) \
                                  (upgraded-array-element-type \
                                   (list 'integer (- (expt 2 (- i 1))) (- (expt 2 (- i 1)) 1))))))",
    );
    assert_eq!(
        out,
        "=> NIL\n\
         => (BIT (UNSIGNED-BYTE 8) (UNSIGNED-BYTE 8) T T T T T BIT BIT (UNSIGNED-BYTE 8) \
         (UNSIGNED-BYTE 8) T)\n\
         => T\n\
         => T\n"
    );
}

/// A variable declared special where it is read is not undefined, and a
/// setf function is named as the program wrote it (#263): SBCL warns of
/// neither the first nor names the second by an internal symbol.
#[test]
fn a_local_special_is_known_and_a_setf_function_is_named_as_written() {
    let (out, errors) = run_compiled_with_errors(
        "(defun u8 () (declare (special dyn-zz)) dyn-zz) \
         (defun u9 () (let ((dyn2-zz 1)) (declare (special dyn2-zz)) dyn2-zz)) \
         (defun u10 () (locally (declare (special dyn3-zz)) dyn3-zz)) \
         (defun u11 () (locally (declare (special other-zz)) unbound2-zz)) \
         (defun u12 () (setf (undefined-accessor-zz 1) 2)) \
         (defun (setf acc-zz) (v x) x v) \
         (defun u13 () (setf (acc-zz 1) 2))",
    );
    assert!(out.ends_with("=> U13\n"), "{out}");
    assert_eq!(
        errors,
        "WARNING: undefined variable: UNBOUND2-ZZ\n\
         WARNING: undefined function: (SETF UNDEFINED-ACCESSOR-ZZ)\n"
    );
}

/// `run_compiled`, with LINES typed at the console, each ending in a
/// newline, for whatever reads it (#131).
fn run_compiled_typing(source: &str, lines: &[&str]) -> String {
    TYPED.with(|typed| {
        *typed.borrow_mut() = lines.iter().map(|l| format!("{l}\n")).collect();
    });
    let out = run_compiled(source);
    let left = TYPED.with(|typed| std::mem::take(&mut *typed.borrow_mut()));
    assert!(left.is_empty(), "lines nobody read: {left:?}\n{out}");
    out
}

/// `run_compiled`, in the world IMAGE holds.
fn run_compiled_in(image: &[u8], source: &str) -> String {
    run_compiled_within(image, source, BUDGET)
}

/// `run_compiled_in`, with BUDGET steps for each form.
fn run_compiled_within(image: &[u8], source: &str, budget: u64) -> String {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(image, 1 << 22).expect("the image loads");
    let mut out = String::new();
    // The host's output is collected as it happens; it is moved to `out`
    // before each result, which is the order SBCL writes them in.
    let output = std::rc::Rc::new(std::cell::RefCell::new(String::new()));
    let mut host = SharedHost(output.clone(), Vec::new());
    let ran = eval_source(&mut heap, source, budget, SLICE, &mut host, |outcome| {
        out.push_str(&std::mem::take(&mut *output.borrow_mut()));
        match outcome {
            Outcome::Values(values) => {
                out.push_str("=> ");
                out.push_str(Outcome::primary(&values));
                out.push('\n');
            }
            Outcome::Error { condition, .. } => {
                out.push_str(&quokka_vm::condition::report(&condition))
            }
            Outcome::Failed(e) => out.push_str(&quokka_vm::condition::report_error(&e)),
        }
        true
    });
    if ran.is_err() {
        out.push_str("!! error\n");
    }
    out
}

/// A host whose console output the result callback can also reach — the
/// callback runs while `eval_source` holds the host itself — and which has
/// the files it is given, by name, and no others.
struct SharedHost(
    std::rc::Rc<std::cell::RefCell<String>>,
    Vec<(&'static str, &'static str)>,
);

thread_local! {
    /// The lines a test types at the console, for `run_compiled_typing`;
    /// empty, so the end of the input, for every other test.
    static TYPED: std::cell::RefCell<std::collections::VecDeque<String>> =
        const { std::cell::RefCell::new(std::collections::VecDeque::new()) };
}

thread_local! {
    /// The time a ticking host gives, for `run_compiled_ticking`: `None`
    /// for every other test, whose host has no clock.
    static TICKS: std::cell::Cell<Option<u64>> = const { std::cell::Cell::new(None) };
}

/// `run_compiled` with a host whose clock moves on a millisecond every time
/// it is asked, so a timer can go off while other threads still run. With
/// no clock, a timer goes off only once nothing else can run.
fn run_compiled_ticking(source: &str) -> String {
    TICKS.with(|t| t.set(Some(0)));
    let out = run_compiled(source);
    TICKS.with(|t| t.set(None));
    out
}

impl quokka_vm::host::Host for SharedHost {
    fn now(&mut self) -> u64 {
        TICKS.with(|t| match t.get() {
            Some(now) => {
                t.set(Some(now + 1));
                now
            }
            None => 0,
        })
    }
    fn write_stdout(&mut self, s: &str) {
        self.0.borrow_mut().push_str(s);
    }
    /// What a world writes to `*error-output*` is not part of what a file
    /// prints: SBCL writes it to standard error, which the oracle does not
    /// keep, so it is not compared (#110). `ERRORS` keeps it for the tests
    /// that are about it.
    fn write_stderr(&mut self, s: &str) {
        ERRORS.with(|errors| errors.borrow_mut().push_str(s));
    }
    /// The next typed line, written to the output after its prompt as a
    /// terminal would show it, so a transcript reads as a session did.
    fn read_line(&mut self, prompt: &str) -> Option<String> {
        let line = TYPED.with(|typed| typed.borrow_mut().pop_front())?;
        let mut out = self.0.borrow_mut();
        out.push_str(prompt);
        out.push_str(&line);
        Some(line)
    }
    fn read_source(&mut self, name: &str) -> Result<String, quokka_vm::host::HostError> {
        self.1
            .iter()
            .find(|(file, _)| *file == name)
            .map(|(_, text)| text.to_string())
            .ok_or_else(|| quokka_vm::host::HostError::NotFound(name.to_string()))
    }
}

/// `load` with a file name asks the host for the file (#47) — the only way
/// to test it, since SBCL's oracle would read a real file and Quokka's
/// harness has none. The file defines a function, changes package, and a
/// form after the `load` sees that the package change stayed inside it.
/// A funcallable instance is called through the function it holds (#124);
/// with none, or before one is set, calling it is an error. SBCL has no
/// such primitives, so this cannot be a differential file.
#[test]
fn a_funcallable_instance_is_called_through_its_function() {
    let out = run_compiled(
        "(defvar *f* (quokka::%allocate-funcallable-instance :w (vector))) \
         (handler-case (funcall *f* 1) (error () :no-function)) \
         (progn (quokka::%set-funcallable-instance-function *f* (lambda (x) (* x 2))) :set) \
         (funcall *f* 21) \
         (apply *f* '(4)) \
         (mapcar *f* '(1 2)) \
         (list (functionp *f*) (compiled-function-p *f*) (quokka::%funcallable-instance-p *f*)) \
         (quokka::%instance-wrapper *f*) \
         (handler-case (quokka::%set-funcallable-instance-function *f* *f*) (error () :refused))",
    );
    assert_eq!(
        out,
        "=> *F*\n=> :NO-FUNCTION\n=> :SET\n=> 42\n=> 8\n=> (2 4)\n=> (T NIL T)\n=> :W\n=> :REFUSED\n"
    );
}

/// An instance prints as `#<NAME>` and a class as `#<STANDARD-CLASS NAME>`
/// (#124), and neither can be printed readably. SBCL adds an address, so
/// this cannot be a differential file; `print-object` comes in sub-step 4.
#[test]
fn instances_and_classes_print_unreadably() {
    let out = run_compiled(
        "(defclass pp () ()) \
         (prin1-to-string (make-instance 'pp)) \
         (prin1-to-string (find-class 'integer)) \
         (handler-case (let ((*print-readably* t)) (prin1-to-string (make-instance 'pp))) \
           (print-not-readable () :refused))",
    );
    assert_eq!(
        out,
        "=> #<STANDARD-CLASS PP>\n=> \"#<PP>\"\n=> \"#<BUILT-IN-CLASS INTEGER>\"\n=> :REFUSED\n"
    );
}

/// A chain of `deftype`s that never ends is an error, not a hang (#124).
/// SBCL never returns from one, so this cannot be a differential file.
#[test]
fn a_circular_deftype_is_an_error() {
    let out = run_compiled(
        "(deftype loop-a () 'loop-b) (deftype loop-b () 'loop-a) \
         (handler-case (typep 1 'loop-a) (error () :error))",
    );
    assert_eq!(out, "=> LOOP-A\n=> LOOP-B\n=> :ERROR\n");
}

#[test]
fn load_reads_a_file_through_the_host() {
    use quokka_vm::vm::{eval_source, Outcome};
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 22).expect("the image loads");
    let output = std::rc::Rc::new(std::cell::RefCell::new(String::new()));
    let file = "(defpackage :loaded (:use :cl)) (defun from-file () 42) (in-package :loaded)";
    let mut host = SharedHost(output.clone(), vec![("virtual.lisp", file)]);
    let mut results = Vec::new();
    let source =
        r#"(load "virtual.lisp") (from-file) (package-name *package*) (load "missing.lisp")"#;
    eval_source(&mut heap, source, BUDGET, SLICE, &mut host, |outcome| {
        results.push(outcome);
        true
    })
    .expect("the loop runs");
    assert_eq!(results[0], Outcome::Values(vec!["T".into()]));
    assert_eq!(results[1], Outcome::Values(vec!["42".into()]));
    assert_eq!(
        results[2],
        Outcome::Values(vec!["\"COMMON-LISP-USER\"".into()])
    );
    assert!(
        matches!(results[3], Outcome::Error { .. }),
        "{:?}",
        results[3]
    );
}

/// Which printer writes a result in [`run_compiled_rust_read`].
#[derive(Clone, Copy, PartialEq)]
enum Printer {
    Rust,
    Lisp,
}

/// The compiled world as it was before #47: forms read by the *Rust* reader,
/// results printed by PRINTER. What the two system-wide tests above need,
/// since their point is to hold the Lisp reader and printer to the Rust ones.
fn run_compiled_rust_read(source: &str, printer: Printer) -> String {
    use quokka_vm::heap::Register;
    use quokka_vm::vm::{call_global, run_sliced};
    let mut heap = quokka_vm::image::load(compiled_image(), 1 << 22).expect("the image loads");
    let mut host = quokka_vm::host::NullHost::default();
    let mut out = String::new();
    let chars = quokka_bootstrap::reader::Reader::chars_of(source);
    let mut reader = quokka_bootstrap::reader::Reader::new(&chars);
    loop {
        let read = heap.mutate(|mc| match reader.read(mc) {
            Err(_) => Some(false),
            Ok(None) => None,
            Ok(Some(form)) => {
                mc.set_register(Register::Value, form);
                Some(true)
            }
        });
        match read {
            None => break,
            Some(false) => {
                out.push_str("!! read error\n");
                break;
            }
            Some(true) => {}
        }
        let ran = call_global(&mut heap, "COMPILE-FORM", BUDGET, SLICE, &mut host)
            .and_then(|()| run_sliced(&mut heap, BUDGET, SLICE, &mut host));
        // The form's value is in the Value register; the Lisp printer leaves
        // its text there instead. A printer that fails is a bug, not a result.
        if ran.is_ok() && printer == Printer::Lisp {
            call_global(&mut heap, "PRIN1-TO-STRING", BUDGET, SLICE, &mut host)
                .unwrap_or_else(|e| panic!("the Lisp printer failed: {e}"));
        }
        out.push_str(&std::mem::take(&mut host.output));
        match ran {
            Ok(()) => {
                let text = heap.mutate(|mc| {
                    let value = mc.register(Register::Value);
                    match printer {
                        Printer::Lisp => mc.string_to_rust(value),
                        Printer::Rust => quokka_vm::printer::print(mc, value),
                    }
                });
                out.push_str("=> ");
                out.push_str(&text);
                out.push('\n');
            }
            Err(e) => out.push_str(&quokka_vm::condition::report_error(&e)),
        }
    }
    out
}

/// Compare line by line, and on a mismatch say which form disagreed.
///
/// A diff of two long outputs is not useful on its own; what a person needs is
/// the form, what came out, and what should have. Pairing the output lines back
/// up with the source forms costs a little and saves a lot.
fn compare(stem: &str, source: &str, expected: &str, actual: &str) {
    let forms = top_level_forms(source);
    let expected_lines: Vec<&str> = expected.lines().collect();
    let actual_lines: Vec<&str> = actual.lines().collect();

    // Every disagreement, not just the first: one wrong form often explains
    // the next three, and seeing them together is how that is noticed.
    let mut wrong = Vec::new();
    for (i, (want, got)) in expected_lines.iter().zip(&actual_lines).enumerate() {
        if want != got {
            let form = forms.get(i).map(String::as_str).unwrap_or("<unknown form>");
            wrong.push(format!(
                "form {}:\n    {form}\n  expected  {want}\n  got       {got}",
                i + 1
            ));
        }
    }
    assert!(wrong.is_empty(), "{stem}.lisp:\n{}", wrong.join("\n"));
    assert_eq!(
        actual_lines.len(),
        expected_lines.len(),
        "{stem}.lisp produced {} lines, the baseline has {}",
        actual_lines.len(),
        expected_lines.len()
    );
}

/// Split a source file into its top-level forms, for error messages only.
///
/// Counts parentheses and skips what is inside strings, character literals and
/// comments. Not a reader — it does not have to be right about every input,
/// only about the test files, and a wrong answer costs a vaguer message rather
/// than a wrong result.
fn top_level_forms(source: &str) -> Vec<String> {
    let mut forms = Vec::new();
    let mut current = String::new();
    let mut depth = 0i32;
    let mut in_string = false;
    let mut after_backslash = false;

    for line in source.lines() {
        let mut chars = line.chars().peekable();
        while let Some(ch) = chars.next() {
            if after_backslash {
                after_backslash = false;
                current.push(ch);
                continue;
            }
            match ch {
                '\\' => {
                    after_backslash = true;
                    current.push(ch);
                }
                '"' => {
                    in_string = !in_string;
                    current.push(ch);
                }
                '#' if !in_string && chars.peek() == Some(&'\\') => {
                    current.push(ch);
                    current.push(chars.next().expect("peeked"));
                    if let Some(c) = chars.next() {
                        current.push(c);
                    }
                }
                ';' if !in_string => break, // comment to end of line
                '(' if !in_string => {
                    depth += 1;
                    current.push(ch);
                }
                ')' if !in_string => {
                    depth -= 1;
                    current.push(ch);
                    if depth == 0 {
                        forms.push(current.trim().to_string());
                        current.clear();
                    }
                }
                _ => current.push(ch),
            }
        }
        if depth == 0 && !current.trim().is_empty() {
            // An atom on its own line: `a`, `x`, `'foo`.
            forms.push(current.trim().to_string());
            current.clear();
        } else if depth > 0 {
            current.push(' ');
        }
    }
    forms
}

/// The journalled core of the stores library (#209 G2): a store of a
/// `stored-class`'s instances journals each transaction as one entry of
/// commands; a write outside a transaction is an error whose restart makes
/// it a transaction; a transaction that does not end is undone; and the
/// journal, replayed into an emptied store, gives the same cards.
#[test]
fn a_journalled_store_writes_ahead_and_replays() {
    let out = run_compiled(
        "(progn (setq quokka::%journal-data (lambda (text) (push text quokka::%data-journal))) :ok) \
         (defpackage :rolodex (:use :common-lisp :quokka-stores)) \
         (in-package :rolodex) \
         (progn (defclass card (private-object) \
                  ((name :initarg :name :accessor name) \
                   (phone :initarg :phone :initform \"\" :accessor phone) \
                   (email :initarg :email :initform \"\" :accessor email)) \
                  (:metaclass stored-class)) :ok) \
         (progn (defvar *cards* (make-store :private t :journalled t :name \"*CARDS*\")) :ok) \
         (progn (store-add *cards* (make-instance 'card :name \"Ada\" :phone \"1\")) \
                (store-add *cards* (make-instance 'card :name \"John\" :phone \"2\")) :ok) \
         (mapcar #'name (store-items *cards*)) \
         (with-transaction (*cards*) (setf (email (first (store-items *cards*))) \"ada@x\")) \
         (handler-case (setf (email (first (store-items *cards*))) \"no\") \
           (changed-outside-transaction () :refused)) \
         (handler-bind ((changed-outside-transaction \
                          (lambda (c) (declare (ignore c)) (invoke-restart 'journal-change)))) \
           (setf (phone (second (store-items *cards*))) \"3\")) \
         (handler-case (with-transaction (*cards*) \
                         (setf (email (first (store-items *cards*))) \"lost\") (error \"boom\")) \
           (error () :aborted)) \
         (email (first (store-items *cards*))) \
         (progn (store-update *cards* (second (store-items *cards*)) :email \"john@x\") :ok) \
         (length quokka::%data-journal) \
         (let ((texts (reverse quokka::%data-journal))) \
           (setf (quokka::store-contents *cards*) nil) \
           (clrhash (quokka::store-numbers *cards*)) \
           (clrhash (quokka::store-objects *cards*)) \
           (replay-data-journal texts) \
           (mapcar (lambda (c) (list (name c) (phone c) (email c))) (store-items *cards*)))",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines[6], "=> (\"Ada\" \"John\")", "{out}");
    assert_eq!(lines[7], "=> \"ada@x\"", "{out}");
    assert_eq!(lines[8], "=> :REFUSED", "{out}");
    assert_eq!(lines[9], "=> \"3\"", "{out}");
    assert_eq!(lines[10], "=> :ABORTED", "{out}");
    assert_eq!(
        lines[11], "=> \"ada@x\"",
        "the aborted change was undone: {out}"
    );
    assert_eq!(lines[13], "=> 5", "one entry a transaction: {out}");
    assert_eq!(
        lines[14], "=> ((\"Ada\" \"1\" \"ada@x\") (\"John\" \"3\" \"john@x\"))",
        "{out}"
    );
}

/// The prelude of the transaction tests below: the Rolodex's card with a
/// slot that refers to another card, a store of them, and the data journal
/// kept in a list.
const CARDS: &str =
    "(progn (setq quokka::%journal-data (lambda (text) (push text quokka::%data-journal))) :ok) \
     (defpackage :rolodex (:use :common-lisp :quokka-stores)) \
     (in-package :rolodex) \
     (progn (defclass card (private-object) \
              ((name :initarg :name :accessor name) \
               (friend :initarg :friend :initform nil :accessor friend)) \
              (:metaclass stored-class)) :ok) \
     (progn (defvar *cards* (make-store :journalled t)) :ok) \
     (defun names () (mapcar #'name (store-items *cards*))) \
     (defun replay () \
       (let ((texts (reverse quokka::%data-journal))) \
         (setf (quokka::store-contents *cards*) nil) \
         (clrhash (quokka::store-numbers *cards*)) \
         (clrhash (quokka::store-objects *cards*)) \
         (replay-data-journal texts) \
         (names))) ";

/// The values of the forms after `CARDS`'s seven, one a line.
fn after_cards(forms: &str) -> Vec<String> {
    let out = run_compiled(&format!("{CARDS}{forms}"));
    out.lines().skip(7).map(str::to_string).collect()
}

/// Two cards added in one transaction, each the other's friend (#214):
/// replay makes every object of an entry before it fills any slot, so
/// the first card's friend is found. A reference to an object the journal
/// never made is an error, not nil.
#[test]
fn replay_finds_an_object_added_later_in_the_entry() {
    let lines = after_cards(
        "(with-transaction (*cards*) \
           (let ((a (make-instance 'card :name \"A\")) (b (make-instance 'card :name \"B\"))) \
             (setf (friend a) b (friend b) a) \
             (store-add *cards* a) (store-add *cards* b) :ok)) \
         (replay) \
         (mapcar (lambda (c) (name (friend c))) (store-items *cards*)) \
         (handler-case (replay-data-journal \
                         (list \"(:TRANSACTION 1 (:SET 1 ROLODEX::FRIEND (:STORED 1 99)))\")) \
           (error () :refused)) \
         (name (friend (first (store-items *cards*))))",
    );
    assert_eq!(lines[1], "=> (\"A\" \"B\")", "{lines:#?}");
    assert_eq!(lines[2], "=> (\"B\" \"A\")", "{lines:#?}");
    assert_eq!(lines[3], "=> :REFUSED", "{lines:#?}");
    assert_eq!(lines[4], "=> \"B\"", "and nothing changed: {lines:#?}");
}

/// A transaction is one ordered log (#216): an object added and removed in
/// it is journalled so that replay can apply it, and undone so that it is
/// gone; an undone removal puts the object back where it was; and
/// `slot-makunbound` is a write like any other.
#[test]
fn a_transaction_journals_and_undoes_in_order() {
    let lines = after_cards(
        "(progn (dolist (n '(\"A\" \"C\" \"D\")) (store-add *cards* (make-instance 'card :name n))) :ok) \
         (with-transaction (*cards*) \
           (let ((b (make-instance 'card :name \"B\"))) \
             (store-add *cards* b) (store-remove *cards* b) :ok)) \
         (replay) \
         (handler-case (with-transaction (*cards*) \
                         (let ((b (make-instance 'card :name \"B\"))) \
                           (store-add *cards* b) (store-remove *cards* b) (error \"boom\"))) \
           (error () (names))) \
         (handler-case (with-transaction (*cards*) \
                         (store-remove *cards* (first (store-items *cards*))) (error \"boom\")) \
           (error () (names))) \
         (handler-case (slot-makunbound (first (store-items *cards*)) 'friend) \
           (changed-outside-transaction () :refused)) \
         (handler-case (with-transaction (*cards*) \
                         (slot-makunbound (first (store-items *cards*)) 'friend) (error \"boom\")) \
           (error () (slot-boundp (first (store-items *cards*)) 'friend))) \
         (with-transaction (*cards*) (slot-makunbound (second (store-items *cards*)) 'friend) :ok) \
         (progn (replay) (mapcar (lambda (c) (slot-boundp c 'friend)) (store-items *cards*)))",
    );
    assert_eq!(lines[2], "=> (\"A\" \"C\" \"D\")", "{lines:#?}");
    assert_eq!(lines[3], "=> (\"A\" \"C\" \"D\")", "B is gone: {lines:#?}");
    assert_eq!(
        lines[4], "=> (\"A\" \"C\" \"D\")",
        "A is back first: {lines:#?}"
    );
    assert_eq!(lines[5], "=> :REFUSED", "{lines:#?}");
    assert_eq!(lines[6], "=> T", "the unbinding was undone: {lines:#?}");
    assert_eq!(lines[8], "=> (T NIL T)", "and journalled: {lines:#?}");
}

/// The undo of a transaction (#217) puts back each slot's oldest value
/// once, by the standard worker, not one write at a time through the
/// store's method: it is short, so a step budget or Stop rarely cuts it,
/// and a program's method on the protocol does not see it. If it is cut
/// short all the same, the store says so instead of opening a new
/// transaction on values no journal describes.
#[test]
fn an_undo_is_short_and_an_unfinished_one_is_seen() {
    let lines = after_cards(
        "(progn (defclass counted-class (stored-class) ()) \
                (defvar *writes* 0) \
                (defmethod (setf quokka-mop:slot-value-using-class) :after (new (class counted-class) object slot) \
                  (declare (ignore new object slot)) (incf *writes*)) \
                (defclass tally () ((n :initform 0 :accessor n)) (:metaclass counted-class)) \
                (defvar *tally* (store-add *cards* (make-instance 'tally))) \
                (setq *writes* 0) :ok) \
         (handler-case (with-transaction (*cards*) (dotimes (i 300) (setf (n *tally*) i)) (error \"boom\")) \
           (error () (list (n *tally*) *writes*))) \
         (progn (setf (quokka::store-transaction *cards*) (quokka::%make-transaction *cards*)) \
                (setf (quokka::transaction-state (quokka::store-transaction *cards*)) :undoing) :ok) \
         (handler-case (with-transaction (*cards*) :ran) (error () :damaged)) \
         (handler-case (setf (n *tally*) 7) (error () :damaged))",
    );
    assert_eq!(lines[1], "=> (0 300)", "{lines:#?}");
    assert_eq!(lines[3], "=> :DAMAGED", "{lines:#?}");
    assert_eq!(lines[4], "=> :DAMAGED", "{lines:#?}");
}

/// A journal entry is checked whole before any of it is applied (#218),
/// and a journalled store takes only what replay can make again.
#[test]
fn a_journal_entry_is_checked_whole() {
    let lines = after_cards(
        "(handler-case (replay-data-journal \
                         (list \"(:TRANSACTION 1 (:ADD 1 ROLODEX::CARD (ROLODEX::NAME \\\"A\\\")) (:ADD 2 ROLODEX::NO-SUCH-CLASS))\")) \
           (error () (names))) \
         (handler-case (replay-data-journal \
                         (list \"(:TRANSACTION 1 (:ADD 9 COMMON-LISP:STANDARD-CLASS))\")) \
           (error () (names))) \
         (handler-case (store-add *cards* 42) (error () :refused)) \
         (progn (defclass plain-card () ((name :initarg :name))) :ok) \
         (handler-case (store-add *cards* (make-instance 'plain-card)) (error () :refused)) \
         (progn (store-add (make-store) 42) :ok)",
    );
    assert_eq!(lines[0], "=> NIL", "nothing of the entry: {lines:#?}");
    assert_eq!(lines[1], "=> NIL", "{lines:#?}");
    assert_eq!(lines[2], "=> :REFUSED", "{lines:#?}");
    assert_eq!(lines[4], "=> :REFUSED", "{lines:#?}");
    assert_eq!(
        lines[5], "=> :OK",
        "an unjournalled store takes anything: {lines:#?}"
    );
}

/// `change-class` of a stored object is a change like a `setf` (#300): made
/// in a transaction, journalled as `(:class n class)` in its place among the
/// others, and undone by putting back the old layout. A slot written before
/// and after the change is journalled with the value the change saw, so a
/// program's `update-instance-for-different-class` computes the same on
/// replay. A change to a class with no new slots, which writes nothing, is
/// journalled too; an object added in the same transaction is journalled in
/// its last class; and a stored object cannot become an instance of a class
/// the store cannot see.
#[test]
fn change_class_of_a_stored_object_is_journalled() {
    let lines = after_cards(
        "(progn (defclass vip (private-object) \
                  ((name :initarg :name :accessor name) \
                   (friend :initarg :friend :initform nil :accessor friend) \
                   (level :initform 0 :accessor level)) \
                  (:metaclass stored-class)) \
                (defclass twin (private-object) \
                  ((name :initarg :name :accessor name) \
                   (friend :initarg :friend :initform nil :accessor friend)) \
                  (:metaclass stored-class)) \
                (defmethod update-instance-for-different-class :after ((old card) (new vip) &key) \
                  (setf (level new) (length (name new)))) \
                (store-add *cards* (make-instance 'card :name \"A\")) \
                (store-add *cards* (make-instance 'card :name \"B\")) :ok) \
         (handler-case (change-class (first (store-items *cards*)) 'vip) \
           (changed-outside-transaction () :refused)) \
         (with-transaction (*cards*) \
           (let ((a (first (store-items *cards*)))) \
             (setf (name a) \"Ada\") (change-class a 'vip) (setf (name a) \"Ada Lovelace\") \
             (list (level a) (name a)))) \
         (with-transaction (*cards*) (change-class (second (store-items *cards*)) 'twin) :ok) \
         (with-transaction (*cards*) \
           (let ((c (make-instance 'card :name \"Cy\"))) (store-add *cards* c) (change-class c 'vip) :ok)) \
         (progn (replay) \
                (mapcar (lambda (c) (list (class-name (class-of c)) (name c) \
                                          (if (typep c 'vip) (level c) :none))) \
                        (store-items *cards*))) \
         (handler-case (with-transaction (*cards*) \
                         (let ((b (second (store-items *cards*)))) \
                           (setf (name b) \"Bo\") (change-class b 'vip) (setf (level b) 9) \
                           (error \"boom\"))) \
           (error () (let ((b (second (store-items *cards*)))) \
                       (list (class-name (class-of b)) (name b))))) \
         (progn (defclass plain-card () ((name :initarg :name))) :ok) \
         (handler-case (with-transaction (*cards*) (change-class (first (store-items *cards*)) 'plain-card)) \
           (error () (class-name (class-of (first (store-items *cards*))))))",
    );
    assert_eq!(lines[1], "=> :REFUSED", "{lines:#?}");
    assert_eq!(lines[2], "=> (3 \"Ada Lovelace\")", "{lines:#?}");
    assert_eq!(
        lines[5], "=> ((VIP \"Ada Lovelace\" 3) (TWIN \"B\" :NONE) (VIP \"Cy\" 2))",
        "replayed: {lines:#?}"
    );
    assert_eq!(lines[6], "=> (TWIN \"B\")", "undone: {lines:#?}");
    assert_eq!(lines[8], "=> VIP", "refused, unchanged: {lines:#?}");
}

/// The Rolodex tutorial's section 10 (#212): a stored class redefined with
/// one more slot. The first touch of each card brings it up to date, which
/// writes the new slot's initform; that is the system's write, not the
/// program's, so it is neither an error nor journalled. A write after it,
/// in a transaction, is journalled as usual, and the journal replays into
/// the redefined class.
#[test]
fn a_stored_class_takes_a_new_slot() {
    let out = run_compiled(
        "(progn (setq quokka::%journal-data (lambda (text) (push text quokka::%data-journal))) :ok) \
         (defpackage :rolodex (:use :common-lisp :quokka-stores)) \
         (in-package :rolodex) \
         (progn (defclass card (private-object) \
                  ((name :initarg :name :accessor name) \
                   (phone :initarg :phone :initform \"\" :accessor phone)) \
                  (:metaclass stored-class)) :ok) \
         (progn (defvar *cards* (make-store :private t :journalled t)) :ok) \
         (progn (store-add *cards* (make-instance 'card :name \"Ada\" :phone \"1\")) \
                (store-add *cards* (make-instance 'card :name \"John\" :phone \"2\")) :ok) \
         (progn (defclass card (private-object) \
                  ((name :initarg :name :accessor name) \
                   (phone :initarg :phone :initform \"\" :accessor phone) \
                   (birthday :initarg :birthday :initform \"\" :accessor birthday)) \
                  (:metaclass stored-class)) :ok) \
         (mapcar #'name (store-items *cards*)) \
         (mapcar #'birthday (store-items *cards*)) \
         (length quokka::%data-journal) \
         (with-transaction (*cards*) (setf (birthday (first (store-items *cards*))) \"1815\")) \
         (let ((texts (reverse quokka::%data-journal))) \
           (setf (quokka::store-contents *cards*) nil) \
           (clrhash (quokka::store-numbers *cards*)) \
           (clrhash (quokka::store-objects *cards*)) \
           (replay-data-journal texts) \
           (mapcar (lambda (c) (list (name c) (birthday c))) (store-items *cards*)))",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(
        lines[7], "=> (\"Ada\" \"John\")",
        "a read is not a change: {out}"
    );
    assert_eq!(lines[8], "=> (\"\" \"\")", "{out}");
    assert_eq!(
        lines[9], "=> 2",
        "two adds; the update journalled nothing: {out}"
    );
    assert_eq!(lines[10], "=> \"1815\"", "{out}");
    assert_eq!(
        lines[11], "=> ((\"Ada\" \"1815\") (\"John\" \"\"))",
        "{out}"
    );
}
/// A store undoes its own last changes (#305), newest first, each one
/// transaction: an add, a remove (put back at its place), a slot written,
/// a transaction of several, a `change-class`; and once there is nothing
/// left, `store-undo` answers nil.
#[test]
fn a_store_undoes_its_own_changes() {
    let lines = after_cards(
        "(progn (defclass vip (private-object) \
                  ((name :initarg :name :accessor name) \
                   (friend :initarg :friend :initform nil :accessor friend) \
                   (level :initform 0 :accessor level)) \
                  (:metaclass stored-class)) \
                (dolist (n '(\"A\" \"B\" \"C\")) (store-add *cards* (make-instance 'card :name n))) \
                :ok) \
         (list (store-can-undo-p *cards*) (store-undo *cards*) (names)) \
         (progn (store-remove *cards* (first (store-items *cards*))) (names)) \
         (progn (store-undo *cards*) (names)) \
         (progn (store-update *cards* (first (store-items *cards*)) :name \"Ada\") (names)) \
         (progn (store-undo *cards*) (names)) \
         (progn (with-transaction (*cards*) \
                  (store-add *cards* (make-instance 'card :name \"D\")) \
                  (setf (name (first (store-items *cards*))) \"X\")) \
                (names)) \
         (progn (store-undo *cards*) (names)) \
         (progn (with-transaction (*cards*) (change-class (first (store-items *cards*)) 'vip)) \
                (class-name (class-of (first (store-items *cards*))))) \
         (progn (store-undo *cards*) (class-name (class-of (first (store-items *cards*))))) \
         (list (store-undo *cards*) (store-undo *cards*) (names) \
               (store-can-undo-p *cards*) (store-undo *cards*))",
    );
    assert_eq!(lines[1], "=> (T T (\"A\" \"B\"))", "{lines:#?}");
    assert_eq!(lines[2], "=> (\"B\")", "{lines:#?}");
    assert_eq!(lines[3], "=> (\"A\" \"B\")", "put back first: {lines:#?}");
    assert_eq!(lines[4], "=> (\"Ada\" \"B\")", "{lines:#?}");
    assert_eq!(lines[5], "=> (\"A\" \"B\")", "{lines:#?}");
    assert_eq!(lines[6], "=> (\"X\" \"B\" \"D\")", "{lines:#?}");
    assert_eq!(lines[7], "=> (\"A\" \"B\")", "both undone: {lines:#?}");
    assert_eq!(lines[8], "=> VIP", "{lines:#?}");
    assert_eq!(lines[9], "=> CARD", "{lines:#?}");
    assert_eq!(lines[10], "=> (T T NIL NIL NIL)", "{lines:#?}");
}

/// An undo is journalled, and replay rebuilds the history from the values
/// each entry overwrites (#305): the journal replayed into an emptied
/// store has the same cards and undoes the same change next.
#[test]
fn an_undo_survives_a_replay() {
    let lines = after_cards(
        "(defun replay-afresh () \
           (setf (quokka::store-history *cards*) nil) \
           (replay)) \
         (progn (dolist (n '(\"A\" \"B\")) (store-add *cards* (make-instance 'card :name n))) \
                (store-update *cards* (first (store-items *cards*)) :name \"Ada\") \
                (store-add *cards* (make-instance 'card :name \"C\")) \
                (store-undo *cards*) \
                (names)) \
         (find \"(:UNDO 1)\" quokka::%data-journal :test #'equal) \
         (replay-afresh) \
         (progn (store-undo *cards*) (names)) \
         (length (quokka::store-history *cards*)) \
         (handler-case (replay-data-journal (list \"(:UNDO 1)\" \"(:UNDO 1)\" \"(:UNDO 1)\")) \
           (error () :refused))",
    );
    assert_eq!(lines[1], "=> (\"Ada\" \"B\")", "{lines:#?}");
    assert_eq!(lines[2], "=> \"(:UNDO 1)\"", "{lines:#?}");
    assert_eq!(lines[3], "=> (\"Ada\" \"B\")", "replayed: {lines:#?}");
    assert_eq!(lines[4], "=> (\"A\" \"B\")", "the same undo: {lines:#?}");
    assert_eq!(lines[5], "=> 2", "{lines:#?}");
    assert_eq!(lines[6], "=> :REFUSED", "{lines:#?}");
}

/// The history is bounded by `:undo-limit`, 0 keeping none; and a store
/// that is not journalled keeps one too, of its additions, removals and
/// the writes made inside a transaction.
#[test]
fn the_history_has_a_limit_and_every_store_keeps_one() {
    let lines = after_cards(
        "(defvar *small* (make-store :undo-limit 2)) \
         (progn (dolist (n '(\"P\" \"Q\" \"R\")) (store-add *small* (make-instance 'card :name n))) \
                (list (store-undo *small*) (store-undo *small*) (store-undo *small*) \
                      (mapcar #'name (store-items *small*)))) \
         (let ((p (first (store-items *small*)))) \
           (with-transaction (*small*) (setf (name p) \"Z\")) \
           (setf (name p) \"outside\") \
           (store-undo *small*) \
           (name p)) \
         (let ((none (make-store :undo-limit 0))) \
           (store-add none (make-instance 'card :name \"N\")) \
           (store-can-undo-p none)) \
         (handler-case (make-store :undo-limit -1) (error () :refused))",
    );
    assert_eq!(lines[1], "=> (T T NIL (\"P\"))", "{lines:#?}");
    assert_eq!(
        lines[2], "=> \"P\"",
        "the transaction's write undone: {lines:#?}"
    );
    assert_eq!(lines[3], "=> NIL", "{lines:#?}");
    assert_eq!(lines[4], "=> :REFUSED", "{lines:#?}");
}

/// What `files.lisp` does where SBCL is not the oracle (#306). A body that
/// fails leaves a superseded file as it was, as CLHS's `close :abort` says
/// (SBCL deletes it); `load` reads a file the program wrote; a rename keeps
/// the file; and each error says what went wrong in a sentence.
#[test]
fn files_on_the_image_host() {
    let out = run_compiled(
        "(with-open-file (s \"keep.txt\" :direction :output) (write-string \"old\" s)) \
         (handler-case (with-open-file (s \"keep.txt\" :direction :output :if-exists :supersede) \
                         (write-string \"new\" s) (error \"failed\")) \
           (error () :aborted)) \
         (with-open-file (s \"keep.txt\") (read-line s)) \
         (with-open-file (s \"init.lisp\" :direction :output) \
           (print '(defun from-a-file () :loaded) s)) \
         (list (load \"init.lisp\") (from-a-file)) \
         (progn (rename-file \"keep.txt\" \"kept.txt\") (quokka::image-files)) \
         (list (truename \"kept.txt\") (probe-file \"keep.txt\")) \
         (handler-case (open \"missing.txt\") (error (c) (princ-to-string c))) \
         (handler-case (open \"kept.txt\" :direction :output) (error (c) (princ-to-string c))) \
         (handler-case (open \"kept.txt\" :element-type '(unsigned-byte 8)) \
           (error (c) (princ-to-string c))) \
         (let ((s (open \"kept.txt\"))) (close s) \
           (handler-case (read-char s) (stream-error () :closed))) \
         (with-open-file (s \"kept.txt\") (prin1-to-string s))",
    );
    let lines: Vec<&str> = out.lines().collect();
    let want = [
        "=> \"old\"",
        "=> :ABORTED",
        "=> \"old\"",
        "=> (DEFUN FROM-A-FILE NIL :LOADED)",
        "=> (T :LOADED)",
        "=> (\"init.lisp\" \"kept.txt\")",
    ];
    for (i, w) in want.iter().enumerate() {
        assert_eq!(lines[i], *w, "{lines:#?}");
    }
    assert_eq!(lines[6], "=> (\"kept.txt\" NIL)", "{lines:#?}");
    assert_eq!(
        lines[7], "=> \"There is no file \\\"missing.txt\\\".\"",
        "{lines:#?}"
    );
    assert!(lines[8].contains("exists already"), "{lines:#?}");
    assert!(lines[10].contains("only for characters"), "{lines:#?}");
    assert_eq!(lines[12], "=> :CLOSED", "{lines:#?}");
    assert_eq!(
        lines[13], "=> \"#<QUOKKA::IMAGE-FILE-INPUT-STREAM \\\"kept.txt\\\">\"",
        "{lines:#?}"
    );
}

/// What the page sends as a person types is read whole, however long and
/// however escaped (#236): the event reader copies runs of a string between
/// its escapes with a primitive that does a bounded chunk a call, so texts
/// longer than a chunk, escapes on either side of a chunk's end, and a text
/// of nothing but escapes are the cases. Tab's token is found as the reader
/// would see it in a long text: none in a string, a comment or a character,
/// and a name with bars whole.
#[test]
fn a_long_text_is_read_whole_and_its_tokens_found() {
    let out = run_compiled(
        r##"(defun long-text (line n)
             (with-output-to-string (s)
               (loop for written from 0 by (+ (length line) 1) while (< written n)
                     do (write-line line s))))
           (defun reads-back-p (text)
             (let ((event (quokka::%parse-event
                           (format nil "(:edit :target 1 :text ~S :start 0 :end 0)" text))))
               (and event (string= text (quokka::event-text event)))))
           (reads-back-p (long-text "(defun f (x) x)" 5000))
           (reads-back-p (long-text "(defun f (x) \"a \\\"q\\\" λ \\\\ b\" x)" 5000))
           (list (reads-back-p "") (reads-back-p "\"") (reads-back-p "\\")
                 (quokka::%parse-event "(:edit :target 1 :text \"abc\\\")"))
           (reads-back-p (make-string 3000 :initial-element #\\))
           (reads-back-p (concatenate 'string (make-string 4095 :initial-element #\a) "\""
                                      (make-string 1000 :initial-element #\b) "\\"))
           (defvar *text* (concatenate 'string
                                       (long-text "(defun f (x) \"str car\" #\\( |a b| ; car" 5000)
                                       "(mapc"))
           (defun token-at (string offset)
             (quokka::%editor-token-at *text* (+ (search string *text* :from-end t) offset)))
           (equal (quokka::%editor-token-at *text* (length *text*))
                  (cons (- (length *text*) 4) (length *text*)))
           (token-at "str car" 5)
           (token-at "; car" 3)
           (let ((p (search "|a b|" *text* :from-end t))) (equal (token-at "|a b|" 1) (cons p (+ p 5))))
           (token-at "#\\(" 2)
           (let ((p (search "defun" *text* :from-end t))) (equal (token-at "defun" 2) (cons p (+ p 5))))"##,
    );
    assert_eq!(
        out,
        "=> LONG-TEXT\n=> READS-BACK-P\n=> T\n=> T\n=> (T T T NIL)\n=> T\n=> T\n\
         => *TEXT*\n=> TOKEN-AT\n=> T\n=> NIL\n=> NIL\n=> T\n=> NIL\n=> T\n"
    );
}

/// A theme's colours become a style sheet in the page, so `use-theme`
/// checks every one as `define-ink` does (#237): a colour that is not
/// `#rrggbb` is a `type-error`, and the theme in use stays.
#[test]
fn use_theme_checks_its_colours() {
    let out = run_compiled(
        r##"(defvar *before* quokka-ui::*theme*)
           (handler-case
               (quokka-ui:use-theme
                (quokka-ui::make-theme
                 :name "x" :roles nil
                 :inks '((:ink "red; } body { background: url(https://example.invalid/leak) }" "#000000"))))
             (type-error (e) (type-error-datum e)))
           (handler-case
               (quokka-ui:use-theme
                (quokka-ui::make-theme :name "x" :roles nil :inks '((:ink "#000000" "#00000g"))))
             (type-error (e) (type-error-datum e)))
           (handler-case (quokka-ui:use-theme (quokka-ui::make-theme :name "x" :roles nil :inks '(:ink)))
             (type-error (e) (type-error-datum e)))
           (eq quokka-ui::*theme* *before*)
           (quokka-ui::theme-name
            (quokka-ui:use-theme
             (quokka-ui::make-theme :name "ok" :roles nil :inks '((:ink "#000000") (:dim "#123456" "#ABCDEF")))))
           (eq (quokka-ui:use-theme *before*) *before*)"##,
    );
    assert_eq!(
        out,
        "=> *BEFORE*\n\
         => \"red; } body { background: url(https://example.invalid/leak) }\"\n\
         => \"#00000g\"\n\
         => :INK\n\
         => T\n\
         => \"ok\"\n\
         => T\n"
    );
}

/// The record a program drew keeps the function that drew it, and
/// `%drawing-definition` finds that function's definition, a method's by
/// its qualifiers and specializers; a record the platform made, with no
/// drawer, has none, and one inside a drawn record has its parent's (#243).
#[test]
fn a_record_knows_the_definition_that_drew_it() {
    let out = run_compiled(
        r##"(defun draw-note () (let ((note (quokka::make-block-record))) note))
           (defgeneric draw-it (x))
           (defmethod draw-it :around ((x integer)) (call-next-method))
           (defmethod draw-it ((x integer)) (let ((note (quokka::make-text-record))) note))
           (defun about (definition)
             (and definition
                  (list (quokka::definition-kind definition) (quokka::definition-name definition))))
           (about (quokka::%drawing-definition (draw-note)))
           (about (quokka::%drawing-definition (draw-it 1)))
           (defvar *plain* (let ((quokka::%record-drawer nil)) (quokka::make-block-record)))
           (about (quokka::%drawing-definition *plain*))
           (let ((inside (let ((quokka::%record-drawer nil)) (quokka::make-text-record)))
                 (outer (draw-note)))
             (quokka-ui:add-record outer inside)
             (about (quokka::%drawing-definition inside)))"##,
    );
    assert_eq!(
        out,
        "=> DRAW-NOTE\n=> #<STANDARD-GENERIC-FUNCTION DRAW-IT (0)>\n\
         => #<STANDARD-METHOD DRAW-IT :AROUND (INTEGER)>\n=> #<STANDARD-METHOD DRAW-IT (INTEGER)>\n\
         => ABOUT\n=> (:FUNCTION DRAW-NOTE)\n=> (:METHOD (DRAW-IT NIL (INTEGER)))\n=> *PLAIN*\n\
         => NIL\n=> (:FUNCTION DRAW-NOTE)\n"
    );
}

/// A command's `:keys` that are not keys are refused when the command is
/// defined, saying what a key is, and `define-viewer` answers the viewer's
/// name, as `defclass` and `defun` answer theirs (#243).
#[test]
fn define_command_and_define_viewer_say_what_they_mean() {
    let out = run_compiled(
        r##"(quokka-ui:define-viewer keys-viewer () () (:title "Keys") (:minimum-size 10 10))
           (handler-case (quokka-ui:define-command (bad-key :applies-to keys-viewer :keys ("n")) (v) v)
             (error (c) (princ-to-string c)))
           (handler-case (quokka-ui:define-command (bad-keys :applies-to keys-viewer :keys :n) (v) v)
             (error (c) (princ-to-string c)))
           (handler-case (quokka-ui:define-command (bad-modifier :applies-to keys-viewer
                                                                 :keys ((:hyper :s))) (v) v)
             (error (c) (princ-to-string c)))
           (quokka-ui:define-command (good-keys :applies-to keys-viewer
                                                :keys (#\n :f6 (:control :shift :s))) (v) v)
           (quokka::command-page-keys (quokka::find-command 'good-keys))"##,
    );
    let what_a_key_is = "is not a key. A key is a keyword such as :arrow-right, a character \
         such as #\\\\n, or a list of the modifiers :control, :alt, :shift and :meta ending in \
         one of those, such as (:control :s).";
    assert_eq!(
        out,
        format!(
            "=> KEYS-VIEWER\n\
             => \"\\\"n\\\", in the :keys of BAD-KEY, {what_a_key_is}\"\n\
             => \"The :keys of BAD-KEYS are a list of keys, as in (:keys (:arrow-left)), not :N.\"\n\
             => \"(:HYPER :S), in the :keys of BAD-MODIFIER, {what_a_key_is}\"\n\
             => GOOD-KEYS\n\
             => (\"n\" \"F6\" \"Control+Shift+s\")\n"
        )
    );
}

/// A frame the default methods draw is brought up to date in place when
/// only its title and its buttons' states change (#169), with any number of
/// bar commands, and a button that stops applying in place says why (#310):
/// each command's state is four elements, and the walk stepped three.
#[test]
fn a_frame_with_two_bar_commands_changes_in_place() {
    let out = run_compiled(
        r##"(defclass bar-viewer (quokka-ui:viewer) ((n :initform 0 :accessor n)))
           (defmethod quokka-ui:viewer-title ((v bar-viewer)) (format nil "move ~D" (n v)))
           (quokka-ui:define-command (go-back :applies-to bar-viewer :label "Back" :bar t
                                              :when (plusp (n v)))
               (v) (decf (n v)))
           (quokka-ui:define-command (go-on :applies-to bar-viewer :label "On" :bar t) (v)
             (incf (n v)))
           (defvar *v* (make-instance 'bar-viewer))
           (progn (quokka::%redisplay-frame *v*) t)
           (defun button (name)
             (let ((children (quokka::%record-children
                              (quokka::%tile-frame (quokka-ui:viewer-tile *v*)))))
               (quokka::%bar-button children (length children) name)))
           (defun state (name)
             (list (quokka-ui:record-property (button name) :enabled)
                   (quokka-ui:record-property (button name) :why)))
           (defvar *back* (button 'go-back))
           (state 'go-back)
           (let* ((tile (quokka-ui:viewer-tile *v*))
                  (old (quokka::%tile-frame-value tile)))
             (incf (n *v*))
             (quokka::%refresh-frame (quokka::%tile-frame tile) old
                                     (quokka-ui:viewer-frame-cache-value *v*)))
           (progn (quokka::%redisplay-frame *v*) (state 'go-back))
           (progn (setf (n *v*) 0) (quokka::%redisplay-frame *v*) (state 'go-back))
           (eq *back* (button 'go-back))"##,
    );
    assert_eq!(
        out,
        "=> #<STANDARD-CLASS BAR-VIEWER>\n=> #<STANDARD-METHOD QUOKKA-UI:VIEWER-TITLE (BAR-VIEWER)>\n=> GO-BACK\n=> GO-ON\n\
         => *V*\n=> T\n=> BUTTON\n=> STATE\n=> *BACK*\n\
         => (NIL \"Go Back does not apply now: (PLUSP (N V)) is false.\")\n\
         => T\n=> (T NIL)\n\
         => (NIL \"Go Back does not apply now: (PLUSP (N V)) is false.\")\n=> T\n"
    );
}

/// Help while you type asks about every name it lists, and must never be
/// the thing that signals (#238). `%handler-case` is the compiler's own
/// special operator: `fboundp` of it is true, and `special-operator-p` says
/// so, as SBCL's does of its internal special forms, so `fdefinition` gives
/// the function that refuses to be called. Every symbol of every system
/// package is asked. An editor's bracket pairs come from the readtable: an
/// opening is paired with the closing that conventionally belongs to it when
/// that one closes, and otherwise with the first closing, since any closing
/// ends a list for the reader.
#[test]
fn help_while_you_type_asks_every_name_safely() {
    // QUOKKA's names a thousand to a form, each well inside a form's budget.
    let chunks: String = (0..12)
        .map(|i| format!("(refusals *quokka* {} {})\n", i * 1000, (i + 1) * 1000))
        .collect();
    let out = run_compiled(&format!(
        r##"(list (special-operator-p 'quokka::%handler-case)
                 (functionp (fdefinition 'quokka::%handler-case))
                 (quokka::%symbol-kinds 'quokka::%handler-case))
           (defun home-symbols (name)
             (let ((package (find-package name)) (found nil))
               (do-symbols (symbol package (coerce found 'vector))
                 (when (eq (symbol-package symbol) package) (push symbol found)))))
           (defun refusals (symbols &optional (start 0) (end (length symbols)))
             (let ((bad nil))
               (do ((i start (+ i 1))) ((>= i (min end (length symbols))) bad)
                 (handler-case (quokka::%symbol-kinds (aref symbols i))
                   (error () (push (aref symbols i) bad))))))
           (refusals (home-symbols "COMMON-LISP"))
           (defvar *quokka* (home-symbols "QUOKKA"))
           (< (length *quokka*) 12000)
           {chunks}
           (mapcan (lambda (name) (refusals (home-symbols name)))
                   '("QUOKKA-MOP" "QUOKKA-DEBUG" "QUOKKA-THREAD" "QUOKKA-GRAY"
                     "QUOKKA-UI" "QUOKKA-ENV" "QUOKKA-STORES"))
           (second (first (quokka::%completions "(quokka::%handler-c" 1 19
                                                (find-package "COMMON-LISP-USER"))))
           (defun pairs (&rest changes)
             (let ((*readtable* (copy-readtable)))
               (dolist (change changes) (funcall change))
               (getf (quokka::%editor-syntax *readtable*) :pairs)))
           (pairs)
           (pairs (lambda () (set-macro-character #\[ (lambda (stream char) (declare (ignore stream char)) :bracket)))
                  (lambda () (set-macro-character #\] (get-macro-character #\) )))
                  (lambda () (set-syntax-from-char #\{{ #\( ))
                  (lambda () (set-syntax-from-char #\}} #\) )))
           (pairs (lambda () (set-syntax-from-char #\] #\) ))
                  (lambda () (set-syntax-from-char #\{{ #\( )))
           (pairs (lambda () (set-syntax-from-char #\[ #\( ))
                  (lambda () (set-syntax-from-char #\] #\) ))
                  (lambda () (set-syntax-from-char #\< #\( )))"##
    ));
    assert_eq!(
        out,
        "=> (T T (:SPECIAL-OPERATOR))\n=> HOME-SYMBOLS\n=> REFUSALS\n=> NIL\n=> *QUOKKA*\n=> T\n\
         => NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n=> NIL\n\
         => NIL\n=> \"%handler-case\"\n=> PAIRS\n=> \"()\"\n=> \"(){}\"\n=> \"(){)\"\n\
         => \"()<)[]\"\n"
    );
}

/// However much room is left when a primitive refuses to make something
/// for a full heap, the program is told in the reserve, so the top level
/// reports the `storage-condition` and reads the next form (#336). Told
/// without the reserve, making and reporting the condition used what room
/// was left, and when that ran out only after the top level's `abort` had
/// unwound, a second `storage-condition` found no restart and stopped the
/// machine, at heap sizes a library a few hundred words larger moved
/// `a_full_heap_is_a_storage_condition` onto. Without the
/// fix, about two sizes in three near this heap's failed, in runs that
/// repeat every sixteen steps of the soft limit (64 words of hard limit
/// each), as the leftover goes round a 1000-slot array and its cons; eight
/// sizes two steps apart cover a run wherever the world's size puts it. A
/// heap half this size collected at other moments and never failed.
#[test]
fn a_full_heap_is_told_however_little_room_is_left() {
    use quokka_vm::vm::{eval_source, Outcome};
    for step in (0..16usize).step_by(2) {
        let size = (1usize << 15) + step;
        let mut heap = quokka_vm::image::load(compiled_image(), size).expect("the image loads");
        let mut host = quokka_vm::host::NullHost::default();
        let mut said = Vec::new();
        eval_source(
            &mut heap,
            "(defvar *keep* nil) \
             (defun fill-up () (do () (nil) (push (make-array 1000) *keep*))) \
             (fill-up) \
             (+ 1 2)",
            u64::MAX,
            20_000,
            &mut host,
            |outcome| {
                said.push(match outcome {
                    Outcome::Values(values) => Outcome::primary(&values).to_string(),
                    Outcome::Error { message, .. } => format!("; {message}"),
                    Outcome::Failed(e) => format!("; failed: {e}"),
                });
                true
            },
        )
        .expect("the world reads");
        assert!(
            said[2].starts_with("; out of heap"),
            "size {size}: {said:?}"
        );
        assert_eq!(said[3], "3", "size {size}: {said:?}");
    }
}
