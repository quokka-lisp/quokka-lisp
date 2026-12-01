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
