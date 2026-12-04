;;; A defining form that names a COMMON-LISP symbol is refused with a
;;; package-error and a continue restart (#253), as SBCL's package locks
;;; refuse it. Each refused definition leaves the standard one in place.

(defun length (x) x)
(length '(1 2 3))
(defmacro when (x) x)
(when nil 1)
(deftype cdr () 'integer)
(defclass list () ())
(defstruct (vector) a)
(define-condition simple-error (error) ())
(defconstant car 1)
(car '(1 2))
(defun (setf car) (v x) (list v x))
(define-compiler-macro length (x) x)
(defsetf car (x) (v) (list x v))
(define-symbol-macro pi 3)
(define-modify-macro incf () +)
;;; Quokka checks a form `eval` is given, as the listener and `load` give
;;; it, so a definition inside another form goes through `eval` here.
(block b
  (handler-bind ((package-error
                   (lambda (c)
                     (return-from b (list (package-name (package-error-package c))
                                          (not (null (find-restart 'continue c))))))))
    (eval '(defun reverse (x) x))))
(reverse '(1 2 3))

;;; A person's own names, and a method on a standard generic function for a
;;; person's own object, are not refused.
(defun my-length (x) (if (null x) 0 (+ 1 (my-length (cdr x)))))
(my-length '(1 2 3))
(progn (defmethod print-object ((x (eql 'locked-test)) s) (write-string "locked" s)) t)
(progn (defun a-part () 1) (defun nconc (x) x))
(nconc (list 1) (list 2))

;;; The continue restart defines the name anyway; `ed` is the system's own
;;; in Quokka (#324), and this one replaces it.
(handler-bind ((package-error #'continue))
  (eval '(defun ed (&optional x) (list :mine x))))
(ed "notes")
