//! Tests for the `quokka-wasm` crate root: the browser host, driven as a page
//! drives it. They run natively — nothing here needs a browser, which is the
//! point of keeping the DOM on the other side of `take_output`.

use super::*;
use std::sync::OnceLock;

/// A world, built once. Building is the cold build's job, which is why the
/// bootstrap crate is a dev-dependency here and not a dependency.
fn world() -> Quokka {
    static IMAGE: OnceLock<Vec<u8>> = OnceLock::new();
    let image = IMAGE.get_or_init(|| {
        let mut heap = Heap::new();
        quokka_bootstrap::boot::build_image(&mut heap).unwrap_or_else(|e| panic!("{e}"));
        image::save(&mut heap)
    });
    Quokka::new(image).expect("the image loads")
}

/// Submit a line and pump `run` as a page's timer would, `steps` at a time.
/// Returns the output and how many calls it took.
fn pump(q: &mut Quokka, line: &str, steps: u32) -> (String, usize) {
    q.submit(line).expect("idle");
    let mut out = String::new();
    let mut calls = 0;
    while q.run(steps) {
        out.push_str(&q.take_output());
        calls += 1;
        assert!(calls < 10_000_000, "never finished");
    }
    out.push_str(&q.take_output());
    (out, calls)
}

#[test]
fn banner_names_the_phase() {
    assert!(world().banner().contains(PHASE));
}

#[test]
fn what_is_not_an_image_is_refused_with_a_reason() {
    assert_eq!(
        Quokka::new(b"not an image, no").unwrap_err(),
        "16 bytes is too short to be an image"
    );
    assert_eq!(
        Quokka::new(b"not an image").unwrap_err(),
        "12 bytes is not a whole number of words: truncated, or not an image"
    );
}

/// The browser runs a world: tier 1, the Lisp reader and printer, packages.
/// None of this existed in the interpreter the page used to boot.
#[test]
fn a_line_is_read_evaluated_and_printed_by_the_world() {
    let mut q = world();
    assert_eq!(pump(&mut q, "(+ 1 (* 2 3))", 10_000).0, "7\n");
    assert_eq!(
        pump(&mut q, "(format nil \"~D item~:P\" 2) (expt 2 100)", 10_000).0,
        "\"2 items\"\n1267650600228229401496703205376\n"
    );
    assert_eq!(pump(&mut q, "(car 5)", 10_000).0.chars().next(), Some(';'));
    // Console output arrives through a host request, in order with values.
    assert_eq!(pump(&mut q, "(progn (princ \"hi\") 1)", 10_000).0, "hi1\n");
    assert!(q.heap_words() > 0);
}

/// **Slicing is invisible** (rule 4): the same line gives the same output
/// whether the page runs it three steps at a time or all at once — and at
/// three steps a call, the page gets control back thousands of times.
#[test]
fn the_answer_does_not_depend_on_how_it_is_sliced() {
    let line = "(defun fib (n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 15)";
    let (whole, few) = pump(&mut world(), line, u32::MAX);
    let (sliced, many) = pump(&mut world(), line, 3);
    assert_eq!(whole, "FIB\n610\n");
    assert_eq!(sliced, whole);
    assert!(few <= 2 && many > 1_000, "{few} calls and {many}");
}

/// Run until the world is no longer busy: what the page's pump does after
/// a Stop, which only asks (#249).
fn wind_down(q: &mut Quokka) {
    let mut calls = 0;
    while q.run(1_000) {
        calls += 1;
        assert!(calls < 10_000, "never wound down");
    }
}

/// A line that never ends does not freeze anything: `run` keeps returning,
/// and the page can stop it. Stop only asks (#249): the line winds down in
/// the page's next calls of `run`. The world is still there afterwards.
#[test]
fn an_endless_line_can_be_interrupted() {
    let mut q = world();
    q.submit("(defvar *n* 0) (tagbody top (go top))").unwrap();
    for _ in 0..50 {
        assert!(q.run(1_000));
    }
    assert!(q.submit("1").is_err(), "busy");
    q.interrupt();
    assert!(q.busy(), "Stop returns before the line has wound down");
    wind_down(&mut q);
    assert!(!q.busy());
    assert!(q.take_output().ends_with("; interrupted\n"));
    assert_eq!(pump(&mut q, "*n*", 10_000).0, "0\n");
}

/// Running out of heap is reported and recovered from; the page does not
/// have to be reloaded, as it did before #84.
#[test]
fn out_of_heap_is_survived() {
    let mut q = world();
    let (out, _) = pump(&mut q, "(make-array 100000000000) (+ 1 2)", 100_000);
    assert!(out.starts_with("; out of heap"), "{out}");
    assert!(out.ends_with("3\n"), "{out}");
}

/// A world saved in the browser loads again, and keeps what was defined.
#[test]
fn a_world_can_be_saved_and_loaded_again() {
    let mut q = world();
    pump(&mut q, "(defun twice (x) (* 2 x))", 10_000);
    let mut again = Quokka::new(&q.save()).expect("loads");
    assert_eq!(pump(&mut again, "(twice 21)", 10_000).0, "42\n");
}

// ---- the environment's host side (#137) --------------------------------

/// Run until the world is idle or finished; the messages it sent.
fn settle(q: &mut Quokka) -> String {
    let mut calls = 0;
    while q.run(10_000) {
        calls += 1;
        assert!(calls < 1_000_000, "never settled");
    }
    q.take_messages()
}

/// A program that shows each event it is given, upcased, until "stop".
fn echo() -> Quokka {
    let mut q = world();
    pump(
        &mut q,
        "(defun echo (ignored) \
           (do ((e (quokka::%await-event) (quokka::%await-event))) \
               ((equal e \"stop\") :done) \
             (quokka::%display (string-upcase e))))",
        100_000,
    );
    q.start("ECHO").expect("starts");
    q
}

/// A world waiting for an event with none to give it is idle: `run` says
/// there is nothing to do, at once, and the page stops calling it. The
/// program is still running.
#[test]
fn a_world_waiting_for_the_person_is_idle() {
    let mut q = echo();
    assert_eq!(settle(&mut q), "");
    assert!(q.busy());
    assert!(!q.run(10_000), "idle, and stays idle");
}

/// An event wakes it; what it displays is collected, in order; the end of
/// the program ends the run.
#[test]
fn events_wake_the_world_and_messages_come_back() {
    let mut q = echo();
    settle(&mut q);
    q.post_event("hello");
    assert_eq!(settle(&mut q), "HELLO");
    q.post_event("one");
    q.post_event("two");
    assert_eq!(settle(&mut q), "ONE\nTWO");
    q.post_event("stop");
    settle(&mut q);
    assert!(!q.busy(), "the program returned");
}

/// While the main process waits for the person, another process's display
/// is still answered (`host::waiting`): the event the page cannot answer
/// does not hold up the requests it can.
#[test]
fn a_background_display_is_answered_while_the_main_process_waits() {
    let mut q = world();
    pump(
        &mut q,
        "(defun watch (ignored) \
           (quokka-thread:make-thread \
             (lambda () (dotimes (i 5) (quokka-thread:thread-yield)) \
                        (quokka::%display \"from a thread\"))) \
           (quokka::%await-event))",
        100_000,
    );
    q.start("WATCH").unwrap();
    assert_eq!(settle(&mut q), "from a thread");
    assert!(q.busy());
}

/// A program that never ends is stopped by the page, started again, and
/// told why with the event `(:interrupted)`.
#[test]
fn an_interrupted_program_starts_again_and_is_told() {
    let mut q = world();
    pump(
        &mut q,
        "(defun spinner (ignored) \
           (do ((e (quokka::%await-event) (quokka::%await-event))) (nil) \
             (quokka::%display e) \
             (when (equal e \"spin\") (tagbody top (go top)))))",
        100_000,
    );
    q.start("SPINNER").unwrap();
    settle(&mut q);
    q.post_event("spin");
    for _ in 0..20 {
        assert!(q.run(1_000), "busy spinning");
    }
    q.interrupt();
    assert!(q.busy());
    assert_eq!(settle(&mut q), "spin\n(:interrupted)");
}

/// The read-eval-print loop has nobody to wait for: a form that asks for an
/// event gets nil, or one the page posted.
#[test]
fn the_repl_is_never_left_waiting_for_an_event() {
    let mut q = world();
    assert_eq!(pump(&mut q, "(quokka::%await-event)", 10_000).0, "NIL\n");
    q.post_event("(:key)");
    assert_eq!(
        pump(&mut q, "(quokka::%await-event)", 10_000).0,
        "\"(:key)\"\n"
    );
}

// ---- output records (#138) ---------------------------------------------

/// Evaluate LINE at the REPL and return what it displayed and printed.
fn shown(q: &mut Quokka, line: &str) -> (String, String) {
    let (out, _) = pump(q, line, 100_000);
    (q.take_messages(), out)
}

/// A recording stream turns what `format` writes into text records, one
/// per run of a style; the first flush shows the block with everything in
/// it, and later writes are sent as what changed.
#[test]
fn a_record_stream_records_runs_and_flushes_what_changed() {
    let mut q = world();
    pump(
        &mut q,
        "(in-package :quokka-ui) \
         (defvar *root* (make-instance 'viewer-record)) \
         (setf (quokka::%record-shown *root*) t) \
         (defvar *b* (make-block-record)) \
         (defvar *s* (make-record-stream *b*))",
        1_000_000,
    );
    let (messages, _) = shown(
        &mut q,
        "(progn (add-record *root* *b*) (format *s* \"~D cards\" 3) \
                (with-ink (*s* +dim+) (write-string \" (dim)\" *s*)) \
                (flush-display) :done)",
    );
    let mut seen = Vec::new();
    let first = q_ids(&mut seen, &messages);
    assert_eq!(
        first,
        "((:APPEND R1 (:BLOCK R2 NIL (:TEXT R3 NIL \"3 cards\") (:TEXT R4 (:INK :DIM) \" (dim)\"))))"
    );
    let (messages, _) = shown(
        &mut q,
        "(progn (with-ink (*s* +dim+) (write-string \" more\" *s*)) (flush-display) :done)",
    );
    assert_eq!(
        q_ids(&mut seen, &messages),
        "((:APPEND-TEXT R4 \" more\"))",
        "only what the page lacks is sent (#166)"
    );
    let (messages, _) = shown(&mut q, "(progn (flush-display) :done)");
    assert_eq!(messages, "", "nothing changed, nothing sent");
}

/// MESSAGES without a leading `(:THEME ...)`, which a surface shown afresh
/// sends before everything else (#150), and which these tests do not test.
fn without_theme(messages: &str) -> String {
    let Some(rest) = messages.strip_prefix("((:THEME ") else {
        return messages.to_string();
    };
    let (mut depth, mut in_string, mut escaped) = (1, false, false);
    for (i, c) in rest.char_indices() {
        if in_string {
            match (escaped, c) {
                (true, _) => escaped = false,
                (false, '\\') => escaped = true,
                (false, '"') => in_string = false,
                _ => {}
            }
            continue;
        }
        match c {
            '"' => in_string = true,
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if depth == 0 {
                    return format!("({}", rest[i + 1..].trim_start());
                }
            }
            _ => {}
        }
    }
    messages.to_string()
}

/// Record numbers differ from world to world; name them R1, R2... in the
/// order they first appear, across the calls that share SEEN.
fn q_ids(seen: &mut Vec<String>, messages: &str) -> String {
    let messages = without_theme(messages);
    let mut out = String::new();
    let mut rest = messages.as_str();
    // Every node and message names a record by the number after its kind.
    while let Some(at) = rest.find(|c: char| c.is_ascii_digit()) {
        let (before, after) = rest.split_at(at);
        let digits: String = after.chars().take_while(|c| c.is_ascii_digit()).collect();
        out.push_str(before);
        let is_id = before.ends_with(' ')
            && (before.trim_end().ends_with(":APPEND")
                || before.trim_end().ends_with(":APPEND-TEXT")
                || before.trim_end().ends_with(":TEXT")
                || before.trim_end().ends_with(":BLOCK")
                || before.trim_end().ends_with(":SET")
                || before.trim_end().ends_with(":EDITOR")
                || before.trim_end().ends_with(":VIEWER")
                || before.trim_end().ends_with(":TILE")
                || before.trim_end().ends_with(":FRAME")
                || before.trim_end().ends_with(":BUTTON")
                || before.trim_end().ends_with(":MENU")
                || before.trim_end().ends_with(":PRESENTATION")
                || before.trim_end().ends_with(":TABLE")
                || before.trim_end().ends_with(":ROW")
                || before.trim_end().ends_with(":CELL")
                || before.trim_end().ends_with(":INSERT")
                || before.trim_end().ends_with(":REPLACE")
                || before.trim_end().ends_with(":REMOVE")
                || before.trim_end().ends_with(":FOCUS"));
        if is_id {
            let n = match seen.iter().position(|s| *s == digits) {
                Some(i) => i + 1,
                None => {
                    seen.push(digits.clone());
                    seen.len()
                }
            };
            out.push_str(&format!("R{n}"));
        } else {
            out.push_str(&digits);
        }
        rest = &after[digits.len()..];
    }
    out.push_str(rest);
    out
}

// ---- viewers, redisplay and the command loop (#139) --------------------

/// A world whose surface is one counting viewer, started as the page starts
/// the environment, and the messages of its first redisplay.
fn counter() -> (Quokka, String) {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :counting (:use :common-lisp :quokka-ui)) (in-package :counting) \
         (defclass counter (viewer) ((n :initform 0 :accessor n))) \
         (defmethod display-viewer ((v counter) stream) \
           (format stream \"count ~D\" (n v)) \
           (when (>= (n v) 2) \
             (with-ink (stream +accent+) (format stream \"~%big\")))) \
         (defmethod viewer-input ((v counter) (event key-press)) \
           (cond ((equal (event-key event) \"ArrowUp\") (incf (n v)) t) \
                 ((equal (event-key event) \"x\") (error \"no x here\")) \
                 (t nil))) \
         (setf *surface* (make-instance 'counter :title \"Counter\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    (q, first)
}

/// The page's new events (#148): a viewer whose display time is
/// `:every-frame` says so on its record, and each `(:frame :seconds s)` ticks
/// it and draws it again; one with a method for keyboard events says so
/// (`:events`) and is given every key going down and up (#242); a pointer
/// event names the record under it. Two frames the world has not taken are
/// one, their seconds added.
#[test]
fn frames_raw_keys_and_pointers_reach_a_viewer() {
    let mut seen = Vec::new();
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :ticking (:use :common-lisp :quokka-ui)) (in-package :ticking) \
         (defclass ticker (viewer) ((time :initform 0 :accessor time-of) (last :initform nil :accessor last-of))) \
         (defmethod viewer-tick ((v ticker) seconds) (incf (time-of v) seconds)) \
         (defmethod display-viewer ((v ticker) stream) \
           (format stream \"~,2F ~S\" (time-of v) (last-of v))) \
         (defmethod viewer-input ((v ticker) (event keyboard-event)) \
           (setf (last-of v) (list (type-of event) (event-key event))) \
           t) \
         (defmethod viewer-input ((v ticker) (event pointer-press)) \
           (setf (last-of v) (list (type-of event) (event-x event) (event-button event))) \
           t) \
         (setf *surface* (make-instance 'ticker :title \"Ticker\" :display-time :every-frame))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = q_ids(&mut seen, &settle(&mut q));
    assert_eq!(
        first,
        "((:RESET (:TILE R1 (:EVENTS (:KEY-DOWN :KEY-UP) :KEYS (\"F6\" \"Shift+F6\" \"F8\" \"Shift+F8\" \"F1\") :EVERY-FRAME T) (:FRAME R2 NIL (:TEXT R3 (:TITLE T) \"Ticker\") (:BUTTON R4 (:LABEL \"Zoom\" :ENABLED NIL :WHY \"Zoom Tile does not apply now: (OR (EQ QUOKKA::%ZOOMED QUOKKA::V) (CONSP *SURFACE*)) is false.\")) (:BUTTON R5 (:LABEL \"Split\" :ENABLED T)) (:BUTTON R6 (:LABEL \"Close\" :ENABLED NIL :WHY \"Close Tile does not apply now: the last tile stays.\"))) (:VIEWER R7 NIL (:TEXT R8 NIL \"0.00 NIL\"))) :PROTOCOL 3) (:FOCUS R1) (:UNCOMMITTED 0))"
    );
    q.post_event("(:frame :seconds 0.25)");
    q.post_event("(:frame :seconds 0.25)");
    assert_eq!(q.events.len(), 1, "two frames waiting are one");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R8 :TEXT \"0.50 NIL\"))"
    );
    q.post_event("(:key-down :target 1 :key \"a\" :code \"KeyA\")");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R8 :TEXT \"0.50 (KEY-DOWN \\\"a\\\")\"))"
    );
    q.post_event("(:pointer :target 1 :action :down :x 3.5 :y 1 :button 0)");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R8 :TEXT \"0.50 (POINTER-PRESS 3.5 0)\"))"
    );
}

/// A viewer is asked first for every event, by a method on the event's
/// class (#242): a game takes the right button, so the platform's menu does
/// not open; it hears its tile's size and can read it; a presentation
/// dropped on it is its own; and it draws in its own package. Its tile
/// announces the pointer's movement because it has a method for it.
#[test]
fn a_viewer_is_asked_first_for_every_event() {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :asking (:use :common-lisp :quokka-ui)) (in-package :asking) \
         (defstruct spot name) \
         (defclass pad (viewer) ((seen :initform nil :accessor seen))) \
         (defmethod display-viewer ((v pad) stream) \
           (format stream \"~S ~S\" (seen v) (make-spot :name 1))) \
         (defmethod viewer-input ((v pad) (event pointer-press)) \
           (when (eql (event-button event) 2) (setf (seen v) (list :right (event-x event))) t)) \
         (defmethod viewer-input ((v pad) (event pointer-move)) \
           (setf (seen v) (list :moved (event-x event))) t) \
         (defmethod viewer-input ((v pad) (event resize)) \
           (setf (seen v) (multiple-value-list (viewer-size v))) t) \
         (defmethod viewer-input ((v pad) (event drop)) \
           (setf (seen v) (list :dropped (record-id (event-source event)))) t) \
         (setf *surface* (make-instance 'pad :title \"Pad\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let raw = settle(&mut q);
    let tile = node_id(&raw, "TILE", " ").expect("a tile");
    let view = node_id(&raw, "VIEWER", " ").expect("a viewer");
    let mut seen = Vec::new();
    let first = q_ids(&mut seen, &raw);
    assert!(
        first.starts_with("((:RESET (:TILE R1 (:EVENTS (:POINTER-MOVE) :KEYS"),
        "{first}"
    );
    // Its own package: `#S(SPOT ...)`, not `#S(ASKING::SPOT ...)`.
    assert!(first.contains("NIL #S(SPOT :NAME 1)"), "{first}");
    q.post_event(&format!(
        "(:pointer :target {view} :action :down :x 4 :y 1 :button 2)"
    ));
    let right = settle(&mut q);
    assert!(right.contains("(:RIGHT 4)"), "{right}");
    assert!(
        !right.contains(":MENU"),
        "the viewer took the right press: {right}"
    );
    q.post_event(&format!(
        "(:pointer-move :target {view} :x 9 :y 1 :button 0)"
    ));
    assert!(settle(&mut q).contains("(:MOVED 9)"));
    q.post_event(&format!("(:resize :target {tile} :width 300 :height 200)"));
    assert!(settle(&mut q).contains("(300 200)"));
    q.post_event(&format!("(:drop :target {view} :source {tile})"));
    assert!(settle(&mut q).contains(&format!("(:DROPPED {tile})")));
    // A press it does not take is the platform's: the left button here,
    // which does nothing over an empty viewer.
    q.post_event(&format!(
        "(:pointer :target {view} :action :down :x 4 :y 1 :button 0)"
    ));
    assert_eq!(settle(&mut q), "");
}

/// A theme says whether the page is light, dark, or as the person's system
/// prefers (#242).
#[test]
fn a_theme_chooses_light_or_dark() {
    let mut q = world();
    pump(
        &mut q,
        "(setf (quokka-ui:theme-scheme quokka-ui:*theme*) :dark) \
         (setf quokka-ui:*surface* (make-instance 'quokka-ui:viewer :title \"Empty\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    assert!(first.contains(":SCHEME :DARK"), "{first}");
}

/// An event the world cannot read is dropped with a line on the console,
/// not in silence (#229): `3.5d0` is how the page once wrote a fraction,
/// and for a phase every such event vanished without a word.
#[test]
fn an_event_the_world_cannot_read_is_reported() {
    let mut q = world();
    pump(
        &mut q,
        "(setf *surface* (make-instance 'quokka-ui:viewer :title \"Empty\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    settle(&mut q);
    q.take_output();
    q.post_event("(:pointer :target 1 :action :down :x 3.5d0 :y 1 :button 0)");
    settle(&mut q);
    assert_eq!(
        q.take_output(),
        "; an event the world cannot read was dropped: \
         (:pointer :target 1 :action :down :x 3.5d0 :y 1 :button 0)\n"
    );
}

/// Redisplay keeps the fresh record and gives it the old one's number
/// (#157): a record `display-viewer` keeps a pointer to is, after the next
/// redisplay, the one the page's number finds. When the old record stayed
/// and took the fresh one's properties, the pointer named a record thrown
/// away, and this said NIL the third time.
#[test]
fn redisplay_keeps_the_fresh_record() {
    let mut seen = Vec::new();
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :keeping (:use :common-lisp :quokka-ui)) (in-package :keeping) \
         (defclass keeper (viewer) ((last :initform nil :accessor last-of))) \
         (defmethod display-viewer ((v keeper) stream) \
           (let ((before (last-of v)) \
                 (block (make-block-record))) \
             (add-record (stream-container stream) block) \
             (format (make-record-stream block) \"~A\" \
                     (and before (eq (quokka::find-record (record-id before)) before))) \
             (setf (last-of v) block))) \
         (defmethod viewer-input ((v keeper) (event key-press)) t) \
         (setf *surface* (make-instance 'keeper :title \"Keeper\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = q_ids(&mut seen, &settle(&mut q));
    assert!(first.contains("\"NIL\""), "{first}");
    q.post_event("(:key :key \"a\" :code \"KeyA\")");
    assert_eq!(q_ids(&mut seen, &settle(&mut q)), "((:SET R9 :TEXT \"T\"))");
    // Still T, so nothing changed and nothing is sent; with the old record
    // kept, this redisplay sent "NIL".
    q.post_event("(:key :key \"a\" :code \"KeyA\")");
    assert_eq!(q_ids(&mut seen, &settle(&mut q)), "");
}

#[test]
fn the_environment_shows_its_surface_and_redraws_what_changed() {
    let mut seen = Vec::new();
    let (mut q, first) = counter();
    assert_eq!(
        q_ids(&mut seen, &first),
        "((:RESET (:TILE R1 (:KEYS (\"F6\" \"Shift+F6\" \"F8\" \"Shift+F8\" \"F1\")) (:FRAME R2 NIL (:TEXT R3 (:TITLE T) \"Counter\") (:BUTTON R4 (:LABEL \"Zoom\" :ENABLED NIL :WHY \"Zoom Tile does not apply now: (OR (EQ QUOKKA::%ZOOMED QUOKKA::V) (CONSP *SURFACE*)) is false.\")) (:BUTTON R5 (:LABEL \"Split\" :ENABLED T)) (:BUTTON R6 (:LABEL \"Close\" :ENABLED NIL :WHY \"Close Tile does not apply now: the last tile stays.\"))) (:VIEWER R7 NIL (:TEXT R8 NIL \"count 0\"))) :PROTOCOL 3) (:FOCUS R1) (:UNCOMMITTED 0))"
    );
    assert!(q.busy(), "waiting for the person");
    q.post_event("(:key :key \"ArrowUp\" :code \"ArrowUp\")");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R8 :TEXT \"count 1\"))"
    );
    q.post_event("(:key :key \"ArrowUp\" :code \"ArrowUp\")");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R8 :TEXT \"count 2\") (:APPEND R7 (:TEXT R9 (:INK :ACCENT) \"\nbig\")))"
    );
    // A key nobody wants changes nothing, and nothing is sent.
    q.post_event("(:key :key \"q\" :code \"KeyQ\")");
    assert_eq!(settle(&mut q), "");
}

/// An error in a viewer is shown in it, and the loop goes on.
#[test]
fn an_error_in_a_viewer_does_not_end_the_loop() {
    let (mut q, _) = counter();
    q.post_event("(:key :key \"x\" :code \"KeyX\")");
    let messages = settle(&mut q);
    assert!(messages.contains("no x here"), "{messages}");
    assert!(messages.contains(":ERROR"), "{messages}");
    q.post_event("(:key :key \"ArrowUp\" :code \"ArrowUp\")");
    assert!(settle(&mut q).contains("count 1"));
    assert!(q.busy());
}

/// A viewer whose `display-viewer` signals stops no other from being drawn,
/// and the error is shown in it, not in the viewer with the focus (#232).
/// A command that signals is told in its own viewer once, and the next
/// drawing takes the line away.
#[test]
fn one_failing_viewer_stops_no_other() {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :failing (:use :common-lisp :quokka-ui)) (in-package :failing) \
         (defclass bad (viewer) ()) \
         (defmethod display-viewer ((v bad) stream) (error \"bad draws nothing\")) \
         (defclass good (viewer) ((n :initform 0 :accessor n))) \
         (defmethod display-viewer ((v good) stream) (format stream \"good ~D\" (n v))) \
         (defmethod viewer-input ((v good) (event key-press)) \
           (cond ((equal (event-key event) \"ArrowUp\") (incf (n v)) t) \
                 ((equal (event-key event) \"x\") (error \"no x here\")) \
                 (t nil))) \
         (defvar *good* (make-instance 'good :title \"Good\")) \
         (setf *surface* (list :split :horizontal (list 1 (make-instance 'bad :title \"Bad\")) \
                               (list 1 *good*))) \
         (setq quokka::%focused-viewer *good*)",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    assert_eq!(first.matches("bad draws nothing").count(), 1, "{first}");
    assert!(first.contains("\"good 0\""), "{first}");
    let mut after = String::new();
    for _ in 0..3 {
        q.post_event("(:key :key \"ArrowUp\" :code \"ArrowUp\")");
        after.push_str(&settle(&mut q));
    }
    assert!(
        after.contains("\"good 3\""),
        "Good is drawn after Bad fails: {after}"
    );
    assert!(
        !after.contains("bad draws nothing"),
        "Bad says it once: {after}"
    );
    q.post_event("(:key :key \"x\" :code \"KeyX\")");
    let failed = settle(&mut q);
    assert_eq!(failed.matches("no x here").count(), 1, "{failed}");
    q.post_event("(:key :key \"ArrowUp\" :code \"ArrowUp\")");
    let next = settle(&mut q);
    assert!(next.contains("\"good 4\""), "{next}");
    assert!(next.contains("(:REMOVE "), "the line is taken away: {next}");
    assert!(!next.contains("no x here"), "{next}");
}

/// A viewer drawn every frame whose tick signals is told once and not
/// ticked again until an event draws it (#232): an error every frame added
/// a line every frame.
#[test]
fn a_failing_tick_is_told_once_and_stops() {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :failing (:use :common-lisp :quokka-ui)) (in-package :failing) \
         (defclass ticker (viewer) ((n :initform 0 :accessor n))) \
         (defmethod viewer-tick ((v ticker) seconds) \
           (when (>= (incf (n v)) 3) (error \"tick fails\"))) \
         (defmethod display-viewer ((v ticker) stream) (format stream \"ticks ~D\" (n v))) \
         (setf *surface* (make-instance 'ticker :title \"Ticker\" :display-time :every-frame))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    settle(&mut q);
    let mut frames = String::new();
    for _ in 0..50 {
        q.post_event("(:frame :seconds 0.0167)");
        frames.push_str(&settle(&mut q));
    }
    assert_eq!(frames.matches("tick fails").count(), 1, "{frames}");
    assert!(frames.contains("\"ticks 3\""), "{frames}");
    assert!(
        !frames.contains("\"ticks 4\""),
        "no tick after the error: {frames}"
    );
    // An event draws it again, and it is ticked again.
    q.post_event("(:key :key \"a\" :code \"KeyA\")");
    settle(&mut q);
    q.post_event("(:frame :seconds 0.0167)");
    let again = settle(&mut q);
    assert!(again.contains("\"ticks 4\""), "{again}");
}

/// What the page sends is read as data and never evaluated; what cannot be
/// read is ignored.
#[test]
fn a_malformed_event_is_ignored() {
    let (mut q, _) = counter();
    for bad in [
        "(:key",
        "#.(error \"no\")",
        "42",
        "",
        "(:key :target 99999999)",
    ] {
        q.post_event(bad);
        settle(&mut q);
        assert!(q.busy(), "still running after {bad:?}");
    }
    q.post_event("(:key :key \"ArrowUp\")");
    assert!(settle(&mut q).contains("count 1"));
}

/// A program that fails before it ever waits is not started again for ever
/// (the review of #137): three times, and it is stopped; `run` returns.
#[test]
fn a_program_that_keeps_failing_is_stopped() {
    let mut q = world();
    pump(
        &mut q,
        "(defun broken-start (x) (quokka::%display \"up\") (car 5))",
        100_000,
    );
    q.start("BROKEN-START").unwrap();
    for _ in 0..20 {
        q.run(1_000_000);
    }
    assert!(!q.busy());
    assert!(q.take_output().contains("stopped"));
    assert_eq!(
        q.start("NO-SUCH-FUNCTION-AT-ALL").unwrap_err(),
        "the function NO-SUCH-FUNCTION-AT-ALL is undefined"
    );
    // The world it leaves saves an image that loads (#225): the page's
    // checkpoint loads each snapshot back, and refused this one.
    let mut again = Quokka::new(&q.save()).expect("the stopped world's image loads");
    assert_eq!(pump(&mut again, "(+ 40 2)", 10_000).0, "42\n");
}

/// The next event goes to the main process, whose command loop it is for,
/// even when another process waits for one too.
#[test]
fn events_go_to_the_main_process_first() {
    let mut q = world();
    pump(
        &mut q,
        "(defun two-waiters (x) \
           (quokka-thread:make-thread (lambda () (quokka::%display (format nil \"thread got ~A\" (quokka::%await-event))))) \
           (do () (nil) (quokka::%display (format nil \"main got ~A\" (quokka::%await-event)))))",
        100_000,
    );
    q.start("TWO-WAITERS").unwrap();
    settle(&mut q);
    q.post_event("one");
    assert_eq!(settle(&mut q), "main got one");
}

// ---- the listener (#141) -------------------------------------------------

/// The record the last `(:FOCUS n)` in MESSAGES names: the editor the
/// caret is in.
fn focused(messages: &str) -> u64 {
    let at = messages.rfind("(:FOCUS ").expect("something has the focus");
    messages[at + 8..]
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect::<String>()
        .parse()
        .unwrap()
}

/// Escape TEXT as a string the world's reader reads.
fn lisp_string(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\""))
}

/// Type TEXT into editor ID as the page reports it, press KEY, and return
/// what the world sent back.
fn type_in(q: &mut Quokka, id: u64, text: &str, key: &str) -> String {
    let n = text.chars().count();
    q.post_event(&format!(
        "(:edit :target {id} :text {} :start {n} :end {n})",
        lisp_string(text)
    ));
    let modifiers = if key == "Meta+Enter" { "(:meta)" } else { "()" };
    q.post_event(&format!(
        "(:key :target {id} :key \"Enter\" :code \"Enter\" :modifiers {modifiers} :start {n} :end {n})"
    ));
    settle(q)
}

/// The environment as the page starts it: one listener.
fn listener() -> (Quokka, String) {
    let mut q = world();
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    (q, first)
}

#[test]
fn the_listener_shows_a_prompt_and_an_editor() {
    let (_, first) = listener();
    assert!(first.starts_with("((:THEME (:NAME \"Quokka\""), "{first}");
    let first = without_theme(&first);
    assert!(
        first.starts_with("((:RESET (:SPLIT :VERTICAL (0 (:TILE "),
        "the strip of desktops, the tiles, and the command line under them: {first}"
    );
    assert!(first.contains("(:TITLE T) \"Listener\")"), "{first}");
    assert!(first.contains("\"CL-USER> \""), "{first}");
    assert!(first.contains("(:EDITOR "), "{first}");
    assert!(
        first.contains(":KEYS (\"Enter\" \"Meta+Enter\" \"Control+Enter\" (\"ArrowUp\""),
        "{first}"
    );
    focused(&first);
}

/// **The gate, in the world's half**: a form typed into the listener and
/// entered is evaluated; its value is shown under it, and a new prompt
/// waits below.
#[test]
fn a_form_entered_in_the_listener_is_evaluated() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let after = type_in(&mut q, editor, "(+ 1 2)", "Enter");
    assert!(after.contains("NIL \"3\")"), "{after}");
    assert!(after.contains("\"CL-USER> \""), "a new prompt: {after}");
    assert_ne!(focused(&after), editor, "the caret moved to the new entry");
    // Output goes in a block of its own, set apart with a bar.
    let printed = type_in(
        &mut q,
        focused(&after),
        "(progn (format t \"hi~%\") :done)",
        "Enter",
    );
    assert!(printed.contains(":BAR T"), "{printed}");
    assert!(printed.contains("\"hi\n\""), "{printed}");
    assert!(printed.contains("NIL \":DONE\")"), "{printed}");
}

/// After its first report of an editor's text the page says what changed
/// since the last one (#309): the characters FROM to TO are now INSERTED.
#[test]
fn an_edit_may_say_only_what_changed() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    // The last character is one character here and two units in the page.
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(length \\\"a😀\\\")\" :start 12 :end 12 :number 1)"
    ));
    q.post_event(&format!(
        "(:edit :target {editor} :change (1 2 11 11 \"bc\") :start 13 :end 13)"
    ));
    q.post_event(&format!(
        "(:edit :target {editor} :change (2 3 9 10 \"\") :start 9 :end 9)"
    ));
    assert_eq!(q.events.len(), 3, "the two changes do not touch");
    let after = settle(&mut q);
    assert!(!after.contains(":REPORT"), "{after}");
    let after = press(&mut q, editor, "Enter", "Enter", "", 14);
    assert!(after.contains("NIL \"3\")"), "{after}");
}

/// The world changes a text by a Tab or an Enter while the person types on,
/// and the page's next report is a change to what it reported last, which is
/// not what the world has by then (#309).
#[test]
fn a_change_is_to_the_text_last_reported() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(list 1\" :start 7 :end 7 :number 1)"
    ));
    let after = press(&mut q, editor, "Enter", "Enter", "", 7);
    assert!(after.contains(":EDIT (7 7 \"\n      \" \"\")"), "{after}");
    // Typed before the page heard of the new line, and then the text with it.
    q.post_event(&format!(
        "(:edit :target {editor} :change (1 2 7 7 \"0\") :start 8 :end 8)"
    ));
    q.post_event(&format!(
        "(:edit :target {editor} :change (2 3 7 7 \"\n      \") :start 15 :end 15)"
    ));
    q.post_event(&format!(
        "(:edit :target {editor} :change (3 4 15 15 \")\") :start 16 :end 16)"
    ));
    let after = settle(&mut q);
    assert!(!after.contains(":REPORT"), "{after}");
    let after = press(&mut q, editor, "Enter", "Enter", "", 16);
    assert!(after.contains("NIL \"(1 0)\")"), "{after}");
}

