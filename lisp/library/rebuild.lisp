;;;; The image rebuilds itself (#48, step E of #39).
;;;;
;;;; The cold build, `boot::build_image`, makes the first world from nothing,
;;;; in Rust, with the interpreter. This is the warm rebuild: a running
;;;; compiled world reads its own source with its own reader, compiles it with
;;;; its own compiler, and replaces every function with the new code. What it
;;;; saves can do the same again. In #39's terms the cold build makes C1, a
;;;; rebuild in C1 makes C2, and a rebuild in C2 makes C3; step F compares
;;;; them.
;;;;
;;;; Decided in #48 (Carsten):
;;;;
;;;; - The source comes **from the host, by name**, through `%read-source`,
;;;;   as `load`'s does: files on disk for the native REPL, so an edited
;;;;   compiler is rebuilt without recompiling any Rust; the copies the binary
;;;;   embeds for the cold build, in tests.
;;;; - **Two passes, as the cold build does.** Every form of the prelude and
;;;;   the compiler is compiled by the current compiler before any of them is
;;;;   installed, so the new compiler is entirely the old compiler's work.
;;;;   Replacing a compiler while it compiles itself would make a late
;;;;   function the work of a half-replaced compiler — harmless when the two
;;;;   agree, and the hardest place to look when they don't. The library
;;;;   follows form by form, compiled by the new compiler, because it defines
;;;;   macros it then uses.
;;;;
;;;; The source is read in `QUOKKA`, the package the cold build put the
;;;; system's own symbols in, so `%compile` names the function the running
;;;; system already calls, and `defun` and `car` come from `COMMON-LISP`.

;;; The system's source, by the names the host knows it by. The library is
;;; in `boot::LIBRARY`'s order, which a test holds this list to.
(defvar %prelude-file "lisp/prelude.lisp")
(defvar %compiler-files '("lisp/compiler/compile.lisp"))
(defvar %library-files
  '("lisp/library/specials.lisp" "lisp/library/cl-symbols.lisp"
    "lisp/library/numbers.lisp" "lisp/library/operators.lisp"
    "lisp/library/setf.lisp" "lisp/library/lists.lisp"
    "lisp/library/symbols.lisp"
    "lisp/library/sequences.lisp" "lisp/library/hash-tables.lisp"
    "lisp/library/strings.lisp"
    "lisp/library/arrays.lisp"
    "lisp/library/structures.lisp"
    "lisp/library/integers.lisp" "lisp/library/floats.lisp" "lisp/library/ratios.lisp" "lisp/library/random.lisp"
    "lisp/library/types.lisp" "lisp/library/type-algebra.lisp"
    "lisp/library/clos.lisp"
    "lisp/library/generic-functions.lisp" "lisp/library/mop.lisp"
    "lisp/library/gray-streams.lisp"
    "lisp/library/char-names.lisp" "lisp/library/reader.lisp"
    "lisp/library/printer.lisp" "lisp/library/format.lisp" "lisp/library/describe.lisp"
    "lisp/library/conditions.lisp" "lisp/library/loop.lisp"
    "lisp/library/definitions.lisp" "lisp/library/documentation.lisp"
    "lisp/library/frames.lisp" "lisp/library/debugger.lisp" "lisp/library/threads.lisp"
    "lisp/library/channels.lisp" "lisp/library/time.lisp" "lisp/library/files.lisp"
    "lisp/library/eval.lisp" "lisp/library/ui-records.lisp"
    "lisp/library/ui-themes.lisp" "lisp/library/ui-viewers.lisp"
    "lisp/library/ui-drawing.lisp" "lisp/library/ui-presentations.lisp"
    "lisp/library/ui-tables.lisp" "lisp/library/ui-commands.lisp"
    "lisp/library/ui-fields.lisp" "lisp/library/ui-layouts.lisp"
    "lisp/library/ui-desktops.lisp" "lisp/library/ui-editing.lisp"
    "lisp/library/listener.lisp" "lisp/library/inspector.lisp"
    "lisp/library/definition-editor.lisp" "lisp/library/systems.lisp"
    "lisp/library/browser.lisp"
    "lisp/library/package-text.lisp" "lisp/library/help.lisp" "lisp/library/history.lisp"
    "lisp/library/debugger-viewer.lisp"
    "lisp/library/stores.lisp" "lisp/library/kept-data.lisp" "lisp/library/export.lisp"
    "lisp/library/file-sync.lisp" "lisp/library/journals.lisp"
    "lisp/library/rebuild.lisp" "lisp/library/packages.lisp"))

;;; `(%rebuild-world)` — rebuild every function from source, and say how many
;;; forms that took and how many names it replaced.
(defun %rebuild-world ()
  (let ((*package* %quokka-package)
        ;; Every rebuild numbers its gensyms alike, so that two generations
        ;; are the same size (step Y, #72; see `gensym`).
        (*gensym-counter* 0)
        ;; The system's own definitions are its files', not recorded as
        ;; the world's (#55; `definitions.lisp`).
        (%recording-definitions nil)
        (old (%current-definitions))
        (defined nil)
        (forms 0)
        ;; Each file read, as `(name text . forms)`, for its definitions.
        (sources nil))
    ;; Pass 1: compile the prelude and the compiler, installing nothing.
    (let ((compiled nil))
      (setq sources
            (%for-each-form (cons %prelude-file %compiler-files)
                            (lambda (form)
                              (setq defined (%note-definition form defined))
                              (setq compiled (cons (compile-form form) compiled)))))
      ;; Pass 2: install them, in file order.
      (%run-in-order (reverse compiled))
      (setq forms (length compiled)))
    ;; The library, by the compiler just installed: each form compiled and run
    ;; before the next is read, as `load` does.
    (setq sources
          (append sources
                  (%for-each-form %library-files
                                  (lambda (form)
                                    (setq defined (%note-definition form defined))
                                    (setq forms (+ forms 1))
                                    (eval form)))))
    ;; `defvar` does not reassign, so the current readtable still holds the
    ;; old generation's reader macros. A rebuilt world starts with the
    ;; standard one, which the reloaded `reader.lisp` filled with new ones.
    (setq *readtable* (copy-readtable %standard-readtable))
    ;; The system's definitions with their text, from where each form was
    ;; read, as the cold build records them (#151).
    (%record-system-definitions sources)
    ;; Recording made `definition`s, which filled three caches keyed by the
    ;; class's address: where its one entry lies depends on that address,
    ;; and nothing the rebuild leaves may (step 7 of #124). They are memos,
    ;; refilled on first use.
    (clrhash %constructors)
    (clrhash %method-initargs-cache)
    (clrhash %plain-class-cache)
    ;; The browser's lists, and the columns it has drawn, hold the
    ;; definitions just replaced: a new generation draws them again.
    (setq %browser-cache nil
          %browser-generation (list :browser))
    ;; The REPL's variables (`eval.lisp`) hold the forms and values before
    ;; this one, and the host loop adds the form that asked for the rebuild
    ;; and its report when it returns. A world rebuilt from a rebuilt world
    ;; would hold the first rebuild's form and report as well, and be a
    ;; dozen words larger than its parent (#258). A rebuilt world starts its
    ;; history afresh.
    (setq * nil ** nil *** nil + nil ++ nil +++ nil / nil // nil /// nil)
    (%check-replaced defined old)
    (list :forms forms :replaced (length defined))))

;;; Call FUNCTION on every form of every file in FILES, in order, each read
;;; with the Lisp reader after the previous form has been dealt with. The
;;; value lists each file as `(name text . forms)`, each form as `(form
;;; start . end)`, where it was read, for `%record-system-definitions`.
(defun %for-each-form (files function)
  (if files
      (let* ((text (%read-source (car files)))
             (forms (%for-each-form-of (make-string-input-stream text) function nil)))
        (cons (cons (car files) (cons text forms))
              (%for-each-form (cdr files) function)))
      nil))

(defun %for-each-form-of (stream function forms)
  (let* ((start (%string-input-stream-position stream))
         (form (read stream nil %end-of-input)))
    (if (eq form %end-of-input)
        (nreverse forms)
        (let ((end (%string-input-stream-position stream)))
          (funcall function form)
          (%for-each-form-of stream function (cons (cons form (cons start end)) forms))))))

(defun %run-in-order (functions)
  (if functions
      (progn (funcall (car functions))
             (%run-in-order (cdr functions)))))

;;; ------------------------------------------------------------------------
;;; The proof
;;;
;;; The cold build ends by scanning the heap for anything interpreted. The
;;; rebuild's equivalent: every name the source defines with `defun` or
;;; `defmacro` must hold a different function afterwards. One that still
;;; holds its old function was not rebuilt, and the rebuild fails, naming it.

;;; A name defined by FORM, added to NAMES.
(defun %note-definition (form names)
  (if (and (consp form) (or (eq (car form) 'defun) (eq (car form) 'defmacro))
           (symbolp (cadr form)))
      (cons (cadr form) names)
      names))

;;; Every symbol of the system's packages, with what its function cell
;;; holds now: what a rebuild must replace. All of the packages: with only
;;; `COMMON-LISP` and `QUOKKA` noted, a name whose home is one of the others
;;; was never in the table, and the check that it was replaced compared a
;;; missing entry with its function and always passed (#186).
(defun %current-definitions ()
  (let ((table (make-hash-table)))
    (%note-functions (%package-externals %common-lisp-package) table)
    (%note-functions (%package-internals %quokka-package) table)
    (dolist (package (list %quokka-mop-package %quokka-debug-package %quokka-thread-package
                           %quokka-gray-package %quokka-ui-package %quokka-env-package
                           %quokka-stores-package))
      (%note-functions (%package-externals package) table)
      (%note-functions (%package-internals package) table))
    table))

(defun %note-functions (symbols table)
  (maphash (lambda (name symbol)
             (let ((definition (ignore-errors (symbol-function symbol))))
               (if definition (setf (gethash symbol table) definition))))
           symbols))

(defun %check-replaced (names old)
  (let ((stale (%stale-names names old nil)))
    (if stale
        (error (%string-append "the rebuild left old definitions of "
                               (prin1-to-string stale))))))

(defun %stale-names (names old stale)
  (if (null names)
      stale
      (%stale-names (cdr names) old
                    (if (eq (gethash (car names) old)
                            (ignore-errors (symbol-function (car names))))
                        (cons (car names) stale)
                        stale))))
