;;;; definitions.lisp — the world's definitions keep their source (phase 3,
;;;; step C, #55; the design is `docs/definitions.md`)
;;;;
;;;; A compiled function is bytecode and constants, and until this step the
;;;; form it was compiled from was dropped as soon as it was compiled. Now a
;;;; definition evaluated at the top level, by `load`, by the host's
;;;; read-eval-print loop or by `eval`, is kept as an object: its kind and
;;;; name, its form, the text it was written as, with the comments above it,
;;;; and the file and position it came from. Redefining it keeps the old
;;;; definition as a version. This is the first layer of what
;;;; `docs/design.md` calls the world as a database of definitions (#126),
;;;; which the debugger (phase 3, step F) and the environment (phases 4 to 6)
;;;; are built on.
;;;;
;;;; The system's own definitions are recorded separately, from their files'
;;;; text, once the library is loaded (`%record-system-definitions`, #151):
;;;; the cold build loads the library with the Rust reader, and the warm
;;;; rebuild turns ordinary recording off (`%recording-definitions`).

(defclass definition ()
  ((kind :initarg :kind :reader definition-kind)
   (name :initarg :name :reader definition-name)
   ;; Nil for a system definition, whose form is read from its text when it
   ;; is asked for (`definition-form`).
   (form :initarg :form :reader %definition-form)
   (text :initarg :text :initform nil :reader definition-text)
   (source :initarg :source :initform nil :reader definition-source)
   (position :initarg :position :initform nil :reader definition-position)
   (package :initarg :package :initform nil :reader definition-package)
   (object :initarg :object :initform nil :reader definition-object)
   (versions :initarg :versions :initform nil :accessor definition-versions)
   ;; What compiling it named: the global functions it calls and the
   ;; macros it expanded (sub-step 2), for `who-calls` and staleness.
   (calls :initarg :calls :initform nil :reader definition-calls)
   (macros :initarg :macros :initform nil :reader definition-macros)
   ;; True when a macro it expanded, or a name it called that is now a
   ;; macro, has been defined since it was compiled: its code is older than
   ;; what its form now means.
   (stale :initarg :stale :initform nil :accessor definition-stale)
   ;; The order definitions were made in, which recompiling follows.
   (number :initarg :number :initform 0 :reader definition-number)
   ;; Its place in its package's order (#334), which the browser lists and
   ;; a package's text is written in: a new definition's number, kept by
   ;; the definitions that replace it, so that changing a function leaves
   ;; it where it was; `order-definitions` moves it.
   (order :initarg :order :initform 0 :accessor %definition-order)))

;;; The form a definition was made from: kept for a person's, read again
;;; from the text for the system's, which keep only their text (#151). With
;;; the standard syntax, which the system's files are written in (#267):
;;; under the readtable or the base a person has set, `(defun 1+ ...)` read
;;; as `(|defun| 1+ ...)`.
(defun definition-form (definition)
  (or (%definition-form definition)
      (let ((text (definition-text definition)))
        (and text
             (let ((*package* (or (definition-package definition) *package*))
                   (*readtable* %standard-readtable)
                   (*read-base* 10)
                   (*read-eval* nil))
               (ignore-errors (read-from-string text)))))))

;;; `#<DEFINITION :FUNCTION FOO>`.
(defmethod print-object ((definition definition) stream)
  (print-unreadable-object (definition stream :type t)
    (format stream "~S ~S" (definition-kind definition) (definition-name definition))))

;;; Every definition the world has recorded, keyed by (kind . name).
(defvar %definitions (make-hash-table :test 'equal))

;;; The system's own definitions, kept apart (#151): there are thousands,
;;; and what walks the person's (`who-calls`, `%mark-stale` on every
;;; `defmacro`, `all-definitions`) would walk them all for nothing, since a
;;; system definition notes no references. `find-definition` looks here
;;; second, so a person's redefinition of a system function is found first.
(defvar %system-definitions (make-hash-table :test 'equal))

;;; Whether evaluating a defining form records it: false while the world
;;; rebuilds itself (`rebuild.lisp`).
(defvar %recording-definitions t)

;;; Where the top-level form being evaluated was read from, which `load` and
;;; the host loop know and `eval` does not: they bind these around each form,
;;; and `eval` takes them for that form alone. The place is (string start
;;; end limit), positions in the string read from, and the form's text is
;;; cut from it only if the form turns out to define something, since
;;; cutting costs more than many a form does to evaluate.
(defvar %definition-place nil)
(defvar %definition-source nil)

;;; The defining operators the world records, and the kind each defines:
;;; Common Lisp's, and Quokka's own (#341). A viewer is recorded as the
;;; class it is, so that written again as a `defclass` it is the same
;;; definition changed. A program's own `def...` macro is not among them:
;;; there is no telling from its name what, if anything, it defines.
(defvar %definition-kinds
  '((defun . :function) (defmacro . :macro) (defgeneric . :generic-function)
    (defmethod . :method) (defvar . :variable) (defparameter . :variable)
    (defconstant . :constant) (defclass . :class) (defstruct . :structure)
    (define-condition . :condition) (deftype . :type) (defsetf . :setf-expander)
    (define-setf-expander . :setf-expander) (define-modify-macro . :macro)
    (define-compiler-macro . :compiler-macro) (define-symbol-macro . :symbol-macro)
    (define-method-combination . :method-combination) (defpackage . :package)
    (define-system . :system) (define-viewer . :class) (define-command . :command)
    (define-layout . :layout) (define-ink . :ink) (save-with-value . :saved-value)
    (define-presentation-type . :presentation-type)
    (define-presentation-method . :presentation-method)))

;;; The kind and name FORM defines, as two values, or nil. A method's name
;;; is its generic function's name, its qualifiers and its specializers, as
;;; `find-method` tells methods apart.
(defun %definition-key (form)
  (let ((kind (and (consp form) (symbolp (car form))
                   (cdr (assoc (car form) %definition-kinds)))))
    (if (and kind (consp (cdr form)))
        (let ((name (second form)))
          (case kind
            ((:structure :command) (values kind (if (consp name) (car name) name)))
            (:presentation-method (values kind (%presentation-method-name form)))
            (:method (values kind (%method-definition-name form)))
            ;; A package is named by its name's string: `#:pk`, `:pk` and
            ;; "PK" are one package.
            (:package (values kind (if (or (stringp name) (symbolp name) (characterp name))
                                       (string name)
                                       name)))
            ;; A system by its name in lower case, as `define-system`
            ;; names it (#327).
            (:system (values kind (if (or (stringp name) (symbolp name))
                                      (string-downcase (string name))
                                      name)))
            (t (values kind name))))
        nil)))

(defun %method-definition-name (form)
  (let ((qualifiers nil) (rest (cddr form)))
    (do () ((or (null rest) (listp (car rest))))
      (push (car rest) qualifiers)
      (setq rest (cdr rest)))
    (list (second form) (nreverse qualifiers) (extract-specializer-names (car rest)))))

;;; `(present card)`: a presentation method is named by its function and
;;; the type it is for, the one parameter written `(name type)`.
(defun %presentation-method-name (form)
  (let ((lambda-list (third form)))
    (list (second form)
          (and (listp lambda-list) (second (find-if #'consp lambda-list))))))

;;; The definition of KIND named NAME, or nil. A command is a function too,
;;; and its `define-command` is where that function is defined (#341).
(defun find-definition (name &optional (kind :function))
  (let ((key (cons kind name)))
    (or (gethash key %definitions) (gethash key %system-definitions)
        (and (eq kind :function) (find-definition name :command)))))

;;; The definition of the function called NAME, as the compiler names it: a
;;; method's function is named as SBCL names it, `(:method name qualifier...
;;; specializers)`, and its definition by `(name qualifiers specializers)`.
;;; Nil for a function with no global name, local or anonymous.
(defun %function-definition (name)
  (cond ((and (consp name) (eq (car name) :method) (consp (cdr name)))
         (find-definition (list (second name) (butlast (cddr name)) (car (last name)))
                          :method))
        ((and name (or (symbolp name) (eq (car name) 'setf)))
         (find-definition name :function))
        (t nil)))

;;; The definitions named NAME that a person asking for "the definition"
;;; may mean: not the mark `save-with-value` puts beside a variable's.
(defun %definitions-to-show (name)
  (remove :saved-value (definitions-named name) :key #'definition-kind))

;;; Every definition named NAME, of any kind.
(defun definitions-named (name)
  (let ((found nil))
    (maphash (lambda (key definition) (when (equal (cdr key) name) (push definition found)))
             %definitions)
    (maphash (lambda (key definition)
               (when (and (equal (cdr key) name) (not (gethash key %definitions)))
                 (push definition found)))
             %system-definitions)
    found))

;;; How many definitions the world has made, for their order. Removing or
;;; reordering definitions counts too, so that what was worked out from
;;; them, the browser's lists, knows they changed.
(defvar %definition-count 0)

;;; Record FORM, just evaluated, if it is a defining form, with the text
;;; cut from PLACE if it came from one, and REFERENCES, the compiler's
;;; (macros . calls), if they were collected; the forms of a `progn` or an
;;; `eval-when` that ran are each recorded, without text or references of
;;; their own (those of the whole are not any one of theirs).
(defun %record-definition (form place source &optional references)
  (when %recording-definitions
    (multiple-value-bind (kind name) (%definition-key form)
      (when kind
        (multiple-value-bind (text position) (%place-text place)
          (let* ((key (cons kind name))
                 (own (gethash key %definitions))
                 ;; A system definition redefined becomes the
                 ;; new one's first version, with its text.
                 (old (or own (gethash key %system-definitions)))
                 (number (setq %definition-count (+ %definition-count 1)))
                 (new (make-instance 'definition
                                     :kind kind :name name :form form :text text
                                     :source source :position position
                                     :package *package*
                                     :object (%definition-object kind name)
                                     :macros (reverse (car references))
                                     :calls (reverse (car (cdr references)))
                                     :number number
                                     ;; A person's definition
                                     ;; replaced keeps its place.
                                     :order (if own (%definition-order own) number)
                                     ;; A form evaluated again as
                                     ;; it was (a file loaded twice,
                                     ;; a recompile) is no new
                                     ;; version: kept as one, each
                                     ;; reload of a small `defun`
                                     ;; added 5 KB to the world, for
                                     ;; good (#185).
                                     :versions (cond ((null old) nil)
                                                     ((%same-source-p old form text)
                                                      (definition-versions old))
                                                     (t (cons old (definition-versions old)))))))
            ;; The old definition is a version now; its own versions
            ;; are the new one's, so the history is one list.
            (when old (setf (definition-versions old) nil))
            (setf (gethash key %definitions) new)
            (when (eq kind :macro) (%mark-stale name))))))))

;;; ------------------------------------------------------------------------
;;; Removing and reordering a person's definitions (#334)
;;;
;;; A package's text is a view of the definitions whose home is the
;;; package, and installing it does to the world what was done to the
;;; text: a stretch deleted removes its definition, and stretches moved
;;; change the order. Both are forms in the install, so the listener
;;; journals them and a reload runs them again.

;;; Undo what the definition of KIND named NAME made, as far as Common
;;; Lisp can, and forget the definition. SLIME's `slime-undefine-function`
;;; is `fmakunbound`; this does the same for each kind that has an
;;; operator to undo it. A variable stays special, which nothing in CL can
;;; undo (SBCL neither). A constant, type, structure, setf expander,
;;; symbol macro or method combination has no such operator, and neither
;;; does a package's definition short of deleting the package; an ink is a
;;; constant.
;;;
;;; A name has one function, whichever of these kinds defined it last, so
;;; removing an older one, a command that was made an ordinary function
;;; since, leaves the function alone.
(defvar %function-kinds '(:function :generic-function :macro :command))

;;; Is there a definition of NAME as a function of another kind than KIND,
;;; made after it?
(defun %superseded-p (kind name)
  (let ((definition (gethash (cons kind name) %definitions)))
    (and definition
         (member kind %function-kinds)
         (some (lambda (other)
                 (let ((newer (and (not (eq other kind)) (gethash (cons other name) %definitions))))
                   (and newer (> (definition-number newer) (definition-number definition)))))
               %function-kinds))))

(defun remove-definition (name &optional (kind :function))
  (let* ((kind (if (and (eq kind :function)
                        (null (gethash (cons kind name) %definitions))
                        (gethash (cons :command name) %definitions))
                   :command             ; which `find-definition` finds so too
                   kind))
         (key (cons kind name))
         (definition (gethash key %definitions)))
    (unless definition
      (error "~S names no ~(~A~) of yours to remove." name kind))
    (unless (%removable-kind-p kind)
      (error "A ~(~A~) cannot be undefined in Common Lisp, so ~S stays." kind name))
    (case kind
      ((:function :generic-function :macro)
       (unless (%superseded-p kind name) (fmakunbound name)))
      (:method (let* ((function (car name))
                      (gf (and (fboundp function) (fdefinition function)))
                      ;; A specializer's class may be gone already.
                      (method (and (typep gf 'generic-function)
                                   (ignore-errors
                                     (find-method gf (second name) (third name) nil)))))
                 (when method (remove-method gf method))))
      (:variable (makunbound name))
      ;; The setters, not `setf`: their places are defined in files that
      ;; load after this one (`clos.lisp`, `eval.lisp`).
      ((:class :condition) (%set-find-class name nil))
      (:compiler-macro (%set-compiler-macro-function name nil))
      (:command (%remove-command name)
                (unless (%superseded-p kind name) (fmakunbound name)))
      (:layout (remhash name %layouts))
      (:presentation-type (remhash name %presentation-types))
      (:presentation-method (%remove-presentation-method (first name) (second name))))
    (remhash key %definitions)
    (setq %definition-count (+ %definition-count 1))
    name))

(defun %removable-kind-p (kind)
  (member kind '(:function :generic-function :macro :method :variable :class :condition
                 :compiler-macro :command :layout :presentation-type :presentation-method
                 :saved-value)))

;;; Put the definitions KEYS name, each `(kind name)`, in that order among
;;; themselves: they share out the places they held, so that a definition
;;; not named keeps its own.
(defun order-definitions (keys)
  (let ((definitions
          (mapcar (lambda (key)
                    (or (gethash (cons (first key) (second key)) %definitions)
                        (error "~S names no ~(~A~) of yours." (second key) (first key))))
                  keys)))
    (mapc (lambda (definition order) (setf (%definition-order definition) order))
          definitions
          (sort (mapcar #'%definition-order definitions) #'<))
    (setq %definition-count (+ %definition-count 1))
    nil))

;;; Would evaluating FORM, read from TEXT, make what DEFINITION already
;;; is? The same source, and nothing it was compiled with has changed
;;; since: a stale definition compiled again means something else now, and
;;; what it was is worth keeping as a version.
(defun %same-source-p (definition form text)
  (and (not (definition-stale definition))
       (equal (definition-form definition) form)
       (equal (definition-text definition) text)))

;;; What a definition made, where there is one object to point at.
(defun %definition-object (kind name)
  (case kind
    ((:function :generic-function :command) (and (fboundp name) (fdefinition name)))
    ;; The macro object itself: `macro-function` makes a new wrapper of it
    ;; each time it is asked, which nothing could compare.
    (:macro (and (symbolp name) (%macro-function name)))
    ((:class :structure :condition) (and (symbolp name) (find-class name nil)))
    ;; For its documentation string, which is the form's only while the
    ;; compiler macro is the one the form made (#259).
    (:compiler-macro (compiler-macro-function name))
    (:package (find-package name))
    (t nil)))

;;; The characters a blank line may hold besides its newline: a file with
;;; CRLF line ends has a return before each.
(defvar %blank-characters '(#\Space #\Tab #\Return))

;;; The text of the form PLACE says was read, and where it begins, as two
;;; values; nil for no place. #126 decided which comments belong to a
;;; definition, so that writing it back reproduces the file:
;;;
;;; 1. The line comments directly above it, with no blank line between,
;;;    are its own. Comments further up, a file's opening ones say, belong
;;;    to what comes before or to the package.
;;; 2. A comment at the end of its last line is its own, and is not the next
;;;    definition's: `(defvar *n* 0)   ; how many` keeps its note.
(defun %place-text (place)
  (cond ((typep place 'definition)
         ;; Recompiling: the definition's own text, as it was read.
         (values (definition-text place) (definition-position place)))
        (place (%place-text-cut place))
        (t (values nil nil))))

(defun %place-text-cut (place)
  (if place
      (destructuring-bind (string start end limit) place
        (let ((text-start (min (%own-comments-start string start limit) end))
              (text-end (%trailing-comment-end string end limit)))
          ;; Kept as a constant string, which is packed eight characters to
          ;; a word where a string that can be written to has one (#44): a
          ;; world keeps the text of everything defined in it (#185).
          (values (%constant-string
                   (string-right-trim (cons #\Newline %blank-characters)
                                      (subseq string text-start text-end)))
                  text-start)))
      (values nil nil)))

;;; Past a comment that ends the line END is on, if there is one, and not
;;; past LIMIT, the end of what the stream may read. `read` takes the one
;;; whitespace character after a top-level form, as SBCL's does: when that
;;; was the newline, the form's line has ended and a comment after END is
;;; the next definition's (#151 found `1-` keeping `oddp`'s comment).
(defun %trailing-comment-end (string end limit)
  (if (and (> end 0) (char= (char string (- end 1)) #\Newline))
      end
      (%same-line-comment-end string end limit)))

(defun %same-line-comment-end (string end limit)
  (let ((i (%past-spaces string end limit)))
    (cond ((>= i limit) end)
          ((char= (char string i) #\;)
           (or (position #\Newline string :start i :end limit) limit))
          ;; A block comment begun on the line is the line's (#267), and so
          ;; is a line comment after it.
          ((%block-comment-p string i limit)
           (let ((after (%block-comment-end string i limit)))
             (max after (%same-line-comment-end string after limit))))
          (t end))))

(defun %past-spaces (string i limit)
  (or (position-if-not (lambda (c) (member c '(#\Space #\Tab))) string :start i :end limit)
      limit))

;;; Does a block comment, `#|`, begin at I?
(defun %block-comment-p (string i limit)
  (and (< (+ i 1) limit) (char= (char string i) #\#) (char= (char string (+ i 1)) #\|)))

;;; Past the block comment that begins at I, the ones nested in it too, as
;;; the reader reads it; LIMIT if it does not end.
(defun %block-comment-end (string i limit)
  (let ((depth 0) (j i))
    (do () ((>= (+ j 1) limit) limit)
      (cond ((%block-comment-p string j limit) (setq depth (+ depth 1) j (+ j 2)))
            ((and (char= (char string j) #\|) (char= (char string (+ j 1)) #\#))
             (setq depth (- depth 1) j (+ j 2))
             (when (eq depth 0) (return j)))
            (t (setq j (+ j 1)))))))

;;; Past the form the reader skips at I, a `#+` or `#-` whose feature is
;;; not there, or nil if there is none: asked of the reader itself, which
;;; returns no object for it, because only reading knows where it ends.
;;; Without `#.`, which reading this a second time must not run.
(defun %skipped-form-end (string i limit)
  (and (< (+ i 1) limit) (char= (char string i) #\#)
       (member (char string (+ i 1)) '(#\+ #\-))
       (ignore-errors
         (let ((stream (make-string-input-stream string i limit))
               (*read-eval* nil))
           (and (null (%read-maybe-nothing stream (read-char stream)))
                (%string-input-stream-position stream))))))

;;; Where a definition's text begins, at or after START.
(defun %own-comments-start (string start limit)
  (let ((i start))
    ;; START in the middle of a line is the end of the previous form: a
    ;; comment ending that line is the previous definition's. Another form
    ;; may follow on the same line, and then that is where this one starts.
    (when (and (> i 0) (< i limit) (not (char= (char string (- i 1)) #\Newline)))
      (setq i (%past-spaces string (%same-line-comment-end string i limit) limit))
      (when (and (< i limit) (char= (char string i) #\Newline))
        (setq i (+ i 1))))
    (%own-comments-from string i limit nil)))

;;; Line by line from I, the start of a line or of a form on it: a blank
;;; line forgets the comments above it, OWN being where the first of those
;;; still remembered begins; the first line that is neither blank nor a
;;; comment is where the form begins. A block comment is a comment however
;;; many lines it takes, and a form the reader skipped belongs to no
;;; definition and forgets the comments above it, as a blank line does
;;; (#267: it was the next definition's text).
(defun %own-comments-from (string i limit own)
  (if (>= i limit)
      (or own i)
      (let* ((line-end (or (position #\Newline string :start i :end limit) limit))
             (first (position-if-not (lambda (c) (member c %blank-characters)) string
                                     :start i :end line-end)))
        (cond ((null first) (%own-comments-from string (+ line-end 1) limit nil))
              ((char= (char string first) #\;)
               (%own-comments-from string (+ line-end 1) limit (or own i)))
              ((%block-comment-p string first limit)
               ;; Past a return too, which ends a line of a file with CRLF
               ;; line ends before its newline.
               (let ((after (or (position-if-not (lambda (c) (member c %blank-characters)) string
                                                 :start (%block-comment-end string first limit)
                                                 :end limit)
                                limit)))
                 (cond ((>= after limit) (or own i))
                       ((char= (char string after) #\Newline)
                        (%own-comments-from string (+ after 1) limit (or own i)))
                       ;; Another comment, or a form, after it on its last line.
                       (t (%own-comments-from string after limit (or own i))))))
              (t (let ((skipped (%skipped-form-end string first limit)))
                   ;; A comment ending its line is the skipped form's.
                   (if skipped
                       (%own-comments-from string (%same-line-comment-end string skipped limit)
                                           limit nil)
                       (or own first))))))))

(defun %stream-position (stream)
  (if (%string-input-stream-p stream) (%string-input-stream-position stream) nil))

;;; Evaluate FORM, read from STREAM for `load` or the host loop from START
;;; to where the stream is now, with that place known: the one place a
;;; top-level form's text can be found. A stream that is not a string's
;;; gives no place.
(defun %eval-read-form (form stream start source)
  (let* ((end (%stream-position stream))
         (%definition-place
           ;; Not the console's: its string is only the last line, and a
           ;; form read across lines began in a string that is gone.
           (if (and start end (not (eq stream %console-input)))
               (let ((string (%string-input-stream-string stream)))
                 (list string start end (or (%string-input-stream-end stream) (length string))))
               nil))
         (%definition-source source))
    (eval form)))

;;; ------------------------------------------------------------------------
;;; Cross-reference and staleness (sub-step 2)
;;;
;;; The compiler notes, for the form it compiles, the global functions it
;;; names and the macros it expands (`%note-reference`, when `%references`
;;; asks it to), and a definition keeps them. A macro is expanded when its
;;; caller is compiled, so redefining it leaves every caller with the old
;;; expansion; now the world knows which those are, and marks them stale. It
;;; does not recompile them at once, as Genera's *Compile Changed
;;; Definitions* is a command: a program changing several macros should not
;;; recompile on each. `recompile-stale-definitions` does it when asked.

;;; Every definition in the world, in the order it was made.
(defun all-definitions ()
  (let ((found nil))
    (maphash (lambda (key definition) key (push definition found)) %definitions)
    (sort found #'< :key #'definition-number)))

;;; The definitions whose code calls the global function NAME, and those
;;; whose code expanded the macro NAME (SBCL's `sb-introspect` names).
(defun who-calls (name)
  (remove-if-not (lambda (definition) (member name (definition-calls definition)))
                 (all-definitions)))

(defun who-macroexpands (name)
  (remove-if-not (lambda (definition) (member name (definition-macros definition)))
                 (all-definitions)))

;;; The macro NAME was just defined: whatever expanded it, or called NAME as
;;; a function before it was a macro, was compiled for something else.
(defun %mark-stale (name)
  (maphash (lambda (key definition)
             key
             (when (or (member name (definition-macros definition))
                       (member name (definition-calls definition)))
               (setf (definition-stale definition) t)))
           %definitions))

(defun stale-definitions ()
  (remove-if-not #'definition-stale (all-definitions)))

;;; ------------------------------------------------------------------------
;;; Recompiling (sub-step 3)

;;; Evaluate DEFINITION's form again, in the package it was read in, as a
;;; new version of it with the same text and place: what a changed macro
;;; now means is compiled in. Returns the new definition.
(defun recompile-definition (definition)
  (let ((%definition-place definition)
        (%definition-source (definition-source definition))
        (*package* (or (definition-package definition) *package*)))
    (eval (definition-form definition)))
  (gethash (cons (definition-kind definition) (definition-name definition)) %definitions))

;;; Recompile every stale definition, and return what was recompiled.
;;;
;;; Macros first, in the order they were made, again and again until none
;;; is stale: recompiling a macro marks whatever expanded it stale, another
;;; macro perhaps, and a function compiled before the last macro settled
;;; would hold an old expansion. Recompiling X before the macro M it used,
;;; because X was made first, left X with M's old meaning and a stale mark
;;; (#184). Then everything else, once: only a macro's definition makes
;;; anything stale. A macro is recompiled at most four times, so two that
;;; use each other do not go round for ever.
(defun recompile-stale-definitions ()
  (let ((done nil) (turns nil))
    (flet ((again (definition)
             (let* ((key (definition-key definition))
                    (entry (assoc key turns :test #'equal)))
               (unless entry
                 (setq entry (cons key 0))
                 (push entry turns))
               (setf (cdr entry) (+ (cdr entry) 1))
               (setq done (cons (recompile-definition definition)
                                (remove key done :key #'definition-key :test #'equal))))))
      (do ((macro (%stale-macro turns) (%stale-macro turns)))
          ((null macro))
        (again macro))
      (dolist (definition (stale-definitions))
        (unless (eq (definition-kind definition) :macro)
          (again definition))))
    (nreverse done)))

;;; The first stale macro that has not been recompiled four times already.
(defun %stale-macro (turns)
  (dolist (definition (stale-definitions) nil)
    (when (and (eq (definition-kind definition) :macro)
               (< (or (cdr (assoc (definition-key definition) turns :test #'equal)) 0) 4))
      (return definition))))

(defun definition-key (definition)
  (cons (definition-kind definition) (definition-name definition)))

;;; ------------------------------------------------------------------------
;;; The system's own definitions (#151, #209 G4)
;;;
;;; A world records the text of the system's own definitions, as it does a
;;; person's, so that *find where something lives* works in a downloaded
;;; world with no files beside it: `function-lambda-expression`,
;;; `documentation` and the inspector answer for `car` as for a function of
;;; your own. Both builds read every system file once already, the cold
;;; build with the Rust reader and the warm rebuild with the Lisp one, and
;;; each notes where every form began and ended as it reads; the world is
;;; handed those places once the library is loaded, in load order, so that
;;; every rebuilt world is the same. Reading the files a second time, with
;;; the Lisp reader, cost 15 seconds a build (11 microseconds a character,
;;; 1.3 million characters). Each defining form is recorded with its text,
;;; as a packed constant string (#44), and no form: the form is read from
;;; the text when it is asked for, so the world does not keep the library
;;; twice. Nothing is evaluated.

;;; Where the cold build hands its sources over (`boot::build_image`), and
;;; empties again; declared here so that the symbol exists, and is adopted
;;; into QUOKKA, before the build names it.
(defvar %system-sources nil)

;;; SOURCES is a list of (name text . forms), the files in the order they
;;; load, each form `(form start . end)`, where it was read in TEXT.
(defun %record-system-definitions (sources)
  ;; A rebuild records afresh: a definition gone from the files goes.
  (clrhash %system-definitions)
  (let ((*package* %quokka-package))
    (dolist (source sources)
      (let* ((name (car source))
             (text (car (cdr source)))
             (limit (length text)))
        (dolist (span (cdr (cdr source)))
          (%record-system-definition (car span) name
                                     (list text (car (cdr span)) (cdr (cdr span)) limit)))))))

(defun %record-system-definition (form name place)
  (multiple-value-bind (kind definition-name) (%definition-key form)
    (when kind
      (multiple-value-bind (text position) (%place-text-cut place)
        (setf (gethash (cons kind definition-name) %system-definitions)
              (make-instance 'definition
                             :kind kind :name definition-name :form nil :text text
                             :source name :position position :package *package*
                             ;; Number 0, before everything a person
                             ;; defines; their counter is left alone, or a
                             ;; rebuild would renumber their definitions.
                             :object (%definition-object kind definition-name)))))))