/// A change the world cannot place, since a report before it was lost, is
/// not guessed at: the page is asked for the whole text (#309).
#[test]
fn a_change_after_a_lost_report_asks_for_the_whole_text() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let change = |number: u32, from: u32| {
        let since = number - 1;
        format!(
            "(:edit :target {editor} :change ({since} {number} {from} {from} \"2\") \
             :start 1 :end 1)"
        )
    };
    let asked = format!("(:REPORT {editor})");
    // Nothing was reported yet.
    q.post_event(&change(1, 0));
    assert!(settle(&mut q).contains(&asked));
    // Number 2 is missing.
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(+ 1)\" :start 4 :end 4 :number 1)"
    ));
    q.post_event(&change(3, 4));
    assert!(settle(&mut q).contains(&asked));
    // The one after it has nothing to be a change to either.
    q.post_event(&change(4, 4));
    assert!(settle(&mut q).contains(&asked));
    // A place the text does not have.
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(+ 1)\" :start 4 :end 4 :number 5)"
    ));
    q.post_event(&change(6, 99));
    assert!(settle(&mut q).contains(&asked));
    // The whole text puts it right, and changes go on from there.
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(+ 1 )\" :start 5 :end 5 :number 7)"
    ));
    q.post_event(&change(8, 5));
    assert!(!settle(&mut q).contains(":REPORT"));
    let after = press(&mut q, editor, "Enter", "Enter", "", 7);
    assert!(after.contains("NIL \"3\")"), "{after}");
}

/// A viewer is never given a change without its text: one to an editor that
/// is gone goes nowhere, where a whole text goes to the viewer with the
/// focus, as any event for a record that is gone does (#309).
#[test]
fn a_change_to_an_editor_that_is_gone_reaches_no_viewer() {
    let mut q = world();
    let (made, _) = pump(
        &mut q,
        "(in-package :quokka-ui) \
           (define-viewer reading () ()) \
           (defmethod viewer-input ((v reading) (event edit)) (length (event-text event))) \
           (setq quokka::%focused-viewer (make-instance 'reading)) :made",
        100_000,
    );
    assert!(made.contains(":MADE"), "{made}");
    let (whole, _) = pump(
        &mut q,
        "(quokka::%dispatch-event (quokka::%parse-event \
           \"(:edit :target 999999 :text \\\"abc\\\" :start 1 :end 1)\"))",
        100_000,
    );
    assert!(whole.contains('3'), "{whole}");
    let (change, _) = pump(
        &mut q,
        "(quokka::%dispatch-event (quokka::%parse-event \
           \"(:edit :target 999999 :change (1 2 0 0 \\\"abc\\\") :start 1 :end 1)\"))",
        100_000,
    );
    assert!(change.contains("NIL"), "{change}");
}

/// A screen sent afresh starts every editor anew, so a change to a report
/// from before it has nothing to be a change to (#309).
#[test]
fn a_reset_forgets_what_the_page_reported() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(+ 1)\" :start 4 :end 4 :number 1)"
    ));
    settle(&mut q);
    q.post_event("(:resend)");
    assert!(settle(&mut q).contains("(:RESET "));
    q.post_event(&format!(
        "(:edit :target {editor} :change (1 2 4 4 \"2\") :start 5 :end 5)"
    ));
    assert!(settle(&mut q).contains(&format!("(:REPORT {editor})")));
}

/// Enter in a form that is not finished makes a new line instead,
/// indented: a call's arguments line up under the first, a body goes two
/// columns in (#322).
#[test]
fn enter_in_an_unfinished_form_makes_a_new_line() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let after = type_in(&mut q, editor, "(+ 1", "Enter");
    // A change to a range, so that typing the page took since stays (step H).
    assert!(after.contains(":EDIT (4 4 \"\n   \" \"\")"), "{after}");
    // The spaces before the caret go, so the line does not end in them.
    let after = type_in(&mut q, editor, "(defun f (x)  ", "Enter");
    assert!(after.contains(":EDIT (12 14 \"\n  \" \"  \")"), "{after}");
    // Spaces after the caret go too; the range starts a character early, so
    // that the page puts the caret inside it and so after the new line.
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(+ 1 2\" :start 4 :end 4)"
    ));
    settle(&mut q);
    let after = press(&mut q, editor, "Enter", "Enter", "", 4);
    assert!(after.contains(":EDIT (3 5 \"1\n   \" \"1 \")"), "{after}");
}

/// An earlier form, edited and run with Cmd-Enter, runs as a new entry
/// below; the old results are struck through and both entries say so.
#[test]
fn an_edited_form_runs_again_below() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let after = type_in(&mut q, editor, "(* 2 3)", "Enter");
    assert!(after.contains("NIL \"6\")"), "{after}");
    let again = type_in(&mut q, editor, "(* 2 4)", "Meta+Enter");
    assert!(again.contains(":STRIKE T"), "{again}");
    assert!(again.contains("edited · ran again below"), "{again}");
    assert!(again.contains("from 1 form up"), "{again}");
    assert!(again.contains("NIL \"8\")"), "{again}");
    assert!(
        again.contains("(:INSERT "),
        "the new entry goes above the input: {again}"
    );
}

/// A form that reads gets an editor for the line, in its own entry, and
/// the line typed there is what it reads.
#[test]
fn a_form_that_reads_waits_for_a_line() {
    let (mut q, first) = listener();
    let asking = type_in(
        &mut q,
        focused(&first),
        "(list (read-line) :after)",
        "Enter",
    );
    assert!(q.busy());
    let line_editor = focused(&asking);
    let after = type_in(&mut q, line_editor, "hello there", "Enter");
    assert!(after.contains("(\\\"hello there\\\" :AFTER)"), "{after}");
}

/// Q as the page reopens it: its snapshot, with the journals written since
/// replayed, and the environment started again.
fn reload_snapshot(q: &mut Quokka) -> (Quokka, String) {
    let image = q.save();
    let mut again = Quokka::new(&image).expect("the snapshot loads");
    for kind in ["definitions", "data", "listener"] {
        again.set_journal(kind, &q.take_journal(kind));
    }
    again.start("%RUN-ENVIRONMENT").expect("starts");
    let shown = settle(&mut again);
    (again, shown)
}

/// A world saved while a listener form waits for a line opens with the
/// form still waiting at its line, and the line typed there is what it
/// reads (#224). The page checkpoints a world that has been idle a moment,
/// which a world waiting for a line is; the form's thread is in the
/// snapshot, and the environment, starting again, ended it and opened a
/// new prompt under a line no key reached.
#[test]
fn a_form_reading_a_line_survives_a_reload() {
    let (mut q, first) = listener();
    let shown = type_in(&mut q, focused(&first), "(defvar *n* 0)", "Enter");
    let asking = type_in(
        &mut q,
        focused(&shown),
        "(list (read-line) (incf *n*))",
        "Enter",
    );
    assert!(q.busy());
    let line_editor = focused(&asking);
    let (mut again, back) = reload_snapshot(&mut q);
    assert_eq!(
        focused(&back),
        line_editor,
        "the line being read has the focus: {back}"
    );
    let after = type_in(&mut again, line_editor, "hello", "Enter");
    assert!(after.contains("(\\\"hello\\\" 1)"), "{after}");
    let next = type_in(&mut again, focused(&after), "*n*", "Enter");
    assert!(next.contains("NIL \"1\")"), "{next}");
}

