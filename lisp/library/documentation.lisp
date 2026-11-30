;;;; documentation.lisp — documentation strings (CLHS `documentation`; phase 5
;;;; step C, #146), and asking the person yes or no (CLHS 21, `y-or-n-p`)
;;;;
;;;; A documentation string is kept where the world already keeps what it
;;;; knows about a definition, rather than copied into a table of its own
;;;; when the definition is made:
;;;;
;;;; 1. a string given to `(setf documentation)`, in `%documentation`;
;;;; 2. the string in the defining form, which the world records for every
;;;;    definition a program evaluates (`definitions.lisp`, chapter 84);
;;;; 3. the slot a class, a generic function or a method keeps it in.
;;;;
;;;; The system's own definitions are not recorded (a rebuild binds
;;;; `%recording-definitions` to nil), so `(documentation 'car 'function)`
;;;; is nil until the system keeps its definitions' text (#151). CLHS allows
;;;; nil for any documentation string.

;;; Strings given to `(setf documentation)`, keyed by (object . doc-type).
(defvar %documentation (make-hash-table :test 'equal))

;;; The definition kinds each documentation type of a symbol looks in.
(defvar %documentation-kinds
  '((function :function :macro :generic-function)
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
      ((:function :macro :type :compiler-macro)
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

;;; The object's own string comes before a recorded definition's: a generic
;;; function, a class or a variable keeps the one it was last given, and the
;;; form a definition recorded is the first.
(defun %documentation-of (x doc-type)
  (multiple-value-bind (string found)
      (gethash (cons x (%documentation-type x doc-type)) %documentation)
    (if found
        string
        (cond ((or (symbolp x) (and (consp x) (eq (car x) 'setf)))
               (or (and (eq doc-type 'variable) (symbolp x) (get x '%variable-documentation))
                   (and (eq doc-type 'function) (fboundp x)
                        (typep (fdefinition x) 'generic-function)
                        (%documentation-of (fdefinition x) t))
                   (and (member doc-type '(type structure)) (symbolp x)
                        (let ((class (find-class x nil)))
                          (and class (typep class 'class) (%class-documentation class))))
                   (%recorded-documentation x (cdr (assoc doc-type %documentation-kinds)))
                   (and (eq doc-type 'function) (fboundp x)
                        (%function-documentation (fdefinition x)))))
              ((functionp x)
               (and (member doc-type '(t function)) (%function-documentation x)))
              ((typep x 'class)
               (and (member doc-type '(t type)) (%class-documentation x)))
              ((typep x 'method)
               (and (eq doc-type t) (%method-documentation x)))
              ((packagep x)
               (and (eq doc-type t)
                    (%recorded-documentation (package-name x) '(:package))))
              (t nil)))))

;;; A function's string: a generic function keeps its own; any other is
;;; looked for under its name.
(defun %function-documentation (function)
  (cond ((typep function 'generic-function) (%gf-documentation function))
        ((let ((name (%function-name function)))
           (and name (symbolp name) (not (eq name 'lambda))
                (%recorded-documentation name '(:function :macro)))))
        (t nil)))

(defgeneric documentation (x doc-type))

(defmethod documentation (x doc-type)
  (%documentation-of x doc-type))

(defgeneric (setf documentation) (new-value x doc-type))

;;; CLHS: the string is the one asked for from now on. A class, a generic
;;; function and a method also keep it, so that their own readers see it.
(defmethod (setf documentation) (new-value x doc-type)
  (setf (gethash (cons x (%documentation-type x doc-type)) %documentation) new-value)
  (cond ((and (typep x 'class) (member doc-type '(t type)))
         (%set-class-documentation x new-value))
        ((and (symbolp x) (eq doc-type 'variable))
         (%put x '%variable-documentation new-value))
        ((and (symbolp x) (member doc-type '(type structure)) (find-class x nil)
              (typep (find-class x nil) 'class))
         (%set-class-documentation (find-class x nil) new-value)))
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
