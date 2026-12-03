;;;; Symbols and their cells (#63, step P of #39).
;;;;
;;;; A symbol is a small object with a name, a value cell, a function cell, a
;;;; property list and a home (chapter 5). Tier 0 could read and write the
;;;; first three; this file is the rest of CLHS chapter 10 that is about the
;;;; cells, and chapter 5's `fdefinition` and `macro-function`.
;;;;
;;;; Decided in #63 (Carsten): the property list through two primitives,
;;;; `symbol-plist` and `%set-symbol-plist`, with everything else here
;;;; (decision 1); `fboundp`, `fmakunbound` and `functionp` primitives,
;;;; because only Rust can empty a cell or tell a closure from a macro
;;;; (decision 2); `macro-function` asking the environment first (decision
;;;; 3). `defconstant` and `constantp` are in `specials.lisp`, beside
;;;; `defvar` (decision 4).

;;; ------------------------------------------------------------------------
;;; Property lists (CLHS 10.2)

;;; `(get symbol indicator)` — a property of SYMBOL, or DEFAULT. The plist
;;; alternates indicators and values, as `getf` reads one.
(defun get (symbol indicator &optional default)
  (getf (symbol-plist symbol) indicator default))

;;; `(setf (get symbol indicator) value)`: change the value if the property
;;; is there, or put a new one on the front of the list.
(defun %put (symbol indicator value)
  (%set-symbol-plist symbol (%putf (symbol-plist symbol) indicator value))
  value)

;;; DEFAULT is evaluated, as CLHS says, and has no other use here.
(defsetf get (symbol indicator &optional default) (value)
  `(progn ,default (%put ,symbol ,indicator ,value)))

(defsetf symbol-plist %set-symbol-plist)

;;; `(remprop symbol indicator)` — remove the property, destructively, and
;;; say whether it was there.
(defun remprop (symbol indicator)
  (let ((plist (symbol-plist symbol)))
    (cond ((null plist) nil)
          ((eq (car plist) indicator)
           (%set-symbol-plist symbol (cddr plist))
           t)
          (t (%remove-property (cdr plist) indicator)))))

;;; AFTER is the cons holding a value; the next property starts after it.
(defun %remove-property (after indicator)
  (let ((next (cdr after)))
    (cond ((null next) nil)
          ((eq (car next) indicator)
           (rplacd after (cddr next))
           t)
          (t (%remove-property (cdr next) indicator)))))

;;; `(get-properties plist indicators)` — the first property of PLIST whose
;;; indicator is one of INDICATORS: its indicator, its value, and the tail
;;; of PLIST it starts; or three nils.
(defun get-properties (plist indicators)
  (cond ((null plist) (values nil nil nil))
        ((member (car plist) indicators :test #'eq)
         (values (car plist) (cadr plist) plist))
        (t (get-properties (cddr plist) indicators))))

;;; ------------------------------------------------------------------------
;;; Function cells (CLHS 5.3)

;;; A function name is a symbol or `(setf symbol)` (CLHS 5.1.2.9, #78).
;;; Since #78 a setf function is the function of a symbol the prelude's
;;; `%setf-function-symbol` keeps, so each function below finds that symbol
;;; and asks the primitive about it. Asking does not make the symbol: only
;;; defining a setf function does. Anything else is not a function name at
;;; all, a `type-error` (#75).
(defun %check-function-name (name)
  (if (not (or (symbolp name) (%setf-function-name-p name)))
      (error 'type-error :datum name
                         :expected-type '(or symbol (cons (eql setf) (cons symbol null)))))
  name)

;;; The symbol whose function cell holds NAME's definition, or nil for a
;;; setf function never defined.
(defun %function-cell (name)
  (if (symbolp (%check-function-name name))
      name
      (%setf-function-symbol-if-any (second name))))

(defun fboundp (name)
  (let ((symbol (%function-cell name)))
    (cond ((symbolp name) (%fboundp name))
          (symbol (%fboundp symbol))
          (t nil))))

(defun fmakunbound (name)
  (let ((symbol (%function-cell name)))
    (if (or symbol (symbolp name)) (%fmakunbound (if (symbolp name) name symbol)))
    name))

;;; `fdefinition` of a special operator is not an error: CLHS leaves its
;;; value to the implementation, and SBCL's is a function that refuses to be
;;; called, which is what this is.
(defun fdefinition (name)
  (let ((symbol (%function-cell name)))
    (cond ((and (symbolp name) (special-operator-p name))
           (lambda (&rest arguments)
             arguments
             (error 'undefined-function "a special operator is not a function" name)))
          ((and symbol (or (symbolp name) (%fboundp symbol))) (symbol-function symbol))
          (t (error 'undefined-function "undefined function" name)))))

(defun %set-fdefinition (name function)
  (%set-symbol-function (%function-name-symbol (%check-function-name name)) function))

(defsetf fdefinition %set-fdefinition)

;;; `(macro-function symbol [environment])` — SYMBOL's expander, as CL calls
;;; one: a function of the form and the environment. A local `macrolet`
;;; macro in ENVIRONMENT hides a global one of the same name (#53). A macro
;;; object is called the same way since #76, but it is not itself a function
;;; (`functionp` says no), so it is handed back wrapped in one.
(defun macro-function (symbol &optional environment)
  (let ((local (%environment-macro environment symbol)))
    (if local
        (lambda (form env) (%expand local form env))
        (let ((expander (%macro-function symbol)))
          (if expander (%macro-wrapper symbol expander) nil)))))

;;; The function `macro-function` hands back for a global macro is made once
;;; for each definition and kept on the symbol as (macro . function): asked
;;; twice, `macro-function` gives the same function, as SBCL's does, and
;;; `documentation` finds the macro a function stands for (#259) through
;;; `%macro-wrappers`, each such function with its symbol, the older ones of
;;; that symbol dropped as a new one is kept.
;;;
;;; Nothing locks the two: two threads that ask for a new macro's function
;;; at the same moment may each make one, and one of them may be left out
;;; of `%macro-wrappers`. That function still expands the macro; only
;;; `eq` with the other, and `documentation` of it, are lost, once. A lock
;;; on every `macro-function`, which help while typing calls for every
;;; symbol, would cost more than that.
(defvar %macro-wrappers nil)

(defun %macro-wrapper (symbol expander)
  (let ((kept (get symbol '%macro-wrapper)))
    (if (and kept (eq (car kept) expander))
        (cdr kept)
        (%keep-macro-wrapper symbol expander (%make-macro-wrapper expander)))))

;;; Made apart from `%macro-wrapper`, whose frame holds the wrapper it
;;; replaces: a closure keeps the frame it was made in, and each wrapper
;;; held the one before it, back through every rebuild (C3 was 257 words
;;; larger than C2).
(defun %make-macro-wrapper (expander)
  (lambda (form env) (%expand expander form env)))

(defun %keep-macro-wrapper (symbol expander function)
  (%put symbol '%macro-wrapper (cons expander function))
  (setq %macro-wrappers (cons (cons function symbol)
                              (%drop-macro-wrappers symbol %macro-wrappers)))
  function)

(defun %drop-macro-wrappers (symbol wrappers)
  (cond ((null wrappers) nil)
        ((eq (cdr (car wrappers)) symbol) (%drop-macro-wrappers symbol (cdr wrappers)))
        (t (cons (car wrappers) (%drop-macro-wrappers symbol (cdr wrappers))))))

;;; The symbol whose macro FUNCTION is, as `macro-function` made it or was
;;; given it, while the macro is still that one; or nil.
(defun %macro-wrapper-owner (function)
  (do ((rest %macro-wrappers (cdr rest)))
      ((null rest) nil)
    (when (eq (car (car rest)) function)
      (let* ((symbol (cdr (car rest)))
             (kept (get symbol '%macro-wrapper)))
        (return (and kept (eq (cdr kept) function)
                     (eq (car kept) (%macro-function symbol))
                     symbol))))))

;;; `(setf (macro-function symbol) function)` — FUNCTION, a function of the
;;; form and the environment as CL defines one, becomes SYMBOL's macro: a
;;; macro object that calls it, since #76 with the same two arguments.
;;; `macro-function` gives FUNCTION itself back, as SBCL's does.
(defun %set-macro-function (symbol function)
  (let ((macro (%make-macro (lambda (form environment) (funcall function form environment)))))
    (%set-symbol-function symbol macro)
    (%keep-macro-wrapper symbol macro function)))

(defsetf macro-function (symbol &optional environment) (function)
  `(progn ,environment (%set-macro-function ,symbol ,function)))

;;; `(copy-symbol symbol [copy-props])` — a new uninterned symbol of the
;;; same name; with COPY-PROPS, its value, function and a copy of its
;;; property list too (#68).
(defun copy-symbol (symbol &optional copy-props)
  (let ((copy (make-symbol (symbol-name symbol))))
    (if copy-props
        (progn
          (if (boundp symbol) (set copy (symbol-value symbol)))
          (if (fboundp symbol) (%set-symbol-function copy (symbol-function symbol)))
          (%set-symbol-plist copy (copy-list (symbol-plist symbol)))))
    copy))

;;; The number the next `gensym` puts in its name (CLHS 10.2). `gensym`
;;; itself is in `packages.lisp`, which loads last; the variable is here, so
;;; that it is special before `rebuild.lisp` binds it (step Y, #72).
(defvar *gensym-counter* 0)
