;;;; export.lisp — a system written as files (phase 7 step F, #329;
;;;; docs/design.md, *Systems and packages*, *Private data*)
;;;;
;;;; A program lives in the world as definitions, and an export writes it
;;;; out as the files another Lisp programmer expects: one for each package,
;;;; holding exactly the package's text (`package-text.lisp`), and
;;;; `system.lisp`, which loads them, a package before those that use it.
;;;;
;;;; An export is code, not data. `*cards*` is written as its `defvar`, not
;;;; with the cards in it, because a `defvar` in a file means "if there is
;;;; no value yet, this one". The exception is a variable the program marks,
;;;; `(save-with-value *levels*)`, whose value is part of the program: a
;;;; game's levels, made while it ran. Their values are written as forms
;;;; that make them again, in a file of their own, `values.lisp`, loaded
;;;; last, when every class and function they need is there, and apart from
;;;; the code, so that a level changed is not a change to a program's text.
;;;;
;;;; Writing a value is what `compile-file` does with a literal object
;;;; (CLHS 3.2.4), and it is done the same way: data the reader can read is
;;;; printed, and an instance is asked for its `make-load-form`. A value
;;;; that cannot be written stops the export before any file is, with the
;;;; path to it: a program that arrived without one of its levels would be
;;;; another program.
;;;;
;;;; Every instance is first asked what it is outside its world
;;;; (`object-for-export`, `stores.lisp`), which is where private data
;;;; stays private.

;;; ------------------------------------------------------------------------
;;; What went wrong, and where

;;; The way to the value being written, the innermost step first: the
;;; variable's name, then for each step `(:element n)`, `(:key key)`,
;;; `(:value key)` or `(:in object part)`.
(defvar %export-path nil)

