;;;; The browser (#325, phase 7 step B; docs/design.md, *The world is a
;;;; database of definitions*).
;;;;
;;;; The way to find a definition without knowing its name: the world's
;;;; packages in one column, and the definitions of the one selected in the
;;;; next, under a heading for each kind. Selecting a definition shows it in
;;;; the inspector, where *Edit* opens it in the definition editor
;;;; (`definition-editor.lisp`); *Add Definition* opens an empty editor in
;;;; the selected package. It is Smalltalk's system browser, whose columns
;;;; go from categories to classes to protocols to methods; a Lisp package
;;;; holds functions, macros, classes and variables side by side, so the
;;;; kinds are headings in one column, and systems, which step D builds,
;;;; will be a column in front.

;;; ------------------------------------------------------------------------
;;; Where a definition belongs

;;; Whether PACKAGE is one of the system's own: `COMMON-LISP`, `KEYWORD`,
;;; and Quokka's, named `QUOKKA` or `QUOKKA-` something.
(defun %system-package-p (package)
  (let ((name (package-name package)))
    (or (string= name "COMMON-LISP")
        (string= name "KEYWORD")
        (string= name "QUOKKA")
        (and (> (length name) 7) (string= name "QUOKKA-" :end1 7)))))

;;; The package a definition is listed in: the home package of the symbol
;;; it names, a method's generic function's, `(setf f)`'s F; a package's
;;; own definition is in the package it defines. Not the package its text
;;; was read in, since the system's whole library is read in `QUOKKA`,
;;; which would list `car` there and not in `COMMON-LISP`. A person's
;;; method on one of the system's generic functions, `print-object` or
;;; `viewer-input`, is the exception (#334): it belongs with the program
;;; it was written for, in the package its text was read in, and would
;;; otherwise be missing from that package's text. Nil for a package's
;;; definition whose package is gone.
(defun %definition-home (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      (:package (find-package name))
      (:method (let ((home (%name-home (car name))))
                 (if (and home (plusp (definition-number definition)) (%system-package-p home))
                     (or (definition-package definition) home)
                     home)))
      (t (or (%name-home name) (definition-package definition))))))

(defun %name-home (name)
  (cond ((symbolp name) (symbol-package name))
        ((and (consp name) (consp (cdr name)) (symbolp (cadr name)))
         (symbol-package (cadr name)))
        (t nil)))

;;; Every definition the world has, a person's in place of the system's
;;; under the same kind and name, as `find-definition` finds them.
(defun %every-definition (function)
  (maphash (lambda (key definition)
             (declare (ignore key))
             (funcall function definition))
           %definitions)
  (maphash (lambda (key definition)
             (unless (gethash key %definitions) (funcall function definition)))
           %system-definitions))

