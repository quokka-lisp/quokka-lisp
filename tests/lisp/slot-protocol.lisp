;;;; The slot protocol (#152): a program's metaclass sees slot access
;;;; through slot-value-using-class and its kin, and a class of the
;;;; standard metaclass is not affected. Tier 1: compiled and SBCL only.

(progn (defpackage :slot-protocol-test
         (:use :common-lisp #+sbcl :sb-mop #+quokka :quokka-mop))
       :ok)
(progn (in-package :slot-protocol-test) :ok)

(progn
  (defclass counting-class (standard-class) ())
  (defmethod validate-superclass ((class counting-class) (super standard-class)) t)
  (defvar *writes* nil)
  (defvar *reads* 0)
  (defmethod (setf slot-value-using-class) :after (new (class counting-class) object slot)
    (push (list (slot-definition-name slot) new) *writes*))
  (defmethod slot-value-using-class :after ((class counting-class) object slot)
    (incf *reads*))
  (defclass spot () ((x :initarg :x :accessor spot-x) (y :initform 0 :accessor spot-y))
    (:metaclass counting-class))
  (defclass plain-spot () ((x :initarg :x :accessor plain-x)))
  :ok)

(progn (defvar *s* (make-instance 'spot :x 1)) :ok)
(reverse *writes*)
(setf (spot-x *s*) 5)
(setf (slot-value *s* 'y) 7)
(reverse *writes*)
(list (spot-x *s*) (slot-value *s* 'y) *reads*)
(slot-boundp *s* 'x)
(progn (slot-makunbound *s* 'x) (slot-boundp *s* 'x))
(handler-case (spot-x *s*) (unbound-slot () :unbound))
(class-name (class-of (class-of *s*)))

(progn (defvar *p* (make-instance 'plain-spot :x 3)) :ok)
(setf (plain-x *p*) 4)
(list (plain-x *p*) (length *writes*))

;; A class keeps its metaclass; shared-initialize asks
;; slot-boundp-using-class whether a slot needs its initform; a standard
;; class under a class of a program's metaclass is refused unless a
;; validate-superclass method allows it (#266).
(progn
  (defclass bound-asking-class (standard-class) ())
  (defmethod validate-superclass ((class bound-asking-class) (super standard-class)) t)
  (defvar *bound-asks* 0)
  (defmethod slot-boundp-using-class ((class bound-asking-class) object slot)
    (incf *bound-asks*)
    (call-next-method))
  (defclass asked () ((a :initform 1) (b :initarg :b)) (:metaclass bound-asking-class))
  :ok)
(progn (setq *bound-asks* 0) (make-instance 'asked :b 2) *bound-asks*)
(progn (defclass kept () ()) :ok)
(handler-case (progn (defclass kept () () (:metaclass bound-asking-class)) :changed)
  (error () :refused))
(class-name (class-of (find-class 'kept)))
(progn (defclass under-asking () () (:metaclass bound-asking-class)) :ok)
(handler-case (progn (defclass standard-under (under-asking) ()) :accepted)
  (error () :refused))
(find-class 'standard-under nil)
(progn (defclass asking-under (under-asking) () (:metaclass bound-asking-class)) :accepted)
(progn
  (defmethod validate-superclass ((class standard-class) (super bound-asking-class)) t)
  (defclass standard-under-2 (under-asking) ())
  :accepted)


;;; A class with a metaclass of its own is a type like any other class:
;;; `subtypep` once took it for a built-in one and never returned (#342).
(progn
  (defclass own-metaclass (standard-class) ())
  (defmethod validate-superclass ((class own-metaclass) (superclass standard-class)) t)
  (defclass own-a () () (:metaclass own-metaclass))
  (defclass own-b (own-a) () (:metaclass own-metaclass))
  :ok)
(multiple-value-list (subtypep 'own-a 'string))
(multiple-value-list (subtypep 'integer 'own-a))
(multiple-value-list (subtypep 'own-b 'own-a))
(multiple-value-list (subtypep 'own-a 'own-b))
(multiple-value-list (subtypep 'own-b 'standard-object))
(multiple-value-list (subtypep '(and own-a string) nil))
