;;;; The definition editor (#324, phase 7 step A; docs/design.md, *The
;;;; world is a database of definitions*).
;;;;
;;;; An editor for one definition. It holds the definition's text, which a
;;;; person changes as they like, and nothing happens to the world until
;;;; they install it: *Install*, or Cmd-Enter (Ctrl-Enter elsewhere), runs
;;;; the text, and the definition it makes is the one the world uses from
;;;; then on. This is Smalltalk's browser and Genera's Zmacs with Compile
;;;; Definition: the unit of work is a definition, not a file, and a world
;;;; that holds every definition with its text (`definitions.lisp`) needs
;;;; no file to edit one in.
;;;;
;;;; The text is installed by running it in the listener, as a new entry
;;;; above the form waiting at the bottom, read in the definition's own
;;;; package. So an install is what typing the text at the listener would
;;;; be: journalled and replayed after a reload (#219), with a mistake in
;;;; it going to the debugger in the listener, where the frames and
;;;; restarts are. A second way to evaluate, private to the editor, would
;;;; need its own journal, its own place for output and its own debugger,
;;;; and would be the listener again.
;;;;
;;;; While a form waits in the listener's debugger, the text is entered at
;;;; the debugger's prompt instead (#331): the repair is part of what
;;;; happened to that form, between its error and its frame's being run
;;;; again. As an entry of its own it would be journalled after the form,
;;;; and a reload would retry the frame with the function still broken.
;;;;
;;;; The editor knows its definition by kind and name, never by the object:
;;;; each install makes a new `definition`, and the one before becomes a
;;;; version of it. A definition installed from elsewhere meanwhile, from
;;;; the listener or another editor, is noticed by comparing the one the
;;;; world has now with the one the text came from.

;;; ------------------------------------------------------------------------
;;; The viewer

(defclass definition-editor (viewer)
  ;; What it edits, by kind and name: nil for a new definition, until an
  ;; install makes one.
  ((kind :initform nil :accessor %edited-kind)
   (name :initform nil :accessor %edited-name)
   ;; The package its text is read in.
   (package :initarg :package :accessor %edited-package)
   ;; The definition its text came from, or was last installed as, and that
   ;; text: what the editor's text is compared with, to know whether it was
   ;; changed.
   (definition :initarg :definition :accessor %edited-definition)
   (base :initform "" :accessor %edited-base)
   (editor :accessor %edited-editor)
   ;; A line under the text that says how things stand.
   (status :accessor %edited-status)
   ;; Whether the text differs from BASE, kept so that a keystroke redraws
   ;; the frame only when this changes (#167).
   (edited :initform nil :accessor %edited-p)
   ;; The listener's thread running the install, while it runs.
   (installing :initform nil :accessor %edited-installing)
   ;; The form this text was opened to mend, from a call in the debugger's
   ;; tile, as `(listener . thread)` (#331).
   (mending :initform nil :accessor %edited-mending))
  (:default-initargs :display-time nil :definition nil :package nil))

;;; Cmd-Enter, or Ctrl-Enter, installs: the editor sends them to the world
;;; (`ui-editing.lisp`, *Lisp editors*), and *Install*'s keys take them.
(defvar %definition-editor-keys '("Meta+Enter" "Control+Enter"))

(defmethod initialize-instance :after ((viewer definition-editor) &key)
  (let ((definition (%edited-definition viewer)))
    (if definition
        (setf (%edited-kind viewer) (definition-kind definition)
              (%edited-name viewer) (definition-name definition)
              (%edited-package viewer) (or (definition-package definition)
                                           (%edited-package viewer)
                                           *package*)
              (%edited-base viewer) (or (definition-text definition) ""))
        (unless (%edited-package viewer)
          (setf (%edited-package viewer) (if *listener*
                                             (listener-package *listener*)
                                             *package*))))
    (let ((editor (make-lisp-editor :package (%edited-package viewer)
                                    :keys %definition-editor-keys
                                    :text (%edited-base viewer)))
          (status (make-block-record :note t)))
      (setf (%edited-editor viewer) editor
            (%edited-status viewer) status)
      (add-record (viewer-record viewer) editor)
      (add-record (viewer-record viewer) status)
      (%show-edited-status viewer (%definition-summary viewer)))))

;;; "function FACT in COMMON-LISP-USER, version 3", or for a new one, where
;;; its text will be read.
(defun %definition-summary (viewer)
  (let ((definition (%edited-definition viewer))
        (package (package-name (%edited-package viewer))))
    (if definition
        (format nil "~(~A~) in ~A, version ~D" (definition-kind definition) package
                (%version-number definition))
        (format nil "a new definition, read in ~A" package))))

;;; A definition's versions are the ones before it, newest first.
(defun %version-number (definition)
  (+ 1 (length (definition-versions definition))))

(defun %show-edited-status (viewer text)
  (let ((status (%edited-status viewer)))
    (clear-records status)
    (add-record status (%text-record text))))

;;; "Edit · FACT", printed in the definition's package, then whether the
;;; text was changed and whether the world has had a newer version since.
(defmethod viewer-title ((viewer definition-editor))
  (let ((name (%edited-name viewer))
        (state (%edited-state viewer)))
    (let ((*package* (%edited-package viewer)))
      (format nil "~:[New definition~*~;Edit · ~S~]~@[ · ~A~]" name name state))))

(defun %edited-state (viewer)
  (let ((newer (%newer-definition viewer)))
    (cond ((and (%edited-p viewer) newer) "edited; a newer version is installed")
          ((%edited-p viewer) "edited")
          (newer "a newer version is installed")
          (t nil))))

;;; The definition the world has now under the editor's kind and name, if
;;; it is not the one the text came from: one installed from somewhere
;;; else. Nil while the editor's own install runs.
(defun %newer-definition (viewer)
  (let ((kind (%edited-kind viewer)))
    (and kind
         (not (%install-running-p viewer))
         (let ((now (find-definition (%edited-name viewer) kind)))
           (and now (not (eq now (%edited-definition viewer))) now)))))

;;; The names in its title and text are a person's.
(defmethod viewer-package ((viewer definition-editor)) *package*)

(defmethod viewer-focus-record ((viewer definition-editor)) (%edited-editor viewer))

;;; The page says what was typed, once a character. The frame is drawn
;;; again only when that turns the text from unchanged to changed, or
;;; back: answering true redraws every viewer.
(defmethod viewer-input ((viewer definition-editor) (event edit))
  (let ((edited (not (string= (editor-text (%edited-editor viewer)) (%edited-base viewer)))))
    (unless (eq edited (%edited-p viewer))
      (setf (%edited-p viewer) edited)
      t)))

;;; Closing it with changes not installed asks first (`viewer-close-question`).
(defmethod viewer-close-question ((viewer definition-editor))
  (and (%edited-p viewer)
       (let ((*package* (%edited-package viewer)))
         (format nil "Close without installing the changes~@[ to ~S~]?" (%edited-name viewer)))))

;;; ------------------------------------------------------------------------
;;; Installing

;;; Whether the editor's own install, `(listener . thread)`, is still
;;; running. A listener started again after Stop has forgotten the thread,
;;; and so does this.
(defun %install-running-p (viewer)
  (let ((running (%edited-installing viewer)))
    (and running (cdr running) (eq (cdr running) (%listener-thread (car running))))))

;;; Where an install runs: in the environment's own listener, unless VIEWER
;;; was opened from a call in the debugger's tile (`%edited-mending`) and
;;; that form is still going on. The repair belongs to the form then,
;;; whichever listener it is in: journalled after the form, it would come too
;;; late on a reload, which would retry the call with the function still
;;; broken. Any other text is no part of a form that happens to wait, and
;;; put into it would be replayed with it, before definitions that were
;;; there when it was installed.
(defun %installing-listener (viewer)
  (let ((mending (%edited-mending viewer)))
    (if (and mending (cdr mending)
             (eq (cdr mending) (%listener-thread (car mending)))
             (%desktop-of (car mending)))
        (car mending)
        *listener*)))

;;; Can an install run in LISTENER now: is it free, or does its form wait in
;;; the debugger where a person can see it?
(defun %takes-installs-p (listener)
  (or (not (%listener-busy listener))
      (and (%debugger-waits-p listener) (%desktop-of listener) t)))

(defun %can-install-p (viewer)
  (cond ((%install-running-p viewer)
         (setq %unmet-reason "it is being installed.")
         nil)
        ((not (%installing-listener viewer))
         (setq %unmet-reason "there is no listener to run it in.")
         nil)
        ((not (%takes-installs-p (%installing-listener viewer)))
         (setq %unmet-reason "the listener is running a form.")
         nil)
        ((%blank-p (editor-text (%edited-editor viewer)))
         (setq %unmet-reason "there is nothing to install.")
         nil)
        (t t)))

(define-command (install-definition :applies-to definition-editor :label "Install" :bar t
                                    :keys ((:meta #\Return) (:control #\Return))
                                    :when (%can-install-p v))
    (v)
  "Run this text in the listener, which makes what it defines the world's."
  (%install-edited v))

;;; Run the text as a listener entry, and when it is done, see what it
;;; defined. Every definition the world records is numbered in order
;;; (`%definition-count`), so what the text made is what has a number past
;;; the count taken now; the text is not read here, which would read it
;;; twice, and a person's own defining macro, which this could not
;;; recognise, is found as well as `defun`.
(defun %install-edited (viewer)
  (let* ((text (copy-seq (editor-text (%edited-editor viewer))))
         (count %definition-count)
         (package (%edited-package viewer))
         (listener (%installing-listener viewer))
         (stream (%listener-stream listener))
         (then (lambda () (%install-finished viewer text count))))
    (cond ((%debugger-waits-p listener)
           (%show-edited-status viewer "installing, in the debugger")
           ;; The debugger's `install`: the package, and how many of the
           ;; lines after it are the text.
           (%enter-at-debugger listener
                               (format nil "install ~S ~D~%~A" (package-name package)
                                       (+ 1 (count #\Newline text)) text)
                               (lambda ()
                                 (when (funcall then)
                                   (push (list* (%reserve-journal-number) package text)
                                         (%listener-repairs stream))))))
          (t (%show-edited-status viewer "installing, in the listener")
             (%run-text-in-listener listener text package "from the definition editor" then)))
    (setf (%edited-installing viewer) (cons listener (%listener-thread listener)))))

;;; In the command loop, once the listener has run TEXT. What it made is,
;;; first, a new definition under the editor's kind and name, and
;;; otherwise the first definition it made: text that now defines another
;;; name, or a new definition's first install, makes the editor that
;;; definition's. Answers whether it made one.
(defun %install-finished (viewer text count)
  (setf (%edited-installing viewer) nil)
  (let ((made (%definition-made-since viewer count)))
    (if made
        (progn
          (setf (%edited-definition viewer) made
                (%edited-kind viewer) (definition-kind made)
                (%edited-name viewer) (definition-name made)
                (%edited-base viewer) text
                ;; What was typed while it ran is still a change.
                (%edited-p viewer) (not (string= (editor-text (%edited-editor viewer)) text)))
          (%show-edited-status viewer (format nil "installed: ~(~A~) in ~A, version ~D"
                                              (definition-kind made)
                                              (package-name (%edited-package viewer))
                                              (%version-number made))))
        (%show-edited-status viewer "not installed: the listener shows what happened"))
    (and made t)))

(defun %definition-made-since (viewer count)
  (let ((own (and (%edited-kind viewer)
                  (find-definition (%edited-name viewer) (%edited-kind viewer)))))
    (if (and own (> (definition-number own) count))
        own
        (let ((first nil))
          (maphash (lambda (key definition)
                     (declare (ignore key))
                     (when (and (> (definition-number definition) count)
                                (or (null first)
                                    (< (definition-number definition) (definition-number first))))
                       (setq first definition)))
                   %definitions)
          first))))

;;; Back to the text the world has: of the newer version, if one was
;;; installed from elsewhere, else of the one the editor's text came from.
(define-command (revert-definition :applies-to definition-editor :label "Revert" :bar t
                                   :when (and (not (%install-running-p v))
                                              (or (%edited-p v) (%newer-definition v))))
    (v)
  "Put back the text of the version the world has, giving up the changes made here."
  (let* ((definition (or (%newer-definition v) (%edited-definition v)))
         (text (or (and definition (definition-text definition)) ""))
         (editor (%edited-editor v)))
    (replace-editor-text editor 0 (length (editor-text editor)) text)
    (setf (%edited-definition v) definition
          (%edited-base v) text
          (%edited-p v) nil)
    (%show-edited-status v (%definition-summary v))))

;;; ------------------------------------------------------------------------
;;; Opening one

;;; Whether VIEWER edits the definition of KIND named NAME.
(defun %edits-definition-p (viewer kind name)
  (and (typep viewer 'definition-editor)
       (eq (%edited-kind viewer) kind)
       (equal (%edited-name viewer) name)))

;;; Show an editor for DEFINITION, or for a new definition read in PACKAGE
;;; when DEFINITION is nil; in the command loop. An editor already open on
;;; the definition is given the focus instead of a second being opened. A
;;; new one goes in the layout's slot `:editor`, if the surface has one and
;;; what is in it can give way (an empty slot, or an editor with nothing
;;; left to install and no install running); otherwise beside the tile with
;;; the focus. Answers the editor.
(defun %show-definition-editor (definition &optional package)
  (let ((open (and definition
                   (find-if (lambda (v)
                              (%edits-definition-p v (definition-kind definition)
                                                   (definition-name definition)))
                            (%layout-viewers *surface*)))))
    (if open
        (progn (%focus-viewer open) open)
        (let ((editor (make-instance 'definition-editor :definition definition :package package))
              (slot (%slot-entry :editor)))
          (if (and slot (or (typep (cdr slot) 'empty-slot)
                            (and (typep (cdr slot) 'definition-editor)
                                 (not (%edited-p (cdr slot)))
                                 (not (%install-running-p (cdr slot))))))
              (%place-viewer-in-slot editor :editor)
              (%place-viewer editor))
          editor))))

(define-command (edit-definition :applies-to definition :label "Edit Definition"
                                 :when (definition-text d))
    (d)
  "Open this definition's source in an editor, to change and install."
  (%show-definition-editor d))

(define-command (edit-inspected-definition
                 :applies-to inspector :label "Edit" :bar t
                 :when (%inspected-definition (inspector-object v)))
    (v)
  "Open the source of the definition shown here in an editor, to change and install."
  (%show-definition-editor (%inspected-definition (inspector-object v))))

(define-command (new-definition :applies-to listener :label "New Definition" :bar t) (v)
  "Open an empty editor, for a definition read in the listener's package."
  (%show-definition-editor nil (listener-package v)))

;;; `ed`, CLHS 25.2: in the environment, NIL opens an editor for a new
;;; definition, and a function name the editor of the definition it names:
;;; its function, generic function or macro, or, if it names one other
;;; definition with source, that one. Quokka edits definitions, not files,
;;; so a file's name is an error, as is a name with no source to edit; SBCL
;;; signals an error too when no editor takes the argument.
(defun ed (&optional x)
  (unless *surface*
    (error "There is no editor here: ED needs the environment."))
  (when (stringp x)
    (error "Quokka edits definitions, not files: ~S is not a definition's name." x))
  (let ((definition (and x (%definition-to-edit x)))
        ;; The caller's package, not the command loop's.
        (package *package*))
    (when (and x (not definition))
      (error "~S names no definition with source to edit." x))
    (call-in-command-loop (lambda () (%show-definition-editor definition package)))
    (values)))

(defun %definition-to-edit (name)
  (let ((found (or (find-definition name :function)
                   (find-definition name :generic-function)
                   (find-definition name :macro)
                   (let ((all (remove-if-not #'definition-text (%definitions-to-show name))))
                     (and all (null (cdr all)) (car all))))))
    (and found (definition-text found) found)))
