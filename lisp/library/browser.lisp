;;;; The browser (#325, phase 7 step B; docs/design.md, *The world is a
;;;; database of definitions*).
;;;;
;;;; The way to find a definition without knowing its name: the person's
;;;; systems in the first column (`systems.lisp`, #327), with the packages
;;;; in no system and the system's own as two more entries; the packages of
;;;; the one chosen in the next; and the definitions of the package chosen
;;;; in the third, under a heading for each kind. Selecting a definition
;;;; shows it in the inspector, where *Edit* opens it in the definition
;;;; editor (`definition-editor.lisp`); *Add Definition* opens an empty
;;;; editor in the selected package. It is Smalltalk's system browser,
;;;; whose columns go from categories to classes to protocols to methods; a
;;;; Lisp package holds functions, macros, classes and variables side by
;;;; side, so the kinds are headings in one column.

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
;;; method for a function that is not theirs, `print-object` or another
;;; library's, is the exception (#334, #345): it belongs with the program it
;;; was written for, whose classes it names, in the package its text was read
;;; in, and would otherwise be missing from that program's text. So does
;;; every method written in a package of a system, since the function's
;;; package may be loaded before those classes are there (#329); one
;;; redefined from elsewhere stays where it was (`%written-package`). Nil for
;;; a package's definition whose package is gone.
(defun %definition-home (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      (:package (find-package name))
      ((:method :presentation-method)
       (let ((home (%name-home (car name)))
             (written (%written-package definition)))
         (if (and home written (plusp (definition-number definition))
                  (or (%system-package-p home) (package-system written)))
             written
             home)))
      (t (or (%name-home name) (definition-package definition))))))

;;; The package DEFINITION was written in: its text's, but once it was
;;; written in a package of a system it is that system's, and a version typed
;;; in `CL-USER`, or in another system's package, does not take it away.
(defun %written-package (definition)
  (let ((versions (cons definition (definition-versions definition)))
        (system nil))
    (flet ((system-of (version)
             (and (plusp (definition-number version)) (definition-package version)
                  (package-system (definition-package version)))))
      ;; The newest is first, so this ends with the oldest that has one.
      (dolist (version versions) (setq system (or (system-of version) system)))
      (definition-package (or (and system (find system versions :key #'system-of))
                              definition)))))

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
;;; The systems are a fourth: `%systems-epoch` is a fresh cons whenever a
;;; system is defined, compared by `eq` too; and their commits a fifth,
;;; since the browser marks what changed since a system's last commit
;;; (`%commits-epoch`, #328).
(defvar %browser-generation (list :browser))

(defun %browser-world ()
  (list* %browser-generation %systems-epoch %commits-epoch %definition-count
         (mapcar #'package-name (list-all-packages))))

(defun %same-browser-world-p (a b)
  (and (eq (car a) (car b)) (eq (cadr a) (cadr b)) (eq (caddr a) (caddr b))
       (equal (cdddr a) (cdddr b))))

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
  '((:package . "package") (:system . "systems") (:constant . "constants") (:variable . "variables")
    (:saved-value . "saved with their values")
    (:ink . "inks") (:type . "types") (:structure . "structures") (:class . "classes")
    (:condition . "conditions") (:macro . "macros") (:symbol-macro . "symbol macros")
    (:compiler-macro . "compiler macros") (:setf-expander . "setf expanders")
    (:method-combination . "method combinations")
    (:presentation-type . "presentation types")
    (:presentation-method . "presentation methods") (:layout . "layouts")
    (:generic-function . "generic functions") (:method . "methods")
    (:command . "commands") (:function . "functions")))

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
  ;; What the first column has chosen: a system, `:other` for the packages
  ;; in no system, `:system` for the system's own, or nil.
  ((group :initform nil :accessor %browser-group)
   (package :initform nil :accessor %browser-package)
   (definition :initform nil :accessor %browser-definition))
  (:default-initargs :title "Browser"))

(defmethod viewer-package ((viewer system-browser)) *package*)

(defmethod viewer-minimum-size ((viewer system-browser)) (values 480 0))

;;; The columns, drawn again only when what they show may have changed:
;;; the world (`%browser-world`), or another system or package chosen.
;;; Choosing a definition does not draw them again: it changes the ink of two rows
;;; (`%mark-browser-row`). The system's packages hold thousands of
;;; definitions, and every visible viewer is drawn again after every command, so drawing
;;; them each time would slow every key in the listener; a piece put back
;;; costs a few hundred steps (`updating-output`, #299).
(defmethod display-viewer ((viewer system-browser) stream)
  (let ((package (%browser-package viewer)))
    (when (and package (null (package-name package)))
      (setf package nil (%browser-package viewer) nil (%browser-definition viewer) nil))
    (updating-output (stream :unique-id :columns
                             :cache-value (cons (cons (%browser-group viewer) package) (%browser-world))
                             :cache-test #'%same-browser-columns-p)
      (let ((row (make-block-record :layout :row))
            (groups (make-block-record :style (make-text-style :fixed nil nil)))
            (packages (make-block-record :style (make-text-style :fixed nil nil)))
            ;; Keyed by its package: a column for another package is then
            ;; not matched row by row with this one, which found no match
            ;; for any row and cost a search of every old row for each new
            ;; one, but taken away and given whole.
            (definitions (make-instance 'block-record
                                        :key (list :definitions package)
                                        :properties (list :style (make-text-style :fixed nil nil)))))
        (add-record row groups)
        (%add-browser-gap row)
        (add-record row packages)
        (%add-browser-gap row)
        (add-record row definitions)
        (add-record (stream-container stream) row)
        (setf (%stream-current stream) nil)
        (%draw-browser-groups viewer (make-record-stream groups))
        (%draw-browser-packages viewer (make-record-stream packages))
        (%draw-browser-definitions viewer (make-record-stream definitions))))
    ;; *New System* under the columns, cached apart from them, since
    ;; whether it applies turns on the listener being free, which no world
    ;; counts, and on the commands. Drawn afresh after every event, a
    ;; record matched with the one before cost three times what putting
    ;; the columns back does (#327).
    (updating-output (stream :unique-id :new-system
                             :cache-value (cons (and *listener* (not (%listener-busy *listener*)))
                                               %commands-epoch)
                             :cache-test #'%same-pair-p)
      (let ((below (make-block-record)))
        (add-record (stream-container stream) below)
        (setf (%stream-current stream) nil)
        (add-record below (%text-record (string #\Newline)))
        (let ((buttons (make-record-stream below)))
          (command-button buttons 'new-system)
          ;; The history of the system chosen (#328).
          (command-button buttons 'show-history))))))

;;; Two conses whose cars and cdrs are each the same object.
(defun %same-pair-p (a b)
  (and (eq (car a) (car b)) (eq (cdr a) (cdr b))))

;;; Three spaces between two columns: a long package name ran into the
;;; definitions' headings.
(defun %add-browser-gap (row)
  (let ((gap (make-block-record :style (make-text-style :fixed nil nil))))
    (add-record gap (%text-record "   "))
    (add-record row gap)))

(defun %same-browser-columns-p (a b)
  (and (eq (car (car a)) (car (car b)))
       (eq (cdr (car a)) (cdr (car b)))
       (%same-browser-world-p (cdr a) (cdr b))))

;;; The first column: the person's systems, then the packages in none,
;;; then the system's own (decision 8 of #327).
(defun %draw-browser-groups (viewer out)
  (with-ink (out +dim+) (write-line "systems" out))
  (if %systems
      (dolist (system %systems)
        (%draw-browser-choice viewer out system 'system (system-name system)
                              (and (system-changes system) t)))
      (with-ink (out +dim+) (write-line "none yet" out)))
  (%draw-browser-choice viewer out :other 'browser-group "other packages")
  (%draw-browser-choice viewer out :system 'browser-group "the system"))

;;; CHANGED marks a system with definitions changed since its last commit
;;; (#328), as a definition is marked (`%draw-browser-change`).
(defun %draw-browser-choice (viewer out object type text &optional changed)
  (flet ((draw ()
           (with-output-as-presentation (out object type)
             (write-string text out))))
    (if (eq object (%browser-group viewer))
        (with-ink (out +accent+) (draw))
        (draw)))
  (when changed (%draw-browser-change out))
  (terpri out))

;;; The mark after a definition, or a system, changed since the last commit:
;;; an asterisk, as Pharo marks a package with changes not yet committed.
;;; Outside the presentation, so that choosing the row, which changes the
;;; presentation's ink (`%mark-browser-row`), leaves the mark as it is.
(defun %draw-browser-change (out)
  (with-ink (out +warning+) (write-string " *" out)))

;;; The packages of GROUP: a system's that exist, in its order; the
;;; person's packages in no system, by name, empty ones too, since a new
;;; package starts empty; or the system's own that have definitions.
(defun %browser-group-packages (group)
  (multiple-value-bind (own system) (%browser-packages)
    (cond ((typep group 'system) (system-packages group))
          ((eq group :other) (remove-if #'package-system own))
          ((eq group :system) system)
          (t nil))))

;;; The second column: the packages of the system chosen.
(defun %draw-browser-packages (viewer out)
  (let ((group (%browser-group viewer)))
    (with-ink (out +dim+) (write-line "packages" out))
    (if (null group)
        (with-ink (out +dim+) (write-line "Choose a system." out))
        (let ((packages (%browser-group-packages group)))
          (if packages
              (dolist (package packages) (%draw-browser-package viewer package out))
              (with-ink (out +dim+) (write-line "none yet" out)))))))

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
        (let* ((groups (%package-definitions package))
               (*package* package)
               ;; In a system, what changed since its last commit (#328).
               (system (package-system package))
               (changed (and system (mapcar #'second (system-changes system)))))
          (if (null groups)
              (with-ink (out +dim+) (write-line "No definitions yet." out))
              (progn
                (dolist (group groups)
                  (with-ink (out +dim+) (write-line (car group) out))
                  (dolist (definition (cdr group))
                    (flet ((draw ()
                             (with-output-as-presentation (out definition 'definition)
                               (write-string (%browser-label definition) out))))
                      (if (eq definition (%browser-definition viewer))
                          (with-ink (out +accent+) (draw))
                          (draw)))
                    (when (member definition changed :test #'eq) (%draw-browser-change out))
                    (terpri out)))
                (when changed
                  (terpri out)
                  (with-ink (out +dim+)
                    (write-line (if (%system-commits system)
                                    "* changed since the last commit"
                                    "* not committed yet")
                                out)))))))))

;;; A definition as its row shows it: its name, printed in the package it
;;; is listed in; a method's with its qualifiers and specializers.
(defun %browser-label (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      ((:package :system) (format nil "~A" name))
      (:method (format nil "~S~{ ~S~} ~S" (first name) (second name) (third name)))
      (:presentation-method (format nil "~S ~S" (first name) (second name)))
      ;; A symbol is listed in its home package, where it prints without
      ;; a prefix; its name alone is a tenth of the cost of printing it.
      (t (if (symbolp name) (symbol-name name) (prin1-to-string name))))))

;;; A press on a package selects it; on a definition, selects it and shows
;;; it in the inspector.
(defmethod viewer-input ((viewer system-browser) (event pointer-press))
  (let* ((presentation (and (eql (event-button event) 0) (event-presentation event)))
         (object (and presentation (presentation-object presentation))))
    (cond ((or (typep object 'system)
               (and (member object '(:other :system))
                    (eq (presentation-type presentation) 'browser-group)))
           (%choose-browser-group viewer object)
           t)
          ((packagep object)
           (%choose-browser-package viewer object)
           t)
          ((typep object 'definition)
           (%mark-browser-row viewer (%browser-definition viewer) nil)
           (setf (%browser-definition viewer) object)
           (%mark-browser-row viewer object +accent+)
           (%show-in-inspector object)
           t)
          (t nil))))

;;; Choose GROUP in the first column. Choosing another forgets the package
;;; and the definition chosen.
(defun %choose-browser-group (viewer group)
  (unless (eq group (%browser-group viewer))
    (setf (%browser-group viewer) group
          (%browser-package viewer) nil
          (%browser-definition viewer) nil)))

;;; Choose PACKAGE, and in the first column what it is in. Choosing another
;;; forgets the chosen definition, whose column goes; choosing the one
;;; already chosen keeps it, since the columns are then put back as they
;;; are, its row marked.
(defun %choose-browser-package (viewer package)
  (setf (%browser-group viewer) (%package-browser-group package))
  (unless (eq package (%browser-package viewer))
    (setf (%browser-package viewer) package
          (%browser-definition viewer) nil)))

;;; Where the first column lists PACKAGE: its system, else `:system` for
;;; one of the system's own, else `:other`.
(defun %package-browser-group (package)
  (or (package-system package)
      (if (%system-package-p package) :system :other)))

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
;;; package named, or the current one, selected, and its system.
(defun browse (&optional (package *package*))
  (unless *surface*
    (error "There is no browser here: BROWSE needs the environment."))
  (let ((package (or (find-package package)
                     (error "There is no package named ~S." package))))
    (call-in-command-loop (lambda () (%show-browser package)))
    (values)))

;;; ------------------------------------------------------------------------
;;; Making one (decision 5 of #327)

;;; *New System shop*: one listener entry that makes the package, enters
;;; it and defines the system, so that every step is in the listener's
;;; journal (#219) and shows as text a person could have typed; then the
;;; package's definition opens in the definition editor. The package uses
;;; `COMMON-LISP` alone, and the system is defined with its package's
;;; name written out, since the new package does not use `QUOKKA-UI`.
(define-command (new-system :applies-to viewer :label "New System"
                            :when (%listener-free-p))
    (v (name 'new-system-name))
  "Make a package and a system of that name, in the listener, and open the package's definition."
  (declare (ignore v))
  (let ((name (multiple-value-bind (name complaint) (%new-system-name name)
                (or name (error "~A" complaint)))))
    (%in-command-loop
     (lambda ()
       (%run-text-in-listener
        *listener*
        (format nil "(defpackage :~A~%  (:use :common-lisp))~%~%(in-package :~A)~%~%(quokka-ui:define-system :~A~%  (:packages :~A))"
                name name name name)
        nil "from New System"
        (lambda ()
          (let ((definition (find-definition (string-upcase name) :package)))
            (when definition (%show-definition-editor definition)))))))
    (values)))

(defun %listener-free-p ()
  (cond ((null *listener*)
         (setq %unmet-reason "there is no listener to run it in.")
         nil)
        ((%listener-busy *listener*)
         (setq %unmet-reason "the listener is running a form.")
         nil)
        (t t)))

;;; What *New System* asks for: text that can name both a new package and
;;; a new system. Its own type, so that a name that cannot be one is told
;;; on the command line, which waits for another, and is not an error in
;;; the command.
(define-presentation-type new-system-name () :inherit-from 'string)

(define-presentation-method parse-input ((type new-system-name) text)
  (let ((complaint (nth-value 1 (%new-system-name text))))
    (when complaint
      (error 'input-not-of-required-type :string text :type type
             :format-control "~A" :format-arguments (list complaint)))
    (values (%new-system-name text))))

;;; The name TYPED, in lower case, if it can name both a new package and
;;; a new system: letters, digits and `-`, `.` or `_` after the first, so
;;; that it reads as the same symbol wherever it is written. Two values:
;;; the name, or nil and why not.
(defun %new-system-name (typed)
  (let ((name (string-downcase (string-trim '(#\Space #\Tab) typed))))
    (cond ((not (and (plusp (length name))
                     (alphanumericp (char name 0))
                     (every (lambda (c) (or (alphanumericp c) (find c "-._"))) name)))
           (values nil (format nil "~S cannot name a system: a name is letters and digits, and - . or _ after the first."
                               typed)))
          ((find-package (string-upcase name))
           (values nil (format nil "There is a package named ~A already." (string-upcase name))))
          ((find-system name nil)
           (values nil (format nil "There is a system named ~A already." name)))
          (t name))))
