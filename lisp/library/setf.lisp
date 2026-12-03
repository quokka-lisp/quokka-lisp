;;;; setf expanders (#52, step H of #39).
;;;;
;;;; The prelude's `setf` knows a fixed list of places and a table from a
;;;; reader's name to a writer's name. That is enough to *store* into a place
;;;; and not enough to *update* one: `(incf (aref v (next-index)))` has to
;;;; read the element and write it back while calling `next-index` once.
;;;;
;;;; Common Lisp's answer is the **setf expansion** (CLHS 5.1.1.2). For any
;;;; place, `get-setf-expansion` returns five values:
;;;;
;;;;   vars    temporaries                          (#:v #:i)
;;;;   vals    the subforms they are bound to       (v (next-index))
;;;;   stores  variables that will hold new values  (#:new)
;;;;   writer  stores them, and returns them        (%set-aref #:v #:i #:new)
;;;;   reader  reads the place                      (aref #:v #:i)
;;;;
;;;; A macro binds the temporaries once, reads with the reader, binds the
;;;; store, and runs the writer. Every subform is evaluated exactly once, left
;;;; to right, whatever the macro does with the place.
;;;;
;;;; Decided in #52 (Carsten):
;;;;
;;;; 1. **A place the prelude knows expands exactly as it did.** This file
;;;;    redefines `setf`, and the warm rebuild compiles the compiler with the
;;;;    `setf` of the running world — this one. If `(setf (gethash k h) v)`
;;;;    came out differently, the compiler would be compiled from different
;;;;    code and the fixpoint (#50) would fail. So `setf` asks the prelude's
;;;;    `%setf-known-place` first, and only a place it does not know goes
;;;;    through the five values. `get-setf-expansion` builds its five values
;;;;    from the *same* function, so one place cannot mean one thing to
;;;;    `setf` and another to `incf`. SBCL does the same: `(setf (car x) v)`
;;;;    is `(sb-kernel:%rplaca x v)`, with no temporaries, because a plain
;;;;    store does not need them.
;;;; 2. The prelude's `(setf (car p) v)` evaluated `v` before `p`; fixed there.
;;;; 3. Places beyond the prelude's: the ones whose reader exists, plus
;;;;    `getf`, the case that shows why five values and not a writer's name.
;;;;
;;;; Every macro here takes `&environment` and hands it to
;;;; `get-setf-expansion`, so a symbol macro or a `macrolet` macro is seen as
;;;; a place (#53). Until step I there was no environment to hand on.
;;;;
;;;; There is no `mapcar` or `dolist` yet (sequences are step J), so the
;;;; walking below is done with `labels`.

;;; ------------------------------------------------------------------------
;;; The expander table
;;;
;;; Two tables, one entry per name. The prelude's `%setf-setters` (reader →
;;; writer) is the short form of `defsetf`, and `defstruct` fills it. This one
;;; holds the general expanders: a function from the place's argument forms
;;; to five values. Defining a name in one removes it from the other.

(defvar %setf-expanders (make-hash-table))

(defun %define-setf-expander (name expander &optional documentation)
  (setf (gethash name %setf-setters) nil)
  (setf (gethash name %setf-expanders) expander)
  (%note-setf-documentation name documentation)
  name)

;;; `defsetf`'s short form is the prelude's table under its standard name.
;;; Either form's documentation string, or nil, is NAME's `setf`
;;; documentation from now on, as in SBCL: it goes with the definition, and
;;; the short form has no object to keep it with but the name (#259).
(defun %define-setf-short (name writer &optional documentation)
  (setf (gethash name %setf-expanders) nil)
  (%define-setf-writer name writer)
  (%note-setf-documentation name documentation)
  name)

;;; Written only when there is a string to keep or one to replace: the
;;; library's own `defsetf`s have none and run before `symbols.lisp`, and
;;; `%putf`, below, loads after them.
(defun %note-setf-documentation (name documentation)
  (when (or documentation (%plist-value (symbol-plist name) '%setf-documentation))
    (%set-symbol-plist name (%putf (symbol-plist name) '%setf-documentation documentation))))

;;; The documentation string among the declarations BODY opens with, so
;;; long as a form follows it. `documentation.lisp`'s `%body-documentation`
;;; loads later.
(defun %setf-body-documentation (body)
  (cond ((not (consp body)) nil)
        ((and (stringp (car body)) (consp (cdr body))) (car body))
        ((and (consp (car body)) (eq (car (car body)) 'declare))
         (%setf-body-documentation (cdr body)))
        (t nil)))

;;; ------------------------------------------------------------------------
;;; get-setf-expansion

(defun get-setf-expansion (place &optional environment)
  (cond
    ;; A symbol macro is the place it stands for (#53). A variable needs no
    ;; temporaries: read it, `setq` it.
    ((symbolp place)
     (multiple-value-bind (expansion expanded) (macroexpand-1 place environment)
       (if expanded
           (get-setf-expansion expansion environment)
           (let ((store (gensym "NEW")))
             (values nil nil (list store) (list 'setq place store) place)))))
    ((not (consp place)) (%setf-unknown-place place))
    ;; A place the prelude knows: the writer is what the prelude's `setf`
    ;; would write, with temporaries in place of the subforms.
    ((%setf-known-place place nil)
     (multiple-value-bind (vars vals args) (%temporaries (cdr place))
       (let ((store (gensym "NEW")))
         (values vars vals (list store)
                 (%setf-known-place (cons (car place) args) store)
                 (cons (car place) args)))))
    ;; A general expander, from `define-setf-expander` or long `defsetf`: a
    ;; function of the place and the environment, as a macro's is (#76).
    ((gethash (car place) %setf-expanders)
     (funcall (gethash (car place) %setf-expanders) place environment))
    ;; A macro form is a place if what it expands to is (CLHS 5.1.2.7).
    (t (multiple-value-bind (expansion expanded) (macroexpand-1 place environment)
         (if expanded
             (progn
               ;; `setf` expands a place that is a macro call itself, not
               ;; the compiler, so it is `setf` that says the macro was
               ;; used: unsaid, redefining the macro left the function that
               ;; set through it unmarked (#184).
               (when (%macro-function (car place))
                 (%note-reference ':macro (car place)))
               (get-setf-expansion expansion environment))
             (%setf-function-expansion place))))))

;;; Any other `(name args...)` is a place whose writer is the setf function
;;; `(setf name)`, called with the new value and then the arguments (CLHS
;;; 5.1.2.9, #78). Whether that function exists is found out when the writer
;;; runs, as in SBCL: the place can be expanded before it is defined.
(defun %setf-function-expansion (place)
  (if (not (symbolp (car place))) (%setf-unknown-place place))
  (multiple-value-bind (vars vals args) (%temporaries (cdr place))
    (let ((store (gensym "NEW")))
      (values vars vals (list store)
              `(funcall #'(setf ,(car place)) ,store ,@args)
              (cons (car place) args)))))

;;; A temporary for each form, except a constant, which stands for itself:
;;; nothing to evaluate twice, and a keyword argument to a long `defsetf`
;;; must still look like a keyword. Three values: the temporaries, the forms
;;; they are bound to, and the argument list to use in the writer and reader.
(defun %temporaries (forms)
  (labels ((walk (rest vars vals args)
             (cond ((null rest) (values (reverse vars) (reverse vals) (reverse args)))
                   ((%constant-form-p (car rest))
                    (walk (cdr rest) vars vals (cons (car rest) args)))
                   (t (let ((var (gensym)))
                        (walk (cdr rest) (cons var vars) (cons (car rest) vals)
                              (cons var args)))))))
    (walk forms nil nil nil)))

(defun %constant-form-p (form)
  (or (keywordp form) (integerp form) (stringp form) (characterp form)
      (eq form t) (null form)
      (and (consp form) (eq (car form) 'quote))))

;;; `((var val) ...)` for `let*`.
(defun %bindings (vars vals)
  (if (null vars)
      nil
      (cons (list (car vars) (car vals)) (%bindings (cdr vars) (cdr vals)))))

;;; The macros that read and write a place use one store; only `setf` itself
;;; can fill several (a `values` place).
(defun %one-store (stores place)
  (if (and (consp stores) (null (cdr stores)))
      (car stores)
      (error "this place takes more than one value here" place)))

;;; ------------------------------------------------------------------------
;;; setf

;;; The prelude's `setf`, pair for pair, except that a place the prelude does
;;; not know goes through its expansion instead of being an error. The shape
;;; — the `progn`, the odd-number error — is copied exactly, because a known
;;; place must expand as before (decision 1).
(defmacro setf (&rest pairs &environment environment)
  (labels ((expand (rest)
             (cond ((null rest) nil)
                   ((null (cdr rest))
                    (error "SETF wants place and value in pairs" (car rest)))
                   (t (cons (%setf-pair (car rest) (car (cdr rest)) environment)
                            (expand (cdr (cdr rest))))))))
    (let ((forms (expand pairs)))
      (cond ((null forms) nil)
            ((null (cdr forms)) (car forms))
            (t (cons 'progn forms))))))

(defun %setf-pair (place value environment)
  (or (%setf-known-place place value)
      (multiple-value-bind (vars vals stores writer) (get-setf-expansion place environment)
        (if (and (consp stores) (null (cdr stores)))
            `(let* (,@(%bindings vars vals) (,(car stores) ,value)) ,writer)
            `(let* ,(%bindings vars vals)
               (multiple-value-bind ,stores ,value ,writer))))))

;;; ------------------------------------------------------------------------
;;; Defining places

;;; `(defsetf name writer)` — the short form: `(setf (name args...) v)` is
;;; `(writer args... v)`, and the writer returns v.
;;;
;;; `(defsetf name lambda-list (store...) body...)` — the long form: BODY
;;; computes the writer, with the parameters bound to the *temporaries* that
;;; hold the place's subforms, and the stores to the store variables. The
;;; function below takes the stores first, then the place's arguments, so an
;;; ordinary lambda list does the binding. BODY is in a block named NAME, as
;;; CLHS asks, so it may `return-from` the access function's name (step Y).
(defmacro defsetf (name &rest rest)
  (if (and (consp rest) (symbolp (car rest)) (car rest))
      `(%define-setf-short ',name ',(car rest)
                           ,(if (stringp (car (cdr rest))) (car (cdr rest)) nil))
      (let ((lambda-list (car rest))
            (stores (car (cdr rest)))
            (body (cdr (cdr rest)))
            (place (gensym "PLACE"))
            (env (gensym "ENV")))
        (multiple-value-bind (plain environment) (%without-environment lambda-list)
          `(%define-setf-expander
            ',name
            (lambda (,place ,env)
              (%long-defsetf-expansion
               ',name (cdr ,place) ,(length stores)
               (lambda (,@stores ,@plain)
                 (let ((,environment ,env))
                   ,environment
                   (block ,name ,@body)))))
            ,(%setf-body-documentation body))))))

(defun %long-defsetf-expansion (name forms count writer)
  (multiple-value-bind (vars vals args) (%temporaries forms)
    (let ((stores (%gensyms count)))
      (values vars vals stores
              (apply writer (append stores args))
              (cons name args)))))

(defun %gensyms (count)
  (if (= count 0) nil (cons (gensym "NEW") (%gensyms (- count 1)))))

;;; `(define-setf-expander name lambda-list body...)` — BODY returns the five
;;; values itself. Its lambda list is a macro's, destructuring and
;;; `&environment` included, so the expander is made the way `defmacro` makes
;;; one, under a name nobody can write (a fresh uninterned symbol), and taken
;;; back out as a function of the place and the environment (#76).
(defmacro define-setf-expander (name lambda-list &body body)
  (let ((hidden (gensym "SETF-EXPANDER")))
    `(progn
       (defmacro ,hidden ,lambda-list ,@(%expander-body name body))
       (%define-setf-expander ',name (%macro-function ',hidden)
                              ,(%setf-body-documentation body)))))

;;; BODY in a block named NAME, as CLHS gives a setf expander's body, with
;;; its documentation string and declarations left in front (#204: `(return-
;;; from my-assoc ...)` in an expander had no block to return from). Its own
;;; walk, by recursion: `lists.lisp`, which has `%body-declarations` and
;;; `do`, loads later.
(defun %expander-body (name body)
  (if (and (consp body)
           (or (and (consp (car body)) (eq (car (car body)) 'declare))
               (and (stringp (car body)) (consp (cdr body)))))
      (cons (car body) (%expander-body name (cdr body)))
      (list (cons 'block (cons name body)))))

;;; A lambda list without its `&environment VAR`, and VAR (a gensym if there
;;; was none), for long `defsetf`, whose lambda list is an ordinary one.
(defun %without-environment (lambda-list)
  (labels ((walk (rest kept)
             (cond ((not (consp rest)) (values (append (reverse kept) rest) (gensym "ENV")))
                   ((eq (car rest) '&environment)
                    (values (append (reverse kept) (cdr (cdr rest))) (car (cdr rest))))
                   (t (walk (cdr rest) (cons (car rest) kept))))))
    (walk lambda-list nil)))

;;; ------------------------------------------------------------------------
;;; Macros that read and write a place

;;; `(define-modify-macro name lambda-list function)` defines a macro
;;; `(name place args...)` that stores `(function old-value args...)`. The
;;; lambda list has only `&optional` and `&rest`, per CLHS.
(defmacro define-modify-macro (name lambda-list function &optional documentation)
  documentation
  (let ((place (gensym "PLACE"))
        (environment (gensym "ENV")))
    `(defmacro ,name (,place ,@lambda-list &environment ,environment)
       (%modify-place ,place ',function ,(%modify-arguments lambda-list) ,environment))))

;;; The form that lists a modify macro's arguments, rest list included.
(defun %modify-arguments (lambda-list)
  (labels ((walk (rest required)
             (cond ((null rest) (cons 'list (reverse required)))
                   ((eq (car rest) '&optional) (walk (cdr rest) required))
                   ((eq (car rest) '&rest)
                    (list 'append (cons 'list (reverse required)) (car (cdr rest))))
                   ((consp (car rest)) (walk (cdr rest) (cons (car (car rest)) required)))
                   (t (walk (cdr rest) (cons (car rest) required))))))
    (walk lambda-list nil)))

;;; The place's subforms, then the arguments, then the place is read (CLHS
;;; 5.1.3): `(incf x (setf x 1))` reads x after the delta has set it, and is
;;; 2 (#80). The arguments get temporaries so the reader can come last.
(defun %modify-place (place function arguments environment)
  (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
    (multiple-value-bind (argument-vars argument-vals argument-forms) (%temporaries arguments)
      `(let* (,@(%bindings vars vals)
              ,@(%bindings argument-vars argument-vals)
              (,(%one-store stores place) (,function ,reader ,@argument-forms)))
         ,writer))))

(define-modify-macro incf (&optional (delta 1)) +)
(define-modify-macro decf (&optional (delta 1)) -)

;;; `push` evaluates ITEM *before* the place's subforms — the one exception
;;; to left-to-right that CLHS 5.1.1.1 needs, since ITEM is written first.
(defmacro push (item place &environment environment)
  (let ((value (gensym "ITEM")))
    (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
      `(let* ((,value ,item)
              ,@(%bindings vars vals)
              (,(%one-store stores place) (cons ,value ,reader)))
         ,writer))))

;;; `pushnew` is `adjoin` (in `lists.lisp`) into a place: `eql` by default.
(defmacro pushnew (item place &rest keys &environment environment)
  (let ((value (gensym "ITEM")))
    (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
      `(let* ((,value ,item)
              ,@(%bindings vars vals)
              (,(%one-store stores place) (adjoin ,value ,reader ,@keys)))
         ,writer))))

(defmacro pop (place &environment environment)
  (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
    (let ((list (gensym "LIST")))
      `(let* (,@(%bindings vars vals)
              (,list ,reader)
              (,(%one-store stores place) (cdr ,list)))
         ,writer
         (car ,list)))))

;;; `(shiftf p1 ... pn new)`: each place takes the next one's old value, the
;;; last takes NEW, and the result is p1's old value. All subforms first, in
;;; order; then all reads; then all writes.
(defmacro shiftf (&rest places-and-value &environment environment)
  (let ((places (reverse (cdr (reverse places-and-value))))
        (new (car (reverse places-and-value)))
        (old (gensym "OLD")))
    (multiple-value-bind (bindings stores writers readers) (%expand-places places environment)
      `(let* (,@bindings
              (,old ,(car readers))
              ,@(%bindings stores (append (cdr readers) (list new))))
         ,@writers
         ,old))))

;;; `(rotatef p1 ... pn)`: each place takes the next one's value, the last
;;; takes the first's. Nil.
(defmacro rotatef (&rest places &environment environment)
  (if (null places)
      nil
      (multiple-value-bind (bindings stores writers readers) (%expand-places places environment)
        `(let* (,@bindings
                ,@(%bindings stores (append (cdr readers) (list (car readers)))))
           ,@writers
           nil))))

;;; `(psetf p1 v1 p2 v2 ...)`: like `setf`, but every value is computed
;;; before any place is written. Nil. Each value is bound right after its
;;; own place's subforms, which keeps the order of evaluation the source's.
;;; Each place's temporaries, then its value into its stores, nested so that
;;; a place with several stores, `(values a b)`, takes several values
;;; (#79); every value is computed before any place is written.
(defmacro psetf (&rest pairs &environment environment)
  (labels ((walk (rest writers)
             (cond ((null rest) `(progn ,@(reverse writers) nil))
                   ((null (cdr rest)) (error "PSETF wants place and value in pairs" (car rest)))
                   (t (multiple-value-bind (vars vals stores writer)
                          (get-setf-expansion (car rest) environment)
                        `(let* ,(%bindings vars vals)
                           (multiple-value-bind ,stores ,(car (cdr rest))
                             ,(walk (cdr (cdr rest)) (cons writer writers)))))))))
    (walk pairs nil)))

;;; Expand every place in PLACES: the bindings of all their temporaries, in
;;; order, then the store, writer and reader of each.
(defun %expand-places (places environment)
  (labels ((walk (rest bindings stores writers readers)
             (if (null rest)
                 (values bindings (reverse stores) (reverse writers) (reverse readers))
                 (multiple-value-bind (vars vals store-list writer reader)
                     (get-setf-expansion (car rest) environment)
                   (walk (cdr rest) (append bindings (%bindings vars vals))
                         (cons (%one-store store-list (car rest)) stores)
                         (cons writer writers) (cons reader readers))))))
    (walk places nil nil nil nil)))

;;; ------------------------------------------------------------------------
;;; The places themselves (decision 3)

(defsetf caar (x) (new) `(progn (rplaca (car ,x) ,new) ,new))
(defsetf cadr (x) (new) `(progn (rplaca (cdr ,x) ,new) ,new))
(defsetf cdar (x) (new) `(progn (rplacd (car ,x) ,new) ,new))
(defsetf cddr (x) (new) `(progn (rplacd (cdr ,x) ,new) ,new))
(defsetf caddr (x) (new) `(progn (rplaca (cddr ,x) ,new) ,new))
(defsetf second (x) (new) `(progn (rplaca (cdr ,x) ,new) ,new))
(defsetf third (x) (new) `(progn (rplaca (cddr ,x) ,new) ,new))
(defsetf nth %set-nth)
(defsetf elt %set-elt)
(defsetf symbol-value set)

;;; By `nthcdr`, which refuses a negative index where counting down to zero
;;; never ended (#113); and a list too short has no cell to store in.
(defun %set-nth (n list new)
  (let ((cell (nthcdr n list)))
    (if (consp cell)
        (progn (rplaca cell new) new)
        (error 'type-error "the list has no element at that index" n))))

(defun %set-elt (sequence index new)
  (cond ((listp sequence) (%set-nth index sequence new))
        ((and (integerp index) (>= index 0) (< index (length sequence)))
         (setf (aref sequence index) new))
        (t (error 'type-error "the index is not inside the sequence" index))))

;;; `(setf (values a b) form)` stores each value of FORM in its own place:
;;; one store per place, so this is the place with several stores. A place
;;; that itself has several, a nested `(values b c)`, receives one value in
;;; its first store, and the others are nil (CLHS 5.1.2.3, #79): they are
;;; bound to nil among the temporaries.
(define-setf-expander values (&rest places &environment environment)
  (labels ((walk (rest vars vals stores writers readers)
             (if (null rest)
                 (values vars vals (reverse stores)
                         (cons 'values (reverse writers))
                         (cons 'values (reverse readers)))
                 (multiple-value-bind (v1 v2 store-list writer reader)
                     (get-setf-expansion (car rest) environment)
                   (walk (cdr rest)
                         (append vars v1 (cdr store-list))
                         (append vals v2 (mapcar (lambda (store) store nil) (cdr store-list)))
                         (cons (car store-list) stores)
                         (cons writer writers) (cons reader readers))))))
    (walk places nil nil nil nil nil)))

;;; `(setf (the type place) v)` is a store into PLACE of a value of TYPE.
(define-setf-expander the (type place &environment environment)
  (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
    (values vars vals stores writer (list 'the type reader))))

;;; ------------------------------------------------------------------------
;;; getf, the place inside a place
;;;
;;; `(setf (getf plist :colour) 'red)` changes the value after `:colour` if
;;; the list has one. If it has none, the new property goes on the *front*,
;;; which makes a new list — so the variable (or whatever place) holding
;;; `plist` must be written too. A reader → writer table cannot say that:
;;; the expander asks for the expansion of the inner place and writes
;;; through it. This is the reason `define-setf-expander` exists.

(defun getf (plist indicator &optional default)
  (cond ((null plist) default)
        ((eq (car plist) indicator) (car (cdr plist)))
        (t (getf (cdr (cdr plist)) indicator default))))

;;; PLIST with INDICATOR's value set to VALUE: the same list changed in
;;; place, or a new one with the property in front.
(defun %putf (plist indicator value)
  (labels ((walk (rest)
             (cond ((null rest) (cons indicator (cons value plist)))
                   ((eq (car rest) indicator)
                    (rplaca (cdr rest) value)
                    plist)
                   (t (walk (cdr (cdr rest)))))))
    (walk plist)))

(define-setf-expander getf (place indicator &optional (default nil default-p)
                            &environment environment)
  (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
    (let ((key (gensym "INDICATOR"))
          (fallback (gensym "DEFAULT"))
          (new (gensym "NEW")))
      (values (append vars (list key) (if default-p (list fallback) nil))
              (append vals (list indicator) (if default-p (list default) nil))
              (list new)
              `(let ((,(%one-store stores place) (%putf ,reader ,key ,new)))
                 ,writer
                 ,new)
              `(getf ,reader ,key ,@(if default-p (list fallback) nil))))))

;;; `(remf place indicator)` removes the property and says whether there was
;;; one. Removing the first property makes the list shorter at the front, so
;;; the place is written, as for `getf`.
(defmacro remf (place indicator &environment environment)
  (multiple-value-bind (vars vals stores writer reader) (get-setf-expansion place environment)
    (let ((key (gensym "INDICATOR"))
          (removed (gensym "REMOVED")))
      `(let* (,@(%bindings vars vals) (,key ,indicator))
         (multiple-value-bind (,(%one-store stores place) ,removed) (%remf ,reader ,key)
           ,writer
           ,removed)))))

;;; PLIST without INDICATOR's property, and whether it had one. The list is
;;; changed in place, as SBCL's is, except when the first property goes.
(defun %remf (plist indicator)
  (cond ((null plist) (values nil nil))
        ((eq (car plist) indicator) (values (cdr (cdr plist)) t))
        (t (labels ((walk (before)
                      (let ((rest (cdr (cdr before))))
                        (cond ((null rest) (values plist nil))
                              ((eq (car rest) indicator)
                               (rplacd (cdr before) (cdr (cdr rest)))
                               (values plist t))
                              (t (walk rest))))))
             (walk plist)))))

;;; ------------------------------------------------------------------------
;;; apply as a place

;;; `(setf (apply #'name args...) new)` (CLHS 5.1.2.5): the place is the
;;; function's, with its last argument a list, as `apply` spreads it. For
;;; `aref`, `bit` and `sbit` the writer is `%set-aref`, which wants the new
;;; value last; for any other name it is the setf function, which wants it
;;; first, as `apply` can hand it over directly (#78).
(define-setf-expander apply (function &rest arguments)
  (if (not (and (consp function) (eq (car function) 'function) (symbolp (second function))))
      (error "setf of apply wants #'name as the function" function))
  (let ((name (second function)))
    (multiple-value-bind (vars vals args) (%temporaries arguments)
      (let ((store (gensym "NEW")))
        (values vars vals (list store)
                (if (or (eq name 'aref) (eq name 'bit) (eq name 'sbit))
                    `(apply #'%apply-set-aref ,store ,@args)
                    `(apply #'(setf ,name) ,store ,@args))
                `(apply #',name ,@args))))))

(defun %apply-set-aref (value array &rest subscripts)
  (apply #'%set-aref array (append subscripts (list value)))
  value)
