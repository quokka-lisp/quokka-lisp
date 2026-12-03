;;; Documentation strings across redefinition (#259). Tier 1.
;;;
;;; A function, a macro, a compiler macro and a setf expander keep their
;;; string with the definition, as SBCL keeps it in the object: a new
;;; definition has its own string, or none. A variable, a class, a type, a
;;; structure and a generic function keep the string they were last given
;;; until a definition gives another. A string set through a function's
;;; name is the function object's, and the reverse.

(progn (defpackage :documentation-redefined
         (:use :common-lisp #+sbcl :sb-mop #+quokka :quokka-mop))
       t)
(progn (in-package :documentation-redefined) t)

;; A function's string, set through its name or its object, is one string.
(defun f1 (x) "f1 doc" x)
(setf (documentation 'f1 'function) "new f1")
(documentation #'f1 t)
(documentation #'f1 'function)
(setf (documentation #'f1 t) "via the object")
(documentation 'f1 'function)

;; A new definition has its own string, or none.
(defun f1 (x) "f1 doc again" x)
(documentation 'f1 'function)
(documentation #'f1 t)
(defun f1 (x) x)
(documentation 'f1 'function)

;; A setf function is documented under its name and its object alike.
(defun (setf sf1) (v x) "sf1 doc" (list v x))
(documentation #'(setf sf1) t)
(documentation '(setf sf1) 'function)
(setf (documentation '(setf sf1) 'function) "sf1 new")
(documentation #'(setf sf1) t)

;; A macro: its function is documented as the macro is.
(defmacro m1 () "m1 doc" nil)
(documentation (macro-function 'm1) t)
(documentation 'm1 'function)
(setf (documentation 'm1 'function) "m1 new")
(documentation (macro-function 'm1) t)
(defmacro m1 () nil)
(documentation 'm1 'function)
(documentation (macro-function 'm1) t)

;; A variable keeps its string until a definition gives another.
(defvar *v1* 1 "v1 first")
(setf (documentation '*v1* 'variable) nil)
(documentation '*v1* 'variable)
(defvar *v1* 2 "v1 second")
(documentation '*v1* 'variable)
(setf (documentation '*v1* 'variable) "set")
(defvar *v1* 3)
(documentation '*v1* 'variable)

;; So does a class, and a slot has its own.
(progn (defclass c1 () ((a :documentation "slot a doc")) (:documentation "c1 doc")) :defined)
(documentation (first (class-direct-slots (find-class 'c1))) t)
(setf (documentation 'c1 'type) "c1 new")
(progn (defclass c1 () ((a))) :defined)
(documentation 'c1 'type)
(progn (defclass c1 () ((a)) (:documentation "c1 again")) :defined)
(documentation 'c1 'type)
(documentation (find-class 'c1) t)

;; A type.
(deftype t1 () "t1 doc" 'integer)
(setf (documentation 't1 'type) "t1 new")
(deftype t1 () 'integer)
(documentation 't1 'type)
(deftype t1 () "t1 again" 'integer)
(documentation 't1 'type)

;; A generic function.
(progn (defgeneric g1 (x) (:documentation "g1 doc")) :defined)
(setf (documentation 'g1 'function) "g1 new")
(documentation #'g1 t)
(progn (defgeneric g1 (x)) :defined)
(documentation 'g1 'function)
(progn (defgeneric g1 (x) (:documentation "g1 again")) :defined)
(documentation 'g1 'function)

;; A structure.
(defstruct (st1) "st1 doc" a)
(setf (documentation 'st1 'structure) "st1 new")
(defstruct (st1) a)
(documentation 'st1 'structure)
(documentation 'st1 'type)

;; A compiler macro and a setf expander go with their definition.
(define-compiler-macro f2 (&whole w x) "cm doc" (declare (ignore x)) w)
(documentation 'f2 'compiler-macro)
(setf (documentation 'f2 'compiler-macro) "cm new")
(define-compiler-macro f2 (&whole w x) (declare (ignore x)) w)
(documentation 'f2 'compiler-macro)
(defsetf s2 set-s2 "s2 doc")
(documentation 's2 'setf)
(setf (documentation 's2 'setf) "s2 new")
(defsetf s2 set-s2)
(documentation 's2 'setf)

;; A slot definition's string can be changed.
(setf (documentation (first (class-direct-slots (find-class 'c1))) t) "slot a new")
(documentation (first (class-direct-slots (find-class 'c1))) t)

;; macro-function gives the same function each time, and the one it was given.
(eq (macro-function 'm1) (macro-function 'm1))
(let ((expander (lambda (form env) (declare (ignore form env)) :expanded)))
  (setf (macro-function 'm3) expander)
  (eq (macro-function 'm3) expander))
(m3)

;; A string set on a name that is not yet a function is not the function's.
(setf (documentation 'f4 'function) "before")
(defun f4 () nil)
(documentation 'f4 'function)

;; A condition keeps its string as a class does.
(progn (define-condition c2 (error) () (:documentation "c2 doc")) :defined)
(progn (define-condition c2 (error) ()) :defined)
(documentation 'c2 'type)

;; A compiler macro taken away takes its string with it; one on a setf
;; function's name is documented under that name.
(define-compiler-macro f5 (&whole w) "f5 cm" w)
(setf (compiler-macro-function 'f5) nil)
(documentation 'f5 'compiler-macro)
(defun (setf f6) (v x) (list v x))
(define-compiler-macro (setf f6) (&whole w v x) "f6 cm" (declare (ignore v x)) w)
(documentation '(setf f6) 'compiler-macro)
