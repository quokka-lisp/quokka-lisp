;;;; generic-functions.lisp — generic functions and methods (phase 3, step
;;;; A3, #124)
;;;;
;;;; A generic function is a function whose code is chosen, each time it is
;;;; called, by the classes of its arguments:
;;;;
;;;;   (defgeneric area (shape))
;;;;   (defmethod area ((s circle)) (* pi (r s) (r s)))
;;;;   (defmethod area ((s square)) (* (side s) (side s)))
;;;;
;;;; Each `defmethod` adds a *method*, a piece of code with a *specializer*
;;;; for each required argument (a class, or `(eql object)`). A call finds
;;;; the methods whose specializers its arguments satisfy, orders them from
;;;; most to least specific (CLHS 7.6.6), and combines them into one
;;;; *effective method*: the most specific primary method runs and may pass
;;;; control to the next with `call-next-method`, around it run any
;;;; `:around` methods, and before and after it the `:before` and `:after`
;;;; methods (*standard method combination*, CLHS 7.6.6.2).
;;;;
;;;; A generic function is a funcallable instance (`clos.lisp`) whose
;;;; function is its *discriminating function*: a closure that takes the
;;;; classes of the required arguments, looks them up in the generic
;;;; function's cache, and on a miss computes the effective method and keeps
;;;; it there. Working out the applicable methods and their order is the
;;;; slow part, and a cache keyed on the argument classes means it is done
;;;; once per combination of classes (AMOP §1.8; PCL's caches do the same).
;;;; The effective method is built from closures. Compiling it would make it
;;;; faster to run, but would call the compiler from the middle of a call.
;;;;
;;;; Generic function and method objects keep their slots at fixed places,
;;;; read by the `%gf-…` and `%method-…` functions below, as classes do, so
;;;; that the dispatch machinery never itself dispatches.

;;; The slot protocol's four generic functions, by name (#152), and the
;;; system's methods of them once they are defined, near the end of this
;;; file; here because `add-method` asks about them from the start. The
;;; class is their first argument, or their second for the setf function,
;;; whose first is the new value.
(defvar %slot-protocol-functions
  '(slot-value-using-class (setf slot-value-using-class) slot-boundp-using-class
    slot-makunbound-using-class))
(defvar %slot-protocol-methods nil)

;;; A method was added to or removed from GF: if it is one of the four, is
;;; there now any method of the four that is not the system's? Not asked
;;; until the system's methods are known.
(defun %note-slot-protocol (gf)
  (when (and %slot-protocol-methods
             (member (%gf-name gf) %slot-protocol-functions :test #'equal))
    (let ((anywhere nil) (on-standard nil)
          (standard (append (%class-precedence-list (find-class 'standard-class))
                            (%class-precedence-list (find-class 'funcallable-standard-class))
                            (%class-precedence-list (find-class 'condition-class)))))
      (dolist (name %slot-protocol-functions)
        (let ((at (if (consp name) 1 0)))
          (dolist (method (%gf-methods (%defined-function name)))
            (unless (%member-eq method %slot-protocol-methods)
              (setq anywhere t)
              (let ((specializer (nth at (%method-specializers method))))
                (when (or (%eql-specializer-p specializer) (%member-eq specializer standard))
                  (setq on-standard t)))))))
      ;; In this order (#254): the answers first, then a new epoch, then the
      ;; wrappers forgotten. A thread that kept a wrapper reads the epoch
      ;; before it asks about the class and again after keeping it, and
      ;; forgets it if the epoch moved (`%plain-slot-class-p`): so either
      ;; it asked after the new answers were in, or it sees the new epoch,
      ;; or its wrapper is kept before this forgets it.
      (setq %slot-dispatch-anywhere anywhere
            %slot-dispatch-on-standard on-standard)
      (%invalidate-dispatch)
      (setq %plain-wrapper nil
            %plain-reader-wrapper nil))))

;;; ------------------------------------------------------------------------
;;; The metaobject classes

(defclass generic-function (metaobject funcallable-standard-object) ()
  (:metaclass funcallable-standard-class))

(defclass standard-generic-function (generic-function)
  (name lambda-list methods method-combination argument-precedence-order cache epoch
   declarations documentation method-class initial-methods eql-positions plist arity
   generation)
  (:metaclass funcallable-standard-class))

(defclass method (metaobject) ())

(defclass standard-method (method)
  (generic-function specializers qualifiers lambda-list function documentation plist))

(defclass standard-accessor-method (standard-method) (slot-name))
(defclass standard-reader-method (standard-accessor-method) ())
(defclass standard-writer-method (standard-accessor-method) ())

(defclass eql-specializer (specializer) (object direct-methods))

(defclass method-combination (metaobject) ())
(defclass standard-method-combination (method-combination) (name options))

;;; The places the readers below index must be the places the classes give
;;; their slots; this says so when the file is loaded, rather than as wrong
;;; answers later.
(defun %check-slot-places (class-name names)
  (unless (equalp (%wrapper-slot-names (%class-wrapper (find-class class-name)))
                  (coerce names 'simple-vector))
    (error "a metaobject class's slots are not where its readers look" class-name)))

(%check-slot-places 'standard-generic-function
                    '(name lambda-list methods method-combination argument-precedence-order
                      cache epoch declarations documentation method-class initial-methods
                      eql-positions plist arity generation))
(%check-slot-places 'standard-method
                    '(generic-function specializers qualifiers lambda-list function
                      documentation plist))
(%check-slot-places 'standard-reader-method
                    '(generic-function specializers qualifiers lambda-list function
                      documentation plist slot-name))

(defun %slot-at (object index) (aref (%instance-slots object) index))
(defun %set-slot-at (object index value) (setf (aref (%instance-slots object) index) value))

(defun %gf-name (gf) (%slot-at gf 0))
(defun %gf-lambda-list (gf) (%slot-at gf 1))
(defun %gf-methods (gf) (%slot-at gf 2))
(defun %gf-method-combination (gf) (%slot-at gf 3))
(defun %gf-argument-precedence-order (gf) (%slot-at gf 4))
(defun %gf-cache (gf) (%slot-at gf 5))
(defun %gf-epoch (gf) (%slot-at gf 6))
(defun %gf-declarations (gf) (%slot-at gf 7))
(defun %gf-documentation (gf) (%slot-at gf 8))
(defun %gf-method-class (gf) (%slot-at gf 9))
(defun %gf-initial-methods (gf) (%slot-at gf 10))
(defun %gf-eql-positions (gf) (%slot-at gf 11))
(defun %gf-arity (gf) (%slot-at gf 13))
;;; A fresh cons each time the function's methods change, or nil before
;;; they first do: what `%dispatch-in-full` compares to know that nothing
;;; was emptied from the cache while it worked out an effective method
;;; (#254). The cache itself cannot say so, since an emptied cache is nil,
;;; as it may have been before; and a counter would differ between two warm
;;; rebuilds, as `%dispatch-epoch` explains.
(defun %gf-generation (gf) (%slot-at gf 14))

(defun %set-gf-name (gf value) (%set-slot-at gf 0 value))
;;; Setting the lambda list sets the arity too: (required most . single),
;;; MOST nil when the lambda list has `&rest` or `&key`, and SINGLE the one
;;; required argument the methods dispatch on (`%dispatch-position`). Every
;;; call reads it (`%dispatch`), so it is worked out once here and when the
;;; methods change, rather than per call.
(defun %set-gf-lambda-list (gf value)
  (let ((shape (%lambda-list-shape value)))
    (%set-slot-at gf 13 (list* (first shape)
                               (if (or (third shape) (fourth shape))
                                   nil
                                   (+ (first shape) (second shape)))
                               nil)))
  (%set-slot-at gf 1 value)
  (%note-dispatch-position gf))

;;; The one required argument GF's methods dispatch on, or nil: the only
;;; place where some method has a specializer other than `t`, when no
;;; method has an `eql` specializer anywhere. A setf accessor, `(setf
;;; name)`, takes the new value first and dispatches on the object second,
;;; and so does every generic function with a `t` for all but one argument.
;;; Its cache is then keyed on that one argument's class, and `%dispatch`'s
;;; inline cache serves it (#169: a setf accessor cost 630 steps). A
;;; function dispatching on nothing (every specializer `t`) dispatches on
;;; its first argument, as one with one argument does.
(defun %dispatch-position (gf count)
  (let ((position nil) (several nil))
    (dolist (method (%gf-methods gf))
      (let ((i 0))
        (dolist (specializer (%method-specializers method))
          (cond ((%eql-specializer-p specializer) (setq several t))
                ((eq specializer (find-class t)))
                ((null position) (setq position i))
                ((not (eq position i)) (setq several t)))
          (setq i (+ i 1)))))
    (cond (several nil)
          (position position)
          ((plusp count) 0)
          (t nil))))

(defun %note-dispatch-position (gf)
  (let ((arity (%slot-at gf 13)))
    (when (consp arity)
      (let ((position (%dispatch-position gf (car arity))))
        (if (consp (cdr arity))
            (setf (cdr (cdr arity)) position)
            (setf (cdr arity) (cons (cdr arity) position)))))))
(defun %set-gf-methods (gf value) (%set-slot-at gf 2 value))
(defun %set-gf-method-combination (gf value) (%set-slot-at gf 3 value))
(defun %set-gf-argument-precedence-order (gf value) (%set-slot-at gf 4 value))
(defun %set-gf-cache (gf value) (%set-slot-at gf 5 value))
(defun %set-gf-epoch (gf value) (%set-slot-at gf 6 value))
(defun %set-gf-declarations (gf value) (%set-slot-at gf 7 value))
(defun %set-gf-documentation (gf value) (%set-slot-at gf 8 value))
(defun %set-gf-method-class (gf value) (%set-slot-at gf 9 value))
(defun %set-gf-initial-methods (gf value) (%set-slot-at gf 10 value))
(defun %set-gf-eql-positions (gf value) (%set-slot-at gf 11 value))

(defun %method-generic-function (method) (%slot-at method 0))
(defun %method-specializers (method) (%slot-at method 1))
(defun %method-qualifiers (method) (%slot-at method 2))
(defun %method-lambda-list (method) (%slot-at method 3))
(defun %method-function (method) (%slot-at method 4))
(defun %method-documentation (method) (%slot-at method 5))
(defun %method-slot-name (method) (%slot-at method 7))
(defun %set-method-generic-function (method value) (%set-slot-at method 0 value))

(defun %eql-specializer-object (specializer) (%slot-at specializer 0))

(defun %eql-specializer-p (object)
  (and (%instance-wrapper object) (eq (class-of object) (find-class 'eql-specializer))))

;;; ------------------------------------------------------------------------
;;; Method combinations (CLHS 7.6.6, sub-step 6)

;;; A method combination decides how a call's applicable methods become one
;;; effective method. Standard combination is one (before, around, primary,
;;; after); `+` adds up the values of every primary method; a program can
;;; define its own with `define-method-combination`. A generic function
;;; holds a *method combination object*, the combination's name with the
;;; options its `defgeneric` gave, such as `(:method-combination list
;;; :most-specific-last)`.
;;;
;;; `%combinations` maps each name to its definition: a function of the
;;; options that returns a *combiner*, a function of the generic function
;;; and its applicable methods (most specific first) that returns the
;;; effective method. The definition checks the options, so a bad one is an
;;; error when the generic function is defined, as in SBCL. The name is
;;; looked up again on every cache miss, so a combination defined again
;;; changes every generic function that uses it.
(defvar %combinations (make-hash-table :test 'eq))

(%check-slot-places 'standard-method-combination '(name options))

(defun %method-combination (name options)
  (let ((combination (%allocate-instance (find-class 'standard-method-combination))))
    (%set-slot-at combination 0 name)
    (%set-slot-at combination 1 options)
    combination))

(defun %combination-name (combination) (%slot-at combination 0))
(defun %combination-options (combination) (%slot-at combination 1))

;;; Every generic function made without a `:method-combination` shares
;;; this one.
(defvar %standard-method-combination (%method-combination 'standard nil))

;;; The definition of the combination NAME, or an error.
(defun %combination-definition (name)
  (or (gethash name %combinations)
      (error "there is no method combination of this name" name)))

;;; The combiner of COMBINATION, its options checked.
(defun %combiner (combination)
  (funcall (%combination-definition (%combination-name combination))
           (%combination-options combination)))

;;; The two errors a combination signals (CLHS `invalid-method-error`,
;;; `method-combination-error`); in SBCL both are `program-error`s.
(defun invalid-method-error (method format-control &rest arguments)
  (error 'program-error
         (format nil "invalid method error for ~A method: ~?"
                 (%gf-name (%method-generic-function method)) format-control arguments)))

(defun method-combination-error (format-control &rest arguments)
  (error 'program-error
         (format nil "method combination error in CLOS dispatch: ~?" format-control arguments)))

(setf (gethash 'standard %combinations)
      (lambda (options)
        (when options
          (method-combination-error "standard method combination takes no options: ~S" options))
        (lambda (gf methods) (%standard-effective-method gf methods))))

;;; An *operator combination* (CLHS 7.6.6.4): every primary method is
;;; qualified with the combination's name, and the effective method applies
;;; OPERATOR to their values, most specific first unless the option
;;; `:most-specific-last` says otherwise; `:around` methods wrap it as in
;;; standard combination. With IDENTITY true, one primary method alone is
;;; called as it is, its values passing through (`(+ x)` is `x`).
(defun %define-operator-combination (name operator identity)
  (setf (gethash name %combinations)
        (lambda (options)
          (unless (or (null options)
                      (and (null (cdr options))
                           (member (car options) '(:most-specific-first :most-specific-last))))
            (method-combination-error "~S method combination takes one option, an order: ~S"
                                      name options))
          (let ((last (eq (car options) :most-specific-last)))
            (lambda (gf methods)
              (%operator-effective-method gf methods name operator identity last)))))
  (%invalidate-dispatch)
  name)

(defun %operator-effective-method (gf methods name operator identity last)
  (let ((around nil) (primary nil) (invalid nil))
    (dolist (method methods)
      (let ((qualifiers (%method-qualifiers method)))
        (cond ((and qualifiers (null (cdr qualifiers)) (eq (car qualifiers) name))
               (push method primary))
              ((equal qualifiers '(:around)) (push method around))
              ((null invalid) (setq invalid method)))))
    (setq around (nreverse around) primary (nreverse primary))
    ;; SBCL asks for a primary method before it looks at the others, and
    ;; its error is neither a `program-error` nor a `simple-error`.
    (when (null primary) (error 'error "no primary method applies" (%gf-name gf)))
    (when invalid
      (invalid-method-error invalid "the method combination ~S does not accept the qualifiers ~S"
                            name (%method-qualifiers invalid)))
    (when last (setq primary (reverse primary)))
    (let* ((core (if (and identity (null (cdr primary)))
                     (%method-chain primary nil)
                     (%operator-closure operator (mapcar #'%method-function primary))))
           (effective (if around (%method-chain around core) core)))
      (%with-keyword-check gf methods effective))))

;;; The effective method that applies OPERATOR to the values of FUNCTIONS,
;;; method functions each called with no next method. `and`, `or` and
;;; `progn` are not functions: they evaluate in order and stop as those
;;; operators do, and the last form's values are the result.
(defun %operator-closure (operator functions)
  (case operator
    (progn (lambda (args)
             (do ((rest functions (cdr rest)))
                 ((null (cdr rest)) (funcall (car rest) args nil))
               (funcall (car rest) args nil))))
    (and (lambda (args)
           (do ((rest functions (cdr rest)))
               ((null (cdr rest)) (funcall (car rest) args nil))
             (unless (funcall (car rest) args nil) (return nil)))))
    (or (lambda (args)
          (do ((rest functions (cdr rest)))
              ((null (cdr rest)) (funcall (car rest) args nil))
            (let ((value (funcall (car rest) args nil)))
              (when value (return value))))))
    ;; Any other macro or special operator, in a program's short form, is
    ;; compiled into a form that applies it, once per cache miss.
    (t (if (and (symbolp operator) (or (macro-function operator) (%special-operator-p operator)))
           (compile nil `(lambda (%emf-args)
                           (,operator ,@(mapcar (lambda (function) `(funcall ',function %emf-args nil))
                                                functions))))
           (lambda (args)
             (apply operator (mapcar (lambda (function) (funcall function args nil)) functions)))))))

(%define-operator-combination '+ '+ t)
(%define-operator-combination 'and 'and t)
(%define-operator-combination 'append 'append t)
(%define-operator-combination 'list 'list nil)
(%define-operator-combination 'max 'max t)
(%define-operator-combination 'min 'min t)
(%define-operator-combination 'nconc 'nconc t)
(%define-operator-combination 'or 'or t)
(%define-operator-combination 'progn 'progn t)

;;; ------------------------------------------------------------------------
;;; define-method-combination (CLHS)

;;; The short form, `(define-method-combination name [[:operator op |
;;; :identity-with-one-argument flag | :documentation string]])`, defines
;;; an operator combination; the operator is the name unless it says
;;; otherwise. The long form says how to group the methods and returns,
;;; from its body, a Lisp form, the *effective method form*, that says how
;;; to call them; `%long-combination-definition` explains it.
(defmacro define-method-combination (name &rest rest)
  (if (or (null rest) (keywordp (car rest)))
      `(progn
         (%define-operator-combination ',name ',(getf rest :operator name)
                                       ',(getf rest :identity-with-one-argument))
         ',name)
      `(progn
         (setf (gethash ',name %combinations) ,(%long-combination-definition rest))
         (%invalidate-dispatch)
         ',name)))

;;; A long form's definition: `(lambda-list (method-group-specifier*)
;;; [(:arguments . lambda-list)] [(:generic-function symbol)] body)`. Its
;;; combiner, given the generic function and its applicable methods:
;;;
;;; 1. binds LAMBDA-LIST to the `defgeneric`'s options; SBCL checks them
;;;    only now, when the generic function is called;
;;; 2. puts each method in the first group whose qualifier patterns, or
;;;    predicate, take its qualifiers, and calls `invalid-method-error` for
;;;    a method no group takes;
;;; 3. checks each group: `:required` and empty is an error, and so are two
;;;    methods with the same specializers (as SBCL, not when the only group
;;;    takes every method); then orders it by `:order`;
;;; 4. evaluates the body, with each group's name bound to its methods, the
;;;    `:generic-function` symbol to the generic function and each
;;;    `:arguments` variable to a symbol the effective method will bind to
;;;    that argument;
;;; 5. compiles the form the body returned into the effective method
;;;    (`%form-effective-method`).
;;;
;;; This is the one place where dispatch compiles: the body returns code,
;;; and only the compiler can run code. It happens once per cache miss.
(defun %long-combination-definition (rest)
  (let* ((lambda-list (pop rest))
         (groups (mapcar #'%parse-method-group (pop rest)))
         (arguments (if (and (consp (car rest)) (eq (car (car rest)) :arguments)) (cdr (pop rest)) nil))
         (gf-symbol (if (and (consp (car rest)) (eq (car (car rest)) :generic-function))
                        (second (pop rest))
                        nil))
         (body (if (and (stringp (car rest)) (cdr rest)) (cdr rest) rest))
         (gf (gensym "GF")) (methods (gensym "METHODS")) (options (gensym "OPTIONS"))
         (method (gensym "METHOD")) (qualifiers (gensym "QUALIFIERS"))
         (spec (%arguments-spec arguments))
         (only-every (and (null (cdr groups)) (equal (second (car groups)) '(*)))))
    `(lambda (,options)
       (lambda (,gf ,methods)
         (apply
          (lambda ,lambda-list
            (let ,(mapcar #'car groups)
              (dolist (,method ,methods)
                (let ((,qualifiers (%method-qualifiers ,method)))
                  (cond ,@(mapcar (lambda (group)
                                    `(,(%group-test group qualifiers) (push ,method ,(car group))))
                                  groups)
                        (t (invalid-method-error ,method "no method group takes the qualifiers ~S"
                                                 ,qualifiers)))))
              ,@(mapcar (lambda (group)
                          `(setq ,(car group)
                                 (%finish-method-group ',(car group) ,(car group)
                                                       ,(third group) ',(if (fourth group) t nil)
                                                       ,(not only-every))))
                        groups)
              (%form-effective-method
               ,gf ,methods ',spec
               (let (,@(if gf-symbol `((,gf-symbol ,gf)) nil)
                     ,@(mapcar (lambda (variable) `(,variable ',variable)) (%arguments-variables spec)))
                 ,@body))))
          ,options)))))

;;; A method group specifier, `(name {pattern+ | predicate} [[:description
;;; d | :order o | :required r]])`, as `(name tests order-form required)`;
;;; TESTS is the list of patterns, or a predicate's name alone. `:order` is a
;;; form; `:required` is not evaluated, so any form there counts as true
;;; (CLHS, and SBCL).
(defun %parse-method-group (specifier)
  (let ((name (car specifier)) (tests nil) (rest (cdr specifier)))
    (do () ((or (null rest) (member (car rest) '(:description :order :required))))
      (push (pop rest) tests))
    (list name (nreverse tests) (getf rest :order :most-specific-first) (getf rest :required))))

;;; The form that asks whether QUALIFIERS (a variable) belong to GROUP.
(defun %group-test (group qualifiers)
  (let ((tests (second group)))
    (if (and (symbolp (car tests)) (car tests) (not (eq (car tests) '*)))
        `(funcall #',(car tests) ,qualifiers)
        `(or ,@(mapcar (lambda (pattern) `(%qualifiers-match-p ,qualifiers ',pattern)) tests)))))

;;; Does a method's list of QUALIFIERS match PATTERN? `*` matches anything;
;;; in a list, `*` matches one qualifier, and a dotted `*` tail any number
;;; (CLHS `define-method-combination`). CLHS says the lists are compared with
;;; `equal`, but SBCL compares each qualifier with `eql`, so a string
;;; qualifier matches no string in a pattern; we follow SBCL.
(defun %qualifiers-match-p (qualifiers pattern)
  (cond ((eq pattern '*) t)
        ((null pattern) (null qualifiers))
        ((consp pattern)
         (and (consp qualifiers)
              (or (eq (car pattern) '*) (eql (car pattern) (car qualifiers)))
              (%qualifiers-match-p (cdr qualifiers) (cdr pattern))))
        (t nil)))

;;; A group's METHODS, pushed while grouping and so least specific first,
;;; checked and put in ORDER. SBCL's errors here are `simple-error`s.
(defun %finish-method-group (name methods order required check-duplicates)
  (when (and required (null methods))
    (error (format nil "No ~S methods." name)))
  (when check-duplicates
    (do ((rest methods (cdr rest)))
        ((null rest))
      (when (and (%method-specializers (car rest))
                 (find (%method-specializers (car rest)) (cdr rest)
                       :key #'%method-specializers :test #'%same-specializers-p))
        (error (format nil "More than one method of type ~S with the same specializers." name)))))
  (ecase order
    (:most-specific-first (reverse methods))
    (:most-specific-last methods)))

;;; An `:arguments` lambda list as a list of `(kind variable default
;;; supplied)`, KIND one of `:whole`, `(:required i)`, `(:optional i)`,
;;; `:rest`, `(:key keyword)` and `:aux`, SUPPLIED a supplied-p variable or
;;; nil. As in SBCL, the body sees each variable bound to its own name, and
;;; the effective method binds those names to the arguments, in order, so a
;;; default can read the variables before it.
(defun %arguments-spec (lambda-list)
  (let ((spec nil) (state :required) (required 0) (optional 0))
    (dolist (item lambda-list (nreverse spec))
      (cond ((member item '(&whole &optional &rest &key &aux))
             (setq state item))
            ((eq item '&allow-other-keys))
            (t (let* ((variable (if (consp item) (car item) item))
                      (variable (if (consp variable) (second variable) variable)))
                 (push (list (case state
                               (&whole (setq state :required) :whole)
                               (&optional (prog1 (list :optional optional) (setq optional (+ optional 1))))
                               (&rest :rest)
                               (&key (list :key (%keyword-of item)))
                               (&aux :aux)
                               (t (prog1 (list :required required) (setq required (+ required 1)))))
                             variable
                             (if (consp item) (second item) nil)
                             (if (consp item) (third item) nil))
                       spec)))))))

;;; The variables an `:arguments` entry binds: its own and its supplied-p.
(defun %arguments-variables (spec)
  (let ((variables nil))
    (dolist (entry spec (nreverse variables))
      (push (second entry) variables)
      (when (fourth entry) (push (fourth entry) variables)))))

;;; The bindings of an `:arguments` entry, by its place among the generic
;;; function's own parameters (CLHS 7.6.6.4 leaves the rest to SBCL's
;;; example): a required variable past the generic function's required
;;; parameters, or an optional one past its optional ones, is nil or its
;;; default; `&rest` and `&key` read what follows the generic function's
;;; positional parameters.
(defun %argument-bindings (entry required optional)
  (let* ((kind (first entry)) (variable (second entry)) (default (third entry))
         (supplied-variable (fourth entry))
         (args '%emf-args)
         (rest `(nthcdr ,(+ required optional) ,args))
         (supplied (cond ((and (consp kind) (eq (car kind) :optional))
                          (if (< (second kind) optional) `(nthcdr ,(+ required (second kind)) ,args) nil))
                         ((and (consp kind) (eq (car kind) :key))
                          `(%key-supplied-p ,rest ',(second kind)))
                         (t nil)))
         (value (cond ((eq kind :whole) args)
                      ((eq kind :rest) rest)
                      ((eq kind :aux) default)
                      ((eq (car kind) :required)
                       (if (< (second kind) required) `(nth ,(second kind) ,args) nil))
                      ((eq (car kind) :optional)
                       (if supplied `(if ,supplied (nth ,(+ required (second kind)) ,args) ,default) default))
                      (t `(if ,supplied (getf ,rest ',(second kind)) ,default)))))
    (cons (list variable value)
          (if supplied-variable (list (list supplied-variable `(if ,supplied t nil))) nil))))

(defun %key-supplied-p (plist key)
  (do ((rest plist (cddr rest)))
      ((null rest) nil)
    (when (eq (car rest) key) (return t))))

;;; The effective method for FORM: a compiled function of the argument list
;;; in which `call-method` and `make-method` are local macros (CLHS
;;; `call-method`). `%emf-args` is a symbol of package `QUOKKA`, so no form a
;;; program writes can name it.
(defun %form-effective-method (gf methods spec form)
  (let* ((shape (%lambda-list-shape (%gf-lambda-list gf)))
         (code `(lambda (%emf-args)
                  (let* ,(mapcan (lambda (entry) (%argument-bindings entry (first shape) (second shape)))
                                 spec)
                    (macrolet ((call-method (method &optional next-methods)
                                 (%expand-call-method method next-methods))
                               (make-method (form)
                                 form
                                 (error 'program-error "make-method is used outside call-method")))
                      ,form)))))
    (%with-keyword-check gf methods (compile nil code))))

;;; Outside an effective method form `call-method` is an error, as in SBCL,
;;; whose global macro expands into one; `%form-effective-method` shadows
;;; it with a local macro. `make-method` has no global definition.
(defmacro call-method (&rest arguments)
  arguments
  '(error "call-method is used outside an effective method form"))

;;; `(call-method method next-methods)`: METHOD called with the arguments
;;; and, for `call-next-method`, the chain of NEXT-METHODS, each a method or
;;; a `(make-method form)`. A make-method is a function of the arguments
;;; like a method's, so a `call-next-method` with other arguments reaches
;;; its form with them.
(defun %expand-call-method (method next-methods)
  (if (%make-method-form-p method)
      (second method)
      `(funcall ',(%method-function method) %emf-args
                ,(if next-methods
                     `(%function-chain (list ,@(mapcar #'%next-method-form next-methods)))
                     nil))))

(defun %make-method-form-p (object)
  (and (consp object) (eq (car object) 'make-method)))

;;; A next method that is neither a method nor a make-method is an error
;;; only if `call-next-method` reaches it, as in SBCL; `next-method-p`
;;; still says there is one.
(defun %next-method-form (next)
  (cond ((%make-method-form-p next)
         `(lambda (%emf-args %next) %next ,(second next)))
        ((and (%instance-wrapper next) (typep next 'method))
         `',(%method-function next))
        (t `(lambda (%emf-args %next)
              %emf-args %next
              (error 'type-error "a next method is neither a method nor a make-method" ',next)))))

;;; FUNCTIONS, method functions, as an effective method, each one's next
;;; being the rest.
(defun %function-chain (functions)
  (if (null functions)
      nil
      (let ((function (car functions))
            (next (%function-chain (cdr functions))))
        (lambda (args) (funcall function args next)))))

;;; ------------------------------------------------------------------------
;;; eql specializers

;;; One specializer per object, so that two methods on `(eql 7)` have the
;;; same specializer and `find-method` can compare them with `eq`.
(defvar %eql-specializers (make-hash-table :test 'eql))

(defun intern-eql-specializer (object)
  (or (gethash object %eql-specializers)
      (let ((specializer (%allocate-instance (find-class 'eql-specializer))))
        (%set-slot-at specializer 0 object)
        (%set-slot-at specializer 1 nil)
        (setf (gethash object %eql-specializers) specializer))))

;;; ------------------------------------------------------------------------
;;; Lambda lists

;;; The lambda list keywords. `lambda-list-keywords` is defined by
;;; `eval.lisp`, which loads after this file, and the methods below are
;;; defined while the library loads.
(defvar %lambda-markers '(&optional &rest &body &key &allow-other-keys &aux &whole &environment))

;;; The number of required parameters in LAMBDA-LIST.
(defun %required-count (lambda-list)
  (let ((count 0))
    (dolist (item lambda-list count)
      (if (member item %lambda-markers) (return count) (setq count (+ count 1))))))

;;; The parts of a lambda list that congruence compares (CLHS 7.6.4): how
;;; many required and optional parameters, whether it has `&rest`, `&key`
;;; or `&allow-other-keys`, and its keyword names.
(defun %lambda-list-shape (lambda-list)
  (let ((required 0) (optional 0) (rest nil) (key nil) (allow nil) (keywords nil) (state :required))
    (dolist (item lambda-list)
      (cond ((eq item '&optional) (setq state :optional))
            ((member item '(&rest &body)) (setq rest t state :rest))
            ((eq item '&key) (setq key t state :key))
            ((eq item '&allow-other-keys) (setq allow t))
            ((eq item '&aux) (setq state :aux))
            ((member item %lambda-markers))
            ((eq state :required) (setq required (+ required 1)))
            ((eq state :optional) (setq optional (+ optional 1)))
            ((eq state :key) (push (%keyword-of item) keywords))))
    (list required optional rest key allow (nreverse keywords))))

;;; The keyword a `&key` parameter takes: `x`, `(x 1)`, `((:k x) 1)`.
;;; By `%intern-keyword`, which needs no package system: a generic function
;;; taking keywords can be defined while the library loads, before
;;; `packages.lisp` (`close`, `gray-streams.lisp`).
(defun %keyword-of (parameter)
  (cond ((symbolp parameter) (%intern-keyword (symbol-name parameter)))
        ((consp (car parameter)) (car (car parameter)))
        (t (%intern-keyword (symbol-name (car parameter))))))

;;; The lambda list a generic function gets when `defmethod` makes it
;;; (CLHS 7.6.4): the method's, without specializers, default forms,
;;; keyword parameters or `&aux`.
(defun %generic-lambda-list (lambda-list)
  (let ((result nil) (state :required))
    (dolist (item lambda-list (nreverse result))
      (cond ((eq item '&aux) (return (nreverse result)))
            ((member item '(&optional &rest &body))
             (setq state item) (push (if (eq item '&body) '&rest item) result))
            ((eq item '&key) (setq state :key) (push '&key result))
            ((eq item '&allow-other-keys) nil)
            ((eq state :key) nil)
            ((consp item) (push (car item) result))
            (t (push item result))))))

;;; Are a method's lambda list and its generic function's congruent (CLHS
;;; 7.6.4)? The same numbers of required and optional parameters; if
;;; either has `&rest` or `&key`, both do; and a method accepts every
;;; keyword the generic function names.
(defun %congruent-p (gf-lambda-list method-lambda-list)
  (let ((g (%lambda-list-shape gf-lambda-list))
        (m (%lambda-list-shape method-lambda-list)))
    (and (= (first g) (first m))
         (= (second g) (second m))
         (eq (or (third g) (fourth g)) (or (third m) (fourth m)))
         (or (not (fourth g))
             (third m) (fifth m)
             (every (lambda (k) (member k (sixth m))) (sixth g))))))

;;; ------------------------------------------------------------------------
;;; Generic functions

;;; The function NAME names, or nil. `fdefinition` asks
;;; `special-operator-p`, which `eval.lisp` defines after this file, and
;;; generic functions are made while the library loads.
(defun %defined-function (name)
  (let ((cell (%function-cell name)))
    (and cell (%fboundp cell) (symbol-function cell))))

(defun %make-generic-function (name lambda-list)
  (let ((gf (%allocate-instance (find-class 'standard-generic-function))))
    ;; Every slot starts as nil: `%allocate-instance` leaves them unbound,
    ;; and the readers here index them directly.
    (dotimes (i (length (%instance-slots gf))) (%set-slot-at gf i nil))
    (%set-gf-name gf name)
    (%set-gf-lambda-list gf lambda-list)
    (%set-gf-methods gf nil)
    (%set-gf-method-combination gf %standard-method-combination)
    (%set-gf-epoch gf nil)
    (%set-gf-method-class gf (find-class 'standard-method))
    (%install-discriminator gf)
    gf))

(defun %generic-function-p (object)
  (and (%funcallable-instance-p object)
       (member (find-class 'generic-function) (%class-precedence-list (class-of object)))
       t))

;;; Every call of GF comes here, by the closure that is its function.
(defun %install-discriminator (gf)
  (%set-funcallable-instance-function gf (lambda (&rest args) (%dispatch gf args)))
  gf)

;;; The generic function NAME names, made if there is none. An ordinary
;;; function, a macro or a special operator there is an error (CLHS
;;; `ensure-generic-function`, and SBCL): replacing an ordinary function
;;; would let `(defmethod reverse ...)` take `reverse` from the reader.
(defun ensure-generic-function (name &key (lambda-list nil lambda-list-p) documentation
                                          (method-combination nil) argument-precedence-order
                                          declare &allow-other-keys)
  (let ((existing (%defined-function name))
        (combination (and method-combination (%method-combination-designated method-combination))))
    (when (and (symbolp name) (or (macro-function name) (%special-operator-p name)))
      (error 'program-error "a macro or special operator cannot become a generic function" name))
    (when (and existing (not (%generic-function-p existing)))
      (error 'program-error "an ordinary function cannot become a generic function" name))
    (let ((gf (if (%generic-function-p existing)
                  existing
                  (let ((new (%make-generic-function name lambda-list)))
                    (setf (fdefinition name) new)
                    new))))
      (when lambda-list-p
        (dolist (method (%gf-methods gf))
          (unless (%congruent-p lambda-list (%method-lambda-list method))
            (error "a method of this generic function does not fit the new lambda list" name)))
        (%set-gf-lambda-list gf lambda-list))
      (when combination (%set-gf-method-combination gf combination))
      (when argument-precedence-order
        (%set-gf-argument-precedence-order
         gf (%precedence-positions (%gf-lambda-list gf) argument-precedence-order)))
      (when documentation (%set-gf-documentation gf documentation))
      (when declare (%set-gf-declarations gf declare))
      (%invalidate-dispatch)
      gf)))

;;; A method combination as `ensure-generic-function` is given one: an
;;; object, or as `defgeneric` writes it, a name and its options. The
;;; options are checked here, when the generic function is defined.
(defun %method-combination-designated (designator)
  (if (and (%instance-wrapper designator)
           (eq (class-of designator) (find-class 'standard-method-combination)))
      designator
      (let ((name (if (consp designator) (car designator) designator))
            (options (if (consp designator) (cdr designator) nil)))
        (funcall (%combination-definition name) options)
        (if (and (eq name 'standard) (null options))
            %standard-method-combination
            (%method-combination name options)))))

;;; ------------------------------------------------------------------------
;;; defgeneric

;;; `(defgeneric name lambda-list option*)`. A `defgeneric` of a name that
;;; is already a generic function keeps the object, removes the methods the
;;; previous `defgeneric` defined with `:method` options, and defines the
;;; ones this one names (CLHS `defgeneric`).
(defmacro defgeneric (name lambda-list &rest options)
  (let ((methods nil) (keys nil))
    ;; These options may be given once (CLHS `defgeneric`); SBCL accepts a
    ;; repeated `:argument-precedence-order` and `declare`, and so do we.
    (dolist (once '(:documentation :method-combination :generic-function-class :method-class))
      (when (cdr (member once options :key #'car))
        (when (member once (cdr (member once options :key #'car)) :key #'car)
          (error 'program-error "this defgeneric option may be given once" once))))
    (dolist (option options)
      (case (car option)
        (:method (push `(defmethod ,name ,@(cdr option)) methods))
        (:documentation (setq keys (list* :documentation (second option) keys)))
        (:argument-precedence-order
         (setq keys (list* :argument-precedence-order `',(cdr option) keys)))
        (:method-combination (setq keys (list* :method-combination `',(cdr option) keys)))
        ((:generic-function-class :method-class)
         (unless (member (second option) '(standard-generic-function standard-method))
           (error "only the standard generic function and method classes exist yet"
                  (second option))))
        (declare (setq keys (list* :declare `',(cdr option) keys)))
        (t (error 'program-error "an unknown defgeneric option" (car option)))))
    (let ((gf (gensym "GF")))
      `(let ((,gf (%defgeneric ',name ',lambda-list ,@keys)))
         (%set-gf-initial-methods ,gf (list ,@(nreverse methods)))
         ,gf))))

(defun %defgeneric (name lambda-list &rest keys)
  ;; A special operator's name is not a function's to take. Asked only
  ;; once `special-operator-p` exists: this file's own generic functions
  ;; are defined before `eval.lisp` is loaded.
  (when (and (symbolp name) (%fboundp 'special-operator-p) (special-operator-p name))
    (error 'program-error "a special operator cannot be a generic function" name))
  (%check-generic-lambda-list lambda-list)
  (when (getf keys :argument-precedence-order)
    (%precedence-positions lambda-list (getf keys :argument-precedence-order)))
  (let ((existing (%defined-function name)))
    (when (%generic-function-p existing)
      (dolist (method (%gf-initial-methods existing)) (remove-method existing method))
      (%set-gf-initial-methods existing nil))
    (apply #'ensure-generic-function name :lambda-list lambda-list keys)))

;;; A generic function's lambda list (CLHS 3.4.2) is an ordinary one with
;;; less in it: a required parameter is a name and has no specializer, an
;;; optional or keyword parameter has no default, there is no `&aux`, and
;;; no name is used twice. `defgeneric` took all of these (#190).
(defun %check-generic-lambda-list (lambda-list)
  (let ((seen nil) (section nil))
    (dolist (item lambda-list)
      (cond ((eq item '&aux)
             (error 'program-error "a generic function's lambda list has no &aux" lambda-list))
            ((member item %lambda-markers) (setq section item))
            (t (let ((name (cond ((symbolp item) item)
                                 ((null section) nil)
                                 ((cdr item) nil)
                                 ((symbolp (car item)) (car item))
                                 ((and (consp (car item)) (eq section '&key)) (cadr (car item)))
                                 (t nil))))
                 (when (or (null name) (not (symbolp name)) (member name seen))
                   (error 'program-error
                          "a parameter of a generic function is a name, once, with no default or specializer"
                          item))
                 (push name seen)))))))

;;; The positions of the parameters ORDER names among LAMBDA-LIST's required
;;; ones; ORDER must name every required parameter exactly once.
(defun %precedence-positions (lambda-list order)
  (let ((required (let ((found nil))
                    (dolist (item lambda-list (nreverse found))
                      (if (member item %lambda-markers) (return (nreverse found)))
                      (push item found)))))
    (unless (and (= (length order) (length required))
                 (every (lambda (name) (member name required)) order)
                 (= (length (remove-duplicates order)) (length order)))
      (error 'program-error "the argument precedence order must name each required parameter once"
             order))
    (mapcar (lambda (name) (position name required)) order)))

;;; ------------------------------------------------------------------------
;;; Methods

(defun %make-method (class qualifiers specializers lambda-list function documentation)
  (let ((method (%allocate-instance class)))
    (%set-slot-at method 0 nil)
    (%set-slot-at method 1 specializers)
    (%set-slot-at method 2 qualifiers)
    (%set-slot-at method 3 lambda-list)
    (%set-slot-at method 4 function)
    (%set-slot-at method 5 documentation)
    method))

;;; The positions in which some method of GF has an `eql` specializer.
(defun %compute-eql-positions (gf)
  (let ((positions nil))
    (dolist (method (%gf-methods gf) positions)
      (let ((i 0))
        (dolist (specializer (%method-specializers method))
          (when (and (%eql-specializer-p specializer) (not (member i positions)))
            (push i positions))
          (setq i (+ i 1)))))))

(defun %same-specializers-p (a b)
  (and (= (length a) (length b)) (%same-key-p a b)))

;;; Are the elements of A, in order, `eq` to those of B? B is at least as
;;; long as A. Written out, and as a function that calls itself, because
;;; `%dispatch` runs it on every call of every generic function:
;;; `(every #'eq a b)` says the same and cost 880 steps for two lists of
;;; one element. A call in tail position is a jump to the machine; a `do`
;;; opens a block and a tagbody each time it is entered, about fifty steps
;;; before it has looked at anything, which on this path was a third of a
;;; call (#161). `%member-eq` in `lists.lisp` is written this way for the
;;; same reason.
(defun %same-key-p (a b)
  (cond ((null a) t)
        ((eq (car a) (car b)) (%same-key-p (cdr a) (cdr b)))
        (t nil)))

;;; The printer sends a cons, a symbol, a number, a string and the other
;;; built-in objects to `print-object` only once a program has defined a
;;; `print-object` method that could apply to one (CLHS 22.1.2 allows it;
;;; 11.1.2.1.2 leaves it undefined for standard classes, and Quokka honours
;;; it everywhere). Until then the printer goes straight to its own code,
;;; which keeps printing data as cheap as it was before CLOS (#124). Set by
;;; `add-method`, never cleared: with it set, printing is only slower.
(defvar %print-object-on-built-in nil)

(defun %note-print-object-method (gf method)
  (when (eq (%gf-name gf) 'print-object)
    (let* ((specializer (car (%method-specializers method)))
           (class (if (%eql-specializer-p specializer)
                      (class-of (%eql-specializer-object specializer))
                      specializer)))
      (when (and (not (eq class (find-class t)))
                 (eq (class-of class) (find-class 'built-in-class)))
        (setq %print-object-on-built-in t)))))

;;; Each specializer keeps the methods it appears in, for
;;; `specializer-direct-methods` (`mop.lisp`): a class on its property list,
;;; an `eql` specializer in its second slot. Not a table keyed by the
;;; specializer: an `eq` table hashes by address, and rehashing it after a
;;; collection conses in an order that differs between generations, so C2
;;; and C3 would differ (chapter 42).
(defun %specializer-methods (specializer)
  (if (%eql-specializer-p specializer)
      (%slot-at specializer 1)
      (getf (%class-plist specializer) '%direct-methods)))

(defun %set-specializer-methods (specializer methods)
  (if (%eql-specializer-p specializer)
      (%set-slot-at specializer 1 methods)
      (%set-class-plist specializer
                        (if methods
                            (list* '%direct-methods methods
                                   (%remove-plist-key (%class-plist specializer) '%direct-methods))
                            (%remove-plist-key (%class-plist specializer) '%direct-methods)))))

(defun %note-specializers (method add)
  (dolist (specializer (remove-duplicates (%method-specializers method)))
    (let ((methods (remove method (%specializer-methods specializer))))
      (%set-specializer-methods specializer (if add (cons method methods) methods)))))

(defun add-method (gf method)
  (when (and (%method-generic-function method) (not (eq (%method-generic-function method) gf)))
    (error "this method already belongs to another generic function" method))
  (unless (%congruent-p (%gf-lambda-list gf) (%method-lambda-list method))
    (error 'program-error "the method's lambda list does not fit its generic function's"
           (%gf-name gf)))
  (let ((old (find-if (lambda (m)
                        (and (%same-specializers-p (%method-specializers m) (%method-specializers method))
                             (equal (%method-qualifiers m) (%method-qualifiers method))))
                      (%gf-methods gf))))
    (when old
      (%set-method-generic-function old nil)
      (%note-specializers old nil)
      (%set-gf-methods gf (remove old (%gf-methods gf)))))
  (%set-method-generic-function method gf)
  (%note-specializers method t)
  (%set-gf-methods gf (cons method (%gf-methods gf)))
  (%set-gf-eql-positions gf (%compute-eql-positions gf))
  (%note-dispatch-position gf)
  (%note-slot-protocol gf)
  (%note-print-object-method gf method)
  (%invalidate-generic-function gf)
  gf)

(defun remove-method (gf method)
  (when (member method (%gf-methods gf))
    (%set-gf-methods gf (remove method (%gf-methods gf)))
    (%set-method-generic-function method nil)
    (%note-specializers method nil)
    (%set-gf-eql-positions gf (%compute-eql-positions gf))
    (%note-dispatch-position gf)
    (%note-slot-protocol gf)
    (%invalidate-generic-function gf))
  gf)

;;; GF's methods have changed: what was worked out from them is forgotten.
;;;
;;; That is GF's own cache of effective methods and no other function's, so
;;; a method defined on one function no longer empties the cache of every
;;; function in the world, as it did when this was the one global epoch:
;;; loading a file of methods made every call in between a cache miss, and
;;; a `make-instance` after any `defmethod` cost 54,000 steps (#164).
;;;
;;; The functions named here are the exception. Other things are worked out
;;; from *their* methods and kept with the epoch: which initargs a class
;;; accepts and whether it is plain (`%valid-initargs`,
;;; `%plain-initialization-p`), and whether a structure prints without
;;; dispatch (`%printed-plainly-p`). **A new cache kept with the epoch that
;;; depends on a function's methods needs that function's name here.**
(defvar %epoch-functions
  '(make-instance allocate-instance initialize-instance reinitialize-instance
    shared-initialize update-instance-for-different-class
    update-instance-for-redefined-class print-object
    slot-value-using-class (setf slot-value-using-class) slot-boundp-using-class
    slot-makunbound-using-class))

(defun %invalidate-generic-function (gf)
  (if (member (%gf-name gf) %epoch-functions :test #'equal)
      (%invalidate-dispatch)
      (%with-dispatch-lock
        (%set-slot-at gf 14 (cons nil nil))
        (%set-gf-cache gf nil))))

;;; A specializer as a program names it to `find-method`: a class, a class
;;; name, or `(eql object)`.
(defun %specializer-designated (designator)
  (cond ((symbolp designator) (find-class designator))
        ((and (consp designator) (eq (car designator) 'eql))
         (intern-eql-specializer (second designator)))
        (t designator)))

(defun find-method (gf qualifiers specializers &optional (errorp t))
  (let ((specializers (mapcar #'%specializer-designated specializers)))
    (unless (= (length specializers) (%required-count (%gf-lambda-list gf)))
      (error "find-method was given the wrong number of specializers" specializers))
    (or (find-if (lambda (m)
                   (and (%same-specializers-p (%method-specializers m) specializers)
                        (equal (%method-qualifiers m) qualifiers)))
                 (%gf-methods gf))
        (if errorp
            (error "there is no method with these qualifiers and specializers" (%gf-name gf))
            nil))))

(defun method-qualifiers (method)
  (unless (typep method 'method)
    (error 'error "no method of this generic function applies to these arguments"
           (list 'method-qualifiers method)))
  (%method-qualifiers method))

;;; `(%ensure-method name qualifiers specializers lambda-list function
;;; documentation)`: what `defmethod` does when it runs.
(defun %ensure-method (name qualifiers specializers lambda-list function documentation)
  (let* ((gf (if (%generic-function-p (%defined-function name))
                 (%defined-function name)
                 (ensure-generic-function name :lambda-list (%generic-lambda-list lambda-list))))
         (method (%make-method (%gf-method-class gf) qualifiers specializers
                               (%plain-lambda-list lambda-list) function documentation)))
    (add-method gf method)
    method))

;;; LAMBDA-LIST without its specializers.
(defun %plain-lambda-list (lambda-list)
  (let ((result nil) (required t))
    (dolist (item lambda-list (nreverse result))
      (when (member item %lambda-markers) (setq required nil))
      (push (if (and required (consp item)) (car item) item) result))))

;;; ------------------------------------------------------------------------
;;; defmethod

;;; `call-next-method` and `next-method-p` in a method's body.
;;;
;;; They are local *macros*, which cost a method that does not use them
;;; nothing and are found however the call came to be written: `defmethod`
;;; once made local functions only when the body's text mentioned the names,
;;; so a macro that expanded into `(call-next-method)` met an undefined
;;; function (#187). Only a body that takes one of them as a function,
;;; `#'call-next-method`, gets the local functions, a closure a call.

;;; Does FORM hold `(function NAME)` for one of NAMES anywhere?
(defun %mentions-function-p (form names)
  (cond ((atom form) nil)
        ((and (eq (car form) 'function) (consp (cdr form)) (member (cadr form) names)) t)
        (t (or (%mentions-function-p (car form) names)
               (%mentions-function-p (cdr form) names)))))

;;; What `(call-next-method ...)` expands into: the next method called with
;;; ARGUMENTS, or `no-next-method` when there is none.
(defun %call-next-method (arguments next method)
  (if next
      (funcall next arguments)
      (apply #'no-next-method (%method-generic-function method) method arguments)))

;;; A specializer as `defmethod` writes it, as the form that makes it when
;;; the `defmethod` runs.
(defun %specializer-form (specializer)
  (cond ((and (consp specializer) (eq (car specializer) 'eql))
         `(intern-eql-specializer ,(second specializer)))
        ((symbolp specializer) `(find-class ',specializer))
        (t (error 'program-error "this is not a specializer" specializer))))

(defmacro defmethod (name &rest rest)
  (let ((qualifiers nil))
    (do () ((listp (car rest))) (push (pop rest) qualifiers))
    (let* ((qualifiers (nreverse qualifiers))
           (lambda-list (pop rest))
           (documentation (if (and (stringp (car rest)) (cdr rest)) (pop rest) nil))
           (declarations (%body-declarations rest))
           (forms (%body-forms rest))
           (required (let ((found nil))
                       (dolist (item lambda-list (nreverse found))
                         (if (member item %lambda-markers) (return (nreverse found)))
                         (push item found))))
           (specializers (mapcar (lambda (p) (if (consp p) (second p) t)) required))
           (plain (%plain-lambda-list lambda-list))
           ;; A method with `&key` accepts keywords other methods accept
           ;; (CLHS 7.6.5); the generic function checks them as a whole.
           (inner (if (and (member '&key plain) (not (member '&allow-other-keys plain)))
                      (%insert-allow-other-keys plain)
                      plain))
           (block-name (if (consp name) (second name) name))
           (args (gensym "ARGS")) (next (gensym "NEXT")) (method (gensym "METHOD"))
           ;; The body's function is named as SBCL names a method,
           ;; `(:method area :around (circle))`, for a backtrace (#131).
           (call `(apply (lambda ,inner
                           (declare (%named (:method ,name ,@qualifiers ,specializers)))
                           ,@declarations (block ,block-name ,@forms))
                         ,args)))
      `(let ((,method nil))
         (setq ,method
               (%ensure-method
                ',name ',qualifiers (list ,@(mapcar #'%specializer-form specializers))
                ',lambda-list
                (lambda (,args ,next)
                  ,(if (%mentions-function-p forms '(call-next-method next-method-p))
                       `(flet ((call-next-method (&rest more)
                                 (%call-next-method (or more ,args) ,next ,method))
                               (next-method-p () (if ,next t nil)))
                          ,call)
                       `(macrolet ((call-next-method (&rest more)
                                     (list '%call-next-method
                                           (if more (cons 'list more) ',args)
                                           ',next ',method))
                                   (next-method-p () '(if ,next t nil)))
                          ,call)))
                ,documentation))))))

;;; LAMBDA-LIST with `&allow-other-keys` after its keyword parameters.
(defun %insert-allow-other-keys (lambda-list)
  (let ((result nil) (inserted nil))
    (dolist (item lambda-list)
      (when (and (eq item '&aux) (not inserted))
        (push '&allow-other-keys result)
        (setq inserted t))
      (push item result))
    (unless inserted (push '&allow-other-keys result))
    (nreverse result)))

;;; ------------------------------------------------------------------------
;;; Dispatch

;;; The methods of GF that apply to ARGS, most specific first (CLHS 7.6.6).
(defun %compute-applicable-methods (gf args)
  (let ((applicable (remove-if-not (lambda (m) (%method-applicable-p m args)) (%gf-methods gf)))
        (order (or (%gf-argument-precedence-order gf)
                   (let ((positions nil))
                     (dotimes (i (%required-count (%gf-lambda-list gf)) (nreverse positions))
                       (push i positions))))))
    (sort applicable (lambda (a b) (%more-specific-p a b args order)))))

(defun compute-applicable-methods (gf arguments)
  (%compute-applicable-methods gf arguments))

(defun %method-applicable-p (method args)
  (do ((specializers (%method-specializers method) (cdr specializers))
       (rest args (cdr rest)))
      ((null specializers) t)
    (unless (%specializer-accepts-p (car specializers) (car rest))
      (return nil))))

(defun %specializer-accepts-p (specializer object)
  (if (%eql-specializer-p specializer)
      (eql (%eql-specializer-object specializer) object)
      (if (member specializer (%class-precedence-list (class-of object))) t nil)))

;;; Is method A more specific than method B for ARGS? Their specializers
;;; are compared one argument at a time, in ORDER: the first that differ
;;; decides, an `eql` specializer before a class, and of two classes the
;;; one that comes first in the argument's class precedence list.
(defun %more-specific-p (a b args order)
  (dolist (i order nil)
    (let ((sa (nth i (%method-specializers a)))
          (sb (nth i (%method-specializers b))))
      (unless (eq sa sb)
        (return (cond ((%eql-specializer-p sa) t)
                      ((%eql-specializer-p sb) nil)
                      (t (let ((cpl (%class-precedence-list (class-of (nth i args)))))
                           (< (position sa cpl) (position sb cpl))))))))))

;;; The key a call's effective method is cached under: the class of each
;;; required argument, or, where some method has an `eql` specializer and
;;; the argument has one, that specializer.
(defun %dispatch-key (gf args count)
  (%key-from (%gf-eql-positions gf) 0 count args))

(defun %key-from (positions i count args)
  (if (= i count)
      nil
      (cons (if positions
                (%key-element positions i (car args))
                (class-of (car args)))
            (%key-from positions (+ i 1) count (cdr args)))))

;;; What argument number I contributes to the key. POSITIONS are the
;;; argument numbers at which some method has an `eql` specializer: nil for
;;; nearly every generic function, and then the table is never asked.
(defun %key-element (positions i argument)
  (or (and positions (%member-eq i positions) (gethash argument %eql-specializers))
      (class-of argument)))

;;; The cell of CACHE whose entry is for KEY, or nil. The cache is a list
;;; of `(key . effective-method)`, newest first; every key in one generic
;;; function's cache has as many elements as the function has required
;;; arguments. A linear search: a call site that sees many classes pays for
;;; each one in front of its own.
;;; The cell of CACHE whose entry is for CLASS, for a function that
;;; dispatches on one argument.
(defun %cached-class-cell (class cache)
  (cond ((null cache) nil)
        ((eq class (car (car cache))) cache)
        (t (%cached-class-cell class (cdr cache)))))

(defun %cached-cell (key cache)
  (cond ((null cache) nil)
        ((%same-key-p key (car (car cache))) cache)
        (t (%cached-cell key (cdr cache)))))

;;; One walk over the arguments checks the arity (CLHS 3.5.1.2-3): the
;;; required ones must all be there, and dispatch needs them; when the
;;; lambda list has no `&rest` or `&key`, there may be no more than it
;;; takes. Past the required ones the walk stops where the arguments end.
(defun %check-arity (gf rest i count limit most)
  (cond ((= i limit)
         (when (and most rest)
           (error 'program-error "too many arguments to a generic function" (%gf-name gf))))
        ((null rest)
         (when (< i count)
           (error 'program-error "too few arguments to a generic function" (%gf-name gf))))
        (t (%check-arity gf (cdr rest) (+ i 1) count limit most))))

;;; What a generic function does when it is called. Everything on the way
;;; to a cached effective method is done as cheaply as the machine allows,
;;; since every generic call pays for it: the function's slots are read
;;; from its slot vector here, once, where the `%gf-...` readers would each
;;; be two calls. The numbers are theirs, at the top of this file: 13 the
;;; arity, 11 the `eql` positions, 6 the epoch, 5 the cache.
(defun %dispatch (gf args)
  (let* ((slots (%instance-slots gf))
         (arity (aref slots 13))
         (count (car arity))
         (rest (cdr arity))
         ;; `(count . most)` in a world made before #169, until its lambda
         ;; list is set again: no single argument, so the long way.
         (single (if (consp rest) (cdr rest) nil)))
    ;; The commonest call by far first: a function whose methods dispatch on
    ;; one argument (`%dispatch-position`), called with an argument whose
    ;; class one of the first two cache entries is for. That entry's
    ;; effective method is called with nothing built and nothing searched.
    ;; This is an inline cache (Deutsch and Schiffman's, for Smalltalk-80),
    ;; kept in the function and not at the call. It makes the call it is
    ;; for less than half as dear and every other call some forty steps
    ;; dearer, which the step benchmark records (#161).
    ;;
    ;; The arguments must fit the lambda list: all the required ones, and no
    ;; more when it has no `&optional`, `&rest` or `&key` (MOST, the car of
    ;; REST, is then a number); with those, the effective method checks the
    ;; rest itself. The tests compare with `eq`: the counts are small
    ;; integers, and `eql` is a function of the library's, a call where `eq`
    ;; is an instruction.
    (if (and single
             (cond ((eq count 1) (and args (or (null (car rest)) (null (cdr args)))))
                   ((eq count 2) (and (cdr args)
                                      (or (null (car rest)) (null (cdr (cdr args))))))
                   (t (%arguments-fit-p args count (car rest)))))
        ;; The epoch the cache was filled in is read before the cache: a
        ;; cache emptied for a new epoch is emptied before it is stamped
        ;; with it, so a cache read after the new stamp holds nothing of
        ;; the old epoch's (#254).
        (if (eq (aref slots 6) %dispatch-epoch)
            (let* ((cache (aref slots 5))
                   (first (car cache)))
              ;; The first two entries are looked at, not one: a function
              ;; called now with one class and now with another, as
              ;; `make-instance` is with a name and then with the class it
              ;; names, would otherwise miss every time.
              (if first
                  (let ((class (class-of (cond ((eq single 0) (car args))
                                               ((eq single 1) (car (cdr args)))
                                               (t (nth single args))))))
                    (if (eq (car first) class)
                        (funcall (cdr first) args)
                        (let ((second (car (cdr cache))))
                          (if (and second (eq (car second) class))
                              (funcall (cdr second) args)
                              (%dispatch-in-full gf slots args count (car rest) single)))))
                  (%dispatch-in-full gf slots args count (car rest) single)))
            (%dispatch-in-full gf slots args count (car rest) single))
        (%dispatch-in-full gf slots args count (if (consp rest) (car rest) rest) single))))

;;; Are there at least COUNT arguments, and, if MOST is not nil, at most
;;; MOST? COUNT is 1 or 2 nearly always, so the walk is short.
(defun %arguments-fit-p (args count most)
  (cond ((eq count 0) (or (null most) (%at-most-p args most)))
        ((null args) nil)
        (t (%arguments-fit-p (cdr args) (- count 1) (and most (- most 1))))))

(defun %at-most-p (args most)
  (cond ((null args) t)
        ((eq most 0) nil)
        (t (%at-most-p (cdr args) (- most 1)))))

;;; Every other call: the arity checked, the cache emptied if the world's
;;; classes or this function's methods have changed, a key made of the
;;; arguments' classes (of the one argument it dispatches on, if SINGLE),
;;; and the effective method found or built.
(defun %dispatch-in-full (gf slots args count most single)
  (%check-arity gf args 0 count (or most count) most)
  ;; The epoch the cache is for, read before anything is worked out:
  ;; another thread may define a class or a method meanwhile, and then
  ;; what is worked out here is not kept (#254).
  (let ((epoch (aref slots 6)))
    (unless (eq epoch %dispatch-epoch)
      (setq epoch (%renew-gf-cache gf)))
    ;; A function that dispatches on one argument keys its cache on that
    ;; argument's class itself, found with `eq`; any other on a list of
    ;; classes. A list built and compared for every call that missed the
    ;; inline cache made a record's accessors, called on a dozen record
    ;; classes in turn, the dearest thing in a redraw (#169).
    (let* ((key (if single
                    (class-of (cond ((eq single 0) (car args))
                                    ((eq single 1) (car (cdr args)))
                                    (t (nth single args))))
                    (%key-from (aref slots 11) 0 count args)))
           (cache (aref slots 5))
           (cell (if single (%cached-class-cell key cache) (%cached-cell key cache))))
      (funcall (if cell
                   (let ((entry (car cell)))
                     ;; An entry found below the first two changes places
                     ;; with the first, for a function dispatching on one
                     ;; argument: the class a caller is using now is then
                     ;; among those `%dispatch` looks at first, though the
                     ;; function has methods for many.
                     (unless (or (not single) (eq cell cache) (eq cell (cdr cache)))
                       (setf (car cell) (car cache))
                       (setf (car cache) entry))
                     (cdr entry))
                   (let* ((generation (aref slots 14))
                          (emf (%compute-effective-method gf args)))
                     ;; Kept only if nothing it was worked out from has
                     ;; changed: no method added or removed (the
                     ;; generation), no class or epoch function changed (the
                     ;; epoch), and the cache not emptied for a newer epoch.
                     (%with-dispatch-lock
                       (when (and (eq (aref slots 14) generation)
                                  (eq (aref slots 6) epoch)
                                  (eq %dispatch-epoch epoch))
                         (%set-gf-cache gf (cons (cons key emf) (%gf-cache gf)))))
                     emf))
               args))))

;;; GF's cache emptied for the world's present epoch, unless another thread
;;; has just done so, under the lock a store takes; the epoch it is now for.
;;; It is emptied before it is stamped, so a thread that reads the new
;;; stamp and then the cache finds nothing of the old epoch's.
(defun %renew-gf-cache (gf)
  (let ((epoch %dispatch-epoch))
    (%with-dispatch-lock
      (unless (eq (%gf-epoch gf) epoch)
        (%set-gf-cache gf nil)
        (%set-gf-epoch gf epoch)))
    epoch))


;;; ------------------------------------------------------------------------
;;; Standard method combination (CLHS 7.6.6.2)

;;; An effective method is a function of the argument list. A method
;;; function is a function of the argument list and the effective method of
;;; the methods after it (nil when there are none), which `call-next-method`
;;; calls.
(defun %compute-effective-method (gf args)
  (let ((methods (%compute-applicable-methods gf args)))
    (cond ((null methods)
           (lambda (args) (apply #'no-applicable-method gf args)))
          ((%accessor-effective-method gf methods args))
          (t (funcall (%combiner (%gf-method-combination gf)) gf methods)))))

;;; When the one method that applies is a slot's reader or writer, defined
;;; by `defclass`, under the standard method combination, the effective
;;; method reads or writes the slot by its place in the slot vector, which
;;; is known now from the argument's class. An instance whose wrapper is
;;; not the class's current one (an obsolete instance) and an unbound slot
;;; go the long way, through `slot-value`. This is the optimised accessor
;;; of PCL; a reader went from 268 steps to about 140 (#169). Nil when the
;;; methods are anything else, or the slot is not local.
(defun %accessor-effective-method (gf methods args)
  (when (and (null (cdr methods))
             (eq (%combination-name (%gf-method-combination gf)) 'standard))
    (let* ((method (car methods))
           (kind (class-of method))
           (reader (eq kind (find-class 'standard-reader-method)))
           (writer (eq kind (find-class 'standard-writer-method)))
           (object (if reader (car args) (cadr args))))
      (when (and (or reader writer)
                 (%instance-wrapper object)
                 (not (%funcallable-instance-p object))
                 ;; A reader needs reading plain, a writer writing (#227).
                 (%slot-class-plain-for-p (class-of object) (if reader 5 2)))
        (let* ((name (%slot-at method 7))
               (class (class-of object))
               (wrapper (%class-wrapper class))
               (names (%wrapper-slot-names wrapper))
               (location (%name-index name names 0 (length names))))
          (when location
            (if reader
                (lambda (args)
                  (let ((object (car args)))
                    (if (eq (%instance-wrapper object) wrapper)
                        (let ((value (aref (%instance-slots object) location)))
                          (if (eq value %slot-unbound-marker)
                              (slot-value object name)
                              value))
                        (slot-value object name))))
                (lambda (args)
                  (let ((object (cadr args)))
                    (if (eq (%instance-wrapper object) wrapper)
                        (setf (aref (%instance-slots object) location) (car args))
                        (setf (slot-value object name) (car args))))))))))))

(defun %standard-effective-method (gf methods)
  (let ((around nil) (before nil) (primary nil) (after nil) (invalid nil))
    (dolist (method methods)
      (let ((qualifiers (%method-qualifiers method)))
        (cond ((null qualifiers) (push method primary))
              ((equal qualifiers '(:around)) (push method around))
              ((equal qualifiers '(:before)) (push method before))
              ((equal qualifiers '(:after)) (push method after))
              ((null invalid) (setq invalid method)))))
    ;; As under an operator combination, SBCL asks for a primary method
    ;; before it looks at qualifiers it does not accept.
    (when (and invalid primary)
      (invalid-method-error invalid "standard method combination does not accept ~S"
                            (%method-qualifiers invalid)))
    (setq around (nreverse around) before (nreverse before) primary (nreverse primary))
    ;; AFTER is now least specific first, the order the after methods run.
    (if (null primary)
        (lambda (args) args (error 'error "no primary method applies" (%gf-name gf)))
        (let* ((primary-chain (%method-chain primary nil))
               (core (if (or before after)
                         (lambda (args)
                           (dolist (m before) (funcall (%method-function m) args nil))
                           (multiple-value-prog1 (funcall primary-chain args)
                             (dolist (m after) (funcall (%method-function m) args nil))))
                         primary-chain))
               (effective (if around (%method-chain around core) core)))
          (%with-keyword-check gf methods effective)))))

;;; When GF takes keyword arguments, EFFECTIVE wrapped in the check CLHS
;;; 7.6.5 asks for: every keyword in a call must be accepted by the generic
;;; function or by one of the applicable METHODS, unless one of them allows
;;; other keys or the call says `:allow-other-keys t`. Each method itself
;;; was made to allow other keys (`defmethod`), so this is the only check.
(defun %with-keyword-check (gf methods effective)
  (let ((shape (%lambda-list-shape (%gf-lambda-list gf))))
    (if (not (fourth shape))
        effective
        (let ((positional (+ (first shape) (second shape)))
              (valid (sixth shape))
              (any (fifth shape)))
          (dolist (method methods)
            (let ((m (%lambda-list-shape (%method-lambda-list method))))
              ;; A method with `&rest` but no `&key` does not affect which
              ;; keywords are accepted (CLHS 7.6.5); only `&allow-other-keys` does.
              (when (fifth m) (setq any t))
              (setq valid (append (sixth m) valid))))
          (lambda (args)
            (let ((keys (nthcdr positional args)))
              (unless (evenp (length keys))
                (error 'program-error "an odd number of keyword arguments" (%gf-name gf)))
              (unless (or any (getf keys :allow-other-keys))
                (do ((rest keys (cddr rest)))
                    ((null rest))
                  (unless (or (member (car rest) valid) (eq (car rest) :allow-other-keys))
                    (error 'program-error "a keyword argument no applicable method accepts"
                           (car rest))))))
            (funcall effective args))))))

;;; METHODS as an effective method, each method's next being the rest, and
;;; the last one's LAST.
(defun %method-chain (methods last)
  (if (null methods)
      last
      (let ((function (%method-function (car methods)))
            (next (%method-chain (cdr methods) last)))
        (lambda (args) (funcall function args next)))))

;;; ------------------------------------------------------------------------
;;; When no method applies

(defmethod no-applicable-method ((gf t) &rest arguments)
  ;; In SBCL this error is neither a `program-error` nor a `simple-error`.
  (error 'error "no method of this generic function applies to these arguments"
         (list (%gf-name gf) arguments)))

(defmethod no-next-method ((gf t) (method t) &rest arguments)
  (error "call-next-method was called and there is no next method"
         (list (%gf-name gf) arguments)))

;;; ------------------------------------------------------------------------
;;; The instance protocol (CLHS 7.1), generic

(defgeneric allocate-instance (class &rest initargs &key &allow-other-keys))
(defmethod allocate-instance ((class standard-class) &rest initargs)
  initargs
  (%allocate-instance class))
(defmethod allocate-instance ((class funcallable-standard-class) &rest initargs)
  initargs
  (%allocate-instance class))

(defmethod allocate-instance ((class structure-class) &rest initargs)
  initargs
  ;; A structure with every slot nil: SBCL fills its slots with zeros, a
  ;; detail of its memory that no program should see.
  (let ((layout (%structure-class-layout class)))
    (%make-structure layout (%layout-length layout))))

(defgeneric make-instance (class &rest initargs &key &allow-other-keys))
;;; A class named by a symbol is made without a second dispatch when only
;;; this file's methods of `make-instance` exist, which is nearly always: a
;;; dispatch of a function with `&rest` and `&key` costs more than the rest
;;; of making a small instance (#169).
(defmethod make-instance ((class symbol) &rest initargs)
  (let ((class (find-class class)))
    (if (and (eq (class-of class) (gethash 'standard-class %class-table))
             (%standard-make-instance-p))
        (apply #'%make-instance class initargs)
        (apply #'make-instance class initargs))))
(defmethod make-instance ((class standard-class) &rest initargs)
  (apply #'%make-instance class initargs))
(defmethod make-instance ((class funcallable-standard-class) &rest initargs)
  (apply #'%make-instance class initargs))

;;; `make-instance` of a structure class, which CLHS leaves to the
;;; implementation, does what SBCL's does: a structure whose slots hold
;;; their initforms (`allocate-instance` leaves them empty), then
;;; `initialize-instance`. A structure's slots have no initargs, so only
;;; `:allow-other-keys` and the keywords of applicable methods are valid.
(defmethod make-instance ((class structure-class) &rest initargs)
  (%check-initargs class initargs '(allocate-instance initialize-instance shared-initialize))
  (let ((instance (%make-default-structure class)))
    (apply #'initialize-instance instance initargs)
    instance))

;;; Does only this file's method of `make-instance` apply to a standard
;;; class? Judged as `%only-standard-methods-p` judges, by the first
;;; specializer, and kept with the epoch, which a method on `make-instance`
;;; moves (`%epoch-functions`).
(defvar %standard-make-instance-methods nil)
;;; Found by their specializers right after their `defmethod`s, as
;;; `%standard-initialization-methods` are: a copy of the generic function's
;;; methods, taken in a warm rebuild, held the previous world's method for
;;; condition classes, which `conditions.lisp` defines later, and kept it
;;; and its gensyms alive, so that each rebuilt world differed from the last
;;; (#169).
(setq %standard-make-instance-methods
      (list (find-method #'make-instance nil (list (find-class 'symbol)))
            (find-method #'make-instance nil (list (find-class 'standard-class)))
            (find-method #'make-instance nil (list (find-class 'funcallable-standard-class)))
            (find-method #'make-instance nil (list (find-class 'structure-class)))))
(defvar %standard-make-instance (cons nil nil))

(defun %standard-make-instance-p ()
  (let ((kept %standard-make-instance))
    (if (eq (car kept) %dispatch-epoch)
        (cdr kept)
        (let* ((epoch %dispatch-epoch)
               (cpl (%class-precedence-list (find-class 'standard-class)))
               (standard (every (lambda (m)
                                  (let ((first (car (%method-specializers m))))
                                    (or (%member-eq m %standard-make-instance-methods)
                                        (not (or (%eql-specializer-p first)
                                                 (%member-eq first cpl))))))
                                (%gf-methods #'make-instance))))
          (setq %standard-make-instance (cons epoch standard))
          standard))))

(defgeneric initialize-instance (instance &rest initargs &key &allow-other-keys))
(defmethod initialize-instance ((instance standard-object) &rest initargs)
  (apply #'shared-initialize instance t initargs)
  instance)
(defmethod initialize-instance ((instance structure-object) &rest initargs)
  (apply #'shared-initialize instance t initargs)
  instance)

(defgeneric reinitialize-instance (instance &rest initargs &key &allow-other-keys))
(defmethod reinitialize-instance ((instance standard-object) &rest initargs)
  (apply #'%reinitialize-instance instance initargs))

;;; Redefinition (sub-step 5, CLHS 4.3.6): `clos.lisp` brings an obsolete
;;; instance up to date and calls this; the standard method checks the
;;; initargs and fills the added slots.
(defgeneric update-instance-for-redefined-class
    (instance added-slots discarded-slots property-list &rest initargs &key &allow-other-keys))
(defmethod update-instance-for-redefined-class ((instance standard-object) added-slots
                                                discarded-slots property-list &rest initargs)
  discarded-slots property-list
  (%check-initargs (class-of instance) initargs
                   '(update-instance-for-redefined-class shared-initialize))
  (apply #'shared-initialize instance added-slots initargs))

;;; `change-class` (CLHS 7.2): `clos.lisp` gives INSTANCE the new class's
;;; slots and calls `update-instance-for-different-class` with a copy of
;;; it as it was; the standard method checks the initargs and fills the
;;; slots the instance gained.
(defgeneric update-instance-for-different-class
    (previous current &rest initargs &key &allow-other-keys))
(defmethod update-instance-for-different-class ((previous standard-object) (current standard-object)
                                                &rest initargs)
  (%check-initargs (class-of current) initargs
                   '(update-instance-for-different-class shared-initialize)
                   (class-of previous))
  (apply #'shared-initialize current (%slots-added-by-change previous current) initargs))

(defgeneric change-class (instance new-class &rest initargs &key &allow-other-keys))
(defmethod change-class ((instance standard-object) (new-class standard-class) &rest initargs)
  (%change-class instance new-class initargs))
(defmethod change-class ((instance funcallable-standard-object)
                         (new-class funcallable-standard-class) &rest initargs)
  (%change-class instance new-class initargs))
(defmethod change-class ((instance t) (new-class symbol) &rest initargs)
  (apply #'change-class instance (find-class new-class) initargs))

(defgeneric make-instances-obsolete (class))
(defmethod make-instances-obsolete ((class standard-class))
  (%make-instances-obsolete class))
(defmethod make-instances-obsolete ((class funcallable-standard-class))
  (%make-instances-obsolete class))
(defmethod make-instances-obsolete ((class symbol))
  (make-instances-obsolete (find-class class))
  class)

(defgeneric shared-initialize (instance slot-names &rest initargs &key &allow-other-keys))
(defmethod shared-initialize ((instance standard-object) slot-names &rest initargs)
  (apply #'%shared-initialize instance slot-names initargs))
;;; A structure's slots take no initargs and always hold a value, so there
;;; is nothing here to fill.
(defmethod shared-initialize ((instance structure-object) slot-names &rest initargs)
  slot-names initargs
  instance)

;;; ------------------------------------------------------------------------
;;; The slot protocol (#152)
;;;
;;; AMOP's four generic functions, each called with the object's class, the
;;; object and the effective slot definition, so that a program specialises
;;; them by metaclass. The system's methods are on `class` and do what
;;; `slot-value` does for a plain class (`clos.lisp`). A class to which only
;;; these apply is plain, and `slot-value` never calls them for it.

(defgeneric slot-value-using-class (class object slot))
(defmethod slot-value-using-class ((class class) object slot)
  (%standard-slot-value-using-slot object slot))

(defgeneric (setf slot-value-using-class) (new class object slot))
(defmethod (setf slot-value-using-class) (new (class class) object slot)
  (%standard-set-slot-value-using-slot new object slot))

(defgeneric slot-boundp-using-class (class object slot))
(defmethod slot-boundp-using-class ((class class) object slot)
  (%standard-slot-boundp-using-slot object slot))

(defgeneric slot-makunbound-using-class (class object slot))
(defmethod slot-makunbound-using-class ((class class) object slot)
  (%standard-slot-makunbound-using-slot object slot))

;;; Found by their specializers right after their `defmethod`s, never copied
;;; from the generic functions (#169).
(setq %slot-protocol-methods
      (list (find-method #'slot-value-using-class nil (list (find-class 'class) (find-class t) (find-class t)))
            (find-method #'(setf slot-value-using-class) nil
                         (list (find-class t) (find-class 'class) (find-class t) (find-class t)))
            (find-method #'slot-boundp-using-class nil (list (find-class 'class) (find-class t) (find-class t)))
            (find-method #'slot-makunbound-using-class nil
                         (list (find-class 'class) (find-class t) (find-class t)))))

(%note-slot-protocol #'slot-value-using-class)

;;; Which of the four have a method other than the system's that applies to
;;; CLASS, as a mask (`clos.lisp`: 1, 2, 4 and 8 in the order of
;;; `%slot-protocol-functions`)? One applies if its class specializer is in
;;; the precedence list of CLASS's metaclass, or is an `eql` specializer.
(defun %compute-slot-dispatch (class)
  (let ((cpl (%class-precedence-list (class-of class)))
        (mask 0)
        (bit 1))
    (dolist (name %slot-protocol-functions mask)
      (let ((at (if (consp name) 1 0)))
        (when (some (lambda (method)
                      (and (not (%member-eq method %slot-protocol-methods))
                           (let ((specializer (nth at (%method-specializers method))))
                             (or (%eql-specializer-p specializer)
                                 (%member-eq specializer cpl)))))
                    (%gf-methods (%defined-function name)))
          (setq mask (+ mask bit))))
      (setq bit (* bit 2)))))

;;; AMOP's `validate-superclass`: may a class of CLASS's metaclass have
;;; SUPERCLASS as a direct superclass? `ensure-class` asks it for a class of
;;; a program's metaclass. The default allows `t`, a superclass of the same
;;; metaclass, and a standard and a funcallable standard class together, as
;;; SBCL's; a metaclass made from `standard-class` allows standard classes
;;; by a method of its own, as the stores library's does.
(defgeneric validate-superclass (class superclass))
(defmethod validate-superclass ((class class) (superclass class))
  (or (eq superclass (find-class t))
      (eq (class-of class) (class-of superclass))
      (and (member (class-of class)
                   (list (find-class 'standard-class) (find-class 'funcallable-standard-class)))
           (member (class-of superclass)
                   (list (find-class 'standard-class) (find-class 'funcallable-standard-class))))))

(defgeneric slot-missing (class object slot-name operation &optional new-value))
(defmethod slot-missing ((class t) object slot-name operation &optional new-value)
  operation new-value
  (%slot-missing object slot-name))

(defgeneric slot-unbound (class instance slot-name))
(defmethod slot-unbound ((class t) instance slot-name)
  (%slot-unbound instance slot-name))

;;; `%valid-initargs`' answers, by class and list of functions, each with
;;; the epoch it was computed in: an answer depends only on the class, its
;;; slots and the methods, and `make-instance` asks on every call. The list
;;; of functions is a constant of its caller, so `eq` finds it.
(defvar %method-initargs-cache (make-hash-table :test 'eq))

(defun %valid-initargs (class functions)
  (let* ((entries (gethash class %method-initargs-cache))
         (entry (%assoc-eq functions entries)))
    (if (and entry (eq (second entry) %dispatch-epoch))
        (third entry)
        ;; An entry of an older epoch goes too: a rebuild recompiles the
        ;; caller, whose new list is not `eq` to the old, and kept, the old
        ;; entries made every generation larger than the last (#151).
        (let* ((epoch %dispatch-epoch)
               (valid (%compute-valid-initargs class functions nil)))
          (setf (gethash class %method-initargs-cache)
                (cons (list functions epoch valid)
                      (remove-if (lambda (entry)
                                   (or (eq (car entry) functions)
                                       (not (eq (second entry) epoch))))
                                 entries)))
          valid))))

;;; The methods this file defines on `allocate-instance`,
;;; `initialize-instance` and `shared-initialize` for standard objects. A
;;; class to which no other method of the three applies is *plain*, and
;;; `%make-instance` makes its instances without calling them. They are
;;; found right after their `defmethod`s, so that a rebuild, which runs
;;; this file in a world that may hold a program's own methods, takes the
;;; ones just defined.
(defvar %standard-initialization-methods nil)
(setq %standard-initialization-methods
      (list (find-method #'allocate-instance nil (list (find-class 'standard-class)))
            (find-method #'allocate-instance nil
                         (list (find-class 'funcallable-standard-class)))
            (find-method #'initialize-instance nil (list (find-class 'standard-object)))
            (find-method #'shared-initialize nil
                         (list (find-class 'standard-object) (find-class t)))))

(defvar %plain-class-cache (make-hash-table :test 'eq))

(defun %plain-initialization-p (class)
  (let ((entry (gethash class %plain-class-cache)))
    (if (and entry (eq (car entry) %dispatch-epoch))
        (cdr entry)
        (let* ((epoch %dispatch-epoch)
               (plain (and (%only-standard-methods-p
                           #'allocate-instance (%class-precedence-list (class-of class)))
                          (%only-standard-methods-p
                           #'initialize-instance (%class-precedence-list class))
                          (%only-standard-methods-p
                           #'shared-initialize (%class-precedence-list class)))))
          (setf (gethash class %plain-class-cache) (cons epoch plain))
          plain))))

;;; Is every method of GF that could apply to an argument whose class
;;; precedence list is CPL one of the standard ones? Judged by the first
;;; specializer alone, and an `eql` specializer counts as applying: that
;;; can only say "no" too often, which costs speed and nothing else.
(defun %only-standard-methods-p (gf cpl)
  (dolist (method (%gf-methods gf) t)
    (let ((first (car (%method-specializers method))))
      (when (and (or (%eql-specializer-p first) (%member-eq first cpl))
                 (not (%member-eq method %standard-initialization-methods)))
        (return nil)))))

;;; The keywords the applicable methods of the generic functions named in
;;; FUNCTIONS accept, for an instance of CLASS (CLHS 7.1.2), and whether one
;;; of them accepts any. A method applies when its first specializer is in
;;; CLASS's precedence list (for `allocate-instance` and `make-instance`,
;;; whose first argument is the class itself, in its metaclass's).
(defun %compute-method-initargs (class functions &optional previous)
  (let ((keys nil) (any nil)
        (previous-cpl (and previous (%class-precedence-list previous))))
    (dolist (name functions)
      (let ((gf (%defined-function name)))
        (when (%generic-function-p gf)
          (let ((cpl (%class-precedence-list
                      (if (member name '(allocate-instance make-instance)) (class-of class) class))))
            (dolist (method (%gf-methods gf))
              ;; `update-instance-for-different-class` applies by both its
              ;; arguments: the previous instance, of class PREVIOUS, and the
              ;; current one, whose class is CLASS.
              (let ((first (if (eq name 'update-instance-for-different-class)
                               (second (%method-specializers method))
                               (car (%method-specializers method)))))
                (when (and (member first cpl)
                           (or (not (eq name 'update-instance-for-different-class))
                               (member (car (%method-specializers method)) previous-cpl)))
                  (let ((shape (%lambda-list-shape (%method-lambda-list method))))
                    (when (fifth shape) (setq any t))
                    (setq keys (append (sixth shape) keys))))))))))
    (values keys any)))

;;; `class-name` and its setf function are generic (CLHS), so a program can
;;; define a method on them; `clos.lisp` uses `%class-name`. Setting the
;;; name does not change what `find-class` finds: the class loses its
;;; *proper name* (CLHS 4.3.1), and a `defclass` of the old name makes a new
;;; class (`ensure-class`).
(defgeneric class-name (class))
(defmethod class-name ((class class)) (%class-name class))

(defgeneric (setf class-name) (new-value class))
(defmethod (setf class-name) (new-value (class class))
  (%set-class-name class new-value)
  new-value)

;;; A built-in class's name is the language's: SBCL refuses to change it,
;;; and so do we. Renamed, `defclass` of the old name could make a standard
;;; class that `find-class` would then give for `integer`.
(defmethod (setf class-name) (new-value (class built-in-class))
  new-value
  (error "the name of a built-in class cannot be changed" (%class-name class)))

;;; ------------------------------------------------------------------------
;;; Load forms (CLHS `make-load-form`)

;;; What `compile-file` asks of an object it must write into a compiled
;;; file: forms that make it again. Quokka has no `compile-file` yet
;;; (#55), but a program may define and call methods, and the defaults are
;;; what CLHS says: a class is found again by its name, and an instance, a
;;; structure or a condition has no load form until its class says how.
(defgeneric make-load-form (object &optional environment))
(defmethod make-load-form ((object standard-object) &optional environment)
  environment
  (error "there is no load form for this object without a make-load-form method" object))
(defmethod make-load-form ((object structure-object) &optional environment)
  environment
  (error "there is no load form for this object without a make-load-form method" object))
(defmethod make-load-form ((object condition) &optional environment)
  environment
  (error "there is no load form for this object without a make-load-form method" object))
(defmethod make-load-form ((class class) &optional environment)
  environment
  `(find-class ',(class-name class)))

;;; The two forms a `make-load-form` method usually wants: one that
;;; allocates an object of OBJECT's class, and one that sets the slots
;;; SLOT-NAMES (by default every slot an instance holds itself) to their
;;; values, or makes them unbound, as SBCL writes them. The second form
;;; names OBJECT itself; the file compiler replaces it with the new object.
(defun make-load-form-saving-slots (object &key (slot-names nil slot-names-p) environment)
  environment
  (let* ((class (class-of object))
         (layout (%structure-layout object))
         (names (if layout
                    (mapcar #'car (%layout-slots layout))
                    (let ((found nil))
                      (dolist (slot (%class-slots class) (nreverse found))
                        (unless (consp (%slot-definition-location slot))
                          (push (%slot-definition-name slot) found)))))))
    (values `(allocate-instance (find-class ',(class-name class)))
            `(progn
               ,@(mapcan (lambda (name)
                           (when (or (not slot-names-p) (member name slot-names))
                             (list (if (slot-boundp object name)
                                       `(setf (slot-value ,object ',name) ',(slot-value object name))
                                       `(slot-makunbound ,object ',name)))))
                         names)))))

;;; ------------------------------------------------------------------------
;;; Accessors

;;; The generic function NAME, made with LAMBDA-LIST if there is none.
(defun %accessor-generic-function (name lambda-list)
  (if (%generic-function-p (%defined-function name))
      (%defined-function name)
      (ensure-generic-function name :lambda-list lambda-list)))

(defun %add-reader-method (class name slot-name)
  (let ((method (%make-method (find-class 'standard-reader-method) nil (list class) '(object)
                              (lambda (args next) next (slot-value (car args) slot-name))
                              nil)))
    (%set-slot-at method 7 slot-name)
    (add-method (%accessor-generic-function name '(object)) method)
    method))

(defun %add-writer-method (class name slot-name)
  (let ((method (%make-method (find-class 'standard-writer-method) nil
                              (list (find-class t) class) '(new-value object)
                              (lambda (args next)
                                next
                                (setf (slot-value (second args) slot-name) (first args)))
                              nil)))
    (%set-slot-at method 7 slot-name)
    (add-method (%accessor-generic-function name '(new-value object)) method)
    method))
