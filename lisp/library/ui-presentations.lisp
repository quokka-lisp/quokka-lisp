;;;; Presentations (#205, phase 5 step E; docs/design.md, *Environment and
;;;; UI*).
;;;;
;;;; A **presentation** is output that remembers what it shows: the object,
;;;; and the presentation type it was shown as. A number the listener
;;;; printed is the number, and a disk in a drawing is the disk, so a click
;;;; on either can hand the object itself to a command. This is the idea
;;;; Symbolics built into Genera and CLIM kept: the screen is not dead text
;;;; to be parsed again, but a view of objects that are still in the world.
;;;;
;;;; A presentation is an output record, a container whose children are its
;;;; text or its shapes, with two slots of its own. Redisplay keeps the
;;;; fresh record (#157), so a presentation on the page holds the object of
;;;; the latest drawing.

(defclass presentation-record (container-record)
  ((object :initarg :object :reader presentation-object)
   (type :initarg :type :reader presentation-type)))
(defmethod record-kind ((record presentation-record)) :presentation)

;;; ------------------------------------------------------------------------
;;; Presentation types
;;;
;;; CLIM's presentation types are a type system of their own, with
;;; parameters (`(integer 0 10)`), options, and methods for presenting,
;;; parsing and comparing. We take its names and a small part of the idea:
;;; a presentation type is a name in a lattice. Every Common Lisp type is
;;; one, and two are compared with `subtypep`; `define-presentation-type`
;;; adds a name under a supertype; and a name nobody defined, such as the
;;; tutorial's `'disk`, is a type of its own directly under `t`. Parameters
;;; wait for fields, which need `parse-input` (phase 6).

;;; Name → `(supertype . description)`.
(defvar %presentation-types (make-hash-table))

(defmacro define-presentation-type (name parameters &key (inherit-from ''t) description)
  `(%define-presentation-type ',name ',parameters ,inherit-from ,description))

(defun %define-presentation-type (name parameters supertype description)
  (unless (and name (symbolp name))
    (error 'type-error :datum name :expected-type 'symbol))
  (when parameters
    (error "presentation types with parameters are not supported yet: ~S" name))
  (setf (gethash name %presentation-types) (cons supertype description))
  name)

;;; Is TYPE a Common Lisp type, one `subtypep` and `typep` can be asked
;;; about? Asked of `typep` with a handler, since an unknown name signals.
(defun %lisp-type-p (type)
  (and (not (and (symbolp type) (nth-value 1 (gethash type %presentation-types))))
       (handler-case (progn (typep nil type) t)
         (error () nil))))

;;; Is presentation type TYPE a subtype of SUPERTYPE? One value, a boolean.
(defun presentation-subtypep (type supertype)
  (cond ((or (eq supertype t) (equal type supertype)) t)
        ((and (symbolp type) (nth-value 1 (gethash type %presentation-types)))
         (presentation-subtypep (car (gethash type %presentation-types)) supertype))
        ((and (%lisp-type-p type) (%lisp-type-p supertype))
         (values (handler-case (subtypep type supertype) (error () nil))))
        (t nil)))

;;; Is OBJECT of presentation type TYPE? A defined type cannot say which
;;; objects are its own, so it answers as its Lisp supertype would.
(defun presentation-typep (object type)
  (cond ((eq type t) t)
        ((and (symbolp type) (nth-value 1 (gethash type %presentation-types)))
         (presentation-typep object (car (gethash type %presentation-types))))
        ((%lisp-type-p type) (values (handler-case (typep object type) (error () nil))))
        (t nil)))

;;; The type an object is presented as when none is given: its class's
;;; name.
(defun presentation-type-of (object)
  (class-name (class-of object)))

;;; Does PRESENTATION supply an argument of TYPE? Its type is a subtype of
;;; TYPE, or TYPE is a Lisp type and its object is of it.
(defun %presentation-matches-p (presentation type)
  (or (presentation-subtypep (presentation-type presentation) type)
      (and (%lisp-type-p type) (presentation-typep (presentation-object presentation) type))))

