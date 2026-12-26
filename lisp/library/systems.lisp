;;;; systems.lisp — systems, and starting an application (phase 7 step D, #327)
;;;;
;;;; A system is a program by its name: the packages it is made of, the
;;;; viewer it starts with and the layout of the desktop it starts on. It
;;;; is what ASDF's `defsystem` is to a Common Lisp program kept in files,
;;;; and what the Lisp machines' `defsystem` was before it, with one
;;;; difference: a program here is kept in the world, as definitions, so a
;;;; system names packages, where ASDF's names files and the order to load
;;;; them in. Nothing has to be loaded; the system says which packages
;;;; belong together, what the browser lists under the program's name, and
;;;; what *Start Application* opens.
;;;;
;;;; `(define-system shop (:packages :shop) (:main-view shop-viewer)
;;;; (:layout shop-layout) (:documentation "..."))`, and an
;;;; `(:application-id "...")` for a page's data. Its name is a string
;;;; in lower case, as ASDF's `coerce-name` makes one, so `shop`, `:shop`
;;;; and "SHOP" are one system. A `define-system` is a definition the world
;;;; records, of the kind `:system`, listed in the package it was read in.
;;;; Defined again, it replaces every option, as `defclass` replaces every
;;;; slot: a clause left out is gone.

(defclass system ()
  ((name :initarg :name :reader system-name)
   ;; The packages' names, as written: a package made after its system is
   ;; then in it as soon as it exists, and one deleted and made again
   ;; stays in it.
   (packages :initform nil :accessor %system-package-names)
   (main-view :initform nil :accessor system-main-view)
   (layout :initform nil :accessor system-layout)
   (documentation :initform nil :accessor %system-documentation)
   ;; What a browser keeps an exported page's data under, or nil for the
   ;; system's name (`kept-data.lisp`, #344).
   (application-id :initform nil :accessor %system-application-id)
   ;; Its commits, the newest first (`history.lisp`, #328). Kept when
   ;; the system is defined again, as every other slot is not: a commit
   ;; is history, not an option of the `define-system`.
   (commits :initform nil :accessor %system-commits)
   ;; The directory it is kept in, and its files there (`file-sync.lisp`,
   ;; #330). Kept as its commits are, and for the same reason.
   (home :initform nil :accessor %system-home)
   (home-files :initform nil :accessor %system-home-files)))

(defmethod print-object ((system system) stream)
  (print-unreadable-object (system stream :type t)
    (write-string (system-name system) stream)))

;;; The systems, in the order they were first defined. A fresh cons in
;;; `%systems-epoch` whenever one is defined, for the browser, which lists
;;; them, to compare by `eq`: a counter would differ between two rebuilds
;;; (#258).
(defvar %systems nil)
(defvar %systems-epoch (list :systems))

;;; A fresh cons whenever a system is committed or rolled back
;;; (`history.lisp`, #328), for the browser and the history viewer, which
;;; mark what changed since the last commit.
(defvar %commits-epoch (list :commits))

(defun systems ()
  (copy-list %systems))

;;; A system's name as a string in lower case.
(defun %coerce-system-name (name)
  (cond ((typep name 'system) (system-name name))
        ((or (symbolp name) (stringp name)) (string-downcase (string name)))
        (t (error 'type-error :datum name :expected-type '(or string symbol)))))

;;; The system named NAME. As ASDF's `find-system`: if there is none, an
;;; error, or nil when ERRORP is nil.
(defun find-system (name &optional (errorp t))
  (if (typep name 'system)
      name
      (let ((wanted (%coerce-system-name name)))
        (or (find wanted %systems :key #'system-name :test #'string=)
            (and errorp (error "There is no system named ~S." wanted))))))

;;; The packages of SYSTEM that exist, in the order it names them.
(defun system-packages (system)
  (let ((found nil))
    (dolist (name (%system-package-names (find-system system)) (nreverse found))
      (let ((package (find-package name)))
        (when package (push package found))))))

;;; The system PACKAGE is in, or nil. A package is in at most one.
(defun package-system (package)
  (let ((name (if (packagep package)
                  (package-name package)
                  (let ((found (find-package package)))
                    (if found (package-name found) (string package))))))
    (and name (%system-of-package-name name))))

(defun %system-of-package-name (name)
  (find-if (lambda (system)
             (member name (%system-package-names system) :test #'string=))
           %systems))

;;; ------------------------------------------------------------------------
;;; Defining one

(defmacro define-system (name &body clauses)
  `(%define-system ',name ',clauses))

(defun %define-system (name clauses)
  (let ((name (%coerce-system-name name))
        (packages nil) (main-view nil) (layout nil) (documentation nil) (application-id nil))
    (dolist (clause clauses)
      (unless (and (consp clause) (listp (cdr clause)))
        (error "~S is not a clause of define-system." clause))
      (case (car clause)
        (:packages
         (setq packages (remove-duplicates (mapcar #'%package-name-string (cdr clause))
                                           :test #'string= :from-end t)))
        (:main-view (setq main-view (%system-clause-value clause #'symbolp "a viewer class's name")))
        (:layout (setq layout (%system-clause-value clause #'symbolp "a layout's name")))
        (:documentation (setq documentation (%system-clause-value clause #'stringp "a string")))
        (:application-id
         (setq application-id
               (%system-clause-value clause (lambda (id) (and (stringp id) (string/= id "")))
                                     "a string that is not empty")))
        (t (error "~S is not a clause of define-system: the clauses are :packages, :main-view, :layout, :application-id and :documentation."
                  (car clause)))))
    ;; A package belongs to one system. Naming one another system has is
    ;; an error, and continuing moves it: the other system's own
    ;; `define-system` still names it, and moves it back if it is run.
    (dolist (package packages)
      (let ((other (%system-of-package-name package)))
        (when (and other (string/= (system-name other) name))
          (cerror "Move the package ~A from the system ~A to ~A."
                  "The package ~A is in the system ~A already, and a package is in one system; it cannot also be in ~A."
                  package (system-name other) name)
          (setf (%system-package-names other)
                (remove package (%system-package-names other) :test #'string=)))))
    (let ((system (or (find-system name nil) (make-instance 'system :name name))))
      (setf (%system-package-names system) packages
            (system-main-view system) main-view
            (system-layout system) layout
            (%system-documentation system) documentation
            (%system-application-id system) application-id)
      (unless (member system %systems)
        (setq %systems (append %systems (list system))))
      (setq %systems-epoch (list :systems))
      system)))

;;; `(save-with-value *levels*)`, written after the variable: its value is
;;; part of the program, so an export writes it (`export.lisp`, #329),
;;; where any other variable goes with its `defvar` alone. The definition
;;; the world records is the whole of the mark; taken out of the package's
;;; text, the variable is an ordinary one again.
(defmacro save-with-value (name)
  `(%check-saved-variable ',name))

(defun %check-saved-variable (name)
  (unless (and name (symbolp name) (%special-variable-p name) (not (constantp name)))
    (error "~S is not a variable to save with its value: define it first, with defvar or defparameter."
           name))
  name)

;;; The one value of CLAUSE, which TEST must be true of; DESCRIPTION is what
;;; it must be, for the error.
(defun %system-clause-value (clause test description)
  (let ((value (cadr clause)))
    (unless (and (consp (cdr clause)) (null (cddr clause)) value (funcall test value))
      (error "In define-system, ~S takes one value, ~A: ~S." (car clause) description clause))
    value))

;;; A package designator as the name it designates, without looking the
;;; package up, since a system may name one not made yet.
(defun %package-name-string (designator)
  (cond ((packagep designator) (package-name designator))
        ((or (stringp designator) (symbolp designator) (characterp designator))
         (string designator))
        (t (error "~S, in a system's :packages, is not a package's name." designator))))

;;; ------------------------------------------------------------------------
;;; Typing and clicking one

;;; No `present` method: a system is shown as it prints, `#<SYSTEM shop>`,
;;; as a desktop is. Every `present` looks along its type's lineage through
;;; every type that has a method, and one more method cost every row of a
;;; list of a hundred numbers 230 steps.

;;; Typed on the command line: *Start Application rolodex*.
(define-presentation-method parse-input ((type system) text)
  (let ((name (string-trim '(#\Space #\Tab) text)))
    (or (and (plusp (length name)) (find-system name nil))
        (error 'input-not-of-required-type :string text :type type
               :format-control "There is no system named ~S."
               :format-arguments (list name)))))

;;; ------------------------------------------------------------------------
;;; Starting an application

;;; Show SYSTEM's desktop: the one it has, or a new one named after it,
;;; laid out by its layout, its main view in the slot `:main`, or in the
;;; layout's first slot if it has no `:main`; with no layout, the main view
;;; is all there is on it. Answers the desktop. As a command, on a system
;;; clicked or typed; as a function, of a system or its name.
(define-command (start-application :applies-to system :label "Start Application"
                                   :when (%startable-p s))
    (s)
  "Show this system's application on a desktop of its own, opening it if it is not open."
  (let ((system (find-system s)))
    (unless (system-main-view system)
      (error "The system ~A has no main view to start: give its define-system a (:main-view viewer-class)."
             (system-name system)))
    (unless *surface*
      (error "There is nowhere to start ~A: START-APPLICATION needs the environment."
             (system-name system)))
    (%in-command-loop (lambda () (%start-application system)))))

(defun %startable-p (system)
  (or (system-main-view system)
      (progn (setq %unmet-reason "the system has no main view.") nil)))

(defun %start-application (system)
  (let ((open (find system (desktops) :key #'%desktop-system)))
    (if open
        (show-desktop open)
        (let* ((layout (system-layout system))
               (spec (if layout
                         (or (gethash layout %layouts)
                             (error "There is no layout named ~S, which the system ~A names."
                                    layout (system-name system)))
                         '(:slot :main)))
               (desktop (make-instance 'desktop :name (system-name system))))
          (setf (%desktop-system desktop) system)
          (%place-desktop desktop spec)
          (open-viewer (system-main-view system)
                       :slot (if (%slot-entry :main) :main (car (car %surface-slots))))
          desktop))))

;;; ------------------------------------------------------------------------
;;; Starting in an exported page (#329)
;;;
;;; *Export As Web Page* loads a system's files into a new world and saves
;;; that world, which starts with the system's main view the first time it
;;; runs. There are two such worlds: one without the environment, which
;;; `application.lisp` completes, and one with it.

;;; The system the page is of, and what makes the surface it is started on:
;;; the environment's, or nil for a page that shows the system alone.
(defvar %application nil)
(defvar %application-ground nil)
;;; Whether the surface of `%application` was made to its end.
(defvar %application-made nil)

;;; How the last `%install-application` ended: `(:installed id)`, ID what
;;; the page keeps its data under, or what went wrong as a string.
(defvar %installation nil)

;;; Load FILES, a list of `(name text)` as an export writes them with
;;; `system.lisp` first, and have the system NAME start when this world
;;; does. How it went is left for `%installation-outcome`, which the page
;;; asks next: what the files write as they load goes where this function's
;;; value would be printed.
(defun %install-application (name files)
  (setq %installation nil)
  (setq %installation (%installed-application name files))
  nil)

;;; The REPL's variables hold the files, in the form that installed them,
;;; and the world is about to be saved.
(defun %installation-outcome ()
  (setq * nil ** nil *** nil + nil ++ nil +++ nil / nil // nil /// nil)
  %installation)

(defun %installed-application (name files)
  (handler-case
      (progn
        (dolist (file files) (%put-image-file (first file) (second file)))
        (load (first (first files)))
        (dolist (file files) (remhash (first file) %image-files))
        (let ((system (find-system name)))
          (unless (system-main-view system)
            (error "The system ~A has no main view to start." name))
          ;; Signals if there is none, which is better known now than when
          ;; the page is opened.
          (find-class (system-main-view system))
          (setq %application system
                %application-ground *environment-surface*
                *environment-surface* '%make-application-surface)
          (list :installed (or (%system-application-id system) (system-name system)))))
    (error (condition) (%condition-text condition))))

;;; The surface a page starts with: the application on a desktop of its own,
;;; which without the environment is the only one, and its main view cannot
;;; be closed. An error on the way ends the command loop, which the host
;;; starts again: it finds nothing half made, and after three tries the page
;;; says that the application could not start. If the heap was too full even to
;;; run the handler, `%application-made` tells the next start that what it
;;; finds is half made (`application.lisp`).
(defun %make-application-surface ()
  (handler-case
      (progn
        (setq *surface* (and %application-ground (funcall %application-ground)))
        (let ((before (current-desktop)))
          (%start-application %application)
          (unless %application-ground
            (setq %desktops (remove before %desktops)
                  %main-viewer (find-if (lambda (viewer)
                                          (typep viewer (system-main-view %application)))
                                        (%layout-viewers *surface*)))))
        (setq %application-made t)
        *surface*)
    ;; Not an `unwind-protect`: the host drops the stack of a program that
    ;; ends in an error, and no cleanup in it runs.
    (serious-condition (condition)
      (setq *surface* nil %surface-slots nil %desktops nil %current-desktop nil)
      (error condition))))
