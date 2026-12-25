;;;; A package as text (#334, phase 7 step B2; docs/design.md, *Systems and
;;;; packages*).
;;;;
;;;; The definition editor (`definition-editor.lisp`) holds one definition.
;;;; This viewer holds a whole package of a person's as one text, the way a
;;;; file holds it: the package's `defpackage`, an `in-package`, and every
;;;; definition whose home is the package, in the package's order, each
;;;; with its own comments. It is how several definitions are changed at
;;;; once, and how their order is changed, and it is the text a system's
;;;; export will write, one file per package.
;;;;
;;;; The world makes the text from its definitions; it is a view of them,
;;;; as a dump is a view of a database. So installing it does to the world
;;;; what was done to the text, and only that: a stretch whose text
;;;; changed, or that is new, is run, and becomes a new version of its
;;;; definition; a stretch deleted removes its definition; stretches moved
;;;; change the package's order. All of it is one listener entry read in
;;;; the package (#324), so it is journalled, replayed after a reload, and
;;;; goes to the debugger in the listener if it fails.
;;;;
;;;; A margin beside the text names the definition each stretch is and its
;;;; version, and marks a stretch changed here. The page draws it, and
;;;; moves it with the text as you type (`renderer.js`): the world gives
;;;; the margin when the text is made or installed, and is not asked on
;;;; every key.

;;; ------------------------------------------------------------------------
;;; The text

;;; The person's definitions whose home is PACKAGE and which have text of
;;; their own, the package's `defpackage` first and then in the package's
;;; order. A definition that a person's macro made inside a `progn` has
;;; no text, and so no stretch; an export asks for those too, ALL (#329).
(defun %package-text-definitions (package &optional all)
  (let ((found nil))
    (maphash (lambda (key definition)
               (declare (ignore key))
               (when (and (or all (definition-text definition))
                          (eq (%definition-home definition) package))
                 (push definition found)))
             %definitions)
    (sort found (lambda (a b)
                  (let ((a-package (eq (definition-kind a) :package))
                        (b-package (eq (definition-kind b) :package)))
                    (if (eq a-package b-package)
                        (< (%definition-order a) (%definition-order b))
                        a-package))))))

;;; `(in-package #:shop)`: the form a file of PACKAGE begins with after its
;;; `defpackage`, written so that it interns nothing.
(defun %in-package-text (package)
  (let ((*print-case* :downcase))
    (format nil "(in-package ~S)" (make-symbol (package-name package)))))

;;; The text of PACKAGE made from DEFINITIONS, and its margin: a list of
;;; (start label), where each stretch starts, with an empty label for the
;;; `in-package`, which defines nothing. One blank line between stretches,
;;; as `defun`s in a file are spaced.
(defun %make-package-text (package definitions)
  (let ((margin nil)
        (out (make-string-output-stream))
        (at 0))
    (flet ((stretch (text label)
             (unless (eq at 0)
               (write-string (format nil "~%~%") out)
               (setq at (+ at 2)))
             (push (list at label) margin)
             (write-string text out)
             (setq at (+ at (length text)))))
      (let ((own (and definitions (eq (definition-kind (car definitions)) :package)
                      (car definitions))))
        (when own
          (stretch (%text-in-package own package) (%stretch-label own)))
        (stretch (%in-package-text package) "")
        (dolist (definition (if own (cdr definitions) definitions))
          (stretch (%text-in-package definition package) (%stretch-label definition)))))
    (write-string (format nil "~%") out)
    (values (get-output-stream-string out) (nreverse margin))))

;;; DEFINITION's text as PACKAGE's text holds it: its own, or its form
;;; printed when it has none, or when it was written in another package,
;;; `(defun shop::price ...)` in COMMON-LISP-USER, and its text read in
;;; PACKAGE would mean something else.
(defun %text-in-package (definition package)
  (or (%own-text-in-package definition package)
      (with-standard-io-syntax
        (let ((*package* package) (*print-case* :downcase) (*print-circle* t))
          (prin1-to-string (definition-form definition))))))

;;; DEFINITION's own text, if it means the same read in PACKAGE; else nil,
;;; and its form is what has to be printed.
(defun %own-text-in-package (definition package)
  (let ((text (definition-text definition)))
    (and text
         (or (member (definition-package definition) (list nil package))
             (eq (definition-kind definition) :package)
             (equal (ignore-errors
                      (let ((*package* package)
                            (*readtable* %standard-readtable)
                            (*read-base* 10)
                            (*read-eval* nil))
                        (read-from-string text)))
                    (definition-form definition)))
         text)))

;;; "PRICE v2": what a stretch defines, and which version of it the world
;;; has.
(defun %stretch-label (definition)
  (let ((*package* (or (definition-package definition) *package*)))
    (format nil "~A v~D" (%browser-label definition) (%version-number definition))))

;;; The stretches of TEXT, read in PACKAGE: a list of (form text start),
;;; each top-level form, its text as the world records a definition's
;;; (`%place-text-cut`, its own comments with it) and where that text
;;; starts. The forms are read as the listener reads an entry, from a
;;; string stream that notes where each began, with `*read-eval*` false:
;;; this is a second reading of text the listener will read again, and a
;;; `#.` must not run twice. What reading signals is signalled. With LAST,
;;; a function of a form, nothing after the first form it is true of is read.
(defun %cut-package-text (text package &optional last)
  (let ((in (make-string-input-stream text))
        (limit (length text))
        (end (list :end))
        (stretches nil)
        (*package* package)
        (*read-eval* nil))
    (do () (nil)
      (let* ((start (%stream-position in))
             (form (read in nil end)))
        (when (eq form end) (return (nreverse stretches)))
        (multiple-value-bind (cut cut-start)
            (%place-text-cut (list text start (%stream-position in) limit))
          (push (list form cut cut-start) stretches))
        (when (and last (funcall last form)) (return (nreverse stretches)))))))

;;; The margin for STRETCHES, read in PACKAGE: each one labelled with the
;;; definition the world has under its kind and name, or as new, or with
;;; nothing if it defines nothing.
(defun %stretches-margin (stretches package)
  (let ((margin nil)
        (*package* package))
    (dolist (stretch stretches (nreverse margin))
      (multiple-value-bind (kind name) (%definition-key (first stretch))
        (let ((definition (and kind (gethash (cons kind name) %definitions))))
          (push (list (third stretch)
                      (cond ((null kind) "")
                            (definition (%stretch-label definition))
                            (t (format nil "~A, new" (if (symbolp name) (symbol-name name) name)))))
                margin))))))

;;; ------------------------------------------------------------------------
;;; The viewer

(defclass package-text (viewer)
  ((package :initarg :package :accessor %text-package)
   ;; The definitions the text was made from, or last installed as: what a
   ;; stretch deleted from the text is found missing from.
   (shown :initform nil :accessor %text-shown)
   ;; The text then, compared with the editor's to know it was changed, and
   ;; `%definition-count` then, to notice a definition changed elsewhere.
   (base :initform "" :accessor %text-base)
   (count :initform 0 :accessor %text-count)
   (editor :accessor %text-editor)
   (status :accessor %text-status)
   (edited :initform nil :accessor %text-edited)
   ;; The listener's thread running the install, while it runs.
   (installing :initform nil :accessor %text-installing))
  (:default-initargs :display-time nil))

(defmethod initialize-instance :after ((viewer package-text) &key)
  (let ((editor (make-lisp-editor :package (%text-package viewer) :keys %definition-editor-keys))
        (status (make-block-record :note t)))
    (setf (%text-editor viewer) editor
          (%text-status viewer) status)
    (add-record (viewer-record viewer) editor)
    (add-record (viewer-record viewer) status)
    (%take-package-text viewer)))

;;; Make the text again from the world's definitions, replacing the
;;; editor's, with its margin.
(defun %take-package-text (viewer)
  (let* ((package (%text-package viewer))
         (definitions (%package-text-definitions package))
         (editor (%text-editor viewer)))
    (multiple-value-bind (text margin) (%make-package-text package definitions)
      (replace-editor-text editor 0 (length (editor-text editor)) text)
      (setf (record-property editor :margin) margin
            (%text-shown viewer) definitions
            (%text-base viewer) text
            (%text-count viewer) %definition-count
            (%text-edited viewer) nil)
      (%show-text-status viewer (format nil "~D definition~:P in ~A"
                                        (length definitions) (package-name package))))))

(defun %show-text-status (viewer text)
  (let ((status (%text-status viewer)))
    (clear-records status)
    (add-record status (%text-record text))))

;;; "SHOP as text", then whether it was changed here and whether a
;;; definition in it was changed elsewhere since.
(defmethod viewer-title ((viewer package-text))
  (let ((state (cond ((and (%text-edited viewer) (%text-newer-p viewer))
                      "edited; changed elsewhere since")
                     ((%text-edited viewer) "edited")
                     ((%text-newer-p viewer) "changed elsewhere since")
                     (t nil))))
    (format nil "~A as text~@[ · ~A~]" (package-name (%text-package viewer)) state)))

;;; Whether the package's definitions are no longer the ones the text was
;;; made from: worked out only when some definition has been made or
;;; removed since, and never while the text's own install runs.
(defun %text-newer-p (viewer)
  (and (not (eq (%text-count viewer) %definition-count))
       (not (%text-install-running-p viewer))
       (not (equal (%package-text-definitions (%text-package viewer)) (%text-shown viewer)))))

(defmethod viewer-package ((viewer package-text)) *package*)

(defmethod viewer-focus-record ((viewer package-text)) (%text-editor viewer))

;;; As the definition editor does: the frame is drawn again only when the
;;; text turns from unchanged to changed, or back.
(defmethod viewer-input ((viewer package-text) (event edit))
  (let ((edited (not (string= (editor-text (%text-editor viewer)) (%text-base viewer)))))
    (unless (eq edited (%text-edited viewer))
      (setf (%text-edited viewer) edited)
      t)))

(defmethod viewer-close-question ((viewer package-text))
  (and (%text-edited viewer)
       (format nil "Close without installing the changes to the text of ~A?"
               (package-name (%text-package viewer)))))

;;; ------------------------------------------------------------------------
;;; Installing

;;; What installing the text would do, as a list (text removed run kept),
;;; or a string saying why it cannot be installed. TEXT is the listener
;;; entry: first a `remove-definition` for each stretch deleted, then each
;;; stretch that is new or whose text changed, in the text's order, then
;;; an `order-definitions` if the order the install leaves would not be
;;; the text's. REMOVED is the definitions it removes, RUN the texts of
;;; the stretches it runs, and KEPT the keys of stretches left alone
;;; although the world's text differs: their definitions were changed
;;; elsewhere since the text was made, and not here, and running the text
;;; shown would undo that change without a word.
(defun %package-install-plan (viewer)
  (let ((package (%text-package viewer))
        (stretches nil)
        (keys nil)
        (run nil)
        (kept nil))
    (handler-case (setq stretches (%cut-package-text (editor-text (%text-editor viewer)) package))
      (error (condition)
        (return-from %package-install-plan
          (format nil "The text does not read: ~A" condition))))
    (dolist (stretch stretches)
      (multiple-value-bind (kind name) (%definition-key (first stretch))
        (cond ((null kind)
               (unless (%own-in-package-p (first stretch) package)
                 (return-from %package-install-plan
                   (format nil "~A defines nothing, and a package's text holds only definitions."
                           (%first-line (second stretch))))))
              ((member (cons kind name) keys :test #'equal)
               (return-from %package-install-plan
                 (format nil "~A is defined twice." (%first-line (second stretch)))))
              (t
               (push (cons kind name) keys)
               (let ((now (gethash (cons kind name) %definitions))
                     (shown (find (cons kind name) (%text-shown viewer)
                                  :key #'definition-key :test #'equal)))
                 (cond ((and now (equal (%text-in-package now package) (second stretch))))
                       ((and now shown (not (eq now shown))
                             (equal (%text-in-package shown package) (second stretch)))
                        (push (cons kind name) kept))
                       (t (push (second stretch) run))))))))
    (setq keys (nreverse keys) run (nreverse run))
    ;; What the world has now under each key the text showed and no
    ;; longer has: a definition changed elsewhere since is still removed.
    (let ((removed nil))
      (dolist (shown (%text-shown viewer))
        (let* ((key (definition-key shown))
               (now (gethash key %definitions)))
          (when (and now (not (member key keys :test #'equal)) (not (member now removed)))
            (push now removed))))
      (setq removed (nreverse removed))
      (dolist (definition removed)
        (let ((kind (definition-kind definition)))
          (cond ((eq kind :package)
                 (return-from %package-install-plan
                   "The package's own definition cannot be taken out of its text; put it back."))
                ((not (%removable-kind-p kind))
                 (return-from %package-install-plan
                   (format nil "~A was taken out, but a ~(~A~) cannot be undefined in Common Lisp; put it back."
                           (%browser-label definition) kind))))))
      (let ((order (%package-order-form keys package)))
        (if (or removed run order)
            (list (%join-stretches (append (mapcar (lambda (definition)
                                                     (%removal-text definition package))
                                                   removed)
                                           run
                                           (and order (list order))))
                  removed run kept)
            "Nothing to install: the text is what the world has.")))))

;;; Whether FORM is `(in-package ...)` naming PACKAGE: the one form that
;;; defines nothing that a package's text may hold.
(defun %own-in-package-p (form package)
  (and (consp form) (eq (car form) 'in-package)
       (consp (cdr form)) (null (cddr form))
       (or (stringp (second form)) (symbolp (second form)))
       (eq (find-package (second form)) package)))

(defun %first-line (text)
  (let ((start (or (position-if-not (lambda (c) (member c '(#\Space #\Tab #\Newline))) text) 0)))
    ;; Past the comments above the form.
    (do () ((not (and (< start (length text)) (char= (char text start) #\;))))
      (setq start (let ((newline (position #\Newline text :start start)))
                    (if newline (+ newline 1) (length text)))))
    (subseq text start (or (position #\Newline text :start start) (length text)))))

;;; `(quokka-debug:remove-definition 'price :function)`, printed in PACKAGE.
(defun %removal-text (definition package)
  (let ((*package* package)
        (*print-case* :downcase)
        (*print-length* nil)
        (*print-level* nil))
    (format nil "(quokka-debug:remove-definition '~S ~S)"
            (definition-name definition) (definition-kind definition))))

;;; The `order-definitions` form the install ends with, or nil when the
;;; order it leaves is already the text's. An install leaves the
;;; definitions that exist in their present order, and the new ones after
;;; them as they are made; the package's own definition is first whatever
;;; its place. Printed in PACKAGE, where its names need no prefix.
(defun %package-order-form (keys package)
  (let* ((keys (remove :package keys :key #'car))
         (old (remove-if-not (lambda (key) (gethash key %definitions)) keys))
         (left (append (sort (copy-list old) #'<
                             :key (lambda (key) (%definition-order (gethash key %definitions))))
                       (remove-if (lambda (key) (gethash key %definitions)) keys))))
    (if (equal left keys)
        nil
        (let ((*package* package)
              (*print-case* :downcase)
              (*print-length* nil)
              (*print-level* nil))
          (format nil "(quokka-debug:order-definitions '(~{~S~^ ~}))"
                  (mapcar (lambda (key) (list (car key) (cdr key))) keys))))))

(defun %join-stretches (texts)
  (let ((out (make-string-output-stream)))
    (do ((rest texts (cdr rest))) ((null rest))
      (write-string (car rest) out)
      (when (cdr rest) (write-string (format nil "~%~%") out)))
    (get-output-stream-string out)))

;;; Whether the text's own install is still running in the listener.
(defun %text-install-running-p (viewer)
  (let ((thread (%text-installing viewer)))
    (and thread *listener* (eq thread (%listener-thread *listener*)))))

(defun %can-install-text-p (viewer)
  (cond ((%text-install-running-p viewer)
         (setq %unmet-reason "it is being installed.")
         nil)
        ((not *listener*)
         (setq %unmet-reason "there is no listener to run it in.")
         nil)
        ((%listener-busy *listener*)
         (setq %unmet-reason "the listener is running a form.")
         nil)
        (t t)))

;;; The question *Install* asks first when it would remove definitions.
(defun %package-install-question (viewer)
  (let ((plan (%package-install-plan viewer)))
    (and (consp plan) (second plan)
         (format nil "Install, and remove ~A from the world?"
                 (%name-list (mapcar #'%browser-label (second plan)))))))

;;; "A", "A and B", "A, B and C".
(defun %name-list (names)
  (cond ((null (cdr names)) (car names))
        ((null (cddr names)) (format nil "~A and ~A" (first names) (second names)))
        (t (format nil "~A, ~A" (car names) (%name-list (cdr names))))))

(define-command (install-package-text :applies-to package-text :label "Install" :bar t
                                      :keys ((:meta #\Return) (:control #\Return))
                                      :when (%can-install-text-p v)
                                      :confirm (%package-install-question v))
    (v)
  "Install what was changed in this text: each changed definition a new version, each one taken out removed."
  (%install-package-text v))

(defun %install-package-text (viewer)
  (let ((plan (%package-install-plan viewer)))
    (if (stringp plan)
        (%show-text-status viewer plan)
        (let ((text (copy-seq (editor-text (%text-editor viewer))))
              (package (%text-package viewer)))
          (%show-text-status viewer "installing, in the listener")
          (%run-text-in-listener *listener* (first plan) package
                                 (format nil "from the text of ~A" (package-name package))
                                 (lambda () (%text-install-finished viewer text (third plan)
                                                                    (fourth plan))))
          (setf (%text-installing viewer) (%listener-thread *listener*))))))

;;; In the command loop, once the listener has run the install of TEXT,
;;; which ran the stretches whose texts are RUN and left alone those KEPT.
;;; It worked if each stretch it ran is now the world's definition, with
;;; that text. A definition kept stays shown as it was, so that the title
;;; still says it was changed elsewhere. The margin is given again, from
;;; the editor's text as it is now, which may have changed meanwhile.
(defun %text-install-finished (viewer text run kept)
  (setf (%text-installing viewer) nil)
  (let* ((package (%text-package viewer))
         (stretches (%cut-package-text text package))
         (installed (every (lambda (stretch)
                             (multiple-value-bind (kind name) (%definition-key (first stretch))
                               (or (null kind)
                                   (not (member (second stretch) run :test #'equal))
                                   (let ((now (gethash (cons kind name) %definitions)))
                                     (and now (equal (definition-text now) (second stretch)))))))
                           stretches))
         (old (%text-shown viewer))
         (editor (%text-editor viewer)))
    (setf (%text-shown viewer)
          (mapcar (lambda (definition)
                    (or (and (member (definition-key definition) kept :test #'equal)
                             (find (definition-key definition) old
                                   :key #'definition-key :test #'equal))
                        definition))
                  (%package-text-definitions package))
          ;; With a definition kept, the next title works the difference
          ;; out again.
          (%text-count viewer) (if kept -1 %definition-count)
          (%text-base viewer) text
          (%text-edited viewer) (not (string= (editor-text editor) text)))
    (let ((now (ignore-errors (%cut-package-text (editor-text editor) package))))
      (setf (record-property editor :margin) (%stretches-margin (or now stretches) package)))
    (%show-text-status viewer (if installed
                                  (format nil "installed: ~D definition~:P in ~A"
                                          (length (%text-shown viewer)) (package-name package))
                                  "not all installed: the listener shows what happened"))))

(defun %can-revert-text-p (viewer)
  (cond ((%text-install-running-p viewer)
         (setq %unmet-reason "it is being installed.")
         nil)
        ((not (or (%text-edited viewer) (%text-newer-p viewer)))
         (setq %unmet-reason "the text is what the world has.")
         nil)
        (t t)))

(define-command (revert-package-text :applies-to package-text :label "Revert" :bar t
                                     :when (%can-revert-text-p v))
    (v)
  "Make the text again from the definitions the world has, giving up the changes made here."
  (%take-package-text v))

;;; ------------------------------------------------------------------------
;;; Opening one

;;; Show PACKAGE as text, in the command loop: the viewer already open on
;;; it, given the focus, or a new one beside the tile with the focus.
(defun %show-package-text (package)
  (let ((open (find-if (lambda (v) (and (typep v 'package-text) (eq (%text-package v) package)))
                       (%layout-viewers *surface*))))
    (if open
        (progn (%focus-viewer open) open)
        (let ((viewer (make-instance 'package-text :package package)))
          (%place-viewer viewer)
          viewer))))

(defun %text-openable-p (package)
  (cond ((null package)
         (setq %unmet-reason "no package is selected.")
         nil)
        ((null (package-name package))
         (setq %unmet-reason "the package has been deleted.")
         nil)
        ((%system-package-p package)
         (setq %unmet-reason "the system's packages are its files in lisp/.")
         nil)
        (t t)))

(define-command (open-package-text :applies-to system-browser :label "Open as Text" :bar t
                                   :when (%text-openable-p (%browser-package v)))
    (v)
  "Open the selected package as one text, to change several of its definitions at once."
  (%show-package-text (%browser-package v)))

(define-command (edit-package-as-text :applies-to package :label "Open as Text"
                                      :when (%text-openable-p p))
    (p)
  "Open this package as one text, to change several of its definitions at once."
  (%show-package-text p))