;;; ------------------------------------------------------------------------
;;; Presentation methods (#302)
;;;
;;; CLIM's presentation generic functions, `parse-input` here and `present`
;;; (step E), choose a method by a presentation type. A type is a name in
;;; the lattice above, not always a class, so CLOS cannot choose it:
;;; `define-presentation-method` keeps a function under the generic
;;; function's name and the type's, and a call finds the most specific
;;; along the type's supertypes, as CLOS would along a class's precedence
;;; list. A class's name, such as the Rolodex's `card`, is a type whose
;;; supertypes are its superclasses.

;;; Generic function name → `((type . function)...)`.
(defvar %presentation-methods (make-hash-table :test 'eq))

;;; `(define-presentation-method name lambda-list body...)`: LAMBDA-LIST
;;; has one parameter written `(var type-name)`, as CLIM writes it, and VAR
;;; is bound to the type the method was called with. A parameter written
;;; `(var class)` after it, as CLIM specialises a view, is plain here.
(defmacro define-presentation-method (name lambda-list &body body)
  (let* ((spec (find-if #'consp lambda-list))
         (plain (mapcar (lambda (p) (if (consp p) (car p) p)) lambda-list)))
    (unless spec
      (error "~S's lambda list has no parameter (type name): ~S" name lambda-list))
    `(%add-presentation-method ',name ',(cadr spec)
                               (lambda ,plain (declare (ignorable ,(car spec))) ,@body))))

(defun %add-presentation-method (name type function)
  (let* ((methods (gethash name %presentation-methods))
         (old (assoc type methods)))
    (if old
        (setf (cdr old) function)
        (setf (gethash name %presentation-methods) (acons type function methods)))
    name))

;;; The function for the generic function NAME and presentation TYPE, or
;;; nil.
(defun %find-presentation-method (name type)
  (let ((methods (gethash name %presentation-methods)))
    (and methods
         (dolist (each (%presentation-type-lineage type) nil)
           (let ((entry (assoc each methods)))
             (when entry (return (cdr entry))))))))

;;; TYPE and its supertypes, most specific first, ending with t.
(defun %presentation-type-lineage (type)
  (cond ((eq type t) (list t))
        ((and (symbolp type) (nth-value 1 (gethash type %presentation-types)))
         (cons type (%presentation-type-lineage (car (gethash type %presentation-types)))))
        ((and (symbolp type) (find-class type nil))
         (append (mapcar #'class-name (%class-ancestors (find-class type)))
                 (list t)))
        (t (list type t))))

;;; ------------------------------------------------------------------------
;;; Making presentations

;;; `(with-output-as-presentation (stream object type) body...)`: what BODY
;;; writes to STREAM (t: `*standard-output*`), or draws inside
;;; `with-drawing`, is a presentation of OBJECT as TYPE. CLIM's macro, and
;;; like CLIM's it answers the presentation.
(defmacro with-output-as-presentation ((stream object type &key single-box) &body body)
  (declare (ignore single-box))
  (let ((var (if (member stream '(t nil)) '*standard-output* stream)))
    `(%call-with-presentation ,var ,object ,type (lambda (,var) ,@body))))

;;; In a drawing, the presentation is a group of the shapes BODY draws, so
;;; the page finds it under them at any scale. Elsewhere it is built where
;;; BODY runs, detached, through a stream of its own, and then put where
;;; STREAM writes by the command loop, as a drawing is (#149): so a form in
;;; the listener's thread can present. A stream that keeps no records (a
;;; string stream, the console) is written to plainly.
(defun %call-with-presentation (stream object type thunk)
  (let ((record (make-instance 'presentation-record :object object :type type)))
    (cond (*drawing*
           (add-record *drawing* record)
           (let ((*drawing* record))
             (funcall thunk stream))
           record)
          ((stream-record-stream stream)
           (let ((inner (make-record-stream record))
                 (outer (stream-record-stream stream)))
             (setf (stream-text-style inner) (stream-text-style outer)
                   (stream-ink inner) (stream-ink outer)
                   (%stream-column inner) (stream-line-column stream))
             (funcall thunk inner)
             (%add-presented stream record)
             record))
          (t (funcall thunk stream)
             nil))))

(defun %add-presented (stream record)
  (force-output stream)
  (call-in-command-loop
   (lambda ()
     (let ((target (stream-record-stream stream)))
       (add-record (stream-container target) record)
       (setf (%stream-current target) nil)))))

;;; Write OBJECT to STREAM (t: `*standard-output*`) as a presentation of
;;; TYPE: by the type's `present` method, found along its supertypes
;;; (`define-presentation-method present (object (type card) stream
;;; view)`), else as `prin1` writes it (#303). CLIM's `present`; there is
;;; one view, which a method is given as nil.
(defun present (object &optional (type (presentation-type-of object))
                &key (stream *standard-output*) view)
  (let ((stream (if (member stream '(t nil)) *standard-output* stream)))
    (with-output-as-presentation (stream object type)
      (let ((method (%find-presentation-method 'present type)))
        (if method
            (funcall method object type stream view)
            (prin1 object stream))))))

;;; The innermost presentation an event's record is in, if any: what a
;;; click was on.
(defun event-presentation (event)
  (let ((target (event-target event)))
    (and target (%presentation-around target))))

(defun %presentation-around (record)
  (do ((r record (record-parent r)))
      ((null r) nil)
    (when (typep r 'presentation-record) (return r))))