;;; What the browser shows depends on the world in three ways: which
;;; definitions there are, which packages and by what names, and which
;;; generation of the system's definitions it is. `%definition-count` grows
;;; with every definition a person makes; the packages are named in a
;;; list, since a rename changes no count; and the warm rebuild records the
;;; system's definitions afresh, under the same count, and puts a fresh
;;; cons in `%browser-generation`, compared by `eq`. A counter would differ
;;; between two rebuilds, which nothing a rebuild runs may (#258).
(defvar %browser-generation (list :browser))

(defun %browser-world ()
  (list* %browser-generation %definition-count (mapcar #'package-name (list-all-packages))))

(defun %same-browser-world-p (a b)
  (and (eq (car a) (car b)) (equal (cdr a) (cdr b))))

;;; What the browser has worked out, kept while the world is the same:
;;; `(world . entries)`, each entry `(key . value)`. Choosing `COMMON-LISP`
;;; walks the world's three thousand definitions and sorts nine hundred of
;;; them, and a person goes back and forth between packages.
(defvar %browser-cache nil)

;;; The value kept under KEY, or what COMPUTE answers, kept. The world is
;;; read before COMPUTE runs (#254): a definition made while it runs then
;;; leaves the value kept under the old world, and the next call works it
;;; out again.
(defun %browser-cached (key compute)
  (let* ((world (%browser-world))
         (cache (let ((kept %browser-cache))
                  (if (and kept (%same-browser-world-p (car kept) world))
                      kept
                      (list world))))
         (entry (assoc key (cdr cache) :test #'eq)))
    (if entry
        (cdr entry)
        (let ((value (funcall compute)))
          (setq %browser-cache (append cache (list (cons key value))))
          value))))

;;; The packages the browser lists: the person's, every package not the
;;; system's, by name, empty ones too, since a new package starts empty;
;;; then the system's packages that have definitions, by name. Two values.
(defun %browser-packages ()
  (let ((both (%browser-cached :packages
                               (lambda ()
                                 (multiple-value-bind (own system) (%find-browser-packages)
                                   (cons own system))))))
    (values (car both) (cdr both))))

(defun %find-browser-packages ()
  (let ((counted nil))
    (%every-definition (lambda (definition)
                         (let ((home (%definition-home definition)))
                           (when (and home (not (member home counted)))
                             (push home counted)))))
    (let ((own nil) (system nil))
      (dolist (package (list-all-packages))
        (cond ((not (%system-package-p package)) (push package own))
              ((member package counted) (push package system))))
      (values (sort own #'string< :key #'package-name)
              (sort system #'string< :key #'package-name)))))

;;; The order kinds are listed in, and each heading: what a package is
;;; made of first, as a file of it would begin.
(defvar %browser-kinds
  '((:package . "package") (:constant . "constants") (:variable . "variables")
    (:type . "types") (:structure . "structures") (:class . "classes")
    (:condition . "conditions") (:macro . "macros") (:symbol-macro . "symbol macros")
    (:compiler-macro . "compiler macros") (:setf-expander . "setf expanders")
    (:method-combination . "method combinations")
    (:generic-function . "generic functions") (:method . "methods")
    (:function . "functions")))

;;; PACKAGE's definitions, as a list of (heading definition...), in the
;;; order of `%browser-kinds`, each kind in the package's order. The
;;; system's own are all numbered 0, and were made in the order of their
;;; files in the library and of their places in a file; a person's come
;;; after, in their package's order (`%definition-order`, #334), which is
;;; the order they were first made in unless a package's text moved them. Each definition's place in that order is worked out
;;; once, as an integer, and the sort compares integers: comparing file
;;; names at every step of the sort made the system's package of four
;;; thousand definitions take over a second.
(defun %package-definitions (package)
  (%browser-cached package (lambda () (%find-package-definitions package))))

(defun %find-package-definitions (package)
  (let ((groups (mapcar (lambda (kind) (list kind)) %browser-kinds))
        (ranks nil))
    (%every-definition
     (lambda (definition)
       (when (eq (%definition-home definition) package)
         (let ((group (%kind-group groups (definition-kind definition))))
           (when group
             (let ((number (definition-number definition)))
               (push (cons (if (plusp number)
                               (+ %person-definitions-after (%definition-order definition))
                               (let ((source (definition-source definition)))
                                 (+ (* (or (cdr (assoc source ranks :test #'eq))
                                           (let ((rank (%source-rank source)))
                                             (push (cons source rank) ranks)
                                             rank))
                                       %file-places)
                                    (or (definition-position definition) 0))))
                             definition)
                     (cdr group))))))))
    (let ((result nil))
      (dolist (group groups (nreverse result))
        (when (cdr group)
          (push (cons (cdr (car group))
                      (mapcar #'cdr (sort (cdr group) #'< :key #'car)))
                result))))))

;;; How many places a library file may have, and where a person's
;;; definitions start: past every file's places.
(defvar %file-places 100000000)
(defvar %person-definitions-after (* 1000 100000000))

(defun %kind-group (groups kind)
  (cond ((endp groups) nil)
        ((eq (car (car (car groups))) kind) (car groups))
        (t (%kind-group (cdr groups) kind))))

;;; A library file's place in the order the library is loaded in; past
;;; them all for a source that is not one.
(defun %source-rank (source)
  (or (and (stringp source) (position source %library-files :test #'string=))
      (length %library-files)))

;;; ------------------------------------------------------------------------
;;; The viewer

(defclass system-browser (viewer)
  ((package :initform nil :accessor %browser-package)
   (definition :initform nil :accessor %browser-definition))
  (:default-initargs :title "Browser"))

(defmethod viewer-package ((viewer system-browser)) *package*)

(defmethod viewer-minimum-size ((viewer system-browser)) (values 360 0))

;;; Both columns, drawn again only when what they show may have changed:
;;; the world (`%browser-world`), or another package chosen. Choosing a
;;; definition does not draw them again: it changes the ink of two rows
;;; (`%mark-browser-row`). The system's packages hold thousands of
;;; definitions, and every visible viewer is drawn again after every command, so drawing
;;; them each time would slow every key in the listener; a piece put back
;;; costs a few hundred steps (`updating-output`, #299).
(defmethod display-viewer ((viewer system-browser) stream)
  (let ((package (%browser-package viewer)))
    (when (and package (null (package-name package)))
      (setf package nil (%browser-package viewer) nil (%browser-definition viewer) nil))
    (updating-output (stream :unique-id :columns
                             :cache-value (cons package (%browser-world))
                             :cache-test #'%same-browser-columns-p)
      (let ((row (make-block-record :layout :row))
            (packages (make-block-record :style (make-text-style :fixed nil nil)))
            ;; Keyed by its package: a column for another package is then
            ;; not matched row by row with this one, which found no match
            ;; for any row and cost a search of every old row for each new
            ;; one, but taken away and given whole.
            (definitions (make-instance 'block-record
                                        :key (list :definitions package)
                                        :properties (list :style (make-text-style :fixed nil nil)))))
        (add-record row packages)
        ;; Three spaces between the columns: a long package name ran into
        ;; the definitions' headings.
        (let ((gap (make-block-record :style (make-text-style :fixed nil nil))))
          (add-record gap (%text-record "   "))
          (add-record row gap))
        (add-record row definitions)
        (add-record (stream-container stream) row)
        (setf (%stream-current stream) nil)
        (%draw-browser-packages viewer (make-record-stream packages))
        (%draw-browser-definitions viewer (make-record-stream definitions))))))

(defun %same-browser-columns-p (a b)
  (and (eq (car a) (car b)) (%same-browser-world-p (cdr a) (cdr b))))

(defun %draw-browser-packages (viewer out)
  (multiple-value-bind (own system) (%browser-packages)
    (with-ink (out +dim+) (write-line "packages" out))
    (dolist (package own) (%draw-browser-package viewer package out))
    (when system
      (with-ink (out +dim+) (write-line "the system" out))
      (dolist (package system) (%draw-browser-package viewer package out)))))

(defun %draw-browser-package (viewer package out)
  (flet ((draw ()
           (with-output-as-presentation (out package 'package)
             (write-string (package-name package) out))))
    (if (eq package (%browser-package viewer))
        (with-ink (out +accent+) (draw))
        (draw)))
  (terpri out))

(defun %draw-browser-definitions (viewer out)
  (let ((package (%browser-package viewer)))
    (if (null package)
        (with-ink (out +dim+) (write-line "Choose a package." out))
        (let ((groups (%package-definitions package))
              (*package* package))
          (if (null groups)
              (with-ink (out +dim+) (write-line "No definitions yet." out))
              (dolist (group groups)
                (with-ink (out +dim+) (write-line (car group) out))
                (dolist (definition (cdr group))
                  (flet ((draw ()
                           (with-output-as-presentation (out definition 'definition)
                             (write-string (%browser-label definition) out))))
                    (if (eq definition (%browser-definition viewer))
                        (with-ink (out +accent+) (draw))
                        (draw)))
                  (terpri out))))))))

;;; A definition as its row shows it: its name, printed in the package it
;;; is listed in; a method's with its qualifiers and specializers.
(defun %browser-label (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      (:package (format nil "~A" name))
      (:method (format nil "~S~{ ~S~} ~S" (first name) (second name) (third name)))
      ;; A symbol is listed in its home package, where it prints without
      ;; a prefix; its name alone is a tenth of the cost of printing it.
      (t (if (symbolp name) (symbol-name name) (prin1-to-string name))))))

;;; A press on a package selects it; on a definition, selects it and shows
;;; it in the inspector.
(defmethod viewer-input ((viewer system-browser) (event pointer-press))
  (let* ((presentation (and (eql (event-button event) 0) (event-presentation event)))
         (object (and presentation (presentation-object presentation))))
    (cond ((packagep object)
           (%choose-browser-package viewer object)
           t)
          ((typep object 'definition)
           (%mark-browser-row viewer (%browser-definition viewer) nil)
           (setf (%browser-definition viewer) object)
           (%mark-browser-row viewer object +accent+)
           (%show-in-inspector object)
           t)
          (t nil))))

;;; Choose PACKAGE. Choosing another forgets the chosen definition, whose
;;; column goes; choosing the one already chosen keeps it, since the
;;; columns are then put back as they are, its row marked.
(defun %choose-browser-package (viewer package)
  (unless (eq package (%browser-package viewer))
    (setf (%browser-package viewer) package
          (%browser-definition viewer) nil)))

;;; Give the row of OBJECT in VIEWER the ink INK, nil for the plain one.
;;; Drawing the column again for a new selection drew every row of a
;;; package of nine hundred; the column is the one on the page, put back by
;;; `updating-output`, so its row is changed where it is, and the page is
;;; told (`(setf record-property)`).
(defun %mark-browser-row (viewer object ink)
  (when object
    (let ((row (%find-presentation (viewer-record viewer) object)))
      (when row
        (dolist (child (record-children row))
          (when (typep child 'text-record)
            (setf (record-property child :ink) ink)))))))

;;; The presentation of OBJECT under RECORD, or nil.
(defun %find-presentation (record object)
  (cond ((and (typep record 'presentation-record) (eq (presentation-object record) object))
         record)
        ((typep record 'container-record)
         (dolist (child (record-children record) nil)
           (let ((found (%find-presentation child object)))
             (when found (return found)))))
        (t nil)))

;;; ------------------------------------------------------------------------
;;; Commands

(defun %browser-editable-p (viewer)
  (let ((definition (%browser-definition viewer)))
    (cond ((null definition)
           (setq %unmet-reason "no definition is selected.")
           nil)
          ((null (definition-text definition))
           (setq %unmet-reason "the selected definition has no source.")
           nil)
          (t t))))

(defun %browser-addable-p (viewer)
  (let ((package (%browser-package viewer)))
    (cond ((null package)
           (setq %unmet-reason "no package is selected.")
           nil)
          ((%system-package-p package)
           (setq %unmet-reason "the selected package is the system's.")
           nil)
          (t t))))

(define-command (browser-edit :applies-to system-browser :label "Edit" :bar t
                              :when (%browser-editable-p v))
    (v)
  "Open the selected definition in an editor, to change and install."
  (%show-definition-editor (%browser-definition v)))

(define-command (add-definition :applies-to system-browser :label "Add Definition" :bar t
                                :when (%browser-addable-p v))
    (v)
  "Open an empty editor for a new definition in the selected package."
  (%show-definition-editor nil (%browser-package v)))

;;; Show the browser on the surface, or a new one beside the tile with the
;;; focus, with PACKAGE selected if one is given. In the command loop.
(defun %show-browser (&optional package)
  (let ((browser (or (find-if (lambda (v) (typep v 'system-browser)) (%layout-viewers *surface*))
                     (open-viewer 'system-browser))))
    (when package (%choose-browser-package browser package))
    (%focus-viewer browser)
    browser))

(define-command (open-browser :applies-to listener :label "Browser" :bar t) (v)
  "Open the browser of packages and their definitions, with the listener's package selected."
  (%show-browser (listener-package v)))

;;; `(browse)` at the listener, or `(browse :shop)`: the browser, with the
;;; package named, or the current one, selected.
(defun browse (&optional (package *package*))
  (unless *surface*
    (error "There is no browser here: BROWSE needs the environment."))
  (let ((package (or (find-package package)
                     (error "There is no package named ~S." package))))
    (call-in-command-loop (lambda () (%show-browser package)))
    (values)))
