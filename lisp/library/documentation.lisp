;;;; documentation.lisp — documentation strings (CLHS `documentation`; phase 5
;;;; step C, #146), and asking the person yes or no (CLHS 21, `y-or-n-p`)
;;;;
;;;; A documentation string is kept where SBCL keeps it, which decides what
;;;; a redefinition does to it (#259):
;;;;
;;;; 1. A function's, a macro's and a compiler macro's goes with the object
;;;;    the definition made. A string given to `(setf
;;;;    documentation)` is kept in `%documentation` under that object, so a
;;;;    name and its function share one string; otherwise it is the string in
;;;;    the defining form, which the world records (`definitions.lisp`,
;;;;    chapter 84), if that form made the object there now. A new
;;;;    definition makes a new object, with its own string or none.
;;;; 2. A variable's, a type's and a structure's goes with the name, on its
;;;;    property list, set by a definition that has one and by `(setf
;;;;    documentation)`; a definition without one leaves it. A setf
;;;;    expander's is on the name's too, since `defsetf`'s short form makes
;;;;    no object, but every definition sets it, to its string or nil.
;;;; 3. A class's, a generic function's, a method's and a slot definition's
;;;;    is in the slot each keeps it in, which a redefinition without one
;;;;    leaves as well, except a condition's: `define-condition` without one
;;;;    leaves it nil, as SBCL's does.
;;;; 4. Anything else, a package, a method combination or a name not yet
;;;;    defined, in `%documentation` under the object and the type. A
;;;;    function name's is asked for last, after the function's own, so a
;;;;    `defun` without a string leaves it, as in SBCL.
;;;;
;;;; Until #259 every string given to `(setf documentation)` went in the
;;;; table under the name and was asked for first, so it hid every later
;;;; definition's, and a function and its name kept two.
;;;;
;;;; The system's own definitions are recorded (#151), but the library writes
;;;; its documentation in comments, not strings, so `(documentation 'car
;;;; 'function)` is nil. CLHS allows nil for any documentation string.

;;; Strings given to `(setf documentation)`, keyed by (object . doc-type).
(defvar %documentation (make-hash-table :test 'equal))

;;; What a property list holds when no string was put there.
(defvar %no-documentation (list :no-documentation))

;;; The definition kinds each documentation type of a symbol looks in.
(defvar %documentation-kinds
  '((function :function :command :macro :generic-function)
    (variable :variable :constant)
    (type :type :class :structure :condition)
    (structure :structure)
    (setf :setf-expander)
    (compiler-macro :compiler-macro)
    (method-combination :method-combination)))

;;; The documentation string in BODY, the forms after a lambda list: a
;;; string among the leading declarations, so long as a form follows it
;;; (a body that is only a string returns it, and documents nothing).
(defun %body-documentation (body)
  (do ((rest body (cdr rest)))
      ((null rest) nil)
    (let ((form (car rest)))
      (cond ((and (stringp form) (cdr rest)) (return form))
            ((and (consp form) (eq (car form) 'declare)))
            (t (return nil))))))

;;; The `(:documentation string)` among OPTIONS.
(defun %option-documentation (options)
  (let ((option (assoc :documentation (remove-if-not #'consp options))))
    (if (and option (stringp (second option))) (second option) nil)))

;;; The documentation string of FORM, a defining form of KIND, or nil.
(defun %form-documentation (kind form)
  (let ((rest (cddr form)))
    (case kind
      ((:function :command :macro :type :compiler-macro)
       (and (consp rest) (%body-documentation (cdr rest))))
      ((:variable :constant)
       (and (consp rest) (stringp (second rest)) (second rest)))
      ((:generic-function :package)
       (%option-documentation (if (eq kind :package) rest (cdr rest))))
      ((:class :condition)
       (%option-documentation (cddr rest)))
      (:structure
       (and (stringp (car rest)) (car rest)))
      (:setf-expander
       (cond ((and (consp rest) (symbolp (car rest)))
              (and (stringp (second rest)) (second rest)))
             ((consp rest) (%body-documentation (cddr rest)))
             (t nil)))
      (:method-combination
       (or (getf (if (keywordp (car rest)) rest nil) :documentation)
           (and (consp rest) (consp (cdr rest)) (%body-documentation (cddr rest)))))
      (t nil))))

;;; The string recorded for a definition of NAME of one of KINDS.
(defun %recorded-documentation (name kinds)
  (dolist (kind kinds nil)
    (let ((definition (find-definition name kind)))
      (when definition
        (let ((string (%form-documentation kind (definition-form definition))))
          (when string (return string)))))))

;;; For a function `t` and `function` are one documentation type, and for a
;;; class `t` and `type`: CLHS's table gives each object one string.
(defun %documentation-type (x doc-type)
  (cond ((and (functionp x) (eq doc-type 'function)) t)
        ((and (typep x 'class) (eq doc-type 'type)) t)
        (t doc-type)))

(defun %function-name-p (x)
  (or (symbolp x) (and (consp x) (eq (car x) 'setf) (consp (cdr x)) (symbolp (second x))
                       (null (cddr x)))))

;;; The object a function name's string goes with: its macro, or its
;;; function, or nil when it names neither. A generic function keeps its own
;;; and is not asked for here.
(defun %named-function-object (name)
  (cond ((and (symbolp name) (%macro-function name)))
        ((and (fboundp name) (not (and (symbolp name) (special-operator-p name))))
         (fdefinition name))
        (t nil)))

;;; The string of OBJECT, a function or a macro made by a definition of KIND
;;; named NAME: the one `(setf documentation)` gave it, or else the recorded
;;; defining form's, if that form made OBJECT.
(defun %object-documentation (object name kind)
  (multiple-value-bind (string found) (gethash (cons object 'function) %documentation)
    (if found string (%object-documentation-of-kind object name kind))))

;;; The string in the recorded definition of KIND named NAME, if that
;;; definition made OBJECT.
(defun %object-documentation-of-kind (object name kind)
  (and (%function-name-p name)
       (let ((definition (find-definition name kind)))
         (and definition (eq (definition-object definition) object)
              (%form-documentation kind (definition-form definition))))))

;;; A function's string, whatever the function: a generic function keeps its
;;; own; one `macro-function` gave is its macro's; any other is the
;;; function's own, found under its name.
(defun %function-documentation (function)
  (let ((macro-name (%macro-wrapper-owner function)))
    (cond ((typep function 'generic-function) (%gf-documentation function))
          (macro-name (%object-documentation (%macro-function macro-name) macro-name :macro))
          (t (%object-documentation function (%function-name function) :function)))))

;;; The object a compiler macro's string goes with.
(defun %expander-object (name)
  (compiler-macro-function name))

;;; A string kept on NAME's property list under INDICATOR, or else the one
;;; recorded with a definition of one of KINDS.
(defun %property-documentation (name indicator kinds)
  (let ((string (get name indicator %no-documentation)))
    (if (eq string %no-documentation)
        (%recorded-documentation name kinds)
        string)))

;;; A class whose string is in its slot: a structure's is its name's, as a
;;; type's is.
(defun %slot-documented-class-p (class)
  (and (typep class 'class) (not (typep class 'structure-class))))

(defun %documentation-of (x doc-type)
  (let ((doc-type (%documentation-type x doc-type)))
    (cond ((and (%function-name-p x) (eq doc-type 'function))
           (let ((object (%named-function-object x)))
             (cond ((typep object 'generic-function) (%gf-documentation object))
                   ;; A string given to the name before it was defined is
                   ;; the last place looked, as in SBCL: a `defun` without
                   ;; one leaves it.
                   (t (or (and object
                               (%object-documentation
                                object x (if (and (symbolp x) (%macro-function x))
                                             :macro
                                             :function)))
                          (values (gethash (cons x 'function) %documentation)))))))
          ((and (%function-name-p x) (eq doc-type 'compiler-macro))
           (let ((object (%expander-object x)))
             (multiple-value-bind (string found)
                 (gethash (cons (or object x) doc-type) %documentation)
               (cond (found string)
                     ((null object) nil)
                     (t (%object-documentation-of-kind object x :compiler-macro))))))
          ((and (symbolp x) (eq doc-type 'setf))
           (%property-documentation x '%setf-documentation '(:setf-expander)))
          ((and (symbolp x) (eq doc-type 'variable))
           (%property-documentation x '%variable-documentation '(:variable :constant)))
          ((and (symbolp x) (member doc-type '(type structure)))
           (let ((class (find-class x nil)))
             (if (and (eq doc-type 'type) (%slot-documented-class-p class))
                 (%class-documentation class)
                 (%property-documentation x '%type-documentation '(:type :structure)))))
          ((functionp x) (and (eq doc-type t) (%function-documentation x)))
          ((typep x 'class)
           (cond ((not (eq doc-type t)) nil)
                 ((%slot-documented-class-p x) (%class-documentation x))
                 (t (%property-documentation (%class-name x) '%type-documentation
                                             '(:type :structure)))))
          ((typep x 'method) (and (eq doc-type t) (%method-documentation x)))
          ((typep x 'slot-definition)
           (and (eq doc-type t) (%slot-definition-documentation x)))
          (t (multiple-value-bind (string found) (gethash (cons x doc-type) %documentation)
               (cond (found string)
                     ((and (packagep x) (eq doc-type t))
                      (%recorded-documentation (package-name x) '(:package)))
                     ((%function-name-p x)
                      (%recorded-documentation
                       x (cdr (assoc doc-type %documentation-kinds))))
                     (t nil)))))))

(defgeneric documentation (x doc-type))

(defmethod documentation (x doc-type)
  (%documentation-of x doc-type))

(defgeneric (setf documentation) (new-value x doc-type))

;;; CLHS: the string is the one asked for from now on. It goes where
;;; `%documentation-of` looks first for X and DOC-TYPE.
(defmethod (setf documentation) (new-value x doc-type)
  (let ((doc-type (%documentation-type x doc-type)))
    (cond ((and (%function-name-p x) (eq doc-type 'function))
           (let ((object (%named-function-object x)))
             (if (typep object 'generic-function)
                 (%set-gf-documentation object new-value)
                 (setf (gethash (cons (or object x) 'function) %documentation) new-value))))
          ((and (%function-name-p x) (eq doc-type 'compiler-macro))
           (setf (gethash (cons (or (%expander-object x) x) doc-type) %documentation)
                 new-value))
          ((and (symbolp x) (eq doc-type 'setf))
           (%put x '%setf-documentation new-value))
          ((and (symbolp x) (eq doc-type 'variable))
           (%put x '%variable-documentation new-value))
          ((and (symbolp x) (member doc-type '(type structure)))
           (let ((class (find-class x nil)))
             (if (and (eq doc-type 'type) (%slot-documented-class-p class))
                 (%set-class-documentation class new-value)
                 (%put x '%type-documentation new-value))))
          ((and (functionp x) (eq doc-type t))
           (cond ((typep x 'generic-function) (%set-gf-documentation x new-value))
                 ((%macro-wrapper-owner x)
                  (setf (gethash (cons (%macro-function (%macro-wrapper-owner x)) 'function)
                                 %documentation)
                        new-value))
                 (t (setf (gethash (cons x 'function) %documentation) new-value))))
          ((and (typep x 'class) (eq doc-type t))
           (if (%slot-documented-class-p x)
               (%set-class-documentation x new-value)
               (%put (%class-name x) '%type-documentation new-value)))
          ;; A method keeps its string in slot 5 (`%method-documentation`).
          ((and (typep x 'method) (eq doc-type t)) (%set-slot-at x 5 new-value))
          ((and (typep x 'slot-definition) (eq doc-type t))
           (%set-slot-definition-documentation x new-value))
          (t (setf (gethash (cons x doc-type) %documentation) new-value))))
  new-value)

;;; ------------------------------------------------------------------------
;;; Yes or no

;;; Ask a question on `*query-io*` until the answer is YES or NO, ignoring
;;; case and surrounding spaces, and answer t or nil. CONTROL and ARGUMENTS,
;;; if given, are the question, as `format` takes them.
(defun %ask (control arguments yes no hint)
  (do () (nil)
    (when control
      (fresh-line *query-io*)
      (apply #'format *query-io* control arguments)
      (write-char #\Space *query-io*))
    (write-string hint *query-io*)
    (finish-output *query-io*)
    (let ((answer (string-trim " " (read-line *query-io*))))
      (cond ((string-equal answer yes) (return t))
            ((string-equal answer no) (return nil))
            (t (format *query-io* "~&Please type \"~A\" for yes or \"~A\" for no.~%"
                       yes no))))))

(defun y-or-n-p (&optional format-control &rest arguments)
  (%ask format-control arguments "y" "n" "(y or n) "))

(defun yes-or-no-p (&optional format-control &rest arguments)
  (%ask format-control arguments "yes" "no" "(yes or no) "))