/// So does a form waiting in the debugger, which reads through the
/// listener too (#224).
#[test]
fn a_form_in_the_debugger_survives_a_reload() {
    let (mut q, first) = listener();
    let debugging = type_in(&mut q, focused(&first), "(car 5)", "Enter");
    assert!(debugging.contains("\"0] \""), "{debugging}");
    let (mut again, back) = reload_snapshot(&mut q);
    assert_eq!(
        focused(&back),
        focused(&debugging),
        "the debugger's line has the focus: {back}"
    );
    let returned = type_in(&mut again, focused(&back), "0", "Enter");
    assert!(
        returned.contains("\"CL-USER> \""),
        "a new prompt: {returned}"
    );
    let next = type_in(&mut again, focused(&returned), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// An error opens the debugger in the listener; a restart chosen by number
/// at its prompt returns to the listener.
#[test]
fn an_error_opens_the_debugger_in_the_listener() {
    let (mut q, first) = listener();
    let debugging = type_in(&mut q, focused(&first), "(car 5)", "Enter");
    assert!(debugging.contains("debugger invoked"), "{debugging}");
    assert!(debugging.contains("\"0] \""), "{debugging}");
    let back = type_in(&mut q, focused(&debugging), "0", "Enter");
    assert!(back.contains("\"CL-USER> \""), "a new prompt: {back}");
    let next = type_in(&mut q, focused(&back), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

// ---- the debugger's tile (#331) ----------------------------------------------

/// A press of the left button on the record TARGET.
fn left_press(q: &mut Quokka, target: u64) -> String {
    q.post_event(&format!(
        "(:pointer :target {target} :action :down :x 1 :y 1 :button 0)"
    ));
    settle(q)
}

/// The enabled button LABEL, made in MESSAGES.
fn enabled_button(messages: &str, label: &str) -> u64 {
    node_id(
        messages,
        "BUTTON",
        &format!(" (:LABEL \"{label}\" :ENABLED T"),
    )
    .unwrap_or_else(|| panic!("an enabled button {label}: {messages}"))
}

/// A listener whose last form waits in the debugger, `(caller 5)` having
/// called `broken`, and the debugger's tile open: the world, what the
/// failure showed and what opening the tile showed.
fn debugging() -> (Quokka, String, String) {
    let (mut q, first) = listener();
    let failed = type_forms(
        &mut q,
        &first,
        &[
            "(defun broken (x) (error \"broken ~a\" x))",
            "(defun caller (y) (list :got (broken (* y 2))))",
            "(list :form (caller 5))",
        ],
    );
    assert!(failed.contains("debugger invoked"), "{failed}");
    let debug = enabled_button(&failed, "Debug");
    let tile = click(&mut q, debug);
    (q, failed, tile)
}

/// Phase 3's gate with the mouse: an error in the listener, *Debug*, *Edit*
/// on the failing call, the function mended in the editor and installed
/// while the form waits, *Retry*, and the form finishes with the mended
/// function's answer. The tile closes with the form. All of it went in at
/// the debugger's prompt, so a reload does it again and the world is the
/// same (#219).
#[test]
fn the_debugger_tile_mends_and_retries() {
    let (mut q, failed, tile) = debugging();
    assert!(
        !failed.contains("\"Debugger"),
        "an error does not open a tile by itself: {failed}"
    );
    assert!(tile.contains("\"Debugger · simple-error\""), "{tile}");
    assert!(tile.contains("\"broken 10\""), "{tile}");
    assert!(tile.contains("0: (BROKEN 10)"), "{tile}");
    assert!(tile.contains("1: (CALLER 5)"), "{tile}");
    assert!(tile.contains("X = "), "the frame's variables: {tile}");
    enabled_button(&tile, "0: Return to the listener.");
    let edit_button = enabled_button(&tile, "Edit");
    let opened = click(&mut q, edit_button);
    assert!(opened.contains("\"Edit · BROKEN\""), "{opened}");
    let editor = focused(&opened);
    let text = "(defun broken (x) ; mended\n  (+ x 1))";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(
        installed.contains("\"installed: function in COMMON-LISP-USER, version 2\""),
        "{installed}"
    );
    assert!(
        installed.contains("install \\\"COMMON-LISP-USER\\\" 2"),
        "entered at the prompt: {installed}"
    );
    assert!(
        !installed.contains("(:FOCUS ") || focused(&installed) == editor,
        "the editor keeps the focus: {installed}"
    );
    let retry = enabled_button(&tile, "Retry");
    let done = click(&mut q, retry);
    assert!(done.contains("(:FORM (:GOT 11))"), "{done}");
    assert!(
        done.contains("\"CL-USER> \""),
        "a new prompt, with the focus: {done}"
    );
    let open = ask(
        &mut q,
        &done,
        "(count-if (lambda (v) (typep v 'quokka-env:debugger-viewer)) \
                   (quokka::%layout-viewers quokka::*surface*))",
    );
    assert!(open.contains("\"0\""), "the tile closed: {open}");

    let (mut again, shown) = reopen(&mut q);
    assert!(
        !shown.contains("not run again"),
        "the form replayed as it ran: {shown}"
    );
    let mended = ask(
        &mut again,
        &shown,
        "(list (broken 1) (quokka-debug:definition-text (quokka::find-definition 'broken)))",
    );
    assert!(
        mended.contains("(2 \\\"(defun broken (x) ; mended"),
        "{mended}"
    );
}

/// A frame chosen in the tile is the one the prompt works on (#331): the
/// choice goes in with the next line, as the `frame 1` it means, and is
/// replayed with it. Choosing says nothing in the transcript by itself.
#[test]
fn a_frame_chosen_in_the_tile_is_the_prompts() {
    let (mut q, failed, tile) = debugging();
    let prompt = focused(&failed);
    let caller = presentation_before(&tile, "\"  1: (CALLER 5)\"");
    let chosen = left_press(&mut q, caller);
    assert!(chosen.contains("▸ 1: (CALLER 5)"), "{chosen}");
    assert!(chosen.contains("Y = "), "its variables: {chosen}");
    assert!(!chosen.contains("0] "), "nothing typed: {chosen}");
    let done = type_in(&mut q, prompt, "return 42", "Enter");
    assert!(done.contains("1: (CALLER 5)"), "the prompt moved: {done}");
    assert!(done.contains("(:FORM 42)"), "{done}");
    let (mut again, shown) = reopen(&mut q);
    assert!(!shown.contains("not run again"), "{shown}");
    let value = ask(&mut again, &shown, "(list **)");
    assert!(value.contains("NIL"), "{value}");
}

/// A restart in the transcript is a presentation, and a click takes it: here
/// the name that was meant. The tile is not needed for that.
#[test]
fn a_restart_in_the_transcript_is_clicked() {
    let (mut q, first) = listener();
    let failed = type_forms(
        &mut q,
        &first,
        &[
            "(defun add-record (x) (list :added x))",
            "(list 1 (add-recrod 2))",
        ],
    );
    let meant = presentation_before(&failed, "\"0:             Use ADD-RECORD instead.\"");
    let done = left_press(&mut q, meant);
    assert!(done.contains("(1 (:ADDED 2))"), "{done}");
    // Once the form has ended, the restart leads nowhere, and says so.
    let after = left_press(&mut q, meant);
    assert!(!after.contains("0] "), "{after}");
    let next = type_in(&mut q, focused(&done), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// The tile follows the innermost debugger: one that an error opened inside
/// it, then the outer one again; and a frame retried that fails again is
/// shown in the same tile. Its buttons act on the debugger that waits.
#[test]
fn the_debugger_tile_follows_the_debugger() {
    let (mut q, failed, tile) = debugging();
    let outer = focused(&failed);
    let nested = type_in(&mut q, outer, "(car 5)", "Enter");
    assert!(nested.contains("\"Debugger · type-error\""), "{nested}");
    assert!(nested.contains("Inside 1 other debugger."), "{nested}");
    assert!(
        nested.contains("\"0: Return to debug level 0.\""),
        "{nested}"
    );
    // The first restart's button is the same record, given another label.
    let first_restart = enabled_button(&tile, "0: Return to the listener.");
    let outer_again = click(&mut q, first_restart);
    assert!(
        outer_again.contains("\"Debugger · simple-error\""),
        "{outer_again}"
    );
    enabled_button(&outer_again, "Debug");
    let retry = enabled_button(&outer_again, "Retry");
    let failed_again = click(&mut q, retry);
    assert!(
        failed_again.contains("debugger invoked"),
        "it is still broken: {failed_again}"
    );
    let left = click(&mut q, first_restart);
    let next = type_in(&mut q, focused(&left), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// What was half typed at the prompt when a button entered a line there is
/// at the next prompt, and nowhere in the form's answers.
#[test]
fn a_button_in_the_tile_keeps_what_was_half_typed() {
    let (mut q, failed, tile) = debugging();
    edit(&mut q, focused(&failed), "(broken");
    let failed_again = click(&mut q, enabled_button(&tile, "Retry"));
    assert!(
        failed_again.contains("(:TEXT \"restart-frame\"")
            || failed_again.contains(":TEXT \"restart-frame\""),
        "{failed_again}"
    );
    assert!(
        failed_again.contains("(:EDITOR ") && failed_again.contains(":TEXT \"(broken\""),
        "{failed_again}"
    );
}

/// The tile survives a snapshot, taken while the form waits, and goes on
/// from there; Stop ends the form, and the tile goes with it.
#[test]
fn the_debugger_tile_survives_a_snapshot_and_a_stop() {
    let (mut q, _, _) = debugging();
    let (mut again, back) = reload_snapshot(&mut q);
    assert!(back.contains("\"Debugger · simple-error\""), "{back}");
    let leave = enabled_button(&back, "0: Return to the listener.");
    let left = click(&mut again, leave);
    let next = type_in(&mut again, focused(&left), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");

    q.interrupt();
    let stopped = settle(&mut q);
    let next = type_in(&mut q, focused(&stopped), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
    let open = ask(
        &mut q,
        &next,
        "(list :open (count-if (lambda (v) (typep v 'quokka-env:debugger-viewer)) \
                   (quokka::%layout-viewers quokka::*surface*)))",
    );
    assert!(open.contains("(:OPEN 0)"), "{open}");
}

/// How many debugger's tiles are on the surface shown and on the others.
const TILES: &str = "(count-if (lambda (v) (typep v 'quokka-env:debugger-viewer)) \
     (append (quokka::%layout-viewers quokka::*surface*) (quokka::%other-desktops-viewers)))";

/// A choice in the tile is used up by the next line, one of the prompt's
/// own frame too (review of #331): kept, it was put in front of every later
/// line, and `up` twice went up once.
#[test]
fn a_frame_chosen_in_the_tile_is_used_up() {
    let (mut q, failed, tile) = debugging();
    let broken = presentation_before(&tile, "\"▸ 0: (BROKEN 10)\"");
    left_press(&mut q, broken);
    let up = type_in(&mut q, focused(&failed), "up", "Enter");
    assert!(up.contains("1: (CALLER 5)"), "{up}");
    assert!(up.contains("▸ 1: (CALLER 5)"), "the tile follows: {up}");
    let done = type_in(&mut q, focused(&up), "return 42", "Enter");
    assert!(done.contains("(:FORM 42)"), "from CALLER's frame: {done}");
}

/// A form failed in a second listener is mended there, whatever the
/// environment's own listener is doing (review of #331): installed in that
/// one, the repair was journalled after the form, and a reload retried the
/// frame with the function still broken.
#[test]
fn an_install_goes_to_the_listener_that_waits() {
    let (mut q, first) = listener();
    let defined = type_forms(
        &mut q,
        &first,
        &[
            "(defun broken (x) (error \"broken ~a\" x))",
            "(defvar *got* nil)",
            "(quokka-ui:open-viewer 'quokka-env:listener)",
        ],
    );
    let second = focused(&defined);
    let failed = type_in(&mut q, second, "(setq *got* (list (broken 5)))", "Enter");
    assert!(failed.contains("debugger invoked"), "{failed}");
    let debug = enabled_button(&failed, "Debug");
    let tile = click(&mut q, debug);
    let edit_button = enabled_button(&tile, "Edit");
    let opened = click(&mut q, edit_button);
    let editor = focused(&opened);
    let text = "(defun broken (x) (+ x 1))";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(
        installed.contains("install \\\"COMMON-LISP-USER\\\" 1"),
        "at the second listener's prompt: {installed}"
    );
    let done = click(&mut q, enabled_button(&tile, "Retry"));
    assert!(done.contains("(6)"), "{done}");
    let (mut again, shown) = reopen(&mut q);
    let got = ask(&mut again, &shown, "(list :got *got* (broken 1))");
    assert!(got.contains("(:GOT (6) 2)"), "{got}");
}

/// What was installed at the debugger of a form that Stop then ended is in
/// the world after a reload, though the form is not run again (review of
/// #331).
#[test]
fn an_install_outlives_a_stopped_form() {
    let (mut q, _, tile) = debugging();
    let opened = click(&mut q, enabled_button(&tile, "Edit"));
    let editor = focused(&opened);
    let text = "(defun broken (x) (+ x 1))";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(installed.contains("version 2"), "{installed}");
    q.interrupt();
    settle(&mut q);
    let (mut again, shown) = reopen(&mut q);
    assert!(shown.contains("not run again"), "{shown}");
    let got = ask(&mut again, &shown, "(list :got (broken 1))");
    assert!(got.contains("(:GOT 2)"), "{got}");
}

/// Such an install keeps its place among what was done elsewhere while the
/// form waited (review of #331): a definition made after it, in another
/// listener, is still the newer one after a reload.
#[test]
fn an_install_keeps_its_place_in_the_journal() {
    let (mut q, _, tile) = debugging();
    let opened = click(&mut q, enabled_button(&tile, "Edit"));
    let editor = focused(&opened);
    let text = "(defun broken (x) (list :second x))";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(installed.contains("version 2"), "{installed}");
    // The listener of a new desktop, while the form still waits.
    let elsewhere = click(&mut q, enabled_button(&listener().1, "+"));
    let third = type_in(
        &mut q,
        focused(&elsewhere),
        "(defun broken (x) (list :third x))",
        "Enter",
    );
    assert!(third.contains("BROKEN"), "{third}");
    q.interrupt();
    settle(&mut q);
    let (mut again, shown) = reopen(&mut q);
    let got = ask(&mut again, &shown, "(broken 1)");
    assert!(got.contains("(:THIRD 1)"), "{got}");
}

/// An editor not opened from the debugger's tile installs in the
/// environment's own listener, though a form waits in another (review of
/// #331): put into that form, it would be replayed with it, before what was
/// defined since.
#[test]
fn an_unrelated_install_stays_out_of_a_waiting_form() {
    let (mut q, first) = listener();
    let opened = type_forms(
        &mut q,
        &first,
        &[
            "(defun price () 1)",
            "(quokka-ui:open-viewer 'quokka-env:listener)",
        ],
    );
    let second = focused(&opened);
    // The other input made then is the first listener's next one.
    let own = opened
        .match_indices("(:EDITOR ")
        .filter_map(|(at, open)| {
            let digits: String = opened[at + open.len()..]
                .chars()
                .take_while(char::is_ascii_digit)
                .collect();
            digits.parse::<u64>().ok()
        })
        .find(|id| *id != second)
        .unwrap_or_else(|| panic!("the first listener's input: {opened}"));
    let failed = type_in(&mut q, second, "(car 5)", "Enter");
    assert!(failed.contains("debugger invoked"), "{failed}");
    let ran = type_in(&mut q, own, "(ed 'price)", "Enter");
    let editor = focused(&ran);
    let text = "(defun price () 2)";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(installed.contains("version 2"), "{installed}");
    assert!(
        installed.contains("from the definition editor"),
        "an entry of its own: {installed}"
    );
}

/// Once the form is over, its tile goes from a desktop out of sight too,
/// and the transcript lets its restarts go (review of #331).
#[test]
fn a_form_that_is_over_leaves_nothing_behind() {
    let (mut q, _, _) = debugging();
    // The strip was sent when the world started; every world starts alike.
    let plus = enabled_button(&listener().1, "+");
    let elsewhere = click(&mut q, plus);
    q.interrupt();
    settle(&mut q);
    let tiles = ask(&mut q, &elsewhere, &format!("(list :tiles {TILES})"));
    assert!(tiles.contains("(:TILES 0)"), "{tiles}");
    let kept = ask(
        &mut q,
        &tiles,
        "(let ((n 0)) (labels ((walk (r) (when (and (typep r 'quokka::presentation-record) \
           (typep (quokka::presentation-object r) 'restart)) (incf n)) \
           (when (typep r 'quokka::container-record) \
             (dolist (c (quokka::record-children r)) (walk c))))) \
           (walk (quokka::%listener-transcript quokka::*listener*))) (list :kept n))",
    );
    assert!(kept.contains("(:KEPT 0)"), "{kept}");
}

/// A restart that asks for a value has it typed in the listener, which
/// gets the focus, and the tile says what the form waits for; and what was
/// half typed when a button ended the form is at the next prompt (review of
/// #331).
#[test]
fn a_restart_that_wants_a_value_asks_in_the_listener() {
    let (mut q, first) = listener();
    let failed = type_forms(&mut q, &first, &["(list :got qzxw)"]);
    let tile = click(&mut q, enabled_button(&failed, "Debug"));
    let asked = click(&mut q, enabled_button(&tile, "1: Use specified value."));
    assert!(
        asked.contains("The form asks for a line in the listener."),
        "{asked}"
    );
    let done = type_in(&mut q, focused(&asked), "42", "Enter");
    assert!(done.contains("(:GOT 42)"), "{done}");

    let failed = type_in(&mut q, focused(&done), "(car 5)", "Enter");
    let tile = click(&mut q, enabled_button(&failed, "Debug"));
    edit(&mut q, focused(&failed), "(half typed");
    let left = click(&mut q, enabled_button(&tile, "0: Return to the listener."));
    assert!(left.contains("(half typed"), "{left}");
}

/// A form that fails while it draws is told in the transcript, and its
/// restarts are not put into the picture (review of #331).
#[test]
fn an_error_in_a_drawing_is_told_outside_it() {
    let (mut q, first) = listener();
    let failed = type_forms(
        &mut q,
        &first,
        &["(quokka-ui:with-drawing (t :width 10 :height 10) (car 5))"],
    );
    let leave = presentation_before(&failed, "\"0: [ABORT] Return to the listener.\"");
    let left = left_press(&mut q, leave);
    let next = type_in(&mut q, focused(&left), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// A form at the listener runs in a process of its own (#148), so the
/// command loop goes on while it waits: a form that posts something to the
/// command loop (#149) and waits for its answer gets it. When forms ran
/// inside the command loop, the post could not run until the form had
/// ended, and the form waited for ever.
#[test]
fn the_command_loop_turns_while_a_form_runs() {
    let (mut q, first) = listener();
    let after = type_in(
        &mut q,
        focused(&first),
        "(let ((c (quokka-thread:make-channel :capacity 1))) (quokka-ui:post-to-command-loop (lambda () (quokka-thread:send c (quokka-thread:thread-name (quokka-thread:current-thread))))) (list (quokka-thread:receive c) (quokka-thread:thread-name (quokka-thread:current-thread))))",
        "Enter",
    );
    assert!(
        after.contains(r#"(\"main thread\" \"listener form 1\")"#),
        "{after}"
    );
}

/// The prompt is drawn by a generic function a person can change, and its
/// records remember that it drew them (docs/display.md, decision 7).
#[test]
fn the_prompt_is_drawn_by_listener_prompt() {
    let (mut q, first) = listener();
    let after = type_in(
        &mut q,
        focused(&first),
        "(defmethod quokka-env:listener-prompt ((l quokka-env:listener) s) (format s \"quokka ~D › \" (quokka-env:listener-count l)))",
        "Enter",
    );
    assert!(after.contains("\"quokka 2 › \""), "{after}");
    let who = type_in(
        &mut q,
        focused(&after),
        "(quokka::%function-name (quokka-ui:record-drawn-by (first (quokka-ui:record-children (quokka::listener-entry-prompt (first (quokka::%listener-entries quokka-env:*listener*)))))))",
        "Enter",
    );
    assert!(
        who.contains("(:METHOD QUOKKA-ENV:LISTENER-PROMPT (QUOKKA-ENV:LISTENER T))"),
        "{who}"
    );
}

// ---- tables (#301) ----------------------------------------------------------

/// A world whose surface is a viewer showing a table of two phone numbers.
/// A key changes the second number; `s` makes it write text outside a cell.
fn phones() -> (Quokka, String) {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :tabling (:use :common-lisp :quokka-ui)) (in-package :tabling) \
         (defvar *phones* (list (cons \"Ada\" \"020\") (cons \"John\" \"650\"))) \
         (defclass phones (viewer) ((stray :initform nil :accessor stray))) \
         (defmethod display-viewer ((v phones) stream) \
           (formatting-table (stream :x-spacing 12) \
             (when (stray v) (write-string \"stray\" stream)) \
             (dolist (entry *phones*) \
               (formatting-row (stream) \
                 (formatting-cell (stream) (princ (car entry) stream)) \
                 (formatting-cell (stream :align-x :right) (princ (cdr entry) stream)))))) \
         (defmethod viewer-input ((v phones) (event key-press)) \
           (if (equal (event-key event) \"s\") \
               (setf (stray v) t) \
               (setf (cdr (second *phones*)) \"651\")) \
           t) \
         (setf *surface* (make-instance 'phones :title \"Phones\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    (q, first)
}

/// A table is a table record of row records of cell records, sent as
/// nodes the page lays out (#301, option a); a redisplay that changes one
/// cell sends that cell's text alone; and text written in a table outside
/// any cell is an error, shown in the viewer.
#[test]
fn a_table_is_rows_of_cells_and_redisplays_by_cell() {
    let mut seen = Vec::new();
    let (mut q, first) = phones();
    let first = q_ids(&mut seen, &first);
    assert!(
        first.contains(
            "(:VIEWER R7 NIL (:TABLE R8 (:X-SPACING 12) \
             (:ROW R9 NIL (:CELL R10 NIL (:TEXT R11 NIL \"Ada\")) \
             (:CELL R12 (:ALIGN-X :RIGHT) (:TEXT R13 NIL \"020\"))) \
             (:ROW R14 NIL (:CELL R15 NIL (:TEXT R16 NIL \"John\")) \
             (:CELL R17 (:ALIGN-X :RIGHT) (:TEXT R18 NIL \"650\")))))"
        ),
        "{first}"
    );
    q.post_event("(:key :key \"c\" :code \"KeyC\")");
    assert_eq!(
        q_ids(&mut seen, &settle(&mut q)),
        "((:SET R18 :TEXT \"651\"))"
    );
    q.post_event("(:key :key \"s\" :code \"KeyS\")");
    let stray = settle(&mut q);
    assert!(
        stray.contains("Output inside formatting-table belongs in a formatting-cell."),
        "{stray}"
    );
    assert!(q.busy(), "the loop goes on");
}

/// A table written at the listener is built in the form's thread and put on
/// the page by the command loop, as a drawing is (#149); a presentation in
/// a cell is in that cell.
#[test]
fn a_table_in_the_listener_is_sent_whole() {
    let (mut q, first) = listener();
    let after = type_in(
        &mut q,
        focused(&first),
        "(progn (quokka-ui:formatting-table (t) \
                  (quokka-ui:formatting-row (t) \
                    (quokka-ui:formatting-cell (t) (quokka-ui:present 42)) \
                    (quokka-ui:formatting-cell (t :align-y :top :min-width 1/2) \
                      (princ \"answer\")))) \
                :tabled)",
        "Enter",
    );
    assert!(after.contains("(:TABLE "), "{after}");
    assert!(after.contains("(:CELL "), "{after}");
    assert!(
        after.contains("(:PRESENTATION ") && after.contains("\"42\""),
        "{after}"
    );
    assert!(
        after.contains("(:ALIGN-Y :TOP :MIN-WIDTH 0.5)"),
        "a ratio arrives as a double: {after}"
    );
    assert!(after.contains("\":TABLED\""), "{after}");
}

/// On a stream that keeps no records a table is text, each column as wide
/// as its widest cell; a row outside a table, and an option CLIM has that
/// is not built, are errors that say so.
#[test]
fn a_table_on_a_plain_stream_is_padded_text() {
    let mut q = world();
    let (out, _) = pump(
        &mut q,
        "(in-package :quokka-ui) \
         (with-output-to-string (s) \
           (formatting-table (s) \
             (formatting-row (s) \
               (formatting-cell (s) (princ \"Ada\" s)) \
               (formatting-cell (s :align-x :right) (princ 20 s))) \
             (formatting-row (s) \
               (formatting-cell (s) (princ \"John\" s)) \
               (formatting-cell (s :align-x :right) (princ 650 s)))))",
        1_000_000,
    );
    assert!(out.contains("\"Ada   20\nJohn 650\n\""), "{out}");
    let (out, _) = pump(
        &mut q,
        "(handler-case (formatting-row (t) 1) (error (e) (princ-to-string e)))",
        1_000_000,
    );
    assert!(
        out.contains("formatting-row is used inside formatting-table."),
        "{out}"
    );
    let (out, _) = pump(
        &mut q,
        "(handler-case (formatting-table (t :multiple-columns 2) 1) \
           (error (e) (princ-to-string e)))",
        1_000_000,
    );
    assert!(
        out.contains("formatting-table's :MULTIPLE-COLUMNS is not supported."),
        "{out}"
    );
}

// ---- fields (#302) ----------------------------------------------------------

/// The number of the first editor record in MESSAGES (the theme's ink
/// `(:EDITOR "#f6eedf" ...)` is not one).
fn first_editor(messages: &str) -> u64 {
    messages
        .match_indices("(:EDITOR ")
        .map(|(at, _)| {
            messages[at + 9..]
                .chars()
                .take_while(|c| c.is_ascii_digit())
                .collect::<String>()
        })
        .find(|digits| !digits.is_empty())
        .unwrap_or_else(|| panic!("no editor in {messages}"))
        .parse()
        .unwrap()
}

/// A world whose surface is a form of one field, a phone number, with a
/// line under it saying what the place holds, a Save that applies only
/// while the field accepts what it shows, and a key (`r`) that resets the
/// place from elsewhere.
fn phone_form() -> (Quokka, String) {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :filling (:use :common-lisp :quokka-ui)) (in-package :filling) \
         (define-presentation-type phone-number () :inherit-from 'string) \
         (define-presentation-method parse-input ((type phone-number) text) \
           (if (every (lambda (c) (or (digit-char-p c) (find c \" +-()\"))) text) \
               text \
               (error 'input-not-of-required-type :string text :type type \
                      :format-control \"A phone number is digits, spaces and + - ( ).\"))) \
         (defclass phone-form (viewer) ((phone :initform \"020\" :accessor phone))) \
         (defmethod display-viewer ((v phone-form) stream) \
           (text-field stream (phone v) :label \"Phone\" :type 'phone-number \
                       :placeholder \"a number\") \
           (format stream \"~&holds ~A\" (phone v))) \
         (define-command (save-phone :applies-to phone-form :label \"Save\" :bar t \
                                     :when (viewer-fields-valid-p v)) \
             (v) \
           t) \
         (defmethod viewer-input ((v phone-form) (event key-press)) \
           (when (equal (event-key event) \"r\") (setf (phone v) \"999\") t)) \
         (setf *surface* (make-instance 'phone-form :title \"Phone\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    (q, first)
}

/// A field shows its place, one line high, with its label and hint; text
/// that parses is written to the place; text that does not is kept, with
/// the complaint under it, and the place left alone; Save, whose `:when`
/// asks `viewer-fields-valid-p`, does not apply and says why; and a place
/// changed from elsewhere shows its new value.
#[test]
fn a_field_writes_its_place_and_keeps_what_does_not_parse() {
    let (mut q, first) = phone_form();
    assert!(
        first.contains(":TEXT \"020\" :START 3 :END 3 :PLACEHOLDER \"a number\" :SINGLE-LINE T :LABEL \"Phone\")"),
        "{first}"
    );
    assert!(first.contains("\"Phone \""), "the label: {first}");
    assert!(first.contains("\"holds 020\""), "{first}");
    let field = first_editor(&first);
    assert_eq!(
        focused(&first),
        field,
        "the first field has the focus: {first}"
    );

    let typed = edit(&mut q, field, "020 7946");
    assert!(typed.contains("\"holds 020 7946\""), "written: {typed}");
    assert!(!typed.contains(":INVALID"), "{typed}");

    let wrong = edit(&mut q, field, "020 79x");
    assert!(
        wrong.contains("A phone number is digits, spaces and + - ( )."),
        "{wrong}"
    );
    assert!(wrong.contains(":INVALID T"), "{wrong}");
    assert!(!wrong.contains("holds 020 79x"), "not written: {wrong}");
    assert!(
        wrong.contains(":WHY \"Save Phone does not apply now: Phone: A phone number is digits, spaces and + - ( ).\""),
        "Save says why: {wrong}"
    );

    // A redisplay keeps what was typed while the place holds what it did.
    q.post_event("(:key :key \"q\" :code \"KeyQ\")");
    assert!(!settle(&mut q).contains(":TEXT \"020 7946\""));

    // Changed from elsewhere, the place wins and the complaint goes.
    q.post_event("(:key :key \"r\" :code \"KeyR\")");
    let reset = settle(&mut q);
    assert!(reset.contains("\"999\""), "{reset}");
    assert!(reset.contains("holds 999"), "{reset}");
    assert!(!reset.contains("A phone number"), "{reset}");
}

/// `parse-input` with no method of the type's: a string type answers the
/// text, another type reads it and checks it; `accepting-values` lays its
/// fields out as rows of a table, the labels in the first column.
#[test]
fn parse_input_by_default_and_a_form_of_rows() {
    let mut q = world();
    let (out, _) = pump(
        &mut q,
        "(in-package :quokka-ui) \
         (list (parse-input 'string \" a \") (parse-input 'integer \"12\") \
               (handler-case (parse-input 'integer \"twelve\") \
                 (input-not-of-required-type (c) (princ-to-string c))))",
        1_000_000,
    );
    assert!(
        out.contains("(\" a \" 12 \"\\\"twelve\\\" is not "),
        "{out}"
    );
    pump(
        &mut q,
        "(defpackage :forming (:use :common-lisp :quokka-ui)) (in-package :forming) \
         (defclass two (viewer) ((a :initform \"x\" :accessor a) (b :initform 3 :accessor b))) \
         (defmethod display-viewer ((v two) stream) \
           (accepting-values (stream) \
             (text-field stream (a v) :label \"Name\") \
             (text-field stream (b v) :label \"Count\" :type 'integer))) \
         (setf *surface* (make-instance 'two :title \"Two\"))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let first = settle(&mut q);
    assert!(first.contains("(:TABLE "), "{first}");
    assert!(first.contains("\"Name\"))"), "{first}");
    assert!(first.contains("\"Count\"))"), "{first}");
    assert!(first.contains(":TEXT \"3\""), "{first}");
}

// ---- commands of more than one argument (#303) ------------------------------

/// The number of the presentation whose text is TEXT.
fn presentation_of(messages: &str, text: &str) -> u64 {
    let tail = format!(" NIL {}))", lisp_string(text));
    let mut rest = messages;
    while let Some(at) = rest.find("(:PRESENTATION ") {
        let after = &rest[at + 15..];
        let digits: String = after.chars().take_while(|c| c.is_ascii_digit()).collect();
        let inner = &after[digits.len()..];
        // ` NIL (:TEXT n NIL "Ada"))`
        if let Some(text_at) = inner.strip_prefix(" NIL (:TEXT ") {
            let n: String = text_at.chars().take_while(|c| c.is_ascii_digit()).collect();
            if text_at[n.len()..].starts_with(&tail) {
                return digits.parse().unwrap();
            }
        }
        rest = after;
    }
    panic!("no presentation of {text} in {messages}")
}

/// A viewer of people, each drawn by a `present` method and followed by a
/// button that greets them, with commands of two arguments, one that asks
/// first, and a key written as a character; typed into the listener and
/// opened beside it.
fn people() -> (Quokka, String, String) {
    let (mut q, first) = listener();
    let program = "(defpackage :people (:use :common-lisp :quokka-ui)) (in-package :people) \
         (defclass person () ((name :initarg :name :reader name))) \
         (define-presentation-type person ()) \
         (define-presentation-method present (object (type person) stream view) \
           (write-string (name object) stream)) \
         (defvar *people* (list (make-instance 'person :name \"Ada\") \
                                (make-instance 'person :name \"Niklaus\"))) \
         (defvar *log* nil) \
         (define-viewer people-viewer () ()) \
         (defmethod viewer-title ((v people-viewer)) \"People\") \
         (defmethod display-viewer ((v people-viewer) stream) \
           (dolist (p *people*) \
             (present p 'person :stream stream) \
             (command-button stream '(greet :label \"Hi\") p) \
             (terpri stream)) \
           (format stream \"~&log ~{~A~^,~}\" (reverse *log*))) \
         (define-command (greet :applies-to people-viewer) (v (p 'person)) \
           (push (name p) *log*)) \
         (define-command (forget :applies-to people-viewer \
                                 :confirm (format nil \"Forget ~A?\" (name p))) \
             (v (p 'person)) \
           (push (format nil \"-~A\" (name p)) *log*) \
           (setf *people* (remove p *people*))) \
         (define-command (clear-log :applies-to people-viewer :keys (#\\c)) (v) \
           (setq *log* nil))";
    let after = type_in(&mut q, focused(&first), program, "Enter");
    assert!(after.contains("CLEAR-LOG"), "{after}");
    let opened = type_in(
        &mut q,
        focused(&after),
        "(open-viewer 'people-viewer)",
        "Enter",
    );
    (q, first, opened)
}

fn right_press(q: &mut Quokka, target: u64) -> String {
    q.post_event(&format!(
        "(:pointer :target {target} :action :down :x 1 :y 1 :button 2)"
    ));
    settle(q)
}

fn click(q: &mut Quokka, target: u64) -> String {
    q.post_event(&format!("(:click :target {target})"));
    settle(q)
}

/// A row's button runs a command of two arguments with its row's object;
/// `present` draws a person by the type's method; a right press on a
/// person lists the viewer's commands that take one, and runs them; the
/// command line asks for the person and a click supplies it; and a key
/// written as a character runs its command.
#[test]
fn commands_take_a_presentation_as_their_second_argument() {
    let (mut q, first, opened) = people();
    let ada = presentation_of(&opened, "Ada");
    let niklaus = presentation_of(&opened, "Niklaus");
    assert!(!opened.contains("#<PERSON"), "{opened}");
    assert!(opened.contains("log \""), "{opened}");

    let hi = node_id(&opened, "BUTTON", " (:LABEL \"Hi\" :ENABLED T").expect("Hi");
    assert!(click(&mut q, hi).contains("log Ada\""));

    let menu = right_press(&mut q, niklaus);
    assert!(menu.contains("(:MENU "), "{menu}");
    assert!(menu.contains("(:LABEL \"Forget\" :ENABLED T)"), "{menu}");
    let greet = node_id(&menu, "BUTTON", " (:LABEL \"Greet\" :ENABLED T").expect("Greet");
    assert!(click(&mut q, greet).contains("log Ada,Niklaus\""));

    let line = node_id(
        &first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor");
    let asking = type_in(&mut q, line, "greet", "Enter");
    assert!(asking.contains("Greet: click a person."), "{asking}");
    q.post_event(&format!(
        "(:pointer :target {ada} :action :down :x 1 :y 1 :button 0)"
    ));
    assert!(settle(&mut q).contains("log Ada,Niklaus,Ada\""));

    assert!(opened.contains("(:KEYS (\"c\" \"F6\""), "{opened}");
    let tile = node_id(&opened, "TILE", " (:KEYS (\"c\"").expect("the people's tile");
    q.post_event(&format!("(:key :target {tile} :key \"c\" :code \"KeyC\")"));
    assert!(settle(&mut q).contains("log \""));
}

/// A command with `:confirm` asks first, in a dialog over its tile whose
/// first button has the focus: Cancel runs nothing, the first button runs
/// the command.
#[test]
fn confirm_asks_before_a_command_runs() {
    let (mut q, _, opened) = people();
    let ada = presentation_of(&opened, "Ada");
    let menu = right_press(&mut q, ada);
    let forget = node_id(&menu, "BUTTON", " (:LABEL \"Forget\" :ENABLED T").expect("Forget");
    let asked = click(&mut q, forget);
    assert!(asked.contains("(:DIALOG "), "{asked}");
    assert!(asked.contains("\"Forget Ada?\""), "{asked}");
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Forget\" :ENABLED T").expect("yes");
    assert!(asked.contains(&format!("(:FOCUS {yes})")), "{asked}");
    let cancel = node_id(&asked, "BUTTON", " (:LABEL \"Cancel\" :ENABLED T").expect("Cancel");
    let cancelled = click(&mut q, cancel);
    assert!(cancelled.contains("(:REMOVE "), "{cancelled}");
    assert!(!cancelled.contains("-Ada"), "{cancelled}");

    let menu = right_press(&mut q, ada);
    let forget = node_id(&menu, "BUTTON", " (:LABEL \"Forget\" :ENABLED T").expect("Forget");
    let asked = click(&mut q, forget);
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Forget\" :ENABLED T").expect("yes");
    let done = click(&mut q, yes);
    assert!(done.contains("log -Ada\""), "{done}");
}

// ---- layouts with named slots (#304) -----------------------------------------

/// A layout of two slots, and a viewer of a line of text to put in them,
/// typed into the listener.
fn laid_out() -> (Quokka, String) {
    let (mut q, first) = listener();
    let program = "(defpackage :laying (:use :common-lisp :quokka-ui)) (in-package :laying) \
         (define-layout two () \
           (:side-by-side (:slot :main :weight 3) \
                          (:slot :detail :weight 2))) \
         (define-viewer note () ((text :initarg :text :reader text))) \
         (defmethod display-viewer ((v note) stream) (write-string (text v) stream))";
    let after = type_in(&mut q, focused(&first), program, "Enter");
    assert!(after.contains("DISPLAY-VIEWER"), "{after}");
    let opened = type_in(&mut q, focused(&after), "(open-layout 'two)", "Enter");
    (q, opened)
}

/// Type FORM into the listener's form with the caret and press Enter.
fn at_listener(q: &mut Quokka, messages: &str, form: &str) -> String {
    let editor = node_id(
        messages,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Meta",
    )
    .expect("the listener's input");
    type_in(q, editor, form, "Enter")
}

/// `open-layout` puts the layout beside the listener, its slots empty and
/// titled by their names, weighted as it says; `open-viewer :slot` fills a
/// slot, `viewer-in-slot` answers its viewer, another `open-viewer` into
/// it replaces that one, Close empties it again and does not apply to an
/// empty slot, and a slot that is on no layout is an error.
#[test]
fn a_layout_has_slots_that_viewers_open_into() {
    let (mut q, opened) = laid_out();
    assert!(
        opened.contains("(:SPLIT :HORIZONTAL (3 (:TILE "),
        "{opened}"
    );
    assert!(opened.contains("(2 (:TILE "), "{opened}");
    assert!(opened.contains("(:TITLE T) \"Main\")"), "{opened}");
    assert!(opened.contains("(:TITLE T) \"Detail\")"), "{opened}");
    assert_eq!(opened.matches("\"Nothing open\"").count(), 2, "{opened}");
    assert_eq!(
        opened
            .matches("(:LABEL \"Close\" :ENABLED NIL :WHY \"Close Tile does not apply now: the slot is empty.\")")
            .count(),
        2,
        "{opened}"
    );

    let filled = at_listener(
        &mut q,
        &opened,
        "(open-viewer 'note :text \"hello\" :slot :detail)",
    );
    assert!(filled.contains("\"hello\""), "{filled}");
    let asked = at_listener(&mut q, &filled, "(text (viewer-in-slot :detail))");
    assert!(asked.contains("\"\\\"hello\\\"\""), "{asked}");

    let replaced = at_listener(
        &mut q,
        &asked,
        "(open-viewer 'note :text \"again\" :slot :detail)",
    );
    assert!(replaced.contains("\"again\""), "{replaced}");
    let asked = at_listener(&mut q, &replaced, "(text (viewer-in-slot :detail))");
    assert!(asked.contains("\"\\\"again\\\"\""), "{asked}");

    let closed = at_listener(&mut q, &asked, "(close-viewer (viewer-in-slot :detail))");
    assert!(closed.contains("\"Nothing open\""), "{closed}");
    let asked = at_listener(&mut q, &closed, "(viewer-in-slot :detail)");
    assert!(asked.contains("\"NIL\""), "{asked}");

    let wrong = at_listener(
        &mut q,
        &asked,
        "(open-viewer 'note :text \"x\" :slot :nowhere)",
    );
    assert!(
        wrong.contains("There is no slot :NOWHERE on the surface."),
        "{wrong}"
    );
}

// ---- desktops (#326) --------------------------------------------------------

/// The strip above the tiles names *Desktop 1* and has a `+`; a new desktop
/// has a listener of its own and the focus; F8 and Shift-F8 go round the
/// desktops, each giving the focus back to the form it had; a desktop's
/// button on the strip shows it; and a reload keeps every desktop and
/// shows the one that was shown.
#[test]
fn desktops_each_keep_their_own_tiles() {
    let (mut q, first) = listener();
    let first_form = focused(&first);
    assert!(first.contains("\"Desktop 1\""), "{first}");
    assert!(first.contains("(:LABEL \"+\" :ENABLED T)"), "{first}");

    let opened = at_listener(&mut q, &first, "(quokka-ui:open-desktop)");
    assert!(opened.contains("\"Desktop 2\""), "{opened}");
    assert!(opened.contains("(:LAYOUT "), "{opened}");
    let second_form = focused(&opened);
    assert_ne!(second_form, first_form, "{opened}");

    // The first listener's tile comes back whole, with the form typed
    // there, and the focus goes to its new prompt.
    q.post_event(&format!(
        "(:key :target {second_form} :key \"F8\" :code \"F8\")"
    ));
    let next = settle(&mut q);
    assert!(next.contains("\"(quokka-ui:open-desktop)\""), "{next}");
    let first_prompt = focused(&next);
    assert_ne!(first_prompt, second_form, "{next}");
    q.post_event(&format!(
        "(:key :target {first_prompt} :key \"F8\" :code \"F8\" :modifiers (:shift))"
    ));
    let back = settle(&mut q);
    assert!(back.contains(&format!("(:FOCUS {second_form})")), "{back}");

    // An inspector beside the second listener takes the focus; leaving by
    // the strip's button, which the strip gets the focus for, and coming
    // back with F8 finds the inspector with it again, not the first tile.
    let inspected = at_listener(&mut q, &back, "(inspect 42)");
    assert!(inspected.contains("\"Inspector · fixnum\""), "{inspected}");
    // What it is, in words, and no table of its type (#274).
    assert!(inspected.contains("\"a fixnum\n"), "{inspected}");
    assert!(!inspected.contains("4611686018427387903"), "{inspected}");
    let inspector = focused(&inspected);
    assert_ne!(inspector, second_form, "{inspected}");
    let first_button = node_id(&inspected, "BUTTON", " (:LABEL \"Desktop 1\" :ENABLED T")
        .or_else(|| node_id(&back, "BUTTON", " (:LABEL \"Desktop 1\" :ENABLED T"))
        .expect("Desktop 1");
    let shown = click(&mut q, first_button);
    assert!(
        shown.contains(&format!("(:FOCUS {first_prompt})")),
        "{shown}"
    );
    q.post_event(&format!(
        "(:key :target {first_prompt} :key \"F8\" :code \"F8\")"
    ));
    let again = settle(&mut q);
    assert!(again.contains(&format!("(:FOCUS {inspector})")), "{again}");
    q.post_event(&format!(
        "(:key :target {inspector} :key \"F8\" :code \"F8\")"
    ));
    let shown = settle(&mut q);
    assert!(
        shown.contains(&format!("(:FOCUS {first_prompt})")),
        "{shown}"
    );
    let named = at_listener(
        &mut q,
        &shown,
        "(mapcar #'quokka-ui:desktop-name (quokka-ui:desktops))",
    );
    assert!(
        named.contains("(\\\"Desktop 1\\\" \\\"Desktop 2\\\")"),
        "{named}"
    );

    let (_, reloaded) = reload_snapshot(&mut q);
    assert!(reloaded.contains("\"Desktop 2\""), "{reloaded}");
    assert!(
        reloaded.contains("(:LABEL \"Desktop 2\" :ENABLED T)"),
        "Desktop 1 is shown, so Desktop 2 is the button: {reloaded}"
    );
}

/// A desktop made from a layout template has the template's empty slots,
/// `open-viewer :slot` fills them, and an inspector goes into a `:tools`
/// slot by itself; the slots are that desktop's, so the first desktop has
/// no `:tools`. The listener that prints the value is on the first
/// desktop, which the form shows again before it returns.
#[test]
fn a_desktop_made_from_a_layout_has_its_slots() {
    let (mut q, first) = laid_out();
    let defined = at_listener(
        &mut q,
        &first,
        "(define-layout tooled () (:side-by-side (:slot :main) (:slot :tools)))",
    );
    let opened = at_listener(
        &mut q,
        &defined,
        "(let ((notes (progn (open-desktop :name \"Notes\" :layout 'two) \
                             (open-viewer 'note :text \"hello\" :slot :detail) \
                             (text (viewer-in-slot :detail)))) \
               (tools (progn (open-desktop :name \"Tools\" :layout 'tooled) \
                             (inspect 42) \
                             (type-of (viewer-in-slot :tools))))) \
           (show-desktop (first (desktops))) \
           (list notes tools (mapcar #'desktop-name (desktops)) (viewer-in-slot :tools)))",
    );
    assert!(opened.contains("\"hello\""), "{opened}");
    assert!(opened.contains("\"Inspector · fixnum\""), "{opened}");
    assert!(
        opened.contains(
            "(\\\"hello\\\" QUOKKA-ENV:INSPECTOR (\\\"Desktop 1\\\" \\\"Notes\\\" \\\"Tools\\\") NIL)"
        ),
        "{opened}"
    );
}

/// *Close Desktop* asks what a viewer on it asks before it is closed, closes
/// every viewer on it, and shows the desktop before it; the last desktop
/// stays.
#[test]
fn close_desktop_asks_and_shows_the_one_before() {
    let (mut q, first) = listener();
    let line = node_id(
        &first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor");
    let last = type_in(&mut q, line, "Close Desktop", "Enter");
    assert!(
        last.contains("Close Desktop does not apply now: the last desktop stays."),
        "{last}"
    );
    let defined = at_listener(
        &mut q,
        &first,
        "(defpackage :closing (:use :common-lisp :quokka-ui)) (in-package :closing) \
         (define-viewer note () ((text :initarg :text :reader text))) \
         (defmethod display-viewer ((v note) stream) (write-string (text v) stream)) \
         (defmethod viewer-close-question ((v note)) \"Lose the note?\")",
    );
    let opened = at_listener(
        &mut q,
        &defined,
        "(progn (open-desktop) (open-viewer 'note :text \"kept\"))",
    );
    assert!(opened.contains("\"kept\""), "{opened}");
    let asked = type_in(&mut q, line, "Close Desktop", "Enter");
    assert!(asked.contains("(:DIALOG "), "{asked}");
    assert!(asked.contains("\"Lose the note?\""), "{asked}");
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Close Desktop\" :ENABLED T")
        .or_else(|| node_id(&asked, "BUTTON", " (:LABEL \"Close\" :ENABLED T"))
        .expect("the dialog's first button");
    let closed = click(&mut q, yes);
    assert!(closed.contains("(in-package :closing)"), "{closed}");
    let named = at_listener(&mut q, &closed, "(mapcar #'desktop-name (desktops))");
    assert!(named.contains("(\\\"Desktop 1\\\")"), "{named}");
}

// ---- help (#335) ------------------------------------------------------------

/// F1 opens the help beside the listener: every command, grouped by what it
/// applies to, with its keys and what it does, and then every key. The Help
/// button beside the command line, and *help* typed on it, give the help
/// that is open the focus and open no second one. A command a person
/// defines is listed as soon as it is defined.
#[test]
fn help_lists_every_command_and_every_key() {
    let (mut q, first) = listener();
    let form = focused(&first);
    q.post_event(&format!("(:key :target {form} :key \"F1\" :code \"F1\")"));
    let shown = settle(&mut q);
    for text in [
        "\"Commands\n",
        "\"On every tile\n",
        "\"Next Desktop\n",
        "(:INK :DIM) \"F8\")",
        "\"Show the next desktop.\"",
        "\"In a listener\n",
        "\" Then type a name.\"",
        "\"Keys for commands\n",
        "\"While typing\n",
        "\"Escape, then Tab\"",
        "\"Anywhere\n",
    ] {
        assert!(shown.contains(text), "{text}: {shown}");
    }
    let help = focused(&shown);
    assert_ne!(help, form, "{shown}");

    // Back to the listener with F6, then the button: the open help gets
    // the focus back, and nothing is drawn again.
    q.post_event(&format!("(:key :target {help} :key \"F6\" :code \"F6\")"));
    let back = settle(&mut q);
    assert!(!back.contains(&format!("(:FOCUS {help})")), "{back}");
    let button = node_id(&first, "BUTTON", " (:LABEL \"Help\" :ENABLED T")
        .expect("the Help button beside the command line");
    let again = click(&mut q, button);
    assert!(again.contains(&format!("(:FOCUS {help})")), "{again}");
    assert!(!again.contains("\"Commands\n"), "{again}");

    let line = node_id(
        &first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor");
    type_in(&mut q, line, "help", "Enter");

    let defined = at_listener(
        &mut q,
        &first,
        "(quokka-ui:define-command (shout :applies-to quokka-ui:viewer :keys (:f2)) (v) \
           \"Shout at the tile.\" \
           (declare (ignore v)) \
           nil)",
    );
    assert!(defined.contains("\"Shout\""), "{defined}");
    assert!(defined.contains("\"Shout at the tile.\""), "{defined}");
    assert!(defined.contains("\"F2\""), "{defined}");
    let counted = at_listener(
        &mut q,
        &defined,
        "(count-if (lambda (v) (typep v 'quokka-env:help-viewer)) (quokka-ui:visible-viewers))",
    );
    assert!(
        counted.contains("\"1\""),
        "one help, opened three ways: {counted}"
    );
}

/// The keys an editor handles while you type are written out in the help
/// by hand, since no command names them: every key the listener, a Lisp
/// editor, the definition editor and the command line ask the page for
/// must be named in a row of `%typing-key-help`.
#[test]
fn the_help_names_every_key_an_editor_asks_for() {
    let (mut q, first) = listener();
    let missing = at_listener(
        &mut q,
        &first,
        "(let ((named (mapcan (lambda (row) (copy-list (second row))) quokka::%typing-key-help))) \
           (cons :missing \
                 (remove-if (lambda (key) (member key named :test #'string=)) \
                            (mapcar (lambda (key) (if (consp key) (car key) key)) \
                                    (append quokka::%listener-keys quokka::%history-keys \
                                            quokka::%lisp-editor-keys \
                                            quokka::%definition-editor-keys \
                                            '(\"Enter\" \"Escape\"))))))",
    );
    assert!(missing.contains("\"(:MISSING)\""), "{missing}");
}

// ---- drawing (#143) --------------------------------------------------------

/// A picture drawn in the listener is a drawing record of shapes, sent as
/// nodes the renderer turns into SVG; numbers that are ratios arrive as
/// doubles the page can read.
#[test]
fn a_drawing_in_the_listener_is_sent_as_shapes() {
    let (mut q, first) = listener();
    let after = type_in(
        &mut q,
        focused(&first),
        "(progn (quokka-ui:with-drawing (t :width 100 :height 50) \
                  (quokka-ui:draw-circle* 25 25 20 :ink quokka-ui:+accent+) \
                  (quokka-ui:with-translation (50 0) \
                    (quokka-ui:draw-rectangle* 0 0 1/2 30 :filled nil)) \
                  (quokka-ui:draw-text* \"hi\" 60 45 :align :center)) \
                :drawn)",
        "Enter",
    );
    assert!(after.contains("(:DRAWING "), "{after}");
    assert!(
        after.contains(":WIDTH 100 :HEIGHT 50 :SCALE :FIT"),
        "{after}"
    );
    assert!(
        after.contains("(:TYPE :ELLIPSE :CX 25 :CY 25 :RX 20 :RY 20 :INK :ACCENT :FILLED T)"),
        "{after}"
    );
    assert!(after.contains("(:GROUP "), "{after}");
    assert!(after.contains(":TRANSFORM (1 0 0 1 50 0)"), "{after}");
    assert!(
        after.contains(":WIDTH 0.5 "),
        "a ratio arrives as a double: {after}"
    );
    assert!(after.contains(":TEXT \"hi\""), "{after}");
    assert!(after.contains("NIL \":DRAWN\")"), "{after}");
}

/// A viewer that draws again moves its shapes: the circle keeps its
/// identity and only its place is sent.
#[test]
fn a_redrawn_shape_keeps_its_identity() {
    let mut q = world();
    pump(
        &mut q,
        "(defpackage :moving (:use :common-lisp :quokka-ui)) (in-package :moving) \
         (defclass mover (viewer) ((x :initform 10 :accessor x))) \
         (defmethod display-viewer ((v mover) stream) \
           (with-drawing (stream :width 200 :height 100) \
             (draw-circle* (x v) 50 10 :ink +teal+))) \
         (defmethod viewer-input ((v mover) (event key-press)) (incf (x v) 10) t) \
         (setf *surface* (make-instance 'mover))",
        1_000_000,
    );
    q.start("%RUN-ENVIRONMENT").unwrap();
    let mut seen = Vec::new();
    q_ids(&mut seen, &settle(&mut q));
    q.post_event("(:key :key \"ArrowRight\")");
    let moved = settle(&mut q);
    assert!(moved.starts_with("((:SET "), "{moved}");
    assert!(moved.contains(":CX 20"), "{moved}");
    assert!(!moved.contains("(:SHAPE"), "no new shape: {moved}");
}

// ---- what the review of #138-#143 found -----------------------------------

/// After a Stop, the listener runs forms again: the abandoned form's
/// cleanups never ran, and `viewer-restarted` puts its state right.
#[test]
fn the_listener_works_after_a_stop() {
    let (mut q, first) = listener();
    q.post_event(&format!(
        "(:edit :target {} :text \"(tagbody top (go top))\" :start 22 :end 22)",
        focused(&first)
    ));
    q.post_event(&format!(
        "(:key :target {} :key \"Enter\" :code \"Enter\" :modifiers ())",
        focused(&first)
    ));
    for _ in 0..20 {
        assert!(q.run(1_000), "spinning");
    }
    q.interrupt();
    let after = settle(&mut q);
    let next = type_in(&mut q, focused(&after), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// A page that could not read what the world sent asks for everything
/// again with `(:resend)` (#240): the world sends its theme and a `:reset`
/// of the whole surface, and a form the listener is running goes on, since
/// the viewers are not restarted for it.
#[test]
fn a_resend_sends_the_surface_and_stops_nothing() {
    let (mut q, first) = listener();
    q.post_event(&format!(
        "(:edit :target {} :text \"(tagbody top (go top))\" :start 22 :end 22)",
        focused(&first)
    ));
    q.post_event(&format!(
        "(:key :target {} :key \"Enter\" :code \"Enter\" :modifiers ())",
        focused(&first)
    ));
    for _ in 0..20 {
        assert!(q.run(1_000), "spinning");
    }
    q.take_messages();
    q.post_event("(:resend)");
    // The command loop shares the machine with the spinning form, so it
    // comes to the event after a while.
    let mut sent = String::new();
    for _ in 0..5_000 {
        assert!(q.run(1_000), "the form still runs");
        sent.push_str(&q.take_messages());
        if sent.contains("(:RESET ") {
            break;
        }
    }
    for _ in 0..200 {
        assert!(q.run(1_000), "the form still runs after the resend");
    }
    assert!(sent.contains("(:THEME "), "{sent}");
    assert!(sent.contains("(:RESET (:SPLIT "), "{sent}");
    assert!(
        sent.contains("(tagbody top (go top))"),
        "the form is shown: {sent}"
    );
    q.interrupt();
    let after = settle(&mut q);
    let next = type_in(&mut q, focused(&after), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// What a form printed before Stop ended it stays with that form (#233):
/// the dying thread hands its last lines to the command loop after the
/// listener has opened a new entry, and they went to the bottom of the
/// transcript, under the new prompt. A second Stop draws the page again
/// whole, in order: every number printed is above the next form.
#[test]
fn output_after_a_stop_stays_with_its_form() {
    let (mut q, first) = listener();
    q.post_event(&format!(
        "(:edit :target {} :text \"(dotimes (i 100000) (print i))\" :start 30 :end 30)",
        focused(&first)
    ));
    q.post_event(&format!(
        "(:key :target {} :key \"Enter\" :code \"Enter\" :modifiers ())",
        focused(&first)
    ));
    // Long enough for the first numbers to be printed.
    for _ in 0..600 {
        assert!(q.run(1_000), "spinning");
    }
    q.interrupt();
    let after = settle(&mut q);
    let next = type_in(&mut q, focused(&after), "(+ 2 2)", "Enter");
    assert!(next.contains("NIL \"4\")"), "{next}");
    q.interrupt();
    let page = settle(&mut q);
    let printed = page
        .find("\n0 \n1 ")
        .expect("the stopped form's lines are shown");
    let form = page
        .find("(:TEXT \"(+ 2 2)\"")
        .expect("the next form is shown");
    assert!(
        printed < form,
        "a stopped form's lines under the next form: {page}"
    );
}

/// What a form prints redraws no viewer (#235). Its lines reach the page in
/// thunks posted every `%lines-a-flush` lines, and each was followed by a
/// redraw of every visible viewer: 2,000 lines drew a viewer beside the
/// listener a hundred times. Output and values only flush the display now;
/// the end of the form is what redraws, once.
#[test]
fn printing_at_the_listener_redraws_no_viewer() {
    let (mut q, first) = listener();
    let program = "(defpackage :drawing (:use :common-lisp :quokka-ui)) (in-package :drawing) \
         (defvar *draws* 0) \
         (define-viewer drawn () ()) \
         (defmethod display-viewer ((v drawn) stream) (incf *draws*) (write-string \"drawn\" stream))";
    let after = type_in(&mut q, focused(&first), program, "Enter");
    assert!(after.contains("DISPLAY-VIEWER"), "{after}");
    let opened = at_listener(&mut q, &after, "(open-viewer 'drawn)");
    assert!(opened.contains("\"drawn\""), "{opened}");
    let printed = at_listener(
        &mut q,
        &opened,
        "(let ((before *draws*)) (dotimes (i 2000) (print i)) (list :draws (- *draws* before)))",
    );
    let at = printed.find("(:DRAWS ").expect("the count is shown") + "(:DRAWS ".len();
    let draws: u32 = printed[at..]
        .split(')')
        .next()
        .and_then(|n| n.parse().ok())
        .expect("a number of draws");
    assert!(
        draws <= 1,
        "printing 2,000 lines drew the viewer {draws} times"
    );
}

/// Only the command loop changes the page (#234). A form at the listener
/// runs in a thread of its own; `(setf record-property)` on a record that
/// is on the page goes to the command loop and reaches the page, and adding
/// a record there directly is refused with a message that says how.
#[test]
fn a_form_changes_the_page_only_through_the_command_loop() {
    let (mut q, first) = listener();
    let set = type_in(
        &mut q,
        focused(&first),
        "(progn (setf (quokka-ui:record-property (quokka::%listener-transcript quokka-env:*listener*) :probe) 42) :set)",
        "Enter",
    );
    assert!(set.contains("\":SET\""), "{set}");
    assert!(set.contains(":PROBE 42"), "the page is told: {set}");
    let added = type_in(
        &mut q,
        focused(&set),
        "(quokka-ui:add-record (quokka::%listener-transcript quokka-env:*listener*) (quokka-ui:make-text-record))",
        "Enter",
    );
    assert!(
        added.contains(
            "Adding a record changes the page from a process that is not the command loop"
        ),
        "{added}"
    );
    assert!(added.contains("POST-TO-COMMAND-LOOP"), "{added}");
    // The debugger waits at the listener; its first restart goes back.
    let left = type_in(&mut q, focused(&added), "0", "Enter");
    let next = type_in(&mut q, focused(&left), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// No form typed at the listener can take the listener away (#230), nor
/// can a Stop or a reload afterwards. `*package*` left as something that is
/// not a package goes back to the package before, with a line saying so; a
/// `listener-prompt` method that signals gives a plain `> ` and the error's
/// text, and the entry is made all the same.
#[test]
fn a_form_cannot_take_the_listener_away() {
    let (mut q, first) = listener();
    let after = type_in(&mut q, focused(&first), "(setq *package* 5)", "Enter");
    assert!(
        after.contains("*PACKAGE* was 5, not a package: it is COMMON-LISP-USER again."),
        "{after}"
    );
    assert!(after.contains("\"CL-USER> \""), "{after}");
    let next = type_in(&mut q, focused(&after), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
    let broken = type_in(
        &mut q,
        focused(&next),
        "(defmethod quokka-env:listener-prompt ((l quokka-env:listener) s) (error \"prompt fails\"))",
        "Enter",
    );
    assert!(broken.contains("NIL \"> \")"), "{broken}");
    assert!(
        broken.contains("listener-prompt failed: prompt fails"),
        "{broken}"
    );
    let still = type_in(&mut q, focused(&broken), "(+ 40 2)", "Enter");
    assert!(still.contains("NIL \"42\")"), "{still}");
    // Stop, while a form runs: the command loop is abandoned and shown again.
    q.post_event(&format!(
        "(:edit :target {} :text \"(tagbody top (go top))\" :start 22 :end 22)",
        focused(&still)
    ));
    q.post_event(&format!(
        "(:key :target {} :key \"Enter\" :code \"Enter\" :modifiers ())",
        focused(&still)
    ));
    // Long enough that the form's thread is running when Stop comes.
    for _ in 0..400 {
        assert!(q.run(1_000), "spinning");
    }
    q.interrupt();
    let shown = settle(&mut q);
    assert!(!q.take_output().contains("stopped"), "the program runs on");
    let again = type_in(&mut q, focused(&shown), "(+ 40 2)", "Enter");
    assert!(again.contains("NIL \"42\")"), "{again}");
    // A reload: the snapshot, with the journals written since replayed.
    let image = q.save();
    let mut reloaded = Quokka::new(&image).expect("the snapshot loads");
    for kind in ["definitions", "data", "listener"] {
        reloaded.set_journal(kind, &q.take_journal(kind));
    }
    reloaded.start("%RUN-ENVIRONMENT").expect("starts");
    let back = settle(&mut reloaded);
    let last = type_in(&mut reloaded, focused(&back), "(+ 40 2)", "Enter");
    assert!(last.contains("NIL \"42\")"), "{last}");
}

/// After a failure of the machine, out of heap, likewise.
#[test]
fn the_listener_works_after_running_out_of_heap() {
    let (mut q, first) = listener();
    let after = type_in(
        &mut q,
        focused(&first),
        "(make-array 100000000000)",
        "Enter",
    );
    // Typed at the debugger's prompt, which prints values as text.
    let next = type_in(&mut q, focused(&after), "(+ 40 2)", "Enter");
    assert!(next.contains("\"42\n\""), "{next}");
}

/// "Return to the command loop" from the listener's debugger leaves a new
/// prompt waiting.
#[test]
fn leaving_the_debugger_for_the_command_loop_leaves_a_prompt() {
    let (mut q, first) = listener();
    let debugging = type_in(&mut q, focused(&first), "(car 5)", "Enter");
    let back = type_in(&mut q, focused(&debugging), "1", "Enter");
    assert!(back.contains("\"CL-USER> \""), "{back}");
    let next = type_in(&mut q, focused(&back), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// A property list that is not one is no event, not an error that
/// restarts the environment.
#[test]
fn an_event_with_a_broken_property_list_is_ignored() {
    let (mut q, first) = listener();
    q.post_event("(:key :key \"a\" . 5)");
    q.post_event("(:edit :target 1 :text)");
    let quiet = settle(&mut q);
    assert!(!quiet.contains(":RESET"), "{quiet}");
    let next = type_in(&mut q, focused(&first), "(+ 40 2)", "Enter");
    assert!(next.contains("NIL \"42\")"), "{next}");
}

/// A record replaced and the replacement removed before a flush: the page
/// is told to take the old one away.
#[test]
fn a_replacement_removed_before_the_flush_removes_the_original() {
    let mut q = world();
    pump(
        &mut q,
        "(in-package :quokka-ui) \
         (defvar *root* (make-instance 'viewer-record)) \
         (setf (quokka::%record-shown *root*) t) \
         (defvar *a* (make-block-record)) (defvar *b* (make-block-record)) \
         (add-record *root* *a*) (flush-display)",
        1_000_000,
    );
    q.take_messages();
    let (messages, _) = shown(
        &mut q,
        "(progn (replace-record *a* *b*) (remove-record *b*) (flush-display) :done)",
    );
    assert!(messages.starts_with("((:REMOVE "), "{messages}");
    // And a property that does not cross as it is arrives as text.
    let (messages, _) = shown(
        &mut q,
        "(progn (add-record *root* *b*) (flush-display) \
                (setf (record-property *b* :odd) (list 1/2 (make-hash-table))) \
                (flush-display) :done)",
    );
    assert!(messages.contains(":ODD (0.5 \"#<"), "{messages}");
}

/// An edit still waiting when the next for the same editor arrives is
/// replaced (#194): each says the whole text, so the older says nothing the
/// newer does not, and typing faster than the world reads queued a copy of
/// the text a character. An edit never moves past a key, nor replaces one
/// for another editor.
#[test]
fn a_waiting_edit_is_replaced_by_the_next_for_its_editor() {
    let mut q = world();
    q.post_event("(:edit :target 5 :text \"a\" :start 1 :end 1)");
    q.post_event("(:edit :target 5 :text \"ab\" :start 2 :end 2)");
    assert_eq!(q.events.len(), 1);
    assert!(q.events[0].contains("\"ab\""));
    q.post_event("(:key :target 5 :key \"Enter\")");
    q.post_event("(:edit :target 5 :text \"abc\" :start 3 :end 3)");
    q.post_event("(:edit :target 6 :text \"x\" :start 1 :end 1)");
    assert_eq!(q.events.len(), 4, "a key and another editor are kept apart");
    // A change to a waiting text is kept beside it, whatever it inserts, and
    // a whole text replaces it.
    q.post_event("(:edit :target 6 :change (1 2 1 1 \"(foo :text \") :start 2 :end 2)");
    assert_eq!(q.events.len(), 5);
    q.post_event("(:edit :target 6 :text \"xy\" :start 2 :end 2 :number 3)");
    assert_eq!(q.events.len(), 5);
    assert!(q.events[4].contains("\"xy\""));
}

/// Changes that touch become one while they wait (#309), and the one says
/// what the two said. Every pair of small changes to a short text is tried.
#[test]
fn waiting_changes_that_touch_become_one() {
    fn apply(text: &[char], change: &Change<'_>) -> Vec<char> {
        let mut new = text[..change.from].to_vec();
        new.extend(&change.inserted);
        new.extend(&text[change.to..]);
        new
    }
    let event = |since: usize, from: usize, to: usize, inserted: &str| {
        let number = since + 1;
        let inserted = lisp_string(inserted);
        format!(
            "(:edit :target 5 :change ({since} {number} {from} {to} {inserted}) :start 0 :end 0)"
        )
    };
    let text: Vec<char> = "a\"😀d".chars().collect();
    let (mut merged, mut kept) = (0, 0);
    for from in 0..=text.len() {
        for to in from..=text.len() {
            for inserted in ["", "x", "\\\"", "é:change (\n"] {
                let first = event(1, from, to, inserted);
                let first = Change::read(&first).expect("reads");
                let between = apply(&text, &first);
                for from in 0..=between.len() {
                    for to in from..=between.len() {
                        let second = event(2, from, to, "yz");
                        let second = Change::read(&second).expect("reads");
                        let Some(both) = first.followed_by(&second) else {
                            kept += 1;
                            continue;
                        };
                        merged += 1;
                        let both = Change::read(&both).expect("reads");
                        assert_eq!((both.since, both.number), (1, 3));
                        assert_eq!(apply(&text, &both), apply(&between, &second));
                    }
                }
            }
        }
    }
    assert!(merged > 0 && kept > 0, "{merged} merged, {kept} kept apart");
}

/// Letters typed while the world is busy reach it as one change, and a key
/// between them keeps them apart (#309).
#[test]
fn typing_ahead_of_the_world_waits_as_one_change() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(\" :start 1 :end 1 :number 1)"
    ));
    for (i, c) in "+ 40 3".chars().enumerate() {
        let (since, number, at) = (i + 1, i + 2, i + 1);
        q.post_event(&format!(
            "(:edit :target {editor} :change ({since} {number} {at} {at} \"{c}\") :start {number} :end {number})"
        ));
    }
    assert_eq!(q.events.len(), 2, "the whole text, and one change to it");
    // Backspace, and the right letter: still the same change.
    q.post_event(&format!(
        "(:edit :target {editor} :change (7 8 6 7 \"\") :start 6 :end 6)"
    ));
    q.post_event(&format!(
        "(:edit :target {editor} :change (8 9 6 6 \"2)\") :start 8 :end 8)"
    ));
    assert_eq!(q.events.len(), 2);
    let after = press(&mut q, editor, "Enter", "Enter", "", 8);
    assert!(!after.contains(":REPORT"), "{after}");
    assert!(after.contains("NIL \"42\")"), "{after}");
}

/// Stop ends a thread that would run for ever (#195). In the environment
/// it used to give up the form and leave the thread, so `run` answered
/// "more to do" without end and the page worked at full speed with nothing
/// to press that would end it.
#[test]
fn stop_ends_a_thread_that_never_would() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let form = "(quokka-thread:make-thread (lambda () (do () (nil) (quokka-thread:thread-yield))))";
    let n = form.chars().count();
    q.post_event(&format!(
        "(:edit :target {editor} :text {form:?} :start {n} :end {n})"
    ));
    q.post_event(&format!(
        "(:key :target {editor} :key \"Enter\" :start {n} :end {n})"
    ));
    for _ in 0..300 {
        q.run(20_000);
    }
    assert!(q.run(20_000), "the thread keeps the world from being idle");
    q.interrupt();
    let mut calls = 0;
    while q.run(20_000) {
        calls += 1;
        assert!(calls < 2_000, "the thread went on after Stop");
    }
}

/// A thread waiting on a channel parks (#147), so the environment goes idle
/// with it in the world. When waiting was a loop that yielded, `run` never
/// said idle again, and the page spun for as long as the thread lived.
#[test]
fn a_waiting_thread_leaves_the_world_idle() {
    let (mut q, first) = listener();
    let editor = focused(&first);
    let form = "(progn (defvar *c* (quokka-thread:make-channel)) \
                (quokka-thread:make-thread (lambda () (quokka-thread:receive *c*))) :made)";
    let n = form.chars().count();
    q.post_event(&format!(
        "(:edit :target {editor} :text {form:?} :start {n} :end {n})"
    ));
    q.post_event(&format!(
        "(:key :target {editor} :key \"Enter\" :start {n} :end {n})"
    ));
    let mut calls = 0;
    while q.run(20_000) {
        calls += 1;
        assert!(calls < 2_000, "a parked thread kept the world busy");
    }
    assert!(
        q.busy(),
        "the environment is still there, waiting for the person"
    );
}

/// A line that sleeps leaves the world idle until its time (#147): `run`
/// says there is nothing to do, `next_timer` says when there will be, and
/// once that time has passed the line goes on.
#[test]
fn a_sleeping_line_wakes_when_its_time_comes() {
    let mut q = world();
    q.submit("(progn (sleep 0.05) :awake)").expect("idle");
    let mut calls = 0;
    while q.run(10_000) {
        calls += 1;
        assert!(calls < 10_000, "never slept");
    }
    assert!(q.busy(), "asleep, not finished");
    let wait = q.next_timer();
    assert!((0.0..=50.0).contains(&wait), "due within 50 ms, not {wait}");
    std::thread::sleep(std::time::Duration::from_millis(60));
    while q.run(10_000) {}
    assert_eq!(q.take_output(), ":AWAKE\n");
    assert_eq!(q.next_timer(), -1.0, "nobody sleeps now");
}

/// Stop lets the form run its cleanups before it is let go of (#173), as
/// the terminal does for a form that runs out of its budget. Dropped where
/// it stood, a form stopped inside `with-mutex` left the mutex held.
#[test]
fn a_stopped_form_runs_its_cleanups() {
    let mut q = world();
    pump(
        &mut q,
        "(defvar *m* (quokka-thread:make-mutex)) (defvar *log* nil)",
        1_000_000,
    );
    q.submit(
        "(quokka-thread:with-mutex (*m*) (unwind-protect (do () (nil)) (push :cleaned *log*)))",
    )
    .expect("idle");
    for _ in 0..50 {
        assert!(q.run(20_000), "the form never ends by itself");
    }
    q.interrupt();
    wind_down(&mut q);
    let (out, _) = pump(
        &mut q,
        "(list *log* (quokka-thread:mutex-owner *m*))",
        1_000_000,
    );
    assert!(out.contains("((:CLEANED) NIL)"), "{out}");
}

/// While a Stop winds down, only the main process runs (#249). Its cleanup
/// here takes a few hundred thousand steps, beside five threads that never
/// stop. The cleanup costs about 400,000 steps. Run round robin, as it was
/// first, it got a sixth of the million steps winding down allows and was
/// dropped half done; run alone it finishes. The threads are told to end
/// too, and do at their next turn after it.
#[test]
fn a_stopped_form_winds_down_alone() {
    let mut q = world();
    pump(&mut q, "(defvar *done* nil)", 1_000_000);
    q.submit(
        "(progn (dotimes (i 5) (quokka-thread:make-thread (lambda () (loop)))) \
                (unwind-protect (loop) (dotimes (i 20000) (setq *done* i))))",
    )
    .expect("idle");
    for _ in 0..50 {
        assert!(q.run(20_000), "the form never ends by itself");
    }
    q.interrupt();
    wind_down(&mut q);
    let (out, _) = pump(
        &mut q,
        "(progn (dotimes (i 20) (quokka-thread:thread-yield)) \
                (list *done* (count-if #'quokka-thread:thread-alive-p (quokka-thread:list-all-threads))))",
        1_000_000,
    );
    assert!(out.contains("(19999 1)"), "{out}");
}

// ---- presentations, commands and viewers of your own (#205-#207) --------

/// The number of the first node of KIND whose text after the number starts
/// with AFTER: `node_id(m, "BUTTON", " (:LABEL \"Forward\"")`.
fn node_id(messages: &str, kind: &str, after: &str) -> Option<u64> {
    let head = format!("(:{kind} ");
    let mut rest = messages;
    while let Some(at) = rest.find(&head) {
        let tail = &rest[at + head.len()..];
        let digits: String = tail.chars().take_while(|c| c.is_ascii_digit()).collect();
        if tail[digits.len()..].starts_with(after) {
            return digits.parse().ok();
        }
        rest = tail;
    }
    None
}

const HANOI: &str = include_str!("../../../../docs/tutorials/tower-of-hanoi.md");
const ROLODEX: &str = include_str!("../../../../docs/tutorials/rolodex.md");

/// The forms of a tutorial's program, in SECTIONS, taken from its text: its
/// `lisp` blocks, a blank line between forms (#274). `scripts/tutorials.mjs`
/// reads them the same way.
fn tutorial_program(text: &str, sections: std::ops::RangeInclusive<u32>) -> Vec<String> {
    let mut section = 0;
    let mut block: Option<String> = None;
    let mut forms = Vec::new();
    let mut fenced = false;
    for line in text.lines() {
        if line.starts_with("```") {
            fenced = !fenced;
            if let Some(code) = block.take() {
                forms.extend(code.split("\n\n").map(|form| form.trim().to_string()));
            } else if fenced && line == "```lisp" && sections.contains(&section) {
                block = Some(String::new());
            }
        } else if let Some(code) = &mut block {
            code.push_str(line);
            code.push('\n');
        } else if let Some(heading) = line.strip_prefix("## ").filter(|_| !fenced) {
            let number = heading.split('.').next().and_then(|n| n.parse().ok());
            section = number.unwrap_or(section);
        }
    }
    assert!(!forms.is_empty(), "no program in sections {sections:?}");
    forms
}

/// The Tower of Hanoi tutorial's code, typed into the listener as one
/// entry, and then `open-viewer`: the tile with the focus, the listener, is
/// split and the puzzle shown beside it with its command bar.
fn hanoi() -> (Quokka, String) {
    let (mut q, first) = listener();
    let program = &tutorial_program(HANOI, 1..=6).join("\n\n");
    let after = type_in(&mut q, focused(&first), program, "Enter");
    assert!(after.contains("STEP-FORWARD"), "{after}");
    let opened = type_in(
        &mut q,
        focused(&after),
        "(open-viewer 'hanoi-viewer :disks 4)",
        "Enter",
    );
    (q, opened)
}

#[test]
fn open_viewer_splits_the_focused_tile_and_draws_the_puzzle() {
    let (_, opened) = hanoi();
    assert!(
        opened.contains("(:SPLIT :HORIZONTAL (1 (:TILE "),
        "{opened}"
    );
    assert!(
        opened.contains("\"Tower of Hanoi · move 0 of 15\""),
        "{opened}"
    );
    // The bar: Back does not apply at move 0, Forward does; then the
    // window's decorations, Close applying now there are two tiles.
    assert!(
        opened.contains("(:LABEL \"Back\" :ENABLED NIL :WHY \"Step Back does not apply now: (PLUSP (CURRENT-STEP V)) is false.\")"),
        "{opened}"
    );
    assert!(
        opened.contains("(:LABEL \"Forward\" :ENABLED T)"),
        "{opened}"
    );
    assert!(opened.contains("(:LABEL \"Close\" :ENABLED T)"), "{opened}");
    // The tile carries the viewer's minimum size, which the page keeps.
    assert!(opened.contains(":MINIMUM-SIZE (320 220)"), "{opened}");
    // The tile announces its keys, and four disks are presentations.
    assert!(
        opened.contains(":KEYS (\"ArrowLeft\" \"ArrowRight\""),
        "{opened}"
    );
    assert_eq!(
        opened.matches("(:PRESENTATION ").count(),
        5,
        "4 disks and the value: {opened}"
    );
    assert!(
        opened.contains("#<HANOI-VIEWER Tower of Hanoi · move 0 of 15>"),
        "the value prints with its title: {opened}"
    );
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("the puzzle's tile");
    assert!(
        opened.contains(&format!("(:FOCUS {tile})")),
        "the new tile has the focus: {opened}"
    );
}

/// A key the tile announced runs its command, a click on a button too, and
/// a command whose `:when` is false does nothing.
#[test]
fn keys_and_buttons_run_commands() {
    let (mut q, opened) = hanoi();
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    q.post_event(&format!(
        "(:key :target {tile} :key \"ArrowRight\" :code \"ArrowRight\" :modifiers ())"
    ));
    let moved = settle(&mut q);
    assert!(moved.contains("move 1 of 15"), "{moved}");
    assert!(moved.contains(":ENABLED T"), "Back applies now: {moved}");
    let back = node_id(&opened, "BUTTON", " (:LABEL \"Back\"").expect("Back");
    q.post_event(&format!("(:click :target {back})"));
    let again = settle(&mut q);
    assert!(again.contains("move 0 of 15"), "{again}");
    // Back does not apply at move 0: its key does nothing.
    q.post_event(&format!(
        "(:key :target {tile} :key \"ArrowLeft\" :code \"ArrowLeft\" :modifiers ())"
    ));
    assert_eq!(settle(&mut q), "");
}

/// A right press on a disk opens a menu of what can be done with a disk;
/// on the tile elsewhere, of the viewer's commands. Releasing the button
/// leaves it open; any other press closes it. The page sends a press and
/// its release together, and until #319 the release, over the disk and
/// not the menu, closed the menu before the page drew it.
#[test]
fn a_right_press_opens_a_menu() {
    let (mut q, opened) = hanoi();
    let disk = node_id(&opened, "PRESENTATION", " NIL (:SHAPE").expect("a disk");
    q.post_event(&format!(
        "(:pointer :target {disk} :action :down :x 1 :y 1 :button 2)"
    ));
    q.post_event(&format!(
        "(:pointer :target {disk} :action :up :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    assert!(menu.contains("(:MENU "), "{menu}");
    assert!(
        !menu.contains("(:REMOVE "),
        "the release kept it open: {menu}"
    );
    assert!(menu.contains("\"disk\""), "headed by the type: {menu}");
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    q.post_event(&format!(
        "(:pointer :target {tile} :action :down :x 1 :y 1 :button 0)"
    ));
    let closed = settle(&mut q);
    assert!(closed.contains("(:REMOVE "), "{closed}");
    q.post_event(&format!(
        "(:pointer :target {tile} :action :down :x 1 :y 1 :button 2)"
    ));
    let commands = settle(&mut q);
    assert!(
        commands.contains("(:LABEL \"Forward\" :ENABLED T)"),
        "{commands}"
    );
}

/// A right press on what a program drew offers the code that drew it
/// (design, *Point at anything*; #243). `draw-disk` presents a disk in tail
/// position, so its frame is gone when the record is made, and the code
/// found is the puzzle's `display-viewer` method, which calls it: a method
/// of the system's generic function on the program's class is the
/// program's. Its definition opens in the inspector. The frame, which the
/// platform drew, offers no such thing.
#[test]
fn a_right_press_shows_the_code_that_drew_it() {
    let (mut q, opened) = hanoi();
    let disk = node_id(&opened, "PRESENTATION", " NIL (:SHAPE").expect("a disk");
    q.post_event(&format!(
        "(:pointer :target {disk} :action :down :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    let show = node_id(&menu, "BUTTON", " (:LABEL \"Show the code that drew this\"")
        .unwrap_or_else(|| panic!("the menu offers the code: {menu}"));
    q.post_event(&format!("(:click :target {show})"));
    let shown = settle(&mut q);
    assert!(
        shown.contains(":METHOD (QUOKKA-UI:DISPLAY-VIEWER NIL (HANOI:HANOI-VIEWER T))"),
        "the inspector shows the method: {shown}"
    );
    assert!(
        shown.contains("(defmethod display-viewer ((v hanoi-viewer) stream)"),
        "and its source: {shown}"
    );
    let back = node_id(&opened, "BUTTON", " (:LABEL \"Back\"").expect("Back");
    q.post_event(&format!(
        "(:pointer :target {back} :action :down :x 1 :y 1 :button 2)"
    ));
    let frame = settle(&mut q);
    assert!(frame.contains("(:MENU "), "{frame}");
    assert!(!frame.contains("Show the code"), "{frame}");
}

/// The keyboard alone reaches every tile (#241): F6 gives the focus to the
/// next tile, here from the puzzle to the listener, whose form at the
/// bottom takes it, and Shift-F6 back to the puzzle's tile.
#[test]
fn f6_moves_the_focus_between_tiles() {
    let (mut q, opened) = hanoi();
    let puzzle = node_id(&opened, "TILE", " (:KEYS (\"ArrowLeft\"").expect("the puzzle's tile");
    q.post_event(&format!("(:key :target {puzzle} :key \"F6\" :code \"F6\")"));
    let next = settle(&mut q);
    let focus = next.find("(:FOCUS ").map(|at| &next[at..]).unwrap_or("");
    assert!(!focus.is_empty(), "{next}");
    assert!(!focus.starts_with(&format!("(:FOCUS {puzzle})")), "{next}");
    let editor: String = focus["(:FOCUS ".len()..]
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect();
    q.post_event(&format!(
        "(:key :target {editor} :key \"F6\" :code \"F6\" :modifiers (:shift))"
    ));
    let back = settle(&mut q);
    assert!(back.contains(&format!("(:FOCUS {puzzle})")), "{back}");
}

/// Zoom shows one tile, and again puts the tree back; Close takes a tile
/// away.
#[test]
fn zoom_and_close_are_commands() {
    let (mut q, opened) = hanoi();
    let zoom = node_id(&opened, "BUTTON", " (:LABEL \"Zoom\" :ENABLED T").expect("Zoom");
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    let strip = node_id(&opened, "TILE", " NIL)) (1 ").expect("the strip's tile");
    q.post_event(&format!("(:click :target {zoom})"));
    let zoomed = settle(&mut q);
    assert!(
        zoomed.contains(&format!(
            "(:LAYOUT (:SPLIT :VERTICAL (0 (:TILE {strip} NIL)) (1 (:TILE {tile} NIL)) (0 (:TILE "
        )),
        "the strip of desktops, the zoomed tile alone, and the command line: {zoomed}"
    );
    q.post_event(&format!("(:click :target {zoom})"));
    let back = settle(&mut q);
    assert!(back.contains("(:SPLIT :HORIZONTAL (1 (:TILE "), "{back}");
    let close = node_id(&opened, "BUTTON", " (:LABEL \"Close\" :ENABLED T").expect("Close");
    q.post_event(&format!("(:click :target {close})"));
    let closed = settle(&mut q);
    assert!(
        closed.contains(&format!(
            "(:LAYOUT (:SPLIT :VERTICAL (0 (:TILE {strip} NIL)) (1 (:TILE "
        )),
        "one tile left: {closed}"
    );
    assert!(!closed.contains(":HORIZONTAL"), "one tile left: {closed}");
}

/// `define-viewer` is a `defclass` and one method per option, as the
/// tutorial shows in the listener.
#[test]
fn define_viewer_expands_into_clos() {
    let mut q = world();
    let (out, _) = pump(
        &mut q,
        "(defpackage :hanoi (:use :common-lisp :quokka-ui)) (in-package :hanoi) \
         (macroexpand-1 '(define-viewer hanoi-viewer () ((disks :initform 4)) (:minimum-size 320 220)))",
        1_000_000,
    );
    assert!(
        out.ends_with(
            // On one line: Quokka has no pretty printer yet, which the
            // tutorial's two lines come from. Then `macroexpand-1`'s second
            // value, which the console prints since #258.
            "(PROGN (DEFCLASS HANOI-VIEWER (VIEWER) ((DISKS :INITFORM 4))) \
             (DEFMETHOD VIEWER-MINIMUM-SIZE ((V HANOI-VIEWER)) (VALUES 320 220)) (QUOTE HANOI-VIEWER))\nT\n"
        ),
        "{out}"
    );
}

/// *Inspect* on a presentation's menu opens the inspector beside the tile,
/// with the object's parts as presentations; a click on a part inspects
/// it, and *Back* returns (#208).
#[test]
fn inspect_opens_the_inspector_and_a_click_goes_inside() {
    let (mut q, first) = listener();
    let after = type_in(&mut q, focused(&first), "(list 1 (list 2 3))", "Enter");
    let value = node_id(&after, "PRESENTATION", " NIL (:TEXT").expect("the value");
    q.post_event(&format!(
        "(:pointer :target {value} :action :down :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    let inspect = node_id(&menu, "BUTTON", " (:LABEL \"Inspect\" :ENABLED T)").expect("Inspect");
    q.post_event(&format!("(:click :target {inspect})"));
    let opened = settle(&mut q);
    assert!(opened.contains("\"Inspector · cons\""), "{opened}");
    assert!(opened.contains("\"a list of 2\n\""), "{opened}");
    // The second part, (2 3), is a presentation of its own.
    let at = opened.find("\"(2 3)\"").expect("the second part");
    let before = &opened[..at];
    let start = before.rfind("(:PRESENTATION ").expect("its presentation") + 15;
    let inner: u64 = before[start..]
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect::<String>()
        .parse()
        .expect("a number");
    q.post_event(&format!(
        "(:pointer :target {inner} :action :down :x 1 :y 1 :button 0)"
    ));
    let inside = settle(&mut q);
    assert!(
        inside.contains("\"a list of 2\n\"") || inside.contains("\"(2 3)\""),
        "{inside}"
    );
    // Back applies now.
    assert!(inside.contains(":ENABLED T"), "{inside}");
}

/// The command line runs a command by its name on the tile that last had
/// the focus, says why one does not apply, and asks for the object of a
/// command on a presentation type, which a click then supplies (#206).
#[test]
fn the_command_line_runs_commands_by_name() {
    let (mut q, first) = listener();
    let line = node_id(
        &first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor");
    let program = &tutorial_program(HANOI, 1..=6).join("\n\n");
    let after = type_in(&mut q, focused(&first), program, "Enter");
    let opened = type_in(
        &mut q,
        focused(&after),
        "(open-viewer 'hanoi-viewer :disks 4)",
        "Enter",
    );
    let back = type_in(&mut q, line, "step back", "Enter");
    assert!(
        back.contains("Step Back does not apply now: (PLUSP (CURRENT-STEP V)) is false."),
        "{back}"
    );
    let forward = type_in(&mut q, line, "Step Forward", "Enter");
    assert!(forward.contains("move 1 of 15"), "{forward}");
    let inspect = type_in(&mut q, line, "Inspect", "Enter");
    assert!(
        inspect.contains("Inspect Object: click anything shown."),
        "{inspect}"
    );
    let disk = node_id(&opened, "PRESENTATION", " NIL (:SHAPE").expect("a disk");
    q.post_event(&format!(
        "(:pointer :target {disk} :action :down :x 1 :y 1 :button 0)"
    ));
    let inspected = settle(&mut q);
    assert!(inspected.contains("\"Inspector · "), "{inspected}");
}

/// The command line names the candidates when a name could mean several
/// commands, finds a command by its function's name and with any spaces
/// between words, and says what a `:when` that signals signalled, as the
/// button does when the pointer rests on it (#239).
#[test]
fn the_command_line_names_what_it_could_mean() {
    let (mut q, first) = listener();
    let line = node_id(
        &first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor");
    let program = &tutorial_program(HANOI, 1..=6).join("\n\n");
    let after = type_in(&mut q, focused(&first), program, "Enter");
    let opened = type_in(
        &mut q,
        focused(&after),
        "(open-viewer 'hanoi-viewer :disks 4)",
        "Enter",
    );
    let step = type_in(&mut q, line, "Step", "Enter");
    assert!(
        step.contains("Step could be: Step Back, Step Forward."),
        "{step}"
    );
    let spaced = type_in(&mut q, line, "  step   back ", "Enter");
    assert!(
        spaced.contains("Step Back does not apply now: (PLUSP (CURRENT-STEP V)) is false."),
        "{spaced}"
    );
    let named = type_in(&mut q, line, "step-forward", "Enter");
    assert!(named.contains("move 1 of 15"), "{named}");
    let input = node_id(
        &opened,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Meta",
    )
    .expect("the listener's input");
    let defined = type_in(
        &mut q,
        input,
        "(progn \
           (define-command (inspect-disks :applies-to hanoi-viewer :label \"Inspect\") (v) v) \
           (define-command (bad-when :applies-to viewer :bar t \
                                     :when (foo v)) \
               (v) v))",
        "Enter",
    );
    assert!(
        defined.contains(
            ":WHY \"Bad When does not apply now: (FOO V) could not be asked: The function HANOI::FOO is undefined.\""
        ),
        "the button says why: {defined}"
    );
    let inspect = type_in(&mut q, line, "Inspect", "Enter");
    assert!(
        inspect.contains("Inspect could be: Inspect Disks, Inspect Object."),
        "{inspect}"
    );
    let bad = type_in(&mut q, line, "bad when", "Enter");
    assert!(
        bad.contains(
            "Bad When does not apply now: (FOO V) could not be asked: The function HANOI::FOO is undefined."
        ),
        "{bad}"
    );
    let packaged = type_in(
        &mut q,
        focused(&defined),
        "(defpackage \"OTHER\" (:use))",
        "Enter",
    );
    type_in(
        &mut q,
        focused(&packaged),
        "(define-command (other::step-back :applies-to hanoi-viewer) (v) v)",
        "Enter",
    );
    let twins = type_in(&mut q, line, "Step Back", "Enter");
    assert!(
        twins.contains(
            "Step Back could be: Step Back (hanoi::step-back), Step Back (other::step-back)."
        ),
        "{twins}"
    );
    let chosen = type_in(&mut q, line, "other::step-back", "Enter");
    assert!(
        chosen.contains("Step Back does not apply to Listener."),
        "{chosen}"
    );
}

/// `define-ink` and `shade` add inks to the theme, and the page is told
/// their colours (#150); the Hanoi tutorial's shaded disks draw with them.
#[test]
fn inks_are_defined_and_shaded_in_lisp() {
    let (mut q, opened) = hanoi();
    // The listener's new entry: the one whose editor waits with its keys.
    let editor = node_id(
        &opened,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Meta",
    )
    .expect("the listener's input");
    let shaded = type_in(
        &mut q,
        editor,
        "(defun draw-disk (stream disk n x level) \
           (let ((half-width (+ 10 (* 34 (/ disk n)))) (bottom (- 160 (* level 14)))) \
             (with-output-as-presentation (stream disk 'disk) \
               (draw-rectangle* (- x half-width) (- bottom 12) (+ x half-width) bottom \
                                :ink (shade +teal+ (/ disk n)) :corner-radius 3))))",
        "Enter",
    );
    assert!(shaded.contains("(:THEME-INKS ((:TEAL-25 \"#"), "{shaded}");
    assert!(
        shaded.contains(":INK :TEAL-100"),
        "the puzzle redrawn: {shaded}"
    );
    let sky = type_in(
        &mut q,
        focused(&shaded),
        "(define-ink +sky+ :light \"#cfe8f7\" :dark \"#1d2b3a\")",
        "Enter",
    );
    assert!(
        sky.contains("(:THEME-INKS ((:SKY \"#cfe8f7\" \"#1d2b3a\")))"),
        "{sky}"
    );
}

// ---- profiling (#169) ----------------------------------------------------
//
// Not tests but measurements, run by hand: how long a form at the listener
// and a key at the Tower of Hanoi take natively, and, with the `step-profile`
// feature, which Lisp functions the steps went to (`quokka_vm::vm::profile`):
//
//   cargo test --release -p quokka-wasm --features step-profile profile_ -- --ignored --nocapture

// ---------------------------------------------------------------------------
// Help while you type (phase 5 step H)

/// Press KEY (its `key` and `code`, held with MODIFIERS) in editor ID with
/// the caret at AT, and return what the world sent back.
fn press(q: &mut Quokka, id: u64, key: &str, code: &str, modifiers: &str, at: usize) -> String {
    q.post_event(&format!(
        "(:key :target {id} :key {} :code \"{code}\" :modifiers ({modifiers}) :start {at} :end {at})",
        lisp_string(key)
    ));
    settle(q)
}

/// Put TEXT in editor ID, the caret at its end, as typing it would.
fn edit(q: &mut Quokka, id: u64, text: &str) -> String {
    let n = text.chars().count();
    q.post_event(&format!(
        "(:edit :target {id} :text {} :start {n} :end {n})",
        lisp_string(text)
    ));
    settle(q)
}

/// The listener's editors hold Lisp: each announces its syntax, which the
/// page marks delimiters by (#202), and gives the world Tab and Alt-.; the
/// one at the bottom also takes Up on its first line and Down on its last
/// (#200).
#[test]
fn a_listener_editor_announces_its_syntax_and_keys() {
    let (_, first) = listener();
    assert!(
        first.contains(":SYNTAX (:PAIRS \"()\" :QUOTES \"\\\"\" :ESCAPES \"\\\\\" :BARS \"|\""),
        "{first}"
    );
    assert!(first.contains(":BLOCK (\"#|\" \"|#\")"), "{first}");
    assert!(
        first.contains("(\"ArrowUp\" :CARET :FIRST-LINE) (\"ArrowDown\" :CARET :LAST-LINE)"),
        "{first}"
    );
    assert!(first.contains("\"Tab\" \"Alt+.\""), "{first}");
    assert!(
        first.contains("\"Alt+n\" \"Tab\" \"Alt+.\")"),
        "the listener's Enter, not a Lisp editor's as well: {first}"
    );
}

/// Up brings back the forms entered before, newest first; Down goes the
/// other way and ends at what was typed and not sent; Alt-p is Up wherever
/// the caret is. An entry no longer at the bottom stops recalling (#200).
#[test]
fn up_and_down_walk_the_listener_history() {
    let (mut q, first) = listener();
    let one = focused(&first);
    let after = type_in(&mut q, one, "(+ 1 2)", "Enter");
    let two = focused(&after);
    assert!(
        after.contains(&format!(
            "(:SET {one} :KEYS (\"Enter\" \"Meta+Enter\" \"Control+Enter\" \"Tab\" \"Alt+.\"))"
        )),
        "the first entry recalls no more: {after}"
    );
    let after = type_in(&mut q, two, "(* 2 3)", "Enter");
    let three = focused(&after);
    edit(&mut q, three, "(dra");
    let up = press(&mut q, three, "ArrowUp", "ArrowUp", "", 0);
    assert!(up.contains(":TEXT \"(* 2 3)\""), "{up}");
    let up = press(&mut q, three, "π", "KeyP", ":alt", 7);
    assert!(up.contains(":TEXT \"(+ 1 2)\""), "{up}");
    let none = press(&mut q, three, "ArrowUp", "ArrowUp", "", 0);
    assert!(!none.contains(":TEXT"), "nothing older: {none}");
    let down = press(&mut q, three, "ArrowDown", "ArrowDown", "", 7);
    assert!(down.contains(":TEXT \"(* 2 3)\""), "{down}");
    let down = press(&mut q, three, "ArrowDown", "ArrowDown", "", 7);
    assert!(
        down.contains(":TEXT \"(dra\""),
        "what was typed comes back: {down}"
    );
}

/// Tab completes a name: one candidate is inserted, by its hyphenated
/// parts too (`m-v-b`); several open a list under the name, whose keys are
/// the editor's while it is open, and Enter takes the chosen one (#201).
#[test]
fn tab_completes_a_name_from_what_the_package_sees() {
    let (mut q, first) = listener();
    let id = focused(&first);
    edit(&mut q, id, "(m-v-b");
    let one = press(&mut q, id, "Tab", "Tab", "", 6);
    assert!(
        one.contains(":EDIT (1 6 \"multiple-value-bind\" \"m-v-b\")"),
        "{one}"
    );
    edit(&mut q, id, "(mapc");
    let list = press(&mut q, id, "Tab", "Tab", "", 5);
    assert!(list.contains("(:COMPLETIONS "), "{list}");
    assert!(list.contains(&format!(":ANCHOR ({id} 1)")), "{list}");
    assert!(list.contains("\"mapc\""), "{list}");
    assert!(list.contains("\"mapcan\""), "{list}");
    assert!(list.contains("\"Escape\""), "the list's keys: {list}");
    assert!(
        list.contains("\"(mapc function list &rest more)\""),
        "{list}"
    );
    let next = press(&mut q, id, "ArrowDown", "ArrowDown", "", 5);
    assert!(next.contains(":SELECTED T"), "{next}");
    let taken = press(&mut q, id, "Enter", "Enter", "", 5);
    assert!(taken.contains(":EDIT (1 5 \"mapcan\" \"mapc\")"), "{taken}");
    assert!(
        !taken.contains("\"Escape\""),
        "the editor's own keys again: {taken}"
    );
}

/// Tab indents the caret's line, as SLIME does: only on a line already
/// indented right, with the caret past the indentation, does it complete.
/// With a selection it indents every line in it, as one change (#322).
#[test]
fn tab_indents_and_then_completes() {
    let (mut q, first) = listener();
    let id = focused(&first);
    edit(&mut q, id, "(defun f (x)\nbody");
    let indented = press(&mut q, id, "Tab", "Tab", "", 17);
    // From the newline before the line, so that a caret inside the old
    // indentation would end after the new one.
    assert!(
        indented.contains(":EDIT (12 13 \"\n  \" \"\n\")"),
        "{indented}"
    );
    edit(&mut q, id, "(defun f (x)\n  (m-v-b");
    let completed = press(&mut q, id, "Tab", "Tab", "", 21);
    assert!(
        completed.contains(":EDIT (16 21 \"multiple-value-bind\" \"m-v-b\")"),
        "{completed}"
    );
    // A line inside a string is the person's text, and only completes.
    edit(&mut q, id, "(print \"one\ntwo");
    let string = press(&mut q, id, "Tab", "Tab", "", 15);
    assert!(!string.contains(":EDIT"), "{string}");
    let text = "(when x\ny\n   z)";
    edit(&mut q, id, text);
    q.post_event(&format!(
        "(:key :target {id} :key \"Tab\" :code \"Tab\" :modifiers () :start 0 :end {})",
        text.chars().count()
    ));
    let region = settle(&mut q);
    assert!(
        region.contains(":EDIT (0 15 \"(when x\n  y\n  z)\" \"(when x\ny\n   z)\")"),
        "{region}"
    );
    // A line of spaces inside a string keeps them.
    let text = "(print \"a\n   \nb\")";
    edit(&mut q, id, text);
    q.post_event(&format!(
        "(:key :target {id} :key \"Tab\" :code \"Tab\" :modifiers () :start 0 :end {})",
        text.chars().count()
    ));
    let kept = settle(&mut q);
    assert!(
        kept.contains(":EDIT (0 17 \"(print \\\"a\n   \nb\\\")\""),
        "{kept}"
    );
}

/// A name that thousands of names begin with opens a list at once: the
/// shortest are ranked and the rest counted, and the count is of every name
/// that matched (#238). `%handler-case`, the compiler's own special
/// operator, is one of them, and asking what it is no longer signals.
#[test]
fn a_long_list_of_names_is_counted() {
    let (mut q, first) = listener();
    let id = focused(&first);
    edit(&mut q, id, "(quokka::%");
    let list = press(&mut q, id, "Tab", "Tab", "", 10);
    assert!(list.contains("(:COMPLETIONS "), "{list}");
    let more: usize = list
        .split("\"… ")
        .nth(1)
        .and_then(|rest| rest.split(' ').next())
        .and_then(|n| n.parse().ok())
        .unwrap_or_else(|| panic!("a count of the rest: {list}"));
    assert!(more > 1000, "every name that matched is counted: {more}");
    press(&mut q, id, "Escape", "Escape", "", 10);
    edit(&mut q, id, "(quokka::%handler-c");
    let near = press(&mut q, id, "Tab", "Tab", "", 19);
    assert!(near.contains("\"%handler-case\""), "{near}");
    assert!(near.contains("special operator"), "{near}");
    assert!(!near.contains("undefined"), "{near}");
}

/// Alt-. or a Cmd-click on a name opens its definition in the inspector,
/// its source text under the table; a name with two definitions offers a
/// choice under the name (#203).
#[test]
fn a_name_opens_its_definition_in_the_inspector() {
    let (mut q, first) = listener();
    let id = focused(&first);
    edit(&mut q, id, "(mapcar #'car nil)");
    let opened = press(&mut q, id, "≥", "Period", ":alt", 3);
    assert!(opened.contains("\"Inspector · definition\""), "{opened}");
    assert!(opened.contains("(defun mapcar"), "its text: {opened}");
    let after = type_in(
        &mut q,
        id,
        "(progn (defun two-ways () 1) (defclass two-ways () ()))",
        "Enter",
    );
    let next = focused(&after);
    edit(&mut q, next, "(two-ways)");
    q.post_event(&format!("(:point :target {next} :start 3 :end 3)"));
    let menu = settle(&mut q);
    assert!(menu.contains("(:MENU "), "{menu}");
    assert!(menu.contains(&format!(":ANCHOR ({next} 1)")), "{menu}");
    assert!(menu.contains("\"function\""), "{menu}");
    assert!(menu.contains("\"class\""), "{menu}");
}

/// The presentation whose text, as sent, is TEXT in SHOWN: the number of
/// the `(:PRESENTATION ` nearest before it.
fn presentation_before(shown: &str, text: &str) -> u64 {
    let at = shown
        .find(text)
        .unwrap_or_else(|| panic!("{text} is shown: {shown}"));
    let before = &shown[..at];
    let start = before.rfind("(:PRESENTATION ").expect("its presentation") + 15;
    before[start..]
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect::<String>()
        .parse()
        .expect("a number")
}

/// Inspecting a symbol leads to its definition, whose source shows under
/// the table, and *Edit* opens that source in the definition editor, which
/// takes the focus (#321, #324).
#[test]
fn a_symbol_leads_to_its_definition_and_edit_opens_it() {
    let (mut q, first) = listener();
    let shown = type_forms(&mut q, &first, &["(defun hello () 'hi)", "'hello"]);
    let value = presentation_before(&shown, "\"HELLO\"");
    q.post_event(&format!(
        "(:pointer :target {value} :action :down :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    let inspect = node_id(&menu, "BUTTON", " (:LABEL \"Inspect\" :ENABLED T)").expect("Inspect");
    q.post_event(&format!("(:click :target {inspect})"));
    let symbol = settle(&mut q);
    assert!(symbol.contains("\"Inspector · symbol\""), "{symbol}");
    assert!(
        symbol.contains("\"definition       \""),
        "a row for it: {symbol}"
    );
    let row = presentation_before(&symbol, "\"#<QUOKKA-DEBUG:DEFINITION :FUNCTION HELLO>\"");
    q.post_event(&format!(
        "(:pointer :target {row} :action :down :x 1 :y 1 :button 0)"
    ));
    let definition = settle(&mut q);
    assert!(
        definition.contains("\"Inspector · definition\""),
        "{definition}"
    );
    assert!(
        definition.contains("(defun hello () 'hi)"),
        "its source: {definition}"
    );
    // The bar's *Edit* applies to a symbol that names one definition, and
    // still to the definition when it is shown.
    let edit = node_id(&symbol, "BUTTON", " (:LABEL \"Edit\" :ENABLED T)")
        .unwrap_or_else(|| panic!("Edit is in the bar and applies: {symbol}"));
    assert!(
        !definition.contains(&format!("(:SET {edit} :ENABLED NIL)")),
        "Edit still applies: {definition}"
    );
    q.post_event(&format!("(:click :target {edit})"));
    let edited = settle(&mut q);
    assert!(edited.contains("\"Edit · HELLO\""), "{edited}");
    let editor = focused(&edited);
    assert!(
        edited.contains(&format!(
            "(:EDITOR {editor} (:TEXT \"(defun hello () 'hi)\""
        )),
        "the source is in the editor, which has the focus: {edited}"
    );
}

/// A generic function, a function and a standard object, shows its
/// definition and still its slots, its name among them once (#321's review).
#[test]
fn a_generic_function_keeps_its_slots() {
    let (mut q, first) = listener();
    let shown = type_forms(&mut q, &first, &["(defgeneric greet (x))", "#'greet"]);
    let value = presentation_before(&shown, "\"#<");
    q.post_event(&format!(
        "(:pointer :target {value} :action :down :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    let inspect = node_id(&menu, "BUTTON", " (:LABEL \"Inspect\" :ENABLED T)").expect("Inspect");
    q.post_event(&format!("(:click :target {inspect})"));
    let function = settle(&mut q);
    assert!(function.contains("\"definition       \""), "{function}");
    assert!(
        function.contains("\"methods          \""),
        "its slots: {function}"
    );
    assert_eq!(
        function.matches("\"name             \"").count(),
        1,
        "{function}"
    );
}

/// Inspecting a function shows its name and the definition that made it,
/// and Edit in the bar opens that definition in an editor (#321, #324).
#[test]
fn a_function_shows_its_definition() {
    let (mut q, first) = listener();
    let shown = type_forms(&mut q, &first, &["(defun hello () 'hi)", "#'hello"]);
    let value = presentation_before(&shown, "\"#<function HELLO>\"");
    q.post_event(&format!(
        "(:pointer :target {value} :action :down :x 1 :y 1 :button 2)"
    ));
    let menu = settle(&mut q);
    let inspect = node_id(&menu, "BUTTON", " (:LABEL \"Inspect\" :ENABLED T)").expect("Inspect");
    q.post_event(&format!("(:click :target {inspect})"));
    let function = settle(&mut q);
    assert!(function.contains("\"name             \""), "{function}");
    assert!(
        function.contains("\"#<QUOKKA-DEBUG:DEFINITION :FUNCTION HELLO>\""),
        "{function}"
    );
    // *Edit* reaches the function's source from here, with no click on the
    // definition's row first.
    let edit = node_id(&function, "BUTTON", " (:LABEL \"Edit\" :ENABLED T)")
        .unwrap_or_else(|| panic!("Edit applies to a function: {function}"));
    q.post_event(&format!("(:click :target {edit})"));
    let edited = settle(&mut q);
    assert!(edited.contains("\"Edit · HELLO\""), "{edited}");
    assert!(
        edited.contains("(:TEXT \"(defun hello () 'hi)\""),
        "the source is in the editor: {edited}"
    );
}

// ---- the definition editor (#324) ---------------------------------------------

/// The listener's form at the bottom, from the message that made it.
fn listener_input(messages: &str) -> u64 {
    node_id(
        messages,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Meta",
    )
    .unwrap_or_else(|| panic!("the listener's input: {messages}"))
}

/// The button LABEL in the frame of the tile titled TITLE, the tile made in
/// MESSAGES.
fn tile_button(messages: &str, title: &str, label: &str) -> u64 {
    let at = messages
        .find(&format!("\"{title}\""))
        .unwrap_or_else(|| panic!("a tile titled {title}: {messages}"));
    node_id(&messages[at..], "BUTTON", &format!(" (:LABEL \"{label}\""))
        .unwrap_or_else(|| panic!("{label} in the frame of {title}: {messages}"))
}

/// `ed` opens a definition in an editor beside the listener; a change marks
/// the title; Cmd-Enter installs it by running it in the listener, read in
/// the definition's package, which the listener itself does not move to;
/// the editor says which version it made, and a reload keeps it.
#[test]
fn the_definition_editor_installs_on_cmd_enter() {
    let (mut q, first) = listener();
    let shown = type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :shop (:use :common-lisp))",
            "(in-package :shop)",
            "(defun price () 1)",
            "(in-package :cl-user)",
            "(ed 'shop::price)",
        ],
    );
    let input = listener_input(&shown);
    assert!(shown.contains("\"Edit · PRICE\""), "{shown}");
    assert!(shown.contains("\"function in SHOP, version 1\""), "{shown}");
    let editor = focused(&shown);
    let text = "(defun price () 2)";
    let edited = edit(&mut q, editor, text);
    assert!(edited.contains("\"Edit · PRICE · edited\""), "{edited}");
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(
        installed.contains("\"installed: function in SHOP, version 2\""),
        "{installed}"
    );
    assert!(installed.contains("\"Edit · PRICE\""), "{installed}");
    assert!(
        installed.contains("\"from the definition editor\""),
        "the listener shows the install: {installed}"
    );
    assert!(
        installed.contains("\"SHOP> \""),
        "read in SHOP: {installed}"
    );
    assert!(
        !installed.contains("(:FOCUS ") || focused(&installed) == editor,
        "the editor keeps the focus: {installed}"
    );
    let price = type_in(&mut q, input, "(shop::price)", "Enter");
    assert!(price.contains("\"2\""), "{price}");
    assert!(
        !price.contains("\"SHOP> \""),
        "the listener stays in CL-USER: {price}"
    );
    let (mut again, reopened) = reopen(&mut q);
    assert!(
        reopened.contains("\"from the definition editor\""),
        "{reopened}"
    );
    let price = ask(&mut again, &reopened, "(shop::price)");
    assert!(price.contains("\"2\""), "replayed in SHOP: {price}");
    assert!(price.contains("\"CL-USER> \""), "{price}");
}

/// Close asks first while the text has changes not installed, and Revert
/// puts the installed text back; a definition installed from the listener
/// meanwhile is noticed, and Revert takes its text.
#[test]
fn the_definition_editor_keeps_unsaved_text() {
    let (mut q, first) = listener();
    let shown = type_forms(&mut q, &first, &["(defun hello () 'hi)", "(ed 'hello)"]);
    let input = listener_input(&shown);
    let editor = focused(&shown);
    let close = tile_button(&shown, "Edit · HELLO", "Close");
    let revert = tile_button(&shown, "Edit · HELLO", "Revert");
    edit(&mut q, editor, "(defun hello () 'changed)");
    let asked = click(&mut q, close);
    assert!(
        asked.contains("\"Close without installing the changes to HELLO?\""),
        "{asked}"
    );
    let cancel = node_id(&asked, "BUTTON", " (:LABEL \"Cancel\"").expect("Cancel");
    click(&mut q, cancel);
    let reverted = click(&mut q, revert);
    assert!(reverted.contains("\"(defun hello () 'hi)\""), "{reverted}");
    assert!(reverted.contains("\"Edit · HELLO\""), "{reverted}");
    let elsewhere = type_in(&mut q, input, "(defun hello () 'other)", "Enter");
    assert!(
        elsewhere.contains("\"Edit · HELLO · a newer version is installed\""),
        "{elsewhere}"
    );
    let newer = click(&mut q, revert);
    assert!(newer.contains("\"(defun hello () 'other)\""), "{newer}");
    let closed = click(&mut q, close);
    assert!(
        !closed.contains("Close without"),
        "nothing to ask: {closed}"
    );
    assert!(!closed.contains("Edit · HELLO"), "{closed}");
}

// ---- the browser (#325) ---------------------------------------------------------

/// A press on presentation TARGET with the first button.
fn select(q: &mut Quokka, target: u64) -> String {
    q.post_event(&format!(
        "(:pointer :target {target} :action :down :x 1 :y 1 :button 0)"
    ));
    settle(q)
}

/// A listener with a package of a few definitions, and the browser opened
/// from the listener's bar.
fn shop_browser() -> (Quokka, String) {
    let (mut q, first) = listener();
    let browser = node_id(&first, "BUTTON", " (:LABEL \"Browser\"").expect("Browser");
    type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :shop (:use :common-lisp))",
            "(in-package :shop)",
            "(defvar *rate* 2)",
            "(defun price () 1)",
            "(defclass item () ())",
            "(in-package :cl-user)",
        ],
    );
    let opened = click(&mut q, browser);
    (q, opened)
}

/// *Browser* lists the person's systems, none yet, then the packages in
/// no system, chosen since the listener's package is one, and the
/// system's; a press on a package lists its definitions under a heading
/// for each kind, the package's own first; a press on one shows it in the
/// inspector, and the browser's *Edit* opens it in an editor.
#[test]
fn the_browser_lists_packages_and_their_definitions() {
    let (mut q, opened) = shop_browser();
    assert!(opened.contains("(:TITLE T) \"Browser\")"), "{opened}");
    for text in [
        "\"systems\nnone yet\n\"",
        "\"other packages\"",
        "\"the system\"",
        "\"packages\n",
        "\"COMMON-LISP-USER\"",
    ] {
        assert!(opened.contains(text), "{text}: {opened}");
    }
    assert!(
        !opened.contains("\"QUOKKA-UI\""),
        "the system's packages wait to be chosen: {opened}"
    );
    assert!(
        opened.contains("\"No definitions yet.\n"),
        "CL-USER, the listener's package, is selected: {opened}"
    );
    let shop = presentation_before(&opened, "\"SHOP\"");
    let listed = select(&mut q, shop);
    let at = |text: &str| {
        listed
            .find(text)
            .unwrap_or_else(|| panic!("{text}: {listed}"))
    };
    assert!(at("\"package\n") < at("\"variables\n"), "{listed}");
    assert!(at("\"variables\n") < at("\"*RATE*\""), "{listed}");
    assert!(at("\"*RATE*\"") < at("\"classes\n"), "{listed}");
    assert!(at("\"classes\n") < at("\"ITEM\""), "{listed}");
    assert!(at("\"ITEM\"") < at("\"functions\n"), "{listed}");
    assert!(at("\"functions\n") < at("\"PRICE\""), "{listed}");
    let price = presentation_before(&listed, "\"PRICE\"");
    let inspected = select(&mut q, price);
    assert!(
        inspected.contains("\"Inspector · definition\""),
        "{inspected}"
    );
    assert!(inspected.contains("(defun price () 1)"), "{inspected}");
    assert!(
        inspected.contains(" :INK :ACCENT)"),
        "the row is marked where it is: {inspected}"
    );
    assert!(
        !inspected.contains("\"functions\n"),
        "and the column is not drawn again: {inspected}"
    );
    // Pressing the chosen package again keeps the chosen definition.
    select(&mut q, shop);
    let edit = tile_button(&opened, "Browser", "Edit");
    let edited = click(&mut q, edit);
    assert!(edited.contains("\"Edit · PRICE\""), "{edited}");
}

/// A package renamed at the listener is listed under its new name: the
/// columns are cached on the packages' names, which a rename changes and a
/// count of them does not.
#[test]
fn the_browser_sees_a_renamed_package() {
    let (mut q, first) = listener();
    let browser = node_id(&first, "BUTTON", " (:LABEL \"Browser\"").expect("Browser");
    let typed = type_forms(&mut q, &first, &["(defpackage :shop (:use :common-lisp))"]);
    let input = listener_input(&typed);
    let opened = click(&mut q, browser);
    let shop = presentation_before(&opened, "\"SHOP\"");
    select(&mut q, shop);
    let renamed = type_in(&mut q, input, "(rename-package :shop :store)", "Enter");
    assert!(renamed.contains("\"STORE\""), "{renamed}");
}

/// *Add Definition* opens an empty editor in the selected package, and
/// what it installs is listed at once.
#[test]
fn add_definition_opens_an_editor_in_the_package() {
    let (mut q, opened) = shop_browser();
    let add = tile_button(&opened, "Browser", "Add Definition");
    let shop = presentation_before(&opened, "\"SHOP\"");
    select(&mut q, shop);
    let editor_opened = click(&mut q, add);
    assert!(
        editor_opened.contains("\"a new definition, read in SHOP\""),
        "{editor_opened}"
    );
    let editor = focused(&editor_opened);
    let text = "(defun tax () 3)";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(installed.contains("\"Edit · TAX\""), "{installed}");
    assert!(
        installed.contains("\"TAX\""),
        "the browser lists it: {installed}"
    );
}

// ---- systems (#327) -----------------------------------------------------------

/// The command line's editor, in what the environment first showed.
fn command_line(first: &str) -> u64 {
    node_id(
        first,
        "EDITOR",
        " (:TEXT \"\" :START 0 :END 0 :KEYS (\"Enter\" \"Escape\"))",
    )
    .expect("the command line's editor")
}

/// `define-system` names a system's packages, and a package is in one
/// system: naming it in another is an error, and Continue moves it. The
/// browser lists the systems first, a system's packages when it is
/// chosen, the system's own when *the system* is, and the `define-system`
/// under its package's *systems*.
#[test]
fn the_browser_lists_systems_then_the_rest() {
    let (mut q, first) = listener();
    let browser = node_id(&first, "BUTTON", " (:LABEL \"Browser\"").expect("Browser");
    let typed = type_forms(
        &mut q,
        &first,
        &[
            "(use-package :quokka-ui)",
            "(defpackage :cafe (:use :common-lisp))",
            "(defpackage :loose (:use :common-lisp))",
            "(define-system :cafe (:packages :cafe :later) (:documentation \"Coffee.\"))",
        ],
    );
    let checked = at_listener(
        &mut q,
        &typed,
        "(format nil \"~A|~A|~A|~A\" \
           (mapcar #'package-name (system-packages \"Cafe\")) \
           (handler-case (find-system :nope) (error (c) (remove #\\\" (princ-to-string c)))) \
           (handler-case (define-system tea (:packages :cafe)) (error (c) c)) \
           (progn (handler-bind ((error #'continue)) (define-system tea (:packages :cafe))) \
                  (list (system-name (package-system :cafe)) (system-packages :cafe))))",
    );
    assert!(
        checked.contains(
            "(CAFE)|There is no system named nope.|The package CAFE is in the system cafe already, \
             and a package is in one system; it cannot also be in tea.|(tea NIL)"
        ),
        "{checked}"
    );
    // Put CAFE back, by defining CAFE's system again and continuing.
    let back = at_listener(
        &mut q,
        &checked,
        "(handler-bind ((error #'continue)) (define-system :cafe (:packages :cafe :later)))",
    );
    let opened = click(&mut q, browser);
    let cafe = presentation_before(&opened, "\"cafe\"");
    assert!(
        opened.find("\"cafe\"") < opened.find("\"tea\""),
        "in the order they were defined: {opened}"
    );
    assert!(opened.contains("\"LOOSE\""), "in no system: {opened}");
    assert!(!opened.contains("\"CAFE\""), "CAFE is cafe's: {back}");
    // CL-USER, the listener's package, is chosen, and the `define-system`
    // typed there is listed under its heading, the first column's being
    // the other.
    assert_eq!(opened.matches("\"systems\n").count(), 2, "{opened}");
    assert!(
        opened.rfind("\"systems\n") < opened.rfind("\"cafe\""),
        "{opened}"
    );
    // The columns are put back record by record (`updating-output`): the
    // first column's records stay, and only what changed is sent.
    let chosen = select(&mut q, cafe);
    assert!(chosen.contains("\"CAFE\""), "{chosen}");
    let system = presentation_before(&opened, "\"the system\"");
    let own = select(&mut q, system);
    assert!(own.contains("\"QUOKKA-UI\""), "{own}");
    assert!(!own.contains("\"LOOSE\""), "{own}");
}

/// *New System* asks for a name on the command line, says why one cannot
/// be a name and waits for another, and makes the package and the system
/// in the listener, whose package becomes the new one; typed with the
/// command, the name is its argument, and the browser's button asks for
/// it the same way.
#[test]
fn new_system_makes_a_package_and_a_system() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    let asked = type_in(&mut q, line, "New System", "Enter");
    assert!(
        asked.contains("New System: type a new system name."),
        "{asked}"
    );
    let refused = type_in(&mut q, line, "my shop", "Enter");
    assert!(
        refused.contains("cannot name a system: a name is letters and digits, and - . or _ after the first. New System: type a new system name."),
        "{refused}"
    );
    let made = type_in(&mut q, line, "Cafe", "Enter");
    for text in [
        "(defpackage :cafe\n  (:use :common-lisp))\n\n(in-package :cafe)\n\n(quokka-ui:define-system :cafe\n  (:packages :cafe))",
        "\"from New System\"",
        "\"CAFE> \"",
        "\"Edit · \\\"CAFE\\\"\"",
    ] {
        assert!(made.contains(text), "{text}: {made}");
    }
    let typed = type_in(&mut q, line, "new system  cafe ", "Enter");
    assert!(
        typed
            .contains("There is a package named CAFE already. New System: type a new system name."),
        "{typed}"
    );
    let browser = tile_button(&first, "Listener", "Browser");
    let opened = click(&mut q, browser);
    let button =
        node_id(&opened, "BUTTON", " (:LABEL \"New System\" :ENABLED T").expect("New System");
    let pressed = click(&mut q, button);
    assert!(
        pressed.contains("New System: type a new system name."),
        "{pressed}"
    );
    let shop = type_in(&mut q, line, "shop", "Enter");
    assert!(shop.contains("\"SHOP> \""), "{shop}");
}

/// *Start Application* opens a desktop named after the system, laid out by
/// its layout with its main view in `:main`, and shows that desktop when
/// asked again; a system typed that is not one is told on the line, and
/// one with no main view does not apply.
#[test]
fn start_application_opens_the_systems_desktop() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    let typed = type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :cafe (:use :common-lisp :quokka-ui))",
            "(in-package :cafe)",
            "(define-layout cafe-layout () (:side-by-side (:slot :main) (:slot :detail)))",
            "(define-viewer menu () () (:title \"Menu\"))",
            "(define-system :cafe (:packages :cafe) (:main-view menu) (:layout cafe-layout))",
            "(define-system :plain (:packages))",
        ],
    );
    assert!(typed.contains("\"CAFE> \""), "{typed}");
    let asked = type_in(&mut q, line, "Start Application", "Enter");
    assert!(
        asked.contains("Start Application: type or click a system."),
        "{asked}"
    );
    let wrong = type_in(&mut q, line, "tea", "Enter");
    assert!(
        wrong.contains(
            "There is no system named \\\"tea\\\". Start Application: type or click a system."
        ),
        "{wrong}"
    );
    let plain = type_in(&mut q, line, "plain", "Enter");
    assert!(
        plain.contains("Start Application does not apply now: the system has no main view."),
        "{plain}"
    );
    let started = type_in(&mut q, line, "start application cafe", "Enter");
    for text in ["\"Menu\"", "\"Detail\"", "\"cafe\""] {
        assert!(started.contains(text), "{text}: {started}");
    }
    type_in(&mut q, line, "Previous Desktop", "Enter");
    type_in(&mut q, line, "Start Application cafe", "Enter");
    let back = type_in(&mut q, line, "Previous Desktop", "Enter");
    let named = at_listener(
        &mut q,
        &back,
        "(list (mapcar #'desktop-name (desktops)) (system-name (find-system 'cafe)))",
    );
    assert!(
        named.contains("((\\\"Desktop 1\\\" \\\"cafe\\\") \\\"cafe\\\")"),
        "one desktop for the application: {named}"
    );
}

// ---- commits, rolling back and save points (#328) ---------------------------

/// The browser marks a system's definitions until they are committed;
/// *History* lists what changed since the last commit and the commits;
/// *Commit* asks for a message and commits in the listener, where a reload
/// makes the commit again; *Roll Back* on a commit asks first, saying what
/// it puts back and removes, then does it in the listener, and leaves a
/// variable's value alone.
#[test]
fn a_system_is_committed_and_rolled_back() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    let typed = type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :cafe (:use :common-lisp :quokka-ui))",
            "(in-package :cafe)",
            "(define-system :cafe (:packages :cafe))",
            "(defun price (x) (* x 2))",
            "(defvar *stock* (list 1 2))",
        ],
    );
    let browser = tile_button(&first, "Listener", "Browser");
    let opened = click(&mut q, browser);
    assert!(typed.contains("(:UNCOMMITTED 4)"), "{typed}");
    assert!(opened.contains("\"* not committed yet\n"), "{opened}");
    assert!(
        opened.contains("(:LABEL \"History\" :ENABLED T"),
        "{opened}"
    );
    let history = type_in(&mut q, line, "History", "Enter");
    for text in [
        "\"History of cafe\"",
        "\"Not committed yet\n",
        "\"price\"",
        "\"None yet. Commit keeps the definitions",
        "\"None: this world is kept nowhere",
    ] {
        assert!(history.contains(text), "{text}: {history}");
    }
    let committed = type_in(&mut q, line, "Commit First version", "Enter");
    for text in [
        "(quokka-ui:commit-system \\\"cafe\\\" \\\"First version\\\")",
        "\"from Commit\"",
        "\"Changed since commit 1\n",
        "\"Nothing has changed since the last commit.\n",
        // For the start page, which says it beside the world's name.
        "(:UNCOMMITTED 0)",
    ] {
        assert!(committed.contains(text), "{text}: {committed}");
    }
    assert!(!committed.contains("undefined"), "{committed}");
    let again = type_in(&mut q, line, "Commit Again", "Enter");
    assert!(
        again.contains(
            "Commit Changes does not apply now: nothing has changed since the last commit."
        ),
        "{again}"
    );
    let changed = type_forms(
        &mut q,
        &typed,
        &["(defun price (x) (* x 3))", "(defun tax (x) (/ x 10))"],
    );
    assert!(changed.contains("\"tax\""), "{changed}");
    type_forms(&mut q, &changed, &["(setq *stock* (list 9))"]);
    // The history was drawn again for the new definitions, the commit's
    // row with it: its number is found in the whole surface.
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    let commit = presentation_of(&whole, "First version");
    let asking = type_in(&mut q, line, "Roll Back", "Enter");
    assert!(asking.contains("Roll Back: click a commit."), "{asking}");
    let asked = select(&mut q, commit);
    assert!(
        asked.contains(
            "Roll cafe back to commit 1, \\\"First version\\\"? Put back as the commit has it: \
             price. Removed, made since: tax. Your data stays as it is"
        ),
        "{asked}"
    );
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Roll Back\" :ENABLED T").expect("yes");
    let done = click(&mut q, yes);
    for text in [
        "(quokka-ui:roll-back-system \\\"cafe\\\" 1)",
        "cafe is as it was at commit 1: 1 definition put back, 1 removed.",
    ] {
        assert!(done.contains(text), "{text}: {done}");
    }
    assert!(!done.contains("undefined"), "{done}");
    // The rollback ran in an entry put above the form waiting at the
    // bottom, whose editor is the one it was.
    let checked = at_listener(
        &mut q,
        &whole,
        "(list (price 1) (fboundp 'tax) *stock* (system-changes :cafe))",
    );
    assert!(checked.contains("(2 NIL (9) NIL)"), "{checked}");
    // A reload replays the listener's forms, the commit and the rollback
    // among them.
    let (mut again, shown) = reopen(&mut q);
    let replayed = ask(
        &mut again,
        &shown,
        "(list (mapcar #'quokka-ui:commit-message (quokka-ui:system-commits :cafe)) (cafe::price 1))",
    );
    assert!(
        replayed.contains("((\\\"First version\\\") 2)"),
        "{replayed}"
    );
}

/// A command that fills the heap is reported in the viewer, as one that
/// signals an error is (#329). A full heap is a `storage-condition` and no
/// `error`, and it ended the command loop, which was started again without a
/// word on the screen.
#[test]
fn a_command_that_fills_the_heap_says_so() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    type_forms(
        &mut q,
        &first,
        &["(quokka-ui:define-command (fill-up :label \"Fill Up\") () (make-array 100000000000))"],
    );
    let told = type_in(&mut q, line, "Fill Up", "Enter");
    assert!(told.contains("out of heap"), "{told}");
    let output = q.take_output();
    assert!(!output.contains("out of heap"), "{output}");
    // So is a viewer that fills it as it is drawn, in its own tile.
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    type_forms(
        &mut q,
        &whole,
        &[
            "(quokka-ui:define-viewer greedy () ())",
            "(defmethod quokka-ui:display-viewer ((v greedy) stream) (make-array 100000000000))",
        ],
    );
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    let told = at_listener(&mut q, &whole, "(quokka-ui:open-viewer 'greedy)");
    assert!(told.contains("out of heap"), "{told}");
    let output = q.take_output();
    assert!(!output.contains("out of heap"), "{output}");
}

/// *Export As Web Page cafe* sends the page the files to make a web page of
/// (#329), once the system has a main view to show, and the command line says
/// how the page says it went. Nothing is made again by a reload.
#[test]
fn a_system_is_sent_to_become_a_web_page() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :cafe (:use :common-lisp :quokka-ui))",
            "(in-package :cafe)",
            "(define-system :cafe (:packages :cafe))",
        ],
    );
    let refused = type_in(&mut q, line, "Export As Web Page cafe", "Enter");
    assert!(!refused.contains("(:EXPORT-PAGE"), "{refused}");
    assert!(refused.contains("the system has no main view"), "{refused}");
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    type_forms(
        &mut q,
        &whole,
        &[
            "(define-viewer cafe-viewer () ())",
            "(define-system :cafe (:packages :cafe) (:main-view cafe-viewer))",
        ],
    );
    let locked = type_in(&mut q, line, "Export As Web Page cafe", "Enter");
    let sent = "(:EXPORT-PAGE \"cafe.html\" \"cafe\" NIL (\"cafe/system.lisp\" ";
    assert!(locked.contains(sent), "{locked}");
    assert!(locked.contains("Making cafe.html."), "{locked}");
    let open = type_in(&mut q, line, "Export As Open Web Page cafe", "Enter");
    assert!(
        open.contains("(:EXPORT-PAGE \"cafe.html\" \"cafe\" T ("),
        "{open}"
    );
    q.post_event("(:page-exported :file \"cafe.html\" :problem nil)");
    let said = settle(&mut q);
    assert!(said.contains("cafe.html is saved."), "{said}");
    q.post_event("(:page-exported :file \"cafe.html\" :problem \"no function BEAN\")");
    let said = settle(&mut q);
    assert!(
        said.contains("cafe.html could not be made: no function BEAN"),
        "{said}"
    );
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    let typed = at_listener(&mut q, &whole, "(export-as-web-page :cafe)");
    assert!(typed.contains(sent), "{typed}");
    let (_, shown) = reopen(&mut q);
    assert!(!shown.contains("(:EXPORT-PAGE"), "{shown}");
}

/// *Export System cafe* gives the page the system's files to save as one
/// archive (#329), and tells why when something in it cannot be exported. A
/// form of the listener's that exported is run again by a reload, which
/// writes the files again and saves nothing on the person's disk.
#[test]
fn a_system_is_exported_from_the_command_line() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :cafe (:use :common-lisp :quokka-ui))",
            "(in-package :cafe)",
            "(define-system :cafe (:packages :cafe))",
            "(defvar *menu* (list 1 2))",
            "(save-with-value *menu*)",
        ],
    );
    let exported = type_in(&mut q, line, "Export System cafe", "Enter");
    for text in [
        "(:DOWNLOAD-FILES \"cafe.zip\" (\"cafe/system.lisp\" ",
        "(\"cafe/cafe.lisp\" \"(defpackage :cafe",
        "(\"cafe/values.lisp\" \"(in-package #:cafe)\n\n(setf *menu* '(1 2))\n\")",
    ] {
        assert!(exported.contains(text), "{text}: {exported}");
    }
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    let typed = at_listener(&mut q, &whole, "(length (export-system :cafe))");
    assert!(typed.contains("(:DOWNLOAD-FILES"), "{typed}");
    let (mut again, shown) = reopen(&mut q);
    assert!(!shown.contains("(:DOWNLOAD-FILES"), "{shown}");
    let files = ask(&mut again, &shown, "(quokka-env:image-files)");
    assert!(files.contains("cafe/values.lisp"), "{files}");
    let set = ask(&mut again, &files, "(setq *menu* (list (lambda () 1)))");
    assert!(set.contains("#<function"), "{set}");
    let line = command_line(&{
        again.post_event("(:resend)");
        settle(&mut again)
    });
    let why = type_in(&mut again, line, "Export System cafe", "Enter");
    assert!(why.contains("element 0"), "{why}");
    assert!(!why.contains("(:DOWNLOAD-FILES"), "{why}");
}

/// The page tells the world its save points in an event, and the history
/// viewer lists them apart from the commits; *Save Point* asks for a name
/// and asks the page to keep one, and *Restore Save Point* asks first, then
/// asks the page to bring the world back.
#[test]
fn save_points_are_asked_of_the_page() {
    let (mut q, first) = listener();
    let line = command_line(&first);
    let refused = type_in(&mut q, line, "Save Point", "Enter");
    assert!(
        refused.contains(
            "Save Point does not apply now: this world is kept nowhere, so nothing could keep a save point."
        ),
        "{refused}"
    );
    q.post_event("(:save-points :kept t :points ((\"s1\" \"Before the change\" 1766224800000)))");
    settle(&mut q);
    let history = type_in(&mut q, line, "History", "Enter");
    for text in [
        "\"Systems\n",
        "\"Save points\n",
        "\"Before the change\"",
        "\"◆ \"",
    ] {
        assert!(history.contains(text), "{text}: {history}");
    }
    let named = type_in(&mut q, line, "Save Point Tidy", "Enter");
    assert!(named.contains("(:SAVE-POINT \"Tidy\")"), "{named}");
    let point = presentation_before(&history, "\"Before the change\"");
    let asking = type_in(&mut q, line, "Restore Save Point", "Enter");
    assert!(asking.contains("click a save point."), "{asking}");
    let asked = select(&mut q, point);
    assert!(
        asked.contains("Bring back the whole world as it was at \\\"Before the change\\\""),
        "{asked}"
    );
    let yes = node_id(
        &asked,
        "BUTTON",
        " (:LABEL \"Restore Save Point\" :ENABLED T",
    )
    .expect("yes");
    let restoring = click(&mut q, yes);
    assert!(
        restoring.contains("(:RESTORE-SAVE-POINT \"s1\")"),
        "{restoring}"
    );
}

// ---- tiles resized by dragging (#337) ----------------------------------------

/// What the listener prints for FORM, a string written `"<label> ... end"`:
/// the words between.
fn words_between(printed: &str, label: &str) -> Vec<String> {
    let start = printed.rfind(label).expect(label) + label.len();
    let end = start + printed[start..].find(" end").expect("end");
    printed[start..end]
        .split_whitespace()
        .map(String::from)
        .collect()
}

/// When a drag of the gap between two tiles ends, the page sends every
/// part's size and the first tile of each part; the world makes the sizes
/// the split's weights, so that the next layout it sends has them. An
/// event naming a split the layout no longer has changes nothing, and the
/// page is sent the layout as it is, so that it shows what the world has.
#[test]
fn a_dragged_split_keeps_its_sizes() {
    let (mut q, first) = listener();
    let opened = at_listener(&mut q, &first, "(quokka-env:browse)");
    let printed = at_listener(
        &mut q,
        &opened,
        "(format nil \"tiles ~{~A~^ ~} end\" (mapcar #'quokka::%layout-first-tile (cddr quokka::*surface*)))",
    );
    let tiles = words_between(&printed, "tiles ");
    assert_eq!(tiles.len(), 2, "{printed}");
    let weights = "(format nil \"weights ~{~A~^ ~} end\" (mapcar #'car (cddr quokka::*surface*)))";

    q.post_event(&format!(
        "(:split-sizes :tiles ({} {}) :sizes (300 700))",
        tiles[0], tiles[1]
    ));
    let kept = settle(&mut q);
    assert!(
        !kept.contains("(:LAYOUT"),
        "the page has the sizes already: {kept}"
    );
    let printed = at_listener(&mut q, &printed, weights);
    assert_eq!(
        words_between(&printed, "weights "),
        ["300", "700"],
        "{printed}"
    );

    q.post_event(&format!(
        "(:split-sizes :tiles ({} 999999) :sizes (100 900))",
        tiles[0]
    ));
    let refused = settle(&mut q);
    assert!(
        refused.contains("(:LAYOUT (:SPLIT :VERTICAL"),
        "the world's layout again: {refused}"
    );
    assert!(refused.contains("(300 (:TILE"), "{refused}");
    q.post_event(&format!(
        "(:split-sizes :tiles ({} {}) :sizes (0 -5))",
        tiles[0], tiles[1]
    ));
    settle(&mut q);
    let printed = at_listener(&mut q, &printed, weights);
    assert_eq!(
        words_between(&printed, "weights "),
        ["300", "700"],
        "{printed}"
    );

    // A split inside a part of another: the listener's tile, split again,
    // is found by its own first tiles, and the outer split keeps its sizes.
    let split = at_listener(
        &mut q,
        &printed,
        "(progn (quokka-ui:open-viewer 'quokka::help-viewer) (values))",
    );
    let inner = "(cddr (cadr (third quokka::*surface*)))";
    let printed = at_listener(
        &mut q,
        &split,
        &format!(
            "(format nil \"inner ~{{~A~^ ~}} end\" (mapcar #'quokka::%layout-first-tile {inner}))"
        ),
    );
    let nested = words_between(&printed, "inner ");
    assert_eq!(nested.len(), 2, "{printed}");
    q.post_event(&format!(
        "(:split-sizes :tiles ({} {}) :sizes (120 180))",
        nested[0], nested[1]
    ));
    settle(&mut q);
    let printed = at_listener(
        &mut q,
        &printed,
        &format!("(format nil \"both ~{{~A~^ ~}} ~{{~A~^ ~}} end\" (mapcar #'car {inner}) (mapcar #'car (cddr quokka::*surface*)))"),
    );
    assert_eq!(
        words_between(&printed, "both "),
        ["120", "180", "300", "700"],
        "{printed}"
    );
}

// ---- a package as text (#334) -------------------------------------------------

/// The text SHOP opens as, from `shop_browser`'s definitions.
const SHOP_TEXT: &str = "(defpackage :shop (:use :common-lisp))\n\n(in-package #:shop)\n\n\
                         (defvar *rate* 2)\n\n(defun price () 1)\n\n(defclass item () ())\n";

/// The browser with SHOP chosen and opened as text: the world, what
/// opening it showed, and the text's editor.
fn shop_text() -> (Quokka, String, u64) {
    let (mut q, opened) = shop_browser();
    let shop = presentation_before(&opened, "\"SHOP\"");
    select(&mut q, shop);
    let open = tile_button(&opened, "Browser", "Open as Text");
    let text = click(&mut q, open);
    let editor = focused(&text);
    (q, text, editor)
}

/// A package of a person's opens as one text, the file it would be, with
/// a margin naming each definition's stretch and its version.
#[test]
fn a_package_opens_as_text_with_a_margin() {
    let (_, text, _) = shop_text();
    assert!(text.contains("\"SHOP as text\""), "{text}");
    assert!(text.contains(&lisp_string(SHOP_TEXT)), "{text}");
    assert!(
        text.contains(
            ":MARGIN ((0 \"SHOP v1\") (40 \"\") (61 \"*RATE* v1\") (80 \"PRICE v1\") (100 \"ITEM v1\"))"
        ),
        "{text}"
    );
    assert!(text.contains("\"4 definitions in SHOP\""), "{text}");
}

/// Installing runs only what changed, as one listener entry in the
/// package: each changed definition becomes its next version, a new one
/// is made, and its place in the text becomes its place in the package.
#[test]
fn installing_a_package_text_runs_what_changed() {
    let (mut q, _, editor) = shop_text();
    let changed = SHOP_TEXT.replace(
        "(defun price () 1)",
        "(defun price () 5)\n\n;; Tax on one.\n(defun tax () 3)",
    );
    edit(&mut q, editor, &changed);
    let installed = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        changed.chars().count(),
    );
    assert!(
        installed.contains(&lisp_string(
            "(defun price () 5)\n\n;; Tax on one.\n(defun tax () 3)\n\n\
             (quokka-debug:order-definitions '((:variable *rate*) (:function price) \
             (:function tax) (:class item)))"
        )),
        "only the changed stretches, then the order: {installed}"
    );
    assert!(
        installed.contains("\"from the text of SHOP\""),
        "{installed}"
    );
    assert!(
        installed.contains("\"installed: 5 definitions in SHOP\""),
        "{installed}"
    );
    assert!(installed.contains("\"PRICE v2\""), "{installed}");
    assert!(installed.contains("\"TAX v1\""), "{installed}");
    let again = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        changed.chars().count(),
    );
    assert!(
        again.contains("\"Nothing to install: the text is what the world has.\""),
        "{again}"
    );
}

/// A definition typed in another package is shown with its names as this
/// package reads them, which is not the text it has; installing does not
/// take that for a change, or a `defparameter` would lose its data (#341).
#[test]
fn a_definition_typed_elsewhere_is_no_change() {
    let (mut q, opened) = shop_browser();
    q.post_event("(:resend)");
    let whole = settle(&mut q);
    let till = at_listener(&mut q, &whole, "(defparameter shop::*till* (list 1))");
    assert!(till.contains("SHOP::*TILL*"), "{till}");
    let shop = presentation_before(&opened, "\"SHOP\"");
    select(&mut q, shop);
    let open = tile_button(&opened, "Browser", "Open as Text");
    let text = click(&mut q, open);
    assert!(text.contains("*till* (list 1))"), "{text}");
    let installed = press(&mut q, focused(&text), "Enter", "Enter", ":meta", 0);
    assert!(
        installed.contains("\"Nothing to install: the text is what the world has.\""),
        "{installed}"
    );
}

/// A stretch taken out of the text removes its definition, after asking.
#[test]
fn taking_a_stretch_out_removes_its_definition() {
    let (mut q, _, editor) = shop_text();
    let without = SHOP_TEXT.replace("(defvar *rate* 2)\n\n", "");
    edit(&mut q, editor, &without);
    let asked = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        without.chars().count(),
    );
    assert!(
        asked.contains("\"Install, and remove *RATE* from the world?\""),
        "{asked}"
    );
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Install\" :ENABLED T").expect("yes");
    let removed = click(&mut q, yes);
    assert!(
        removed.contains(&lisp_string(
            "(quokka-debug:remove-definition '*rate* :variable)"
        )),
        "{removed}"
    );
    assert!(
        removed.contains("\"installed: 3 definitions in SHOP\""),
        "{removed}"
    );
}

/// A stretch moved changes the package's order: nothing changed is run
/// again, and the text made again from the world (Revert) keeps the order.
#[test]
fn moving_a_stretch_changes_the_order() {
    let (mut q, text, editor) = shop_text();
    let revert = tile_button(&text, "SHOP as text", "Revert");
    let moved = SHOP_TEXT.replace("\n\n(defclass item () ())", "").replace(
        "(defvar *rate* 2)",
        "(defclass item () ())\n\n(defvar *rate* 2)",
    );
    edit(&mut q, editor, &moved);
    let installed = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        moved.chars().count(),
    );
    assert!(
        installed.contains(&lisp_string(
            "(quokka-debug:order-definitions '((:class item) (:variable *rate*) (:function price)))"
        )),
        "the order alone: {installed}"
    );
    edit(&mut q, editor, "scribbled over");
    let reverted = click(&mut q, revert);
    assert!(reverted.contains(&lisp_string(&moved)), "{reverted}");
}

/// A definition changed at the listener after the text was made, and not
/// changed in the text, is left alone by an install of another change:
/// running the text shown would undo it without a word.
#[test]
fn installing_a_package_text_keeps_a_change_made_elsewhere() {
    let (mut q, first) = listener();
    let browser = node_id(&first, "BUTTON", " (:LABEL \"Browser\"").expect("Browser");
    let typed = type_forms(
        &mut q,
        &first,
        &[
            "(defpackage :shop (:use :common-lisp))",
            "(in-package :shop)",
            "(defun price () 1)",
            "(defun tax () 2)",
            "(in-package :cl-user)",
        ],
    );
    let input = listener_input(&typed);
    let opened = click(&mut q, browser);
    let shop = presentation_before(&opened, "\"SHOP\"");
    select(&mut q, shop);
    let open = tile_button(&opened, "Browser", "Open as Text");
    let shown = click(&mut q, open);
    let editor = focused(&shown);
    let elsewhere = type_in(&mut q, input, "(defun shop::price () 9)", "Enter");
    assert!(
        elsewhere.contains("\"SHOP as text · changed elsewhere since\""),
        "{elsewhere}"
    );
    let text = "(defpackage :shop (:use :common-lisp))\n\n(in-package #:shop)\n\n\
                (defun price () 1)\n\n(defun tax () 3)\n";
    edit(&mut q, editor, text);
    let installed = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        text.chars().count(),
    );
    assert!(
        installed.contains(&lisp_string("(defun tax () 3)")),
        "only TAX: {installed}"
    );
    assert!(
        installed.contains("\"installed: 3 definitions in SHOP\""),
        "{installed}"
    );
    assert!(
        installed.contains("changed elsewhere since"),
        "the title still says so: {installed}"
    );
}

/// A form that defines nothing is refused, before anything runs: it would
/// have no place among the world's definitions.
#[test]
fn a_package_text_holds_only_definitions() {
    let (mut q, _, editor) = shop_text();
    let text = format!("{SHOP_TEXT}\n(print 1)\n");
    edit(&mut q, editor, &text);
    let refused = press(
        &mut q,
        editor,
        "Enter",
        "Enter",
        ":meta",
        text.chars().count(),
    );
    assert!(
        refused.contains(
            "\"(print 1) defines nothing, and a package's text holds only definitions.\""
        ),
        "{refused}"
    );
}

/// *New Definition* opens an empty editor, and the first install makes it
/// the editor of what its text defined.
#[test]
fn a_new_definition_becomes_what_it_defines() {
    let (mut q, first) = listener();
    let new = node_id(&first, "BUTTON", " (:LABEL \"New Definition\"").expect("New Definition");
    let opened = click(&mut q, new);
    assert!(opened.contains("\"New definition\""), "{opened}");
    let editor = focused(&opened);
    let text = "(defun fresh () 3)";
    edit(&mut q, editor, text);
    let installed = press(&mut q, editor, "Enter", "Enter", ":meta", text.len());
    assert!(installed.contains("\"Edit · FRESH\""), "{installed}");
    assert!(
        installed.contains("\"installed: function in COMMON-LISP-USER, version 1\""),
        "{installed}"
    );
}

/// A key at the puzzle changes the title, and at the first move whether
/// Back applies: the frame's records are kept and given the new text and
/// state, never made again (#169).
#[test]
fn a_key_changes_the_frame_in_place() {
    let (mut q, opened) = hanoi();
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    let press = |q: &mut Quokka| {
        q.post_event(&format!(
            "(:key :target {tile} :key \"ArrowRight\" :code \"ArrowRight\" :modifiers ())"
        ));
        settle(q)
    };
    let first = press(&mut q);
    assert!(
        first.contains(":TEXT \"Tower of Hanoi · move 1 of 15\")"),
        "{first}"
    );
    assert!(first.contains(":ENABLED T)"), "Back now applies: {first}");
    assert!(!first.contains("(:BUTTON "), "no new button: {first}");
    let second = press(&mut q);
    assert!(
        second.contains(":TEXT \"Tower of Hanoi · move 2 of 15\")"),
        "{second}"
    );
    assert!(!second.contains(":ENABLED"), "no button changed: {second}");
    assert!(!second.contains("(:BUTTON "), "no new button: {second}");
}

/// "After one move is one disk" (the tutorial, section 6). Move 1 takes the
/// smallest disk from the top of the first peg to the middle one, which
/// changes its place in the drawing as well as its coordinates: the disk
/// is the same record with a new place, and one record is moved to put the
/// drawing back in order (the page draws in document order, so a disk
/// must come after its peg). Nothing else of the picture is sent again.
#[test]
fn a_move_sends_one_disk() {
    let (mut q, opened) = hanoi();
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    q.post_event(&format!(
        "(:key :target {tile} :key \"ArrowRight\" :code \"ArrowRight\" :modifiers ())"
    ));
    let moved = settle(&mut q);
    assert_eq!(moved.matches("(:REMOVE ").count(), 1, "{moved}");
    assert_eq!(moved.matches("(:INSERT ").count(), 1, "{moved}");
    assert!(
        moved.matches("(:SHAPE ").count() <= 1,
        "one record moved, no more: {moved}"
    );
    assert!(moved.contains(":X 131.5"), "the disk's new place: {moved}");
}

/// The tutorial's section 2: a result is a presentation, and dragged into
/// an editor it is written there, quoted, since what is in the editor is
/// code (#274), and spaced from the token before it. After a quote that is
/// there already it gets no second one, a number needs none, and the
/// command line, which holds no Lisp, gets the text alone.
#[test]
fn a_presentation_dropped_in_an_editor_is_written_there() {
    let (mut q, first) = listener();
    let shown = type_in(&mut q, focused(&first), "(list 1 2 'a)", "Enter");
    let value = node_id(&shown, "PRESENTATION", "").expect("the value");
    let editor = focused(&shown);
    q.post_event(&format!(
        "(:edit :target {editor} :text \"(length\" :start 7 :end 7)"
    ));
    settle(&mut q);
    q.post_event(&format!(
        "(:drop :target {editor} :source {value} :start 7)"
    ));
    let dropped = settle(&mut q);
    assert!(
        dropped.contains(":EDIT (7 7 \" '(1 2 A)\" \"\")"),
        "{dropped}"
    );
    edit(&mut q, editor, "(length '");
    q.post_event(&format!(
        "(:drop :target {editor} :source {value} :start 9)"
    ));
    let quoted = settle(&mut q);
    assert!(quoted.contains(":EDIT (9 9 \"(1 2 A)\" \"\")"), "{quoted}");
    let line = command_line(&first);
    q.post_event(&format!("(:drop :target {line} :source {value} :start 0)"));
    let command = settle(&mut q);
    assert!(
        command.contains(":EDIT (0 0 \"(1 2 A)\" \"\")"),
        "{command}"
    );
    edit(&mut q, editor, "");
    let shown = type_in(&mut q, editor, "(+ 40 2)", "Enter");
    let number = node_id(&shown, "PRESENTATION", "").expect("the number");
    let next = focused(&shown);
    q.post_event(&format!("(:drop :target {next} :source {number} :start 0)"));
    let plain = settle(&mut q);
    assert!(plain.contains(":EDIT (0 0 \"42\" \"\")"), "{plain}");
    // A symbol: quoted as an argument, and not as the name of a call.
    let shown = type_in(&mut q, next, "'solve", "Enter");
    let symbol = node_id(&shown, "PRESENTATION", "").expect("the symbol");
    let last = focused(&shown);
    edit(&mut q, last, "(");
    q.post_event(&format!("(:drop :target {last} :source {symbol} :start 1)"));
    let call = settle(&mut q);
    assert!(call.contains(":EDIT (1 1 \"SOLVE\" \"\")"), "{call}");
    edit(&mut q, last, "(list ");
    q.post_event(&format!("(:drop :target {last} :source {symbol} :start 6)"));
    let argument = settle(&mut q);
    assert!(
        argument.contains(":EDIT (6 6 \"'SOLVE\" \"\")"),
        "{argument}"
    );
}

/// Forms entered at the listener, one after another.
#[test]
#[ignore]
fn profile_listener_round_trips() {
    let (mut q, first) = listener();
    let mut at = focused(&first);
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    for i in 0..400 {
        let after = type_in(&mut q, at, &format!("(+ 1 {i})"), "Enter");
        at = focused(&after);
    }
    eprintln!("400 round trips: {:?}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(120));
}

/// The text of a variable that holds 300 objects, each needed twice (#329).
#[test]
#[ignore]
fn profile_exporting_values() {
    let (mut q, first) = listener();
    type_forms(
        &mut q,
        &first,
        &[
            "(defclass level () ((name :initarg :name) (next :initform nil)))",
            "(defmethod make-load-form ((l level) &optional e) (make-load-form-saving-slots l :environment e))",
            "(defvar *a* (loop for i below 300 collect (make-instance 'level :name i)))",
            "(defvar *b* (reverse *a*))",
        ],
    );
    q.post_event("(:resend)");
    let shown = settle(&mut q);
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    let after = at_listener(
        &mut q,
        &shown,
        "(length (quokka::%values-text '(*a* *b*) *package* (list *package*)))",
    );
    eprintln!("300 objects exported: {:?}\n{after}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(60));
}

/// Forms entered at the listener with the Tower of Hanoi open beside it, as
/// the tutorial's section 8 types them (#235).
#[test]
#[ignore]
fn profile_listener_round_trips_beside_hanoi() {
    let (mut q, opened) = hanoi();
    let mut messages = opened;
    for i in 0..20 {
        messages = at_listener(&mut q, &messages, &format!("(+ 1 {i})"));
    }
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    for i in 0..400 {
        messages = at_listener(&mut q, &messages, &format!("(+ 1 {i})"));
    }
    eprintln!("400 round trips beside Hanoi: {:?}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(120));
}

/// Packages chosen in the browser, `COMMON-LISP` and `QUOKKA-UI` in turn
/// (#325).
#[test]
#[ignore]
fn profile_browser_packages() {
    let (mut q, first) = shop_browser();
    let system = presentation_before(&first, "\"the system\"");
    let opened = select(&mut q, system);
    let common = presentation_before(&opened, "\"COMMON-LISP\"");
    let ui = presentation_before(&opened, "\"QUOKKA-UI\"");
    select(&mut q, common);
    select(&mut q, ui);
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    for _ in 0..3 {
        select(&mut q, common);
        select(&mut q, ui);
    }
    eprintln!("6 packages chosen: {:?}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(60));
}

/// The right and left arrows pressed at the Tower of Hanoi.
#[test]
#[ignore]
fn profile_hanoi_keys() {
    let (mut q, opened) = hanoi();
    let tile = node_id(&opened, "TILE", " (:KEYS").expect("tile");
    let press = |q: &mut Quokka, key: &str| {
        q.post_event(&format!(
            "(:key :target {tile} :key \"{key}\" :code \"{key}\" :modifiers ())"
        ));
        settle(q)
    };
    for _ in 0..20 {
        press(&mut q, "ArrowRight");
        press(&mut q, "ArrowLeft");
    }
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    for _ in 0..200 {
        press(&mut q, "ArrowRight");
        press(&mut q, "ArrowLeft");
    }
    eprintln!("400 keys: {:?}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(120));
}

/// A key at a list of a hundred rows, each a presentation, a text and a
/// button, as the Rolodex draws its cards (#231): phase 6's target is
/// under 50 ms an event.
#[test]
#[ignore]
fn profile_hundred_rows() {
    let (mut q, first) = listener();
    let made = type_in(
        &mut q,
        focused(&first),
        "(defpackage :rows (:use :common-lisp :quokka-ui))",
        "Enter",
    );
    let entered = type_in(&mut q, focused(&made), "(in-package :rows)", "Enter");
    let opened = type_in(
        &mut q,
        focused(&entered),
        "(progn (define-viewer rows () ((marked :initform 0 :accessor marked))) \
           (define-command (down :applies-to rows :keys (:arrow-down)) (v) \
             (setf (marked v) (rem (+ (marked v) 1) 100))) \
           (define-command (row :applies-to rows :label \"Row\") (v) v) \
           (defmethod display-viewer ((v rows) stream) \
             (dotimes (row 100) \
               (present row 'integer :stream stream) \
               (format stream \" ~A ~A\" (if (eql row (marked v)) \"<\" \" \") \"text\") \
               (command-button stream 'row) \
               (terpri stream))) \
           (open-viewer 'rows))",
        "Enter",
    );
    let tile = node_id(&opened, "TILE", " (:KEYS").unwrap_or_else(|| panic!("{opened}"));
    let press = |q: &mut Quokka| {
        q.post_event(&format!(
            "(:key :target {tile} :key \"ArrowDown\" :code \"ArrowDown\" :modifiers ())"
        ));
        settle(q)
    };
    for _ in 0..5 {
        press(&mut q);
    }
    #[cfg(feature = "step-profile")]
    quokka_vm::vm::profile::reset();
    let start = std::time::Instant::now();
    for _ in 0..20 {
        press(&mut q);
    }
    eprintln!("20 keys at a hundred rows: {:?}", start.elapsed());
    #[cfg(feature = "step-profile")]
    eprintln!("{}", quokka_vm::vm::profile::report(200));
}

/// `updating-output` (#299): a key that moves a marker in a list of a
/// hundred rows draws again only the two rows whose cache value changed,
/// and the page is told only about them. A row put back is the record the
/// page has, so nothing about the other ninety-eight is sent.
#[test]
fn updating_output_draws_again_only_what_changed() {
    let (mut q, first) = listener();
    let made = type_in(
        &mut q,
        focused(&first),
        "(defpackage :urows (:use :common-lisp :quokka-ui))",
        "Enter",
    );
    let entered = type_in(&mut q, focused(&made), "(in-package :urows)", "Enter");
    let opened = type_in(
        &mut q,
        focused(&entered),
        "(progn (define-viewer urows () ((marked :initform 0 :accessor marked))) \
           (define-command (down :applies-to urows :keys (:arrow-down)) (v) \
             (setf (marked v) (rem (+ (marked v) 1) 100))) \
           (define-command (row :applies-to urows :label \"Row\") (v) v) \
           (defmethod display-viewer ((v urows) stream) \
             (dotimes (row 100) \
               (updating-output (stream :unique-id row :cache-value (eql row (marked v))) \
                 (present row 'integer :stream stream) \
                 (format stream \" ~A text~A\" (if (eql row (marked v)) \"<\" \" \") row) \
                 (command-button stream 'row) \
                 (terpri stream)))) \
           (open-viewer 'urows))",
        "Enter",
    );
    assert!(opened.contains("\" < text0\""), "{opened}");
    assert!(opened.contains("\"   text99\""), "{opened}");
    assert!(opened.contains("(:OUTPUT "), "{opened}");
    let tile = node_id(&opened, "TILE", " (:KEYS").unwrap_or_else(|| panic!("{opened}"));
    q.post_event(&format!(
        "(:key :target {tile} :key \"ArrowDown\" :code \"ArrowDown\" :modifiers ())"
    ));
    let moved = settle(&mut q);
    assert!(moved.contains("\" < text1\""), "{moved}");
    assert!(moved.contains("\"   text0\""), "{moved}");
    assert!(
        !moved.contains("text2"),
        "the other rows are not sent: {moved}"
    );
    assert!(
        !moved.contains("text99"),
        "the other rows are not sent: {moved}"
    );
}

/// Type each of FORMS at the listener, one after another, and answer the
/// last screen.
fn type_forms(q: &mut Quokka, first: &str, forms: &[&str]) -> String {
    let mut shown = first.to_string();
    for form in forms {
        shown = type_in(q, focused(&shown), form, "Enter");
    }
    shown
}

/// A crash and a reload: a world from the same image as Q's, given the
/// journals Q wrote, as the page gives them with the snapshot; and what it
/// showed when it had started.
fn reopen(q: &mut Quokka) -> (Quokka, String) {
    let mut again = world();
    for kind in ["definitions", "data", "listener"] {
        again.set_journal(kind, &q.take_journal(kind));
    }
    again.start("%RUN-ENVIRONMENT").expect("starts");
    let shown = settle(&mut again);
    (again, shown)
}

/// The value FORM shows at the listener of Q, as the page would see it.
fn ask(q: &mut Quokka, shown: &str, form: &str) -> String {
    type_in(q, focused(shown), form, "Enter")
}

/// Every form the listener finishes is journalled, and evaluated again on
/// replay with the host's answers (#219): a `setq`, a definition inside a
/// `progn` and inside a `let`, a call, the clock, a line read, and an error
/// answered at the debugger. Nothing goes to the definitions journal any
/// more, and a store's transaction made by a listener form is not written
/// to the data journal on its own account, since the form's replay makes it
/// again (#213).
#[test]
fn every_listener_form_is_replayed_with_its_answers() {
    let (mut q, first) = listener();
    let shown = type_forms(
        &mut q,
        &first,
        &[
            "(defvar *x* 1)",
            "(setq *x* 2)",
            "(progn (defun in-progn () 7))",
            "(let ((c 0)) (defun counter () (incf c)))",
            "(counter)",
            "(defvar *t* (get-universal-time))",
            "(defclass knob () ((n :initform 0 :accessor n)) (:metaclass quokka-stores:stored-class))",
            "(defvar *knobs* (quokka-stores:make-store :journalled t))",
            "(defvar *knob* (quokka-stores:store-add *knobs* (make-instance 'knob)))",
        ],
    );
    let asking = type_in(
        &mut q,
        focused(&shown),
        "(defvar *line* (read-line))",
        "Enter",
    );
    let shown = type_in(&mut q, focused(&asking), "hello", "Enter");
    let debugging = type_in(
        &mut q,
        focused(&shown),
        "(progn (car 5) (setq *x* 3))",
        "Enter",
    );
    assert!(debugging.contains("debugger invoked"), "{debugging}");
    let shown = type_in(&mut q, focused(&debugging), "0", "Enter");
    let time = ask(&mut q, &shown, "(format nil \"T=~D=\" *t*)");
    let time = {
        let at = time.find("T=").expect("the time");
        time[at..at + 2 + time[at + 2..].find('=').unwrap()].to_string()
    };

    assert_eq!(q.take_journal("definitions"), "", "no definitions journal");
    assert_eq!(
        q.take_journal("data"),
        "",
        "the forms' transactions are theirs"
    );
    let (mut again, shown) = reopen(&mut q);
    let answer = ask(
        &mut again,
        &shown,
        "(list *x* (in-progn) (counter) *line* (length (quokka-stores:store-items *knobs*)) \
               (eq *knob* (first (quokka-stores:store-items *knobs*))))",
    );
    assert!(answer.contains("(2 7 2 \\\"hello\\\" 1 T)"), "{answer}");
    let again_time = ask(&mut again, &answer, "(format nil \"T=~D=\" *t*)");
    assert!(
        again_time.contains(&time),
        "the clock's answer: {time} in {again_time}"
    );
    assert_eq!(again.take_journal("data"), "", "replay writes nothing");
    assert_eq!(again.take_journal("listener").matches("*t*").count(), 1);
}

/// Replaying the journals writes nothing to them (#213): the entry being
/// replayed is there already. Quokka Hop's `defvar` whose value form adds
/// to a journalled store once wrote a data entry during replay, numbered as
/// the entry being replayed, and every reload before a checkpoint added one.
#[test]
fn replaying_the_journals_writes_none() {
    let (mut q, first) = listener();
    type_forms(
        &mut q,
        &first,
        &[
            "(defclass knob () ((n :initform 0 :accessor n)) (:metaclass quokka-stores:stored-class))",
            "(defvar *knobs* (quokka-stores:make-store :journalled t))",
            "(defvar *knob* (quokka-stores:store-add *knobs* (make-instance 'knob)))",
        ],
    );
    let (mut again, _) = reopen(&mut q);
    for kind in ["definitions", "data", "listener"] {
        assert_eq!(again.take_journal(kind), "", "replay wrote to {kind}");
    }
}

/// Two processes that take journal numbers at once never take the same one
/// (#228): the listener's form, the command loop and a thread in a
/// transaction each take them, and replay skips an entry whose number it
/// has seen. Run in slices of a prime number of steps, so that each process
/// is preempted at every point of the loop in turn.
#[test]
fn two_processes_never_take_one_journal_number() {
    let mut q = world();
    let (out, _) = pump(
        &mut q,
        "(let* ((theirs nil) \
                (thread (quokka-thread:make-thread \
                          (lambda () (dotimes (i 400) (push (quokka::%reserve-journal-number) theirs))))) \
                (ours nil)) \
           (dotimes (i 400) (push (quokka::%reserve-journal-number) ours)) \
           (quokka-thread:join-thread thread) \
           (let ((all (append ours theirs))) \
             (list (length all) (length (remove-duplicates all)))))",
        37,
    );
    assert_eq!(out, "(800 800)\n");
}

/// The data journal carries back every value it accepts as it was (#228),
/// and refuses by name what it cannot carry. A list a program stored that
/// begins with `:stored` was read back as a reference to a stored object,
/// a bit vector came back a general vector, a circular list was never
/// written at all (the encoder did not return), and an uninterned symbol
/// came back as another symbol.
#[test]
fn the_data_journal_carries_back_what_it_accepts() {
    let mut q = world();
    pump(
        &mut q,
        "(defun round-trip (value) \
           (let ((read (with-standard-io-syntax \
                         (let ((*read-eval* nil) (*package* (find-package \"KEYWORD\"))) \
                           (read-from-string (quokka::%journal-text (quokka::%journal-value value))))))) \
             (quokka::%check-journal-value read nil nil) \
             (quokka::%journal-object read))) \
         (defun refused (value) \
           (handler-case (progn (quokka::%journal-value value) :written) \
             (error (c) (if (search \"cannot be written to the journal\" (princ-to-string c)) :refused c))))",
        100_000,
    );
    let values = [
        "(list :stored 1 1)",
        "(list 1 :stored 2 3)",
        "(list :quote 5)",
        "(list :quote :quote :stored)",
        "(vector 1 (list :stored 9 9) \"s\")",
    ];
    for value in values {
        let form = format!("(let ((v {value})) (equalp (round-trip v) v))");
        assert_eq!(pump(&mut q, &form, 100_000).0, "T\n", "{value}");
    }
    assert_eq!(
        pump(
            &mut q,
            "(let ((b (round-trip #*101))) (list b (simple-bit-vector-p b)))",
            100_000
        )
        .0,
        "(#*101 T)\n"
    );
    pump(
        &mut q,
        "(defclass knob () ((n :initform 0)) (:metaclass quokka-stores:stored-class)) \
         (defvar *knobs* (quokka-stores:make-store)) \
         (defvar *knob* (quokka-stores:store-add *knobs* (make-instance 'knob)))",
        100_000,
    );
    assert_eq!(
        pump(
            &mut q,
            "(let ((v (round-trip (list *knob* (list :stored 1 1))))) \
               (list (eq (first v) *knob*) (second v)))",
            100_000
        )
        .0,
        "(T (:STORED 1 1))\n"
    );
    let refused = [
        "(let ((l (list 1 2))) (setf (cdr (cdr l)) l) l)",
        "(let ((v (vector 1 2))) (setf (aref v 1) (list v)) v)",
        "(make-symbol \"G\")",
        "(list 1 (make-symbol \"G\"))",
        "(make-array 2 :element-type '(unsigned-byte 8) :initial-element 0)",
        "(make-array 2 :adjustable t :initial-element 0)",
        "(make-array '(2 2) :initial-element 0)",
    ];
    for value in refused {
        q.submit(&format!("(refused {value})")).expect("idle");
        let mut out = String::new();
        for _ in 0..1_000 {
            if !q.run(100_000) {
                break;
            }
        }
        assert!(!q.busy(), "{value} never returned");
        out.push_str(&q.take_output());
        assert_eq!(out, ":REFUSED\n", "{value}");
    }
}

/// A definition in the definitions journal whose package the world no
/// longer has is not replayed, and replay says why (#228). It was read in
/// whichever package was current, and so defined another symbol.
#[test]
fn a_definition_in_a_missing_package_is_not_replayed() {
    let entry = |sequence: u32, package: &str, text: &str| {
        let payload = format!("{sequence} {package}\n{text}");
        format!("{}:{payload}", payload.chars().count())
    };
    let mut q = world();
    q.set_journal(
        "definitions",
        &format!(
            "{}{}",
            entry(1, "NO-SUCH-PACKAGE", "(defvar *lost* 1)"),
            entry(2, "COMMON-LISP-USER", "(defvar *kept* 2)")
        ),
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let shown = settle(&mut q);
    let said = q.take_output();
    assert!(
        said.contains(
            "the journal's entry 1 was not replayed: \
             the definition is in package NO-SUCH-PACKAGE, which this world does not have"
        ),
        "{said}"
    );
    let answer = ask(&mut q, &shown, "(list (boundp '*lost*) *kept*)");
    assert!(answer.contains("(NIL 2)"), "{answer}");
}

/// A store prints as itself, inside a transaction too (#228): printed as a
/// structure, it printed every object it holds, and inside a transaction
/// its transaction, whose store was the store, until the step allowance
/// ran out.
#[test]
fn a_store_prints_inside_a_transaction() {
    let mut q = world();
    q.submit(
        "(defvar *s* (quokka-stores:make-store :name \"Cards\" :journalled t)) \
         (quokka-stores:with-transaction (*s*) \
           (format t \"~S~%\" (list *s* (quokka::store-transaction *s*))))",
    )
    .expect("idle");
    for _ in 0..1_000 {
        if !q.run(100_000) {
            break;
        }
    }
    assert!(!q.busy(), "printing never ended");
    let out = q.take_output();
    assert!(
        out.contains(
            "(#<QUOKKA-STORES:STORE 1 \"Cards\", journalled, 0 objects> \
             #<QUOKKA::TRANSACTION open on store 1>)"
        ),
        "{out}"
    );
}

/// A form that does not end on replay cannot keep a world from opening
/// (#223): Stop gives up the entry being replayed, says so, and replay
/// goes on with the next, which runs. The entry is shown marked as not run
/// again (#220).
#[test]
fn stop_gives_up_an_entry_that_does_not_end_on_replay() {
    let entry = |sequence: u32, text: &str| {
        let payload = format!(
            "{sequence} (\"COMMON-LISP-USER\" \"COMMON-LISP-USER\" {} NIL NIL :DONE NIL T)",
            lisp_string(text)
        );
        format!("{}:{payload}", payload.chars().count())
    };
    let mut q = world();
    q.set_journal(
        "listener",
        &format!("{}{}", entry(1, "(loop)"), entry(2, "(defvar *after* 5)")),
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    for _ in 0..200 {
        q.run(10_000);
    }
    assert!(q.busy(), "still replaying the loop");
    q.interrupt();
    let shown = settle(&mut q);
    assert!(shown.contains("\"(loop)\""), "{shown}");
    assert!(shown.contains("not run again"), "marked: {shown}");
    let answer = ask(&mut q, &shown, "*after*");
    assert!(answer.contains("NIL \"5\")"), "{answer}");
}

/// Nobody needs to press Stop (#223): a replayed form runs under a step
/// allowance, and one that does not end within it is given up, shown
/// marked with why, and replay goes on with the next entry. The first entry
/// lowers the allowance, as a person could, so the test does not run a
/// hundred million steps.
#[test]
fn a_replayed_form_that_does_not_end_is_given_up() {
    let entry = |sequence: u32, text: &str| {
        let payload = format!(
            "{sequence} (\"COMMON-LISP-USER\" \"COMMON-LISP-USER\" {} NIL NIL :DONE NIL T)",
            lisp_string(text)
        );
        format!("{}:{payload}", payload.chars().count())
    };
    let mut q = world();
    q.set_journal(
        "listener",
        &format!(
            "{}{}{}",
            entry(1, "(setq quokka::%replay-step-allowance 200000)"),
            entry(2, "(loop)"),
            entry(3, "(defvar *after* 5)")
        ),
    );
    q.start("%RUN-ENVIRONMENT").expect("starts");
    let shown = settle(&mut q);
    assert!(shown.contains("\"(loop)\""), "{shown}");
    assert!(
        shown.contains("not run again after the reload: it did not end within 200,000 steps"),
        "marked: {shown}"
    );
    let answer = ask(&mut q, &shown, "*after*");
    assert!(answer.contains("NIL \"5\")"), "{answer}");
}

/// A form stopped at the listener is not replayed: after a reload its entry
/// is shown marked as not run again (#220), and Run Again runs the marked
/// entries, in order.
#[test]
fn a_stopped_form_comes_back_marked_and_runs_again() {
    let (mut q, first) = listener();
    let shown = type_forms(&mut q, &first, &["(defvar *stop-me* t)"]);
    // Typed as `type_in` types, without waiting for a form that loops.
    let text = "(progn (when *stop-me* (loop)) (defvar *done* :yes))";
    let (id, n) = (focused(&shown), text.chars().count());
    q.post_event(&format!(
        "(:edit :target {id} :text {} :start {n} :end {n})",
        lisp_string(text)
    ));
    q.post_event(&format!(
        "(:key :target {id} :key \"Enter\" :code \"Enter\" :modifiers () :start {n} :end {n})"
    ));
    for _ in 0..50 {
        q.run(10_000);
    }
    assert!(q.busy());
    q.interrupt();
    let shown = settle(&mut q);
    let shown = type_forms(&mut q, &shown, &["(setq *stop-me* nil)"]);
    let _ = shown;
    let (mut again, shown) = reopen(&mut q);
    assert!(shown.contains("not run again"), "marked: {shown}");
    let answer = ask(&mut again, &shown, "(boundp '*done*)");
    assert!(answer.contains("NIL \"NIL\")"), "not replayed: {answer}");
    let ran = ask(
        &mut again,
        &answer,
        "(quokka-ui:post-to-command-loop (lambda () (quokka::run-entries-not-run quokka::*listener*)))",
    );
    let answer = ask(&mut again, &ran, "*done*");
    assert!(answer.contains("NIL \":YES\")"), "{answer}");
}

// ---- files (#306) -----------------------------------------------------------

/// A file a listener form wrote is there after a reload, because the form
/// is replayed (#219). Upload File asks the page for a file, and the event
/// the page answers with puts it on the image host; Download File sends the
/// page a file to save.
#[test]
fn files_reach_the_image_host_and_the_page() {
    let (mut q, first) = listener();
    type_forms(
        &mut q,
        &first,
        &["(with-open-file (s \"notes.txt\" :direction :output) (write-line \"kept\" s))"],
    );
    let (mut again, shown) = reopen(&mut q);
    let read = ask(
        &mut again,
        &shown,
        "(with-open-file (s \"notes.txt\") (read-line s))",
    );
    assert!(read.contains("\"\\\"kept\\\"\""), "{read}");

    let button = node_id(&shown, "BUTTON", " (:LABEL \"Upload File\"").expect("Upload File");
    let asked = click(&mut again, button);
    assert!(asked.contains("(:UPLOAD)"), "{asked}");
    // The page writes a newline in a string as it is, unescaped.
    again.post_event("(:upload :name \"todo.txt\" :text \"milk\neggs\n\")");
    let told = settle(&mut again);
    assert!(
        told.contains("todo.txt is on the image host, 10 characters."),
        "{told}"
    );
    // The upload moved no focus: the input is the one the last form left.
    let read = ask(
        &mut again,
        &read,
        "(with-open-file (s \"todo.txt\") (list (read-line s) (read-line s)))",
    );
    assert!(read.contains("(\\\"milk\\\" \\\"eggs\\\")"), "{read}");

    let saved = ask(
        &mut again,
        &read,
        "(quokka::download-file quokka-env:*listener* \"todo.txt\")",
    );
    assert!(
        saved.contains("(:DOWNLOAD \"todo.txt\" \"milk\neggs\n\")"),
        "{saved}"
    );
    let missing = ask(
        &mut again,
        &saved,
        "(quokka::download-file quokka-env:*listener* \"nope.txt\")",
    );
    assert!(
        missing.contains("There is no file \\\"nope.txt\\\" on the image host"),
        "{missing}"
    );
}

// ---- the Rolodex tutorial, phase 6's gate (#297) -----------------------------

/// The Rolodex survives a reload: its program, its cards and its layout come
/// back by replaying the listener's forms, and a card deleted with the list's
/// button stays deleted, since the command's transaction is in the data
/// journal. `scripts/smoke-wasm.mjs` types the tutorial and checks each
/// screen; this is the reload the browser does.
#[test]
fn the_rolodex_survives_a_reload() {
    let (mut q, first) = listener();
    let program = tutorial_program(ROLODEX, 1..=8);
    let forms: Vec<&str> = program.iter().map(String::as_str).collect();
    let shown = type_forms(&mut q, &first, &forms);
    let shown = type_forms(
        &mut q,
        &shown,
        &[
            "(store-add *cards* (make-instance 'card :name \"Ada Lovelace\" :phone \"020 7946 0018\"))",
            "(store-add *cards* (make-instance 'card :name \"John McCarthy\" :phone \"650 723 2273\"))",
            "(open-layout 'rolodex-layout)",
        ],
    );
    // The layout took the focus; the listener's input is found by its shape.
    let opened = at_listener(&mut q, &shown, "(open-viewer 'card-list :slot :main)");
    let delete = node_id(&opened, "BUTTON", " (:LABEL \"Delete\" :ENABLED T").expect("Delete");
    let asked = click(&mut q, delete);
    assert!(asked.contains("\"Delete Ada Lovelace?\""), "{asked}");
    let yes = node_id(&asked, "BUTTON", " (:LABEL \"Delete\" :ENABLED T").expect("yes");
    let deleted = click(&mut q, yes);
    assert!(!deleted.contains("\"Ada Lovelace\""), "{deleted}");

    let (_, again) = reopen(&mut q);
    assert!(again.contains("(:TITLE T) \"Rolodex\")"), "{again}");
    assert!(again.contains("(:TITLE T) \"Detail\")"), "{again}");
    assert!(again.contains("\"John McCarthy\""), "{again}");
    assert!(again.contains("\"650 723 2273\""), "{again}");
    assert!(
        !again.contains("\"020 7946 0018\""),
        "Ada stays deleted: {again}"
    );
}

/// Stop at any moment after Enter leaves the listener working (#298). A
/// Stop that came while the Enter still waited in the host's queue used to
/// end nothing, and the restarted environment then read the Enter and ran
/// the endless form with no Stop left to end it. Stop now throws away the
/// person's input the world has not read, as a terminal's interrupt key
/// flushes the input queue.
#[test]
fn a_stop_at_any_moment_leaves_the_listener_working() {
    for thousands in (1..=61).step_by(3) {
        let (mut q, first) = listener();
        let after = type_in(&mut q, focused(&first), "(+ 1 2)", "Enter");
        let id = focused(&after);
        q.post_event(&format!(
            "(:edit :target {id} :text \"(tagbody top (go top))\" :start 22 :end 22)"
        ));
        q.post_event(&format!(
            "(:key :target {id} :key \"Enter\" :code \"Enter\" :modifiers ())"
        ));
        for _ in 0..thousands {
            q.run(1_000);
        }
        q.interrupt();
        let mut slices = 0;
        while q.run(10_000) {
            slices += 1;
            assert!(
                slices < 3_000,
                "still busy after a Stop at {thousands},000 steps"
            );
        }
        let shown = q.take_messages();
        let next = type_in(&mut q, focused(&shown), "(+ 40 2)", "Enter");
        assert!(
            next.contains("NIL \"42\")"),
            "a Stop at {thousands},000 steps: {next}"
        );
    }
}