(defun %refuse-export (object reason)
  (error 'export-error :object object :path (reverse %export-path) :reason reason))

;;; ------------------------------------------------------------------------
;;; Walking the values
;;;
;;; What a variable holds is a graph: two variables may hold one object,
;;; and a level may point back at its game. So the values are gone through
;;; twice. The first pass meets every object and notes how often, whether
;;; it is met inside itself, and what forms make it; the second writes
;;; them, giving a name to an object that is needed in two places.

(defstruct (%node (:constructor %make-node (object)) (:copier nil) (:predicate nil))
  ;; What is written: the object, or what `object-for-export` gave for it.
  object
  (count 1)
  ;; Met again while its own parts were being walked.
  (circular nil)
  (open t)
  ;; False while all of it is data the reader makes again from its printed
  ;; text; true once some part of it must be made by a form.
  (built nil)
  ;; The variable whose value it was first met in.
  (variable (car (last %export-path)))
  ;; The nodes this one is a part of, which are built if it is.
  (parents nil)
  ;; The two forms of `make-load-form`: one makes the object, one fills it.
  (creation nil)
  (initialization nil)
  ;; In the second pass, the variable holding the object once it is made,
  ;; and whether its creation form is being written.
  (name nil)
  (creating nil))

;;; Each object met, its node; and the node being walked.
(defvar %export-nodes nil)
(defvar %export-parent nil)
;;; Whether an object was met in the values of two variables, which must
;;; then be set by one form: what two forms share is two objects once they
;;; are read.
(defvar %export-variables-share nil)
;;; The packages the export makes. A symbol of another package of a
;;; person's could not be read where the export is loaded.
(defvar %export-packages nil)

;;; Does OBJECT have no identity worth keeping: is it written wherever it
;;; is met? An empty string is one, since nothing about it can change, and
;;; the `""` of a class's initform is in every instance.
(defun %export-atom-p (object)
  (or (numberp object) (characterp object)
      (and (symbolp object) (symbol-package object) t)
      (and (simple-string-p object) (eq (length object) 0))))

(defun %note-value (object)
  (cond ((and (symbolp object) (symbol-package object)) (%check-export-symbol object))
        ((%export-atom-p object) nil)
        (t (let ((node (gethash object %export-nodes)))
             (cond (node
                    (setf (%node-count node) (+ (%node-count node) 1))
                    (unless (eq (%node-variable node) (car (last %export-path)))
                      (setq %export-variables-share t))
                    (when (%node-open node) (setf (%node-circular node) t))
                    (%add-export-parent node))
                   (t
                    (setq node (%make-node object))
                    (setf (gethash object %export-nodes) node)
                    (%add-export-parent node)
                    (let ((%export-parent node)) (%note-parts node object))
                    (setf (%node-open node) nil)))))))

(defun %add-export-parent (node)
  (when %export-parent
    (push %export-parent (%node-parents node))
    (when (%node-built node) (%mark-built %export-parent))))

;;; NODE is made by a form, and so is everything it is a part of. A list
;;; of what is left to mark, not a recursion: the parts of a list are its
;;; conses, as many deep as it is long.
(defun %mark-built (node)
  (let ((left (list node)))
    (do () ((null left))
      (let ((next (pop left)))
        (unless (%node-built next)
          (setf (%node-built next) t)
          (dolist (parent (%node-parents next)) (push parent left)))))))

(defun %check-export-symbol (symbol)
  (let ((package (symbol-package symbol)))
    (unless (or (%system-package-p package)
                (member package %export-packages)
                (string= (package-name package) "COMMON-LISP-USER"))
      (%refuse-export symbol
                      (format nil "it is a symbol of the package ~A, which is not in the system, so it could not be read where the export is loaded"
                              (package-name package))))))

(defun %note-part (step object)
  (let ((%export-path (cons step %export-path)))
    (%note-value object)))

(defun %note-parts (node object)
  (cond ((consp object) (%note-list node object))
        ((symbolp object)
         ;; Uninterned: each time it was read it would be another symbol.
         (%made-by node `(make-symbol ,(symbol-name object))))
        ((functionp object) (%note-function node object))
        ((packagep object) (%made-by node `(find-package ,(package-name object))))
        ((typep object 'class) (%note-class node object))
        ((hash-table-p object) (%note-table node object))
        ((arrayp object) (%note-array node object))
        ((%export-instance-p object) (%note-instance node object))
        (t (%refuse-export object (%no-form-reason object)))))

(defun %export-instance-p (object)
  (or (typep object 'standard-object) (typep object 'structure-object) (typep object 'condition)))

(defun %no-form-reason (object)
  (format nil "no form makes ~(~A~) again" (%with-article (class-name (class-of object)))))

(defun %with-article (name)
  (let ((text (symbol-name name)))
    (format nil "~A ~A" (if (find (char text 0) "AEIOU") "an" "a") text)))

(defun %made-by (node creation &optional initialization)
  (setf (%node-creation node) creation
        (%node-initialization node) initialization)
  (%mark-built node))

;;; The conses of a list in a loop, each a node of its own, since another
;;; list may share its tail; the path counts elements from the first, as
;;; `elt` does.
(defun %note-list (node list)
  (let ((opened nil)
        (index 0)
        (rest list))
    (do () (nil)
      (let ((%export-parent node))
        (%note-part (list :element index) (car rest)))
      (setq rest (cdr rest) index (+ index 1))
      (when (or (not (consp rest)) (gethash rest %export-nodes))
        (let ((%export-parent node)) (%note-value rest))
        (return nil))
      (let ((next (%make-node rest)))
        (setf (gethash rest %export-nodes) next)
        (push node (%node-parents next))
        (when (%node-built next) (%mark-built node))
        (push next opened)
        (setq node next)))
    (dolist (each opened) (setf (%node-open each) nil))))

;;; A function is written by its name when it is what the name means; a
;;; closure, or a function since redefined, has no form. The machine's own
;;; functions, `car` among them, do not know their names, which are looked
;;; for.
(defun %note-function (node function)
  (let ((name (cond ((typep function 'generic-function) (generic-function-name function))
                    ((%function-name function))
                    (t (find-if (lambda (symbol)
                                  (and (fboundp symbol)
                                       (eq (ignore-errors (symbol-function symbol)) function)))
                                (%external-symbols (find-package "COMMON-LISP")))))))
    (if (and name (%function-name-p name) (not (eq name 'lambda))
             (fboundp name) (eq (ignore-errors (fdefinition name)) function))
        (progn (%note-value (if (consp name) (second name) name))
               (%made-by node `(function ,name)))
        (%refuse-export function "a function is written by its name, and this one is not what a name means: a closure, or one since redefined"))))

(defun %note-class (node class)
  (let ((name (class-name class)))
    (unless (and name (symbolp name) (eq (find-class name nil) class))
      (%refuse-export class "it is not the class its name means"))
    (%note-value name)
    (%made-by node `(find-class ',name))))

(defun %note-table (node table)
  (let ((entries nil))
    (maphash (lambda (key value)
               (%note-part (list :key key) key)
               (%note-part (list :value key) value)
               (push `(setf (gethash ',key ,table) ',value) entries))
             table)
    (%made-by node `(make-hash-table :test ',(hash-table-test table))
              (if entries `(progn ,@(nreverse entries)) nil))))

;;; An array the printer writes as the reader reads it: a simple string, a
;;; simple bit vector, or an array of any objects. Others print as one of
;;; those and would come back as it.
(defun %export-readable-array-p (array)
  (and (typep array 'simple-array)
       (or (stringp array) (bit-vector-p array) (eq (array-element-type array) t))))

;;; How many elements ARRAY has as a program sees it: what lies past a fill
;;; pointer was taken off the end, and is not exported (CLHS 3.2.4.2.2
;;; compares only the active elements).
(defun %active-size (array)
  (if (array-has-fill-pointer-p array) (fill-pointer array) (array-total-size array)))

(defun %note-array (node array)
  (when (eq (array-element-type array) t)
    (dotimes (i (%active-size array))
      (%note-part (list :element i) (row-major-aref array i))))
  (cond ((not (%export-readable-array-p array)) (%made-by node nil))
        ;; A string in a file is a literal, which cannot be changed (#26);
        ;; one the program made can be, and must be when it is loaded.
        ((and (stringp array) (%writable-string-p array))
         (%made-by node `(copy-seq ,(%constant-string array))))))

;;; Can STRING, which is not empty, be changed? The machine knows and has
;;; no primitive that says; writing a character over itself changes
;;; nothing, and is refused in a literal.
(defun %writable-string-p (string)
  (handler-case (progn (setf (char string 0) (char string 0)) t)
    (error () nil)))

(defun %note-instance (node object)
  (let ((replacement (%asked-for-export object)))
    (cond ((not (%export-instance-p replacement))
           ;; Written as something else altogether.
           (setf (%node-object node) replacement)
           (%note-value replacement)
           (%mark-built node))
          (t
           (setf (%node-object node) replacement)
           (multiple-value-bind (creation initialization) (%asked-for-load-form replacement)
             (%made-by node creation initialization)
             (let ((%export-path (cons (list :in replacement nil) %export-path)))
               (%check-form-symbols creation)
               (%check-form-symbols initialization))
             (flet ((note (part)
                      (unless (eq part replacement)
                        (%note-part (list :in replacement part) part))
                      part))
               (%map-form #'note creation)
               (%map-form #'note initialization)))))))

;;; What an export writes in place of OBJECT. A private object says no,
;;; and the refusal is told with the way to it.
(defun %asked-for-export (object)
  (handler-case (object-for-export object)
    (private-object-exported (condition)
      (error 'private-object-exported :object (export-error-object condition)
                                      :path (reverse %export-path)))
    (error (condition)
      (%refuse-export object (format nil "object-for-export failed: ~A" condition)))))

(defun %asked-for-load-form (object)
  (handler-case (make-load-form object)
    (error ()
      (let ((name (class-name (class-of object))))
        (%refuse-export object
                        (format nil "the class ~S does not say how to make one again. A method such as~%~%  (defmethod make-load-form ((object ~(~S~)) &optional environment)~%    (make-load-form-saving-slots object :environment environment))~%~%says it, slot by slot"
                                name name))))))

;;; The symbols FORM is written with, its operators and variables, can be
;;; read where the export is loaded. What it quotes is noted as a value.
(defun %check-form-symbols (form)
  (cond ((and form (symbolp form))
         (when (symbol-package form) (%check-export-symbol form)))
        ((and (consp form) (not (eq (car form) 'quote)))
         (do ((rest form (cdr rest))) ((not (consp rest)))
           (%check-form-symbols (car rest))))))

;;; FORM with each constant in it, quoted or an object standing for
;;; itself, replaced by what FUNCTION gives for it. A symbol by itself is a
;;; name in the form, not a constant.
(defun %map-form (function form)
  (cond ((consp form)
         (if (and (eq (car form) 'quote) (consp (cdr form)) (null (cddr form)))
             (funcall function (second form))
             (let ((new nil) (rest form))
               (do () ((not (consp rest)))
                 (push (%map-form function (car rest)) new)
                 (setq rest (cdr rest)))
               (nreconc new (and rest (%map-form function rest))))))
        ((symbolp form) form)
        (t (funcall function form))))

;;; ------------------------------------------------------------------------
;;; Writing the values

;;; What is to be done before the form being written, newest first: making
;;; and filling the objects that have a name. And those names.
(defvar %export-steps nil)
(defvar %export-names nil)
;;; How many forms the one being written is inside of. An object deeper than
;;; `%export-deepest` is given a name and made beforehand: a thousand
;;; objects, each in a slot of the one before, are then a thousand steps
;;; and not a form a thousand levels deep.
(defvar %export-depth 0)
(defvar %export-deepest 4)

;;; A form whose value is OBJECT, or its equal where the export is loaded.
(defun %value-form (object)
  (if (%export-atom-p object)
      (if (and (symbolp object) (not (keywordp object)) (not (member object '(nil t))))
          `(quote ,object)
          ;; An empty string anew each time, so that the printer sees no
          ;; sharing where there is none to keep.
          (if (stringp object) (copy-seq object) object))
      (let ((node (gethash object %export-nodes)))
        (cond ((null node) object)      ; in a form this file wrote itself
              ((%node-name node))
              ((not (%node-built node)) (if (consp object) `(quote ,object) object))
              ;; Found by its name, as often as it is needed.
              ((or (functionp object) (packagep object) (typep object 'class))
               (%creation-form node))
              ((%node-creating node)
               (%refuse-export object "it is needed to make itself: its creation form refers to it"))
              ((or (> (%node-count node) 1) (%node-circular node)
                   (>= %export-depth %export-deepest))
               (%named-form node))
              ((%filled-afterwards-p node) (%filled-form node))
              (t (%creation-form node))))))

;;; Is the object of NODE made in two steps, allocated and then filled? An
;;; instance whose `make-load-form` says so and a hash table are; and a list
;;; or an array that holds itself, by way of a monster that knows the list
;;; of monsters, say, must be there before what is in it can be made. So is
;;; an array `make-array` cannot be given its elements for in one list.
(defun %filled-afterwards-p (node)
  (or (%node-initialization node) (%emptied-first-p node)))

(defun %emptied-first-p (node)
  (let ((object (%node-object node)))
    (and (null (%node-creation node))
         (or (and (consp object) (%node-circular node))
             (and (arrayp object)
                  (or (%node-circular node)
                      (array-has-fill-pointer-p object)
                      (/= (array-rank object) 1)))))))

;;; An object needed in several places, or inside itself: made once, given
;;; a name, and filled, before the form being written; the name is its form.
(defun %named-form (node)
  (let ((creation (%creation-form node))
        (name (%fresh-export-symbol (%export-base-name (%node-object node)))))
    (push name %export-names)
    (push `(setq ,name ,creation) %export-steps)
    (setf (%node-name node) name)
    (dolist (step (%filling-forms node)) (push step %export-steps))
    name))

;;; An object needed in one place: made and filled there.
(defun %filled-form (node)
  (let ((creation (%creation-form node))
        (it (%export-it)))
    (setf (%node-name node) it)
    `(let ((,it ,creation)) ,@(%filling-forms node) ,it)))

(defun %creation-form (node)
  (setf (%node-creating node) t)
  (let ((object (%node-object node))
        (%export-depth (+ %export-depth 1)))
    (prog1 (cond ((%node-creation node) (%rewritten-form node (%node-creation node)))
                 ((consp object)
                  (if (%emptied-first-p node)
                      `(make-list ,(length (%list-run object)))
                      (%list-form object)))
                 ((arrayp object) (%array-form node object))
                 ;; What `object-for-export` gave is no instance.
                 (t (%value-form object)))
      (setf (%node-creating node) nil))))

;;; The forms that fill the object of NODE, which has a name by now.
(defun %filling-forms (node)
  (let ((object (%node-object node))
        (name (%node-name node))
        (%export-depth (+ %export-depth 1)))
    (cond ((%node-initialization node)
           (%form-steps (%rewritten-form node (%node-initialization node))))
          ((not (%emptied-first-p node)) nil)
          ((consp object)
           (multiple-value-bind (elements rest) (%list-run object)
             ;; The end last: with it the list may have no end.
             (cons `(replace ,name ,(%elements-form elements))
                   (and rest `((setf (cdr (last ,name)) ,(%value-form rest)))))))
          ((eql (%active-size object) 0) nil)
          (t (list `(replace ,(if (vectorp object)
                                  name
                                  ;; Its elements as a vector, row by row.
                                  `(make-array ,(array-total-size object)
                                               ,@(%element-type-option object)
                                               :displaced-to ,name))
                             ,(%array-elements-form object)))))))

;;; FORM as the forms it is made of: a `progn`'s, or itself.
(defun %form-steps (form)
  (cond ((null form) nil)
        ((and (consp form) (eq (car form) 'progn)) (cdr form))
        (t (list form))))

(defun %rewritten-form (node form)
  (%map-form (lambda (part)
               (cond ((and (eq part (%node-object node)) (%node-name node)))
                     (t (%value-form part))))
             form))

;;; The elements of LIST as far as its conses are its own, and the rest: nil,
;;; an atom that ends it, or a cons that something else holds too.
(defun %list-run (list)
  (let ((elements (list (car list)))
        (rest (cdr list)))
    (do () ((not (and (consp rest)
                      (let ((node (gethash rest %export-nodes)))
                        (and (eql (%node-count node) 1) (not (%node-circular node)))))))
      (push (car rest) elements)
      (setq rest (cdr rest)))
    (values (nreverse elements) rest)))

;;; `(list a b c)`, or `(append (list a b) tail)` for a list that ends in
;;; what is not a list, or in one needed elsewhere too.
(defun %list-form (list)
  (multiple-value-bind (elements rest) (%list-run list)
    (let ((forms (mapcar #'%value-form elements)))
      (cond ((null rest) (%call-with-any-number 'list forms))
            ((null (cdr forms)) `(cons ,(car forms) ,(%value-form rest)))
            (t `(append ,(%call-with-any-number 'list forms) ,(%value-form rest)))))))

;;; A form for a list of ELEMENTS, quoted when all of it is data. What is
;;; quoted is what the forms stand for and never ELEMENTS themselves:
;;; `object-for-export` may have put a keyword in the place of an object
;;; that must not leave the world.
(defun %elements-form (elements)
  (let ((forms (mapcar #'%value-form elements)))
    (if (every #'%data-form-p forms)
        `(quote ,(mapcar (lambda (form) (if (consp form) (second form) form)) forms))
        (%call-with-any-number 'list forms))))

;;; Does FORM stand for data as it is? A symbol other than these is the name
;;; of an object made beforehand.
(defun %data-form-p (form)
  (cond ((symbolp form) (or (null form) (eq form t) (keywordp form)))
        ((consp form) (eq (car form) 'quote))
        (t t)))

;;; A call of OPERATOR with as many arguments as there are: one call takes
;;; no more than `call-arguments-limit`, so a longer list is appended from
;;; pieces, and the pieces from pieces.
(defun %call-with-any-number (operator forms)
  (if (<= (length forms) 100)
      (cons operator forms)
      (let ((pieces nil))
        (do ((rest forms (nthcdr 100 rest))) ((null rest))
          (push (cons operator (subseq rest 0 (min 100 (length rest)))) pieces))
        (%call-with-any-number 'append (nreverse pieces)))))

(defun %array-form (node array)
  (let ((size (if (eql (array-rank array) 1)
                  (array-total-size array)
                  `(quote ,(array-dimensions array))))
        (options `(,@(%element-type-option array)
                   ,@(if (adjustable-array-p array) '(:adjustable t) nil)
                   ,@(if (array-has-fill-pointer-p array)
                         `(:fill-pointer ,(fill-pointer array))
                         nil))))
    (cond ((%emptied-first-p node) `(make-array ,size ,@options))
          (options `(make-array ,size ,@options
                                :initial-contents ,(%array-elements-form array)))
          (t `(coerce ,(%array-elements-form array) 'vector)))))

(defun %element-type-option (array)
  (let ((type (array-element-type array)))
    (if (eq type t) nil `(:element-type ',type))))

;;; A form for a sequence of ARRAY's elements, row by row.
(defun %array-elements-form (array)
  (if (stringp array)
      (%constant-string (subseq array 0))
      (let ((elements nil))
        (dotimes (i (%active-size array))
          (push (row-major-aref array i) elements))
        (%elements-form (nreverse elements)))))

;;; What an object needed twice is called in the file, before its number:
;;; `level`, from its class.
(defun %export-base-name (object)
  (cond ((consp object) "LIST")
        ((hash-table-p object) "TABLE")
        ((stringp object) "STRING")
        ((arrayp object) "ARRAY")
        (t (symbol-name (class-name (class-of object))))))

;;; A symbol of the current package for the file to use as a variable, one
;;; the package does not have, so that it is no special variable, constant
;;; or symbol macro there. Interned so that it prints without `#:`, and
;;; taken out again when the file is written (`%values-text`).
(defvar %export-symbols nil)
;;; Base name → the last number given to it.
(defvar %export-counters nil)

(defun %fresh-export-symbol (base)
  (do ((number (+ (gethash base %export-counters 0) 1) (+ number 1))) (nil)
    (let ((name (format nil "~A-~D" base number)))
      (when (null (nth-value 1 (find-symbol name)))
        (setf (gethash base %export-counters) number)
        (return (%export-variable name))))))

(defun %export-variable (name)
  (let ((symbol (intern name)))
    (push symbol %export-symbols)
    symbol))

;;; `it`, the variable of a form that makes and fills one object: the same
;;; one in each, since no form needs another's.
(defvar %export-it nil)

(defun %export-it ()
  (or %export-it
      (setq %export-it (if (nth-value 1 (find-symbol "IT"))
                           (%fresh-export-symbol "IT")
                           (%export-variable "IT")))))

;;; The text of `values.lisp`, which gives VARIABLES, each saved with its
;;; value, the values they have now; nil if none of them has one. One form
;;; for each variable, unless an object is needed in two places: then all
;;; are inside one `let` that names it, since a variable of one form is not
;;; seen in the next, or one `progn` when what they share is data, whose
;;; `#1=` label is not either. PACKAGE is the one it is read in.
(defun %values-text (variables package packages)
  (let ((variables (remove-if-not #'boundp variables)))
    (if (null variables)
        nil
        (let ((%export-nodes (make-hash-table :test 'eq))
              (%export-counters (make-hash-table :test 'equal))
              (%export-packages packages)
              (%export-parent nil)
              (%export-symbols nil)
              (%export-it nil)
              (%export-depth 0)
              (%export-steps nil)
              (%export-names nil)
              (%export-variables-share nil)
              (*package* package))
          (unwind-protect
               (progn
                 (dolist (variable variables)
                   (let ((%export-path (list variable)))
                     (%note-value (symbol-value variable))))
                 (dolist (variable variables)
                   (let* ((%export-path (list variable))
                          (form (%value-form (symbol-value variable))))
                     (push `(setf ,variable ,form) %export-steps)))
                 (let ((steps (reverse %export-steps)))
                   (concatenate
                    'string
                    (%join-stretches
                     (cons (%in-package-text package)
                           (mapcar #'%export-form-text
                                   (cond (%export-names
                                          (%inside-lets (reverse %export-names) steps))
                                         (%export-variables-share (list `(progn ,@steps)))
                                         (t steps)))))
                    (string #\Newline))))
            (dolist (symbol %export-symbols) (unintern symbol)))))))

;;; STEPS where NAMES are variables, as a list of forms. One `let` binds at
;;; most 256 names, so there is one inside another for more.
(defun %inside-lets (names steps)
  (if (null names)
      steps
      (let ((count (min 200 (length names))))
        (list `(let ,(subseq names 0 count)
                 ,@(%inside-lets (nthcdr count names) steps))))))

;;; BODY with the standard syntax for what is printed, in lower case and in
;;; the current package, not `COMMON-LISP-USER`.
(defmacro %with-export-syntax (&body body)
  (let ((package (gensym "PACKAGE")))
    `(let ((,package *package*))
       (with-standard-io-syntax
         (let ((*package* ,package) (*print-case* :downcase))
           ,@body)))))

;;; ------------------------------------------------------------------------
;;; Laying a form out
;;;
;;; Quokka has no pretty printer yet, and a value on one line is a line
;;; that `git diff` shows whole when one number in it changes. So the
;;; printer's one line is broken here, as text, which is where shared data
;;; already has its `#1=` labels and an array is already written as one.
;;; The text is cut into **pieces**, once: an atom is a string; a list or
;;; an array is `(prefix width . pieces)`, the prefix what stands before
;;; its parenthesis (`'`, `#`, `#2A`, `#1=`) and the width its length on
;;; one line. A piece that fits on its line is written on it.

(defvar %export-line-length 90)

(defun %export-form-text (form)
  (let ((text (%with-export-syntax
                (let ((*print-circle* (%labels-needed-p form))) (prin1-to-string form))))
        (out (make-string-output-stream)))
    (%write-piece (%piece-at text 0) 0 nil out)
    (get-output-stream-string out)))

;;; Is some data in FORM met twice, or inside itself? The printer's own
;;; first pass knows (`%find-shared`).
(defun %labels-needed-p (form)
  (let ((needed nil))
    (maphash (lambda (object mark)
               (when (and (eq mark :many) (not (%export-atom-p object)))
                 (setq needed t)))
             (%find-shared form))
    needed))

;;; The piece that begins at AT in TEXT, and where it ends.
;;; Characters are compared with `eq` here, once or more for each one in
;;; the text: `char=` is a call.
(defun %piece-at (text at)
  (let ((open (%piece-parenthesis text at)))
    (if (null open)
        (let ((end (%piece-atom-end text at))) (values (subseq text at end) end))
        (let ((pieces nil) (width (- (+ open 2) at)) (here (+ open 1)))
          (do () ((eq (char text here) #\)))
            (if (eq (char text here) #\Space)
                (setq here (+ here 1) width (+ width 1))
                (multiple-value-bind (piece end) (%piece-at text here)
                  (push piece pieces)
                  (setq here end width (+ width (%piece-width piece))))))
          (values (%shortened-piece (subseq text at open) width (nreverse pieces))
                  (+ here 1))))))

(defun %piece-width (piece)
  (if (stringp piece) (length piece) (second piece)))

;;; `(quote x)` as `'x`; any other as it is.
(defun %shortened-piece (prefix width pieces)
  (if (and (equal (car pieces) "quote") (consp (cdr pieces)) (null (cddr pieces)))
      (let ((quoted (second pieces)))
        (if (stringp quoted)
            (concatenate 'string prefix "'" quoted)
            (let ((prefix (concatenate 'string prefix "'" (first quoted))))
              (list* prefix (+ (- (second quoted) (length (first quoted))) (length prefix))
                     (cddr quoted)))))
      (list* prefix width pieces)))

;;; Where the parenthesis of the list or array that begins at AT is; nil
;;; for an atom.
(defun %piece-parenthesis (text at)
  (let ((end (length text)) (here at))
    (do () (nil)
      (let ((c (if (< here end) (char text here) #\Space)))
        (cond ((eq c #\( ) (return here))
              ((eq c #\') (setq here (+ here 1)))
              ((eq c #\#)
               (setq here (+ here 1))
               (do () ((not (and (< here end) (digit-char-p (char text here)))))
                 (setq here (+ here 1)))
               (when (and (< here end) (member (char text here) '(#\= #\A #\a))) (setq here (+ here 1))))
              (t (return nil)))))))

;;; Where the atom that begins at AT ends: at a space or a parenthesis
;;; that is not in a string, in bars or after a backslash.
(defun %piece-atom-end (text at)
  (let ((end (length text)) (here at) (within nil))
    (do () ((>= here end) end)
      (let ((c (char text here)))
        (cond ((eq c #\\) (setq here (+ here 1)))
              (within (when (eq c within) (setq within nil)))
              ((or (eq c #\") (eq c #\|)) (setq within c))
              ((or (eq c #\Space) (eq c #\( ) (eq c #\) )) (return here)))
        (setq here (+ here 1))))))

;;; Write PIECE to OUT, which is at COLUMN; DATA when it is inside
;;; something quoted, where a list's first element is no operator.
(defun %write-piece (piece column data out)
  (cond ((stringp piece) (write-string piece out))
        ((<= (+ column (second piece)) %export-line-length) (%write-flat-piece piece out))
        (t (let* ((prefix (first piece))
                  (data (or data (plusp (length prefix)) (not (stringp (third piece))))))
             (write-string prefix out)
             (write-char #\( out)
             (if data
                 (%write-data-pieces (cddr piece) (+ column (length prefix) 1) out)
                 (%write-call-pieces (cddr piece) column out))
             (write-char #\) out)))))

(defun %write-flat-piece (piece out)
  (if (stringp piece)
      (write-string piece out)
      (progn (write-string (first piece) out)
             (write-char #\( out)
             (do ((rest (cddr piece) (cdr rest))) ((null rest))
               (%write-flat-piece (car rest) out)
               (when (cdr rest) (write-char #\Space out)))
             (write-char #\) out))))

;;; A call: the operator, and each argument on a line of its own, but for
;;; the first of these operators, which stays beside it.
(defun %write-call-pieces (pieces column out)
  (let ((rest (cdr pieces)) (operator (car pieces)))
    (write-string operator out)
    (when (and rest (member operator '("setf" "setq" "let") :test #'string=))
      (write-char #\Space out)
      (%write-piece (car rest) (+ column (length operator) 2) (string= operator "let") out)
      (setq rest (cdr rest)))
    (dolist (piece rest)
      (%export-newline (+ column 2) out)
      (%write-piece piece (+ column 2) nil out))))

;;; Data: the elements side by side while they fit, and one too long for a
;;; line on lines of its own.
(defun %write-data-pieces (pieces column out)
  (let ((at column) (first t))
    (dolist (piece pieces)
      (let ((width (%piece-width piece)))
        (cond (first (setq first nil))
              ((<= (+ at 1 width) %export-line-length)
               (write-char #\Space out)
               (setq at (+ at 1)))
              (t (%export-newline column out)
                 (setq at column)))
        (%write-piece piece at t out)
        ;; After one that took several lines, the next begins a new one.
        (setq at (if (> (+ at width) %export-line-length) %export-line-length (+ at width)))))))

(defun %export-newline (column out)
  (write-char #\Newline out)
  (dotimes (i column) (write-char #\Space out)))

;;; ------------------------------------------------------------------------
;;; The files

;;; PACKAGES in the order they are loaded: each after those of them it
;;; needs, and otherwise as the system names them. Two that need each other
;;; are in the order they are come to; no order would do for both.
(defun %packages-in-load-order (packages)
  (let ((ordered nil))
    (labels ((place (package trail)
               (unless (or (member package ordered) (member package trail))
                 (dolist (needed (%packages-needed package packages))
                   (place needed (cons package trail)))
                 (push package ordered))))
      (dolist (package packages) (place package nil)))
    (nreverse ordered)))

;;; Those of PACKAGES that must be loaded before PACKAGE: the ones it uses
;;; or imports from, and the ones that define something its own definitions
;;; need as they are loaded.
(defun %packages-needed (package packages)
  (let ((needed nil)
        (seen (make-hash-table :test 'eq)))
    (flet ((need (other)
             (when (and other (not (eq other package)) (member other packages))
               (pushnew other needed))))
      (dolist (used (package-use-list package)) (need used))
      (dolist (symbol (%present-symbols package)) (need (symbol-package symbol)))
      (dolist (definition (%package-text-definitions package t))
        (%map-symbols (lambda (symbol)
                        (unless (eq (symbol-package symbol) package)
                          (when (and (member (symbol-package symbol) packages)
                                     (%needed-to-load-p symbol definition))
                            (need (symbol-package symbol)))))
                      (definition-form definition) seen)))
    (nreverse needed)))

;;; Must what SYMBOL names be there when DEFINITION is loaded? A macro, a
;;; class or a variable must. A function called in the body of another
;;; need not be, until it is called, but one that gives a variable its
;;; value must, and so must the generic function a method is for. The
;;; functions a `defstruct` or `defclass` makes have no definition of their
;;; own.
(defun %needed-to-load-p (symbol definition)
  (let ((kinds (mapcar #'definition-kind (definitions-named symbol))))
    (cond ((and (null kinds) (not (fboundp symbol))) nil)
          ((set-difference kinds '(:function :generic-function :command)) t)
          (t (case (definition-kind definition)
               ((:function :command :presentation-method) nil)
               (:method (let ((name (car (definition-name definition))))
                          (eq symbol (if (consp name) (second name) name))))
               (t t))))))

;;; Call FUNCTION on the symbols in FORM. SEEN is a table of the conses
;;; looked at, since a form may hold a constant that has no end.
(defun %map-symbols (function form seen)
  (let ((left (list form)))
    (do () ((null left))
      (let ((next (pop left)))
        (cond ((and next (symbolp next)) (funcall function next))
              ((and (consp next) (not (gethash next seen)))
               (setf (gethash next seen) t)
               (push (cdr next) left)
               (push (car next) left)))))))

;;; The files SYSTEM is written as, a list of (name text), the loader
;;; first; nothing is written here, so an error leaves nothing half done.
(defun %system-files (system)
  (let* ((packages (%packages-in-load-order (system-packages system)))
         (names (list "values.lisp" "system.lisp"))
         (files nil))
    (unless packages
      (error "The system ~A has no packages to export." (system-name system)))
    (dolist (package packages)
      (let ((name (%export-file-name package names)))
        (push name names)
        (push (list name (%package-file-text package)) files)))
    ;; Read in the package loaded last, which is the program's main one,
    ;; since it uses the others: most names need no prefix there.
    (let ((values (%values-text (%saved-variables packages) (car (last packages)) packages)))
      (when values (push (list "values.lisp" values) files)))
    (setq files (nreverse files))
    (cons (list "system.lisp" (%loader-text system packages (mapcar #'car files)))
          files)))

;;; The variables of PACKAGES marked to be saved with their values.
(defun %saved-variables (packages)
  (let ((found nil))
    (dolist (package packages (nreverse found))
      (dolist (definition (%package-text-definitions package t))
        (when (eq (definition-kind definition) :saved-value)
          (push (definition-name definition) found))))))

;;; `hop.sound.lisp` for the package HOP.SOUND: what a file name may not
;;; hold in some system becomes `_`, and a name taken gets a number.
(defun %export-file-name (package taken)
  (let* ((base (%safe-file-name (package-name package)))
         (name (concatenate 'string base ".lisp"))
         (number 1))
    (do () ((not (member name taken :test #'string=)) name)
      (setq number (+ number 1)
            name (format nil "~A-~D.lisp" base number)))))

;;; NAME as part of a file's name: any other character than these is `_`,
;;; and it begins with no dot, so that a system named `../x` is no way out
;;; of the folder its archive is unpacked in.
(defun %safe-file-name (name)
  (let ((safe (string-left-trim "." (map 'string (lambda (c)
                                                   (if (or (alphanumericp c) (find c "-._+*")) c #\_))
                                         (string-downcase name)))))
    (if (string= safe "") "_" safe)))

;;; PACKAGE's text, with every definition of it: one that has no text of
;;; its own, made by a macro or inside another form, is written from its
;;; form. A package made without a `defpackage` gets one.
(defun %package-file-text (package &optional (definitions (%package-text-definitions package t)))
  (let* ((text (progn (dolist (definition definitions)
                        (unless (%own-text-in-package definition package)
                          (let ((%export-path (list (definition-name definition))))
                            (%check-form-data (definition-form definition)))))
                      (%make-package-text package definitions))))
    (if (and definitions (eq (definition-kind (car definitions)) :package))
        text
        (concatenate 'string (%made-package-text package) (string #\Newline) (string #\Newline)
                     text))))

;;; Is FORM, of a definition written from its form, one that can be written?
;;; What a macro, `eval` or a `#.` made may hold any object as a constant, a
;;; private one among them, and printing it would write what it shows of
;;; itself.
(defun %check-form-data (form)
  (let ((left (list form))
        (seen (make-hash-table :test 'eq)))
    (do () ((null left))
      (let ((next (pop left)))
        (cond ((or (symbolp next) (numberp next) (characterp next)
                   (stringp next) (bit-vector-p next)))
              ((gethash next seen))
              ((consp next)
               (setf (gethash next seen) t)
               (push (cdr next) left)
               (push (car next) left))
              ((and (arrayp next) (eq (array-element-type next) t))
               (setf (gethash next seen) t)
               (dotimes (i (array-total-size next)) (push (row-major-aref next i) left)))
              (t (when (%export-instance-p next) (%asked-for-export next))
                 (%refuse-export next "it is an object inside a definition's form, and a form is written as text")))))))

(defun %made-package-text (package)
  (let ((exported (mapcar #'symbol-name (%external-symbols package))))
    (%with-export-syntax
      (format nil "(defpackage ~S~%  (:use~{ ~S~})~@[~%  (:export~{ ~S~})~])"
              (make-symbol (package-name package))
              (mapcar (lambda (used) (make-symbol (package-name used))) (package-use-list package))
              (mapcar #'make-symbol (sort exported #'string<))))))

;;; `system.lisp`: a comment that says what it is, the packages with what
;;; they export, the files loaded from beside it wherever that is, and the
;;; system's own definition when it is in no package's text.
;;;
;;; The packages are made before any file is read, since a file may name a
;;; symbol of a package whose own file comes later, and one written
;;; `hop.sound:beep` is read only if it is exported by then, or `snd:beep`
;;; if the package has its nicknames too. They are given
;;; what they export now, whether a `defpackage` or a later `export` did it.
(defun %loader-text (system packages names)
  (let ((definition (find-definition (system-name system) :system)))
    (format nil ";;;; The system ~A, exported from Quokka.~%~@[;;;; ~A~%~];;;;~%;;;; Loading this file loads the others, which lie beside it.~%~%;; Every package first, with its nicknames and exported names, so that each file~%;; can name what another defines.~%(dolist (names '(~{~S~^~%                 ~}))~%  (let ((package (or (find-package (first names))~%                     (make-package (first names) :nicknames (second names) :use '()))))~%    (export (mapcar (lambda (name) (intern name package)) (cddr names)) package)))~%~%(let* ((slash (position #\\/ *load-pathname* :from-end t))~%       (folder (if slash (subseq *load-pathname* 0 (+ slash 1)) \"\")))~%  (dolist (file '(~{~S~^~%                  ~}))~%    (load (concatenate 'string folder file))))~%~@[~%~A~%~]"
            (system-name system)
            (let ((documentation (%system-documentation system)))
              (and documentation (substitute #\Space #\Newline documentation)))
            (mapcar #'%package-exports packages)
            names
            (and (not (and definition (member (%definition-home definition) packages)))
                 (%with-export-syntax
                   (let ((*package* (find-package "KEYWORD")))
                     (prin1-to-string (%system-definition-form system))))))))

;;; PACKAGE's name, its nicknames, and the names of the symbols of its own
;;; it exports. One it exports for another package comes with that package.
(defun %package-exports (package)
  (list* (package-name package)
         (package-nicknames package)
         (sort (mapcar #'symbol-name
                       (remove-if-not (lambda (symbol) (eq (symbol-package symbol) package))
                                      (%external-symbols package)))
               #'string<)))

(defun %system-definition-form (system)
  `(define-system ,(system-name system)
     (:packages ,@(%system-package-names system))
     ,@(and (system-main-view system) `((:main-view ,(system-main-view system))))
     ,@(and (system-layout system) `((:layout ,(system-layout system))))
     ,@(and (%system-application-id system)
            `((:application-id ,(%system-application-id system))))
     ,@(and (%system-documentation system) `((:documentation ,(%system-documentation system))))))

;;; Write SYSTEM as files on the image host, in a folder of its name, and
;;; in the browser give them to the person as one archive, since a page
;;; saves files one at a time and asks about each. Answers the files'
;;; names. Run by a reload's replay, it writes the files again and saves
;;; nothing on the person's disk, which has them.
(define-command (export-system :applies-to system :label "Export System"
                               :when (%exportable-p s))
    (s)
  "Write this system as files: one for each package, and one that loads them."
  (let ((files (%export-files s)))
    (dolist (file files) (%put-image-file (first file) (second file)))
    (%send-to-page (list* :download-files (%export-name s ".zip") files))
    (mapcar #'first files)))

;;; What SYSTEM's export is saved as, `hop.zip`.
(defun %export-name (system type)
  (concatenate 'string (%safe-file-name (system-name (find-system system))) type))

;;; SYSTEM's files, each `(name text)` with its folder, `hop/system.lisp`
;;; first.
(defun %export-files (system)
  (let ((folder (%export-name system "/")))
    (mapcar (lambda (file) (list (concatenate 'string folder (first file)) (second file)))
            (%system-files (find-system system)))))

;;; Send the page MESSAGE, which has it save something on the person's disk:
;;; not when there is no page, and not from a form a reload replays, whose
;;; file the person has. Whether it was sent.
(defun %send-to-page (message)
  (when (and *surface* (not (and (consp %host-answers) (eq (car %host-answers) :replay))))
    (%in-command-loop (lambda () (%queue-message (lambda () message))))
    t))

(defun %exportable-p (system)
  (or (system-packages system)
      (progn (setq %unmet-reason "the system has no packages yet.") nil)))

;;; ------------------------------------------------------------------------
;;; A web page
;;;
;;; The page is made outside this world, and nothing of this world is in it
;;; but the files above. The browser starts a second machine on a new world,
;;; has it load the files (`%install-application`, `systems.lisp`), and saves
;;; that world into one HTML file with the machine and the page's scripts
;;; (`export-page.js`). Copying this world and taking out what the program
;;; does not need, which LispWorks' Delivery does, would keep whatever a
;;; person did not think of, and lose what is found only by its name.
;;;
;;; A locked page's world has no environment; an open one's has, so that
;;; whoever gets it can read the program and change it. Two commands and not
;;; one with an option: the command line knows a command by how the line
;;; begins.

(define-command (export-as-web-page :applies-to system :label "Export As Web Page"
                                    :when (%page-exportable-p s))
    (s)
  "Make one HTML file that runs this system, without the environment."
  (%export-page s nil))

(define-command (export-as-open-web-page :applies-to system :label "Export As Open Web Page"
                                         :when (%page-exportable-p s))
    (s)
  "Make one HTML file that runs this system inside the environment, for someone to read and change."
  (%export-page s t))

(defun %page-exportable-p (system)
  (and (%exportable-p system) (%startable-p system)))

;;; Answers the file's name. The page takes some seconds, and then says how
;;; it went (`%page-exported-event`), so what is wrong with the program when
;;; it is loaded alone, a function it borrowed from a scratch package, is
;;; told on the command line too.
(defun %export-page (system open)
  (let* ((system (find-system system))
         (file (%export-name system ".html")))
    (unless (system-main-view system)
      (error "The system ~A has no main view for a page to show: give its define-system a (:main-view viewer-class)."
             (system-name system)))
    (when (%send-to-page (list* :export-page file (system-name system) (if open t nil)
                                (%export-files system)))
      (%in-command-loop (lambda () (%say-of-export (format nil "Making ~A." file)))))
    file))

(defun %say-of-export (text)
  (when *command-line* (%command-line-say *command-line* text)))

(defmethod %host-event ((event %page-exported-event))
  (let ((file (or (%event-page-file event) "The page"))
        (problem (%event-page-problem event)))
    (%say-of-export (if problem
                        (format nil "~A could not be made: ~A" file problem)
                        (format nil "~A is saved." file)))))
