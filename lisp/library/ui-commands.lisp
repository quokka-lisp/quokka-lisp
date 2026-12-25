;;;; Commands, buttons, menus, and opening viewers (#206, #207, phase 5 step
;;;; E; docs/design.md, *Drawing, commands and redisplay* and *Viewers,
;;;; desktops and layout*).
;;;;
;;;; A **command** is an ordinary function with a little more said about it:
;;;; what it applies to, the label of its button, its keys, whether it is in
;;;; its viewer's command bar, and when it makes sense. Declared once, it is
;;;; reached four ways: its button, its key while its tile has the focus, the
;;;; menu a right press opens, and the command line. This is CLIM's
;;;; arrangement, in which commands are collected into menus by the
;;;; application frame, with the enabling moved onto the command itself
;;;; (`:when`), where CLIM leaves it to the frame.

;;; ------------------------------------------------------------------------
;;; Commands

(defstruct (command (:constructor %make-command))
  ;; The function, which is also the command's name.
  name
  ;; A viewer class, for a command on a viewer; a presentation type, for a
  ;; command on what a presentation shows; nil, for one on nothing.
  applies-to
  label keys bar
  ;; KEYS in the page's names, worked out once (`%page-key-name`).
  page-keys
  ;; Nil, or a function of the object the command applies to that says
  ;; whether it makes sense now, and the form it was made from, which the
  ;; command line shows to say why a command does not apply.
  when when-form
  ;; Nil, or a function of the command's arguments whose value is the
  ;; question to ask before it runs, nil for none (`:confirm`, #303).
  confirm
  ;; Each parameter and its type, `(name type)`.
  arguments
  documentation)

;;; Made anew whenever a command is defined, so that what is kept from the
;;; list of commands (`viewer-commands`, a viewer's keys) is worked out again.
(defvar %commands-epoch (list :commands))

;;; Every command, oldest first. Redefining one replaces it where it was,
;;; so that a warm rebuild, which defines the system's commands again,
;;; leaves the list as it was.
(defvar %commands nil)

;;; `(define-command (name &key applies-to label keys bar when confirm
;;;    documentation) lambda-list body...)`. The first parameter is what the
;;; command applies to: the viewer, or the object of the presentation it
;;; was chosen on. A parameter may be written `(name type)`, CLIM's form,
;;; the type a form evaluated when the command is defined; a command on a
;;; viewer may take a presentation's object as its second (#303). WHEN is a
;;; form in which the parameters are bound, those not yet known nil; so is
;;; CONFIRM, whose value is the question asked before the command runs.
;;; A key is a keyword (`:arrow-right`), a character (`#\n`, `#\Return`),
;;; or a list of modifiers and one of those.
(defmacro define-command (name-and-options lambda-list &body body)
  (let* ((name (if (consp name-and-options) (car name-and-options) name-and-options))
         (options (if (consp name-and-options) (cdr name-and-options) nil))
         (parameters (mapcar (lambda (p) (if (consp p) (car p) p)) lambda-list))
         (first (car parameters))
         (rest (cdr parameters))
         (test (getf options :when))
         (confirm (getf options :confirm)))
    (do ((tail options (cddr tail)))
        ((endp tail))
      (unless (member (car tail) '(:applies-to :label :keys :bar :when :confirm :documentation))
        (error "~S is not an option of define-command" (car tail))))
    `(progn
       (defun ,name ,parameters ,@body)
       (%define-command ',name
                        :applies-to ',(getf options :applies-to)
                        :label ,(getf options :label)
                        :keys ',(getf options :keys)
                        :bar ,(getf options :bar)
                        :when ,(%command-option-function test first rest)
                        :when-form ',test
                        :confirm ,(%command-option-function confirm first rest)
                        ;; Its documentation, or else the body's string,
                        ;; found as `defun` finds one, among the leading
                        ;; declarations, which the help lists (#335).
                        :documentation ,(or (getf options :documentation)
                                            (%body-documentation body))
                        :arguments (list ,@(mapcar (lambda (p)
                                                     (if (consp p)
                                                         `(list ',(car p) ,(cadr p))
                                                         `(list ',p t)))
                                                   lambda-list)))
       ',name)))

;;; A form of a command's arguments as a function of them: those not yet
;;; known when it is asked are nil.
(defun %command-option-function (form first rest)
  (cond ((null form) nil)
        (first `(lambda (,first &optional ,@rest)
                  (declare (ignorable ,first ,@rest))
                  ,form))
        (t `(lambda (&rest ignored) (declare (ignore ignored)) ,form))))

(defun %define-command (name &key applies-to label keys bar when when-form confirm
                                documentation arguments)
  (%check-command-keys name keys)
  (let ((command (%make-command :name name :applies-to applies-to
                                :label (or label (%command-title name))
                                :keys keys :page-keys (mapcar #'%page-key-name keys)
                                :bar bar :when when :when-form when-form :confirm confirm
                                :documentation documentation :arguments arguments))
        (old (member name %commands :key #'command-name)))
    (if old
        (setf (car old) command)
        (setq %commands (append %commands (list command))))
    (setq %commands-epoch (list :commands))
    name))

;;; What `remove-definition` does to a command's definition (#341), with
;;; its function.
(defun %remove-command (name)
  (setq %commands (remove name %commands :key #'command-name)
        %commands-epoch (list :commands)))

;;; A command's `:keys` are a list of keys, each a keyword, a character, or
;;; a list of modifiers ending in one of those. Checked when the command is
;;; defined, so that a mistake is told by what a key is, and not later as
;;; whatever the key's translation stumbled on (#243).
(defun %check-command-keys (name keys)
  (unless (listp keys)
    (error "The :keys of ~S are a list of keys, as in (:keys (:arrow-left)), not ~S."
           name keys))
  (dolist (key keys)
    (unless (%command-key-p key)
      ;; Pieces joined, since a string in the system's source is kept to
      ;; one line: the tests that hold the Lisp reader and printer to the
      ;; Rust ones compare the printed forms line by line.
      (error (concatenate 'string
                          "~S, in the :keys of ~S, is not a key. A key is a keyword such as "
                          ":arrow-right, a character such as #\\n, or a list of the modifiers "
                          ":control, :alt, :shift and :meta ending in one of those, such as "
                          "(:control :s).")
             key name))))

(defun %command-key-p (key)
  (flet ((plain-p (key) (or (keywordp key) (characterp key))))
    (if (consp key)
        (let ((tail (last key)))
          (and (null (cdr tail))
               (plain-p (car tail))
               (every (lambda (modifier) (member modifier '(:control :alt :shift :meta)))
                      (butlast key))))
        (plain-p key))))

;;; The command named NAME, or nil.
(defun find-command (name)
  (%find-command-in name %commands))

;;; The loop written out, with `eq`: every button drawn finds its command
;;; by name, and `find` with `:key` parsed its keywords at every call, so
;;; each command defined made every button in the system dearer (#326).
(defun %find-command-in (name commands)
  (cond ((null commands) nil)
        ((eq (command-name (car commands)) name) (car commands))
        (t (%find-command-in name (cdr commands)))))

;;; A command's name as the command line takes it: STEP-FORWARD is "Step
;;; Forward".
(defun %command-title (name)
  (substitute #\Space #\- (string-capitalize (symbol-name name))))

;;; Does the command take more than what it applies to? Such a command is
;;; run from the command line, which asks for the rest; a button, a key or
;;; a menu has nothing to give it.
(defun %single-argument-p (command)
  (null (cdr (command-arguments command))))

;;; Is COMMAND one of its viewer's bar commands? A button runs a command on
;;; the viewer alone, so one that takes more has no button (#303).
(defun %bar-command-p (command)
  (and (command-bar command) (%single-argument-p command)))

;;; The names of the bar's commands that are shown only while they apply:
;;; none in the environment, where a button that does not apply is there and
;;; says why. An exported application's tile, often the only one, would
;;; show a *Close* that never applies (`application.lisp`, #329).
(defvar %shown-while-they-apply nil)

;;; Does COMMAND apply to a viewer of a class?
(defun %viewer-command-p (command)
  (let ((class (and (symbolp (command-applies-to command))
                    (command-applies-to command)
                    (find-class (command-applies-to command) nil))))
    (and class (member (find-class 'viewer) (%class-ancestors class)) t)))

(defun %class-ancestors (class)
  (unless (%class-finalized-p class) (finalize-inheritance class))
  (%class-precedence-list class))

;;; The commands for VIEWER: those whose class it is of, the most specific
;;; class first, and in the order they were defined within a class.
;;; Asked after every event, for every frame and key, and the answer
;;; changes only when a command is defined or a class changes, so it is kept
;;; for each class with both epochs (#169).
(defvar %class-commands (make-hash-table :test 'eq))

(defmethod viewer-commands ((viewer viewer))
  (let* ((class (class-of viewer))
         (kept (gethash class %class-commands)))
    (if (and kept (eq (car kept) %commands-epoch) (eq (cadr kept) %dispatch-epoch))
        (cddr kept)
        ;; Both epochs are read before the commands are found (#254).
        (let* ((commands-epoch %commands-epoch)
               (epoch %dispatch-epoch)
               (commands (%compute-viewer-commands class)))
          (setf (gethash class %class-commands)
                (list* commands-epoch epoch commands))
          commands))))

(defun %compute-viewer-commands (class)
  (let ((precedence (%class-ancestors class))
        (ranked nil))
    (dolist (command %commands)
      (when (%viewer-command-p command)
        (let ((at (position (find-class (command-applies-to command)) precedence)))
          (when at (push (cons at command) ranked)))))
    (mapcar #'cdr (stable-sort (nreverse ranked) #'< :key #'car))))

;;; Why a command's `:when` said no, when it knows better than "the form
;;; is false": `viewer-fields-valid-p` leaves the first complaint here.
(defvar %unmet-reason nil)

;;; Does COMMAND make sense for OBJECT, and the ARGUMENTS after it, now? A
;;; `:when` that signals says no, and leaves what it signalled as the
;;; reason: a beginner whose `:when` calls a misspelt function saw a dead
;;; button and nothing more (#239).
(defun %command-enabled-p (command object &optional arguments)
  (let ((test (command-when command)))
    (or (null test)
        (handler-case (and (apply test object arguments) t)
          (error (condition)
            (setq %unmet-reason (%when-signalled command condition))
            nil)))))

;;; The reason a `:when` that signalled CONDITION gives: the form, and the
;;; condition's report, or its type if the report signals too.
(defun %when-signalled (command condition)
  (format nil "~A could not be asked: ~A"
          (%command-when-text command)
          (or (ignore-errors (princ-to-string condition)) (type-of condition))))

;;; COMMAND's `:when` form as it was written, in its own package.
(defun %command-when-text (command)
  (let ((*package* (or (symbol-package (command-name command)) *package*)))
    (prin1-to-string (command-when-form command))))

;;; Whether COMMAND makes sense for OBJECT now, and if not, the reason its
;;; `:when` left (`viewer-fields-valid-p` leaves one), or nil. The frame
;;; asks this of every bar command at every redisplay, so it formats
;;; nothing: building the sentence here took a frame's redisplay from
;;; 5,184 steps to 81,686 (#302).
(defun %command-state (command object &optional arguments)
  (let ((%unmet-reason nil))
    (if (%command-enabled-p command object arguments)
        (values t nil)
        (values nil %unmet-reason))))

;;; Why COMMAND does not apply, as the command line says it and a button's
;;; hover text shows it (#302): REASON, the one its `:when` left, or else
;;; the form that was false.
(defun %command-why (command reason)
  (format nil "~A does not apply now: ~A"
          (%command-title (command-name command))
          (or reason (format nil "~A is false." (%command-when-text command)))))

;;; Run COMMAND on OBJECT and the ARGUMENTS after it, if it makes sense;
;;; whether it ran, or asked first. A command with `:confirm` is not run
;;; when asked for, since nothing may wait (rule 4): a question is shown,
;;; and its first button runs it (#303).
(defun %run-command-on (command object &optional arguments)
  (when (%command-enabled-p command object arguments)
    (let ((question (and (command-confirm command)
                         (apply (command-confirm command) object arguments))))
      (if question
          (%ask-to-confirm command object arguments question)
          (%call-command command object arguments)))
    t))

(defun %call-command (command object arguments)
  ;; An error in a command run on a viewer is that viewer's, wherever the
  ;; command was asked for: the command line, a menu, a key (#232).
  (let ((%erring-viewer (if (typep object 'viewer) object %erring-viewer)))
    (if (command-arguments command)
        (apply (command-name command) object arguments)
        (funcall (command-name command)))))

;;; ------------------------------------------------------------------------
;;; Buttons

;;; A button: a label, whether it applies (`:enabled`), and what pressing
;;; it does, a function in a slot of its own, since a function cannot cross
;;; to the page. The page draws a button and sends `(:click :target id)`.
(defclass button-record (output-record)
  ((action :initarg :action :reader %button-action)))
(defmethod record-kind ((record button-record)) :button)

(defun %make-button (label enabled action &optional key)
  (make-instance 'button-record :key key :action action
                                :properties (list :label label :enabled (if enabled t nil))))

;;; A button for COMMAND on OBJECT. Keyed by the command, so that a button
;;; keeps its number when the buttons before it change. ENABLED is whether
;;; it applies, if already known, with REASON as `%command-state` answers
;;; it; or `:ask`. A button that does not apply says why (`:why`), which
;;; the page shows when the pointer rests on it (#302).
(defun %command-button-record (command object &optional label (enabled :ask) reason arguments)
  (multiple-value-bind (enabled reason)
      (if (eq enabled :ask) (%command-state command object arguments) (values enabled reason))
    (let ((why (if enabled nil (%command-why command reason)))
          (button (%make-button (or label (command-label command))
                                enabled
                                (lambda () (%run-command-on command object arguments))
                                (command-name command))))
      (when why
        (setf (record-properties button)
              (append (record-properties button) (list :why why))))
      button)))

;;; A button for a command given fewer arguments than it takes: pressing it
;;; asks for the rest on the command line, as typing its name there does
;;; (#327), so that *New System* can have a button although it needs a
;;; name. Whether it applies is asked with the arguments not yet known as
;;; nil, as a command's `:when` is asked while the line waits.
(defun %asking-button-record (command object label arguments)
  (multiple-value-bind (enabled reason) (%command-state command object arguments)
    (let ((button (%make-button (or label (command-label command))
                                enabled
                                (lambda () (%ask-on-command-line (cons command (cons object arguments))))
                                (command-name command))))
      (unless enabled
        (setf (record-properties button)
              (append (record-properties button)
                      (list :why (%command-why command reason)))))
      button)))

;;; A click on a button presses it, if it applies.
(defun %click (target)
  (when (and (typep target 'button-record) (record-property target :enabled))
    (funcall (%button-action target))
    t))

;;; Put a button for the command NAME in what STREAM writes to, for a
;;; button that belongs inside a viewer's contents rather than in its
;;; command bar. OBJECT is what the command applies to: by default, the
;;; viewer being drawn.
;;; `(command-button stream 'edit-card card)`: ARGUMENTS are the command's,
;;; after the viewer for a command on a viewer, and all of them for one on
;;; a presentation type, so the call reads as a call of the command, which
;;; is what pressing the button is (#303). Given fewer, the button asks
;;; for the rest on the command line (#327). NAME may be `(name :label
;;; "Open")`, as `define-command` names its options.
(defun command-button (stream name &rest arguments)
  (let* ((label (and (consp name) (getf (cdr name) :label)))
         (name (if (consp name) (car name) name))
         (command (or (find-command name) (error "there is no command named ~S" name)))
         (target (stream-record-stream (if (member stream '(t nil)) *standard-output* stream)))
         (on-viewer (or (%viewer-command-p command) (null arguments)))
         (object (if on-viewer %drawing-viewer (car arguments)))
         (arguments (if on-viewer arguments (cdr arguments)))
         (takes (length (command-arguments command)))
         (given (+ 1 (length arguments))))
    (unless target (error "~S cannot show a button" stream))
    (when (> given (max 1 takes))
      (error "~A takes ~D argument~:P after what it applies to, not ~D"
             (%command-title name) (max 0 (- takes 1)) (- given 1)))
    (add-record (stream-container target)
                (if (< given takes)
                    (%asking-button-record command object label arguments)
                    (%command-button-record command object label :ask nil arguments)))
    (setf (%stream-current target) nil)
    name))

;;; ------------------------------------------------------------------------
;;; The frame

;;; The default frame: the title, then a button for each command in the
;;; viewer's command bar, the window's own decorations last. Drawn from the
;;; frame's cache value when the default one was just worked out (it holds
;;; the title and whether each command applies), so neither is asked twice.
(defmethod display-viewer-frame ((viewer viewer) stream)
  (let* ((value (if (eq (car %frame-value) viewer) (cdr %frame-value) nil))
         (frame (stream-container stream)))
    (add-record frame (%text-record (if value (car value) (%title-text (viewer-title viewer)))
                                    :title t))
    (dolist (command (viewer-commands viewer))
      (when (%bar-command-p command)
        (let ((state (and value (member (command-name command) (cdr value)))))
          ;; Made in a function of its own: a closure made here would
          ;; share `dolist`'s one variable and find it nil when clicked.
          (when (or state
                    (not (%member-eq (command-name command) %shown-while-they-apply))
                    (%command-state command viewer))
            (add-record frame (%command-button-record command viewer nil
                                                      (if state (third state) :ask)
                                                      (and state (fourth state))))))))))

;;; A title as text: a string as it is, anything else as `princ` writes it.
(defun %title-text (title)
  (if (stringp title) title (princ-to-string title)))

;;; The title, and each bar command with whether it applies now and, if
;;; not, the reason its `:when` left.
(defmethod viewer-frame-cache-value ((viewer viewer))
  (cons (%title-text (viewer-title viewer))
        (%bar-command-states (viewer-commands viewer) viewer)))

;;; For each of COMMANDS in the bar, its name, label, whether it applies
;;; and why not, one list. The loop written out: it runs for every visible
;;; viewer after every event, over every command a viewer has, and `mapcan`
;;; with a closure cost each command that is not in the bar as much as
;;; drawing a button (#326, when four commands on the desktops came).
(defun %bar-command-states (commands viewer)
  (cond ((null commands) nil)
        ((%bar-command-p (car commands))
         (let ((command (car commands)))
           (multiple-value-bind (enabled reason) (%command-state command viewer)
             (if (and (not enabled)
                      (%member-eq (command-name command) %shown-while-they-apply))
                 (%bar-command-states (cdr commands) viewer)
                 (list* (command-name command) (command-label command) enabled reason
                        (%bar-command-states (cdr commands) viewer))))))
        (t (%bar-command-states (cdr commands) viewer))))

;;; A viewer whose frame only the two default methods above draw. Its cache
;;; value is the title and the bar commands' states, and its frame records
;;; are the title and a button each; so when the commands' part of the value
;;; is unchanged, the title is the only thing that changed, and
;;; `%redisplay-frame` gives the title record its new text instead of making
;;; and reconciling the whole frame again (#169: a key at the Tower of Hanoi
;;; changes the title, "move 3 of 15", and nothing else in the frame; making
;;; the frame again was over a quarter of what a key cost). The methods are
;;; found right after their `defmethod`s, so a rebuild takes the ones it just
;;; defined; whether a class has only these is kept with the dispatch epoch.
(defvar %default-frame-methods nil)
(setq %default-frame-methods
      (list (find-method #'display-viewer-frame nil (list (find-class 'viewer) (find-class t)))
            (find-method #'viewer-frame-cache-value nil (list (find-class 'viewer)))))

(defvar %default-frame-classes nil)  ; (epoch . ((class . answer) ...))

(defun %default-frame-p (viewer)
  (let ((class (class-of viewer))
        (kept %default-frame-classes)
        (epoch %dispatch-epoch))
    (unless (eq (car kept) epoch)
      (setq kept (list epoch))
      (setq %default-frame-classes kept))
    ;; The answer goes into the list of the epoch read before it was worked
    ;; out (#254), which is dropped if the epoch has moved since.
    (let ((entry (assoc class (cdr kept) :test #'eq)))
      (if entry
          (cdr entry)
          (let ((answer (and (every (lambda (m) (%member-eq m %default-frame-methods))
                                    (compute-applicable-methods #'display-viewer-frame
                                                                (list viewer nil)))
                             (every (lambda (m) (%member-eq m %default-frame-methods))
                                    (compute-applicable-methods #'viewer-frame-cache-value
                                                                (list viewer))))))
            (push (cons class answer) (cdr kept))
            answer)))))

;;; Bring a frame the default methods drew (`%default-frame-p`) from the
;;; cache value OLD to NEW in place, when the same commands are in the bar
;;; under the same labels: the title record gets the new title and a
;;; button whose command now applies, or no longer does, its new state.
;;; False, having changed nothing, when the frame's records are not the
;;; ones those methods make, and then the frame is made again.
(defun %refresh-frame (frame old new)
  (let* ((children (%record-children frame))
         (count (length children))
         (title (and (plusp count) (aref children 0))))
    ;; By the records' own properties, not `typep`, which looks the class
    ;; up by name each time: only the title has `:title`, and the default
    ;; frame keys only its buttons by command name.
    (when (and title
               (getf (record-properties title) :title)
               (stringp (car new))
               (%same-bar-p (cdr old) (cdr new))
               (%bar-buttons-p children count (cdr new)))
      (unless (string= (car new) (car old))
        (%replace-text title (car new)))
      ;; Each command's state is four elements, `(name label applies
      ;; reason)`: the walks stepped three, as before #302 gave each its
      ;; reason, so with two bar commands they read one's reason as the
      ;; next one's name, found no button, and made the frame again (#310).
      ;; The old states are walked beside the new, which name the same
      ;; commands in the same order (`%same-bar-p`).
      (do ((states (cdr new) (nthcdr 4 states))
           (olds (cdr old) (nthcdr 4 olds)))
          ((null states) t)
        (let* ((button (%bar-button children count (first states)))
               (enabled (if (third states) t nil))
               (changed (not (eq enabled (record-property button :enabled)))))
          (when changed
            (setf (record-property button :enabled) enabled))
          ;; What the page shows when the pointer rests on a button that
          ;; does not apply, as `%command-button-record` gives it. Made
          ;; only when the state or its reason changed: the sentence is a
          ;; `format`, and at the puzzle Back or Forward goes on not
          ;; applying for many keys running.
          (when (or changed (not (equal (fourth states) (fourth olds))))
            (%set-button-why button (first states) enabled (fourth states))))))))

;;; Give BUTTON, the bar's button for the command named NAME, the hover
;;; text of its state: why it does not apply, or none.
(defun %set-button-why (button name enabled reason)
  (let ((why (if enabled nil (%command-why (find-command name) reason))))
    (unless (equal why (record-property button :why))
      (setf (record-property button :why) why))))

;;; Whether two bars' states, `(name label applies reason ...)`, name the
;;; same commands with the same labels.
(defun %same-bar-p (old new)
  (cond ((null old) (null new))
        ((null new) nil)
        (t (and (eq (first old) (first new))
                (equal (second old) (second new))
                (%same-bar-p (nthcdr 4 old) (nthcdr 4 new))))))

;;; Whether the frame's CHILDREN have a button for every command in STATES.
(defun %bar-buttons-p (children count states)
  (or (null states)
      (and (%bar-button children count (first states))
           (%bar-buttons-p children count (nthcdr 4 states)))))

;;; The button among CHILDREN for the command NAME: the default frame keys
;;; each button by its command (`%command-button-record`).
(defun %bar-button (children count name)
  (do ((i 1 (+ i 1)))
      ((>= i count) nil)
    (let ((child (aref children i)))
      (when (eq (record-key child) name)
        (return child)))))

;;; ------------------------------------------------------------------------
;;; Keys
;;;
;;; A command's key is the keyword an event carries (`:arrow-right`), or a
;;; list of modifiers and a key (`(:control :s)`). The page cannot ask the
;;; world whether it wants a key before the browser acts on it, so a tile
;;; announces its viewer's keys in advance, in the page's names
;;; (`"ArrowRight"`, `"Control+s"`), as an editor announces its own
;;; (`docs/display.md`, decision 5).

;;; KEY in the page's names.
(defun %page-key-name (key)
  (let ((modifiers (if (consp key) (butlast key) nil))
        (key (if (consp key) (car (last key)) key)))
    (concatenate 'string (%modifier-prefix modifiers) (%page-key key))))

;;; The page's name for a key held with MODIFIERS starts with them, in this
;;; order whatever order they were given in: `Control+Alt+Shift+Meta+`. The
;;; page builds the same prefix from an event (`keyName` in `renderer.js`),
;;; and `smoke-wasm.mjs` holds the two to one order (#243).
(defun %modifier-prefix (modifiers)
  (if (null modifiers)
      ""
      (concatenate 'string
                   (if (member :control modifiers) "Control+" "")
                   (if (member :alt modifiers) "Alt+" "")
                   (if (member :shift modifiers) "Shift+" "")
                   (if (member :meta modifiers) "Meta+" ""))))

;;; :ARROW-RIGHT → "ArrowRight", :ENTER → "Enter", :A → "a", :SPACE → " ".
;;; A character is the key that types it, as CLIM's gestures allow: #\n is
;;; "n", and Return, Newline, Escape, Tab, Space, Backspace and Rubout are
;;; the keys of those names (#269).
(defun %page-key (key)
  (if (characterp key)
      (case (char-code key)
        ((13 10) "Enter")
        (27 "Escape")
        (9 "Tab")
        (32 " ")
        (8 "Backspace")
        (127 "Delete")
        (t (string key)))
      (let ((name (symbol-name key)))
        (cond ((= (length name) 1) (string-downcase name))
              ((string= name "SPACE") " ")
              (t (remove #\- (string-capitalize name)))))))

;;; The keys VIEWER's commands want, in the page's names. Asked after every
;;; event, and the answer changes only when a command is defined, so it is
;;; kept for each class until one is (`%commands-epoch`, a fresh cons).
(defvar %key-names (make-hash-table :test 'eq))

(defun %viewer-key-names (viewer)
  (let ((kept (gethash (class-of viewer) %key-names)))
    (if (and kept (eq (car kept) %commands-epoch))
        (cdr kept)
        (let ((names nil)
              (commands-epoch %commands-epoch))
          (dolist (command (viewer-commands viewer))
            (when (%single-argument-p command)
              (dolist (key (command-page-keys command))
                (pushnew key names :test #'string=))))
          (setq names (nreverse names))
          (setf (gethash (class-of viewer) %key-names) (cons commands-epoch names))
          names))))

;;; An event's key in the page's names: the key itself when no modifier is
;;; held, as nearly always.
(defun %event-key-name (event)
  (let ((key (event-key event))
        (modifiers (event-modifiers event)))
    (and (stringp key)
         (if (null modifiers)
             key
             (concatenate 'string (%modifier-prefix modifiers) key)))))

;;; A key VIEWER did not use goes to the first of its commands bound to it;
;;; one that does not apply now does nothing. Whether a command had it.
(defun %run-key-command (viewer event)
  (let ((name (%event-key-name event)))
    (when name
      (dolist (command (viewer-commands viewer) nil)
        (when (and (%single-argument-p command)
                   (member name (command-page-keys command) :test #'string=))
          (%run-command-on command viewer)
          (return t))))))

;;; ------------------------------------------------------------------------
;;; The menu a right press opens

;;; A menu: a heading and buttons, put in the tile and shown by the page
;;; where the pointer was. One is open at a time.
(defclass menu-record (block-record) ())
(defmethod record-kind ((record menu-record)) :menu)

(defvar %open-menu nil)

(defun %close-menu ()
  (when %open-menu
    (remove-record %open-menu)
    (setq %open-menu nil)))

;;; Any press, click or key closes the menu, unless it was in the menu.
(defun %close-menu-unless-in (target)
  (when (and %open-menu (not (%record-within-p target %open-menu)))
    (%close-menu)))

;;; Open a menu in VIEWER's tile: HEADING, then a button for each of
;;; CALLS, each a command and every argument it takes, `(command object
;;; argument...)`, then EXTRA, buttons of the platform's own.
(defun %open-command-menu (viewer heading calls &optional extra)
  (let ((%record-drawer nil))
    (%show-menu viewer heading
                (append (mapcar (lambda (call)
                                  (%command-button-record (first call) (second call)
                                                          nil :ask nil (cddr call)))
                                calls)
                        extra))))

;;; Show a menu in VIEWER's tile, closing any other: HEADING, then BUTTONS,
;;; each of which closes the menu before it does what it does. PROPERTIES
;;; are the menu's, such as an `:anchor`. Whoever makes the buttons binds
;;; `%record-drawer` to nil, since no program drew them.
(defun %show-menu (viewer heading buttons &optional properties)
  (%close-menu)
  (let* ((%record-drawer nil)
         (menu (make-instance 'menu-record :properties properties)))
    (add-record menu (%text-record heading :title t))
    (dolist (button buttons)
      (let ((run (%button-action button)))
        (setf (slot-value button 'action) (lambda () (%close-menu) (funcall run))))
      (add-record menu button))
    (add-record (viewer-tile viewer) menu)
    (setq %open-menu menu)))

;;; What can be done with PRESENTATION, pressed in VIEWER, as calls: each
;;; command on its type, and each command on a viewer whose second
;;; parameter takes it, run on the viewer it is in if that is of the
;;; command's class, else on the first tile of that class (#303). This is
;;; CLIM's presentation-to-command translator, with the frame's command
;;; table replaced by the open viewers.
(defun %presentation-calls (presentation viewer)
  (let ((object (presentation-object presentation))
        (calls nil))
    (dolist (command %commands (nreverse calls))
      (let ((parameters (command-arguments command)))
        (cond ((null (command-applies-to command)))
              ((%viewer-command-p command)
               (when (and (cdr parameters) (null (cddr parameters))
                          (%presentation-matches-p presentation (second (second parameters))))
                 (let* ((class (command-applies-to command))
                        (on (cond ((typep viewer class) viewer)
                                  ((typep %focused-viewer class) %focused-viewer)
                                  (t (find-if (lambda (v) (typep v class)) (%tile-viewers))))))
                   (when on (push (list command on object) calls)))))
              ((and (%single-argument-p command)
                    (%presentation-matches-p presentation (command-applies-to command)))
               (push (list command object) calls)))))))

;;; ------------------------------------------------------------------------
;;; Asking first (#303)

;;; A question over a viewer, `:confirm`'s: its text, then a button that
;;; runs the command and one that does not. One is open at a time; a press
;;; outside it, or Escape, which the page sends as a click on its last
;;; button, gives it up. Its first button has the focus, so Enter answers
;;; yes, as on the web.
(defclass dialog-record (block-record) ())
(defmethod record-kind ((record dialog-record)) :dialog)

(defvar %open-dialog nil)

(defun %close-dialog ()
  (when %open-dialog
    (remove-record %open-dialog)
    (setq %open-dialog nil)))

(defun %close-dialog-unless-in (target)
  (when (and %open-dialog (not (%record-within-p target %open-dialog)))
    (%close-dialog)))

(defun %ask-to-confirm (command object arguments question)
  (%close-menu)
  (%close-dialog)
  (let* ((viewer (if (typep object 'viewer) object %focused-viewer))
         (%record-drawer nil)
         (dialog (make-instance 'dialog-record))
         (yes (%make-button (command-label command) t
                            (lambda ()
                              (%close-dialog)
                              (when (%command-enabled-p command object arguments)
                                (%call-command command object arguments)))
                            :yes))
         (text (if (stringp question) question (princ-to-string question))))
    (add-record dialog (%text-record text :title t))
    (add-record dialog yes)
    (add-record dialog (%make-button "Cancel" t (lambda () (%close-dialog)) :no))
    (add-record (viewer-tile viewer) dialog)
    (setq %open-dialog dialog)
    (focus-record yes)
    dialog))

;;; What the platform does with a press: a right press over a presentation
;;; opens the menu of what can be done with its object, and elsewhere in a
;;; viewer the menu of the viewer's commands; either ends with *Show the
;;; code that drew this* when a program drew what was pressed. Whether it
;;; did.
(defun %platform-pointer (event viewer)
  (when (and viewer (eql (event-button event) 2))
    (let ((presentation (event-presentation event))
          (extra (let ((%record-drawer nil))
                   (%show-code-buttons (event-target event)))))
      (if presentation
          (%open-command-menu viewer
                              (%type-heading (presentation-type presentation))
                              (%presentation-calls presentation viewer)
                              extra)
          (%open-command-menu viewer (format nil "~A" (viewer-title viewer))
                              (mapcan (lambda (command)
                                        (if (%single-argument-p command)
                                            (list (list command viewer))
                                            nil))
                                      (viewer-commands viewer))
                              extra))
      t)))

;;; *Show the code that drew this* (design, *Point at anything*; decision 7
;;; in `docs/display.md`): every record keeps the function that drew it,
;;; and the menu offers that function's definition in the inspector, which
;;; shows its source. A list of the one button, or none when nothing a
;;; program defined drew RECORD: the platform's own records (a frame, a
;;; menu) keep no function, and a function typed in before the world kept
;;; definitions has none to show.
(defun %show-code-buttons (record)
  (let ((definition (and %inspect-function (%drawing-definition record))))
    (if definition
        (list (%make-button "Show the code that drew this" t
                            (lambda () (funcall %inspect-function definition))))
        nil)))

;;; The definition of the function that drew RECORD, or of the nearest
;;; record around it that something drew, if the world has one. A method's
;;; function is named as SBCL names it, `(:method name qualifier...
;;; specializers)`, and its definition by `(name qualifiers specializers)`
;;; (`definitions.lisp`).
(defun %drawing-definition (record)
  (cond ((null record) nil)
        ((null (record-drawn-by record)) (%drawing-definition (record-parent record)))
        (t (let ((name (%function-name (record-drawn-by record))))
             (cond ((and (consp name) (eq (car name) :method) (consp (cdr name)))
                    (find-definition (list (second name) (butlast (cddr name))
                                           (car (last name)))
                                     :method))
                   ((or (symbolp name)
                        (and (consp name) (eq (car name) 'setf)))
                    (and name (find-definition name :function)))
                   (t nil))))))

(defun %type-heading (type)
  (let ((*package* (find-package "KEYWORD")))
    (string-downcase (princ-to-string type))))

;;; ------------------------------------------------------------------------
;;; Sizes

;;; The page says how big a tile is now; nothing is drawn again for it
;;; unless its viewer has a method for `resize` that says it used it.
(defun %note-size (target event)
  (when (typep target 'tile-record)
    (setf (%tile-width target) (event-width event)
          (%tile-height target) (event-height event)))
  nil)

;;; ------------------------------------------------------------------------
;;; Viewers of your own (#207)

;;; `(define-viewer name (superclass...) (slot...) option...)`: a class whose
;;; first superclass is `viewer`, and one method on the viewer protocol for
;;; each option. Nothing more, so that `macroexpand-1` shows a beginner the
;;; CLOS underneath (docs/design.md, *define-viewer*).
(defmacro define-viewer (name superclasses slots &rest options)
  (let ((v (intern "V" *package*))
        (class-options nil)
        (methods nil))
    (dolist (option options)
      (unless (consp option) (error "~S is not an option of define-viewer" option))
      (let ((value (cadr option)))
        (case (car option)
          (:minimum-size
           (push `(defmethod viewer-minimum-size ((,v ,name)) (values ,@(cdr option))) methods))
          (:title (push `(defmethod viewer-title ((,v ,name)) ,value) methods))
          (:display-time (push `(defmethod viewer-display-time ((,v ,name)) ,value) methods))
          ((:documentation :default-initargs) (push option class-options))
          (t (error "~S is not an option of define-viewer" (car option))))))
    ;; The value is the viewer's name, as `defclass` answers its class and
    ;; `defun` its name, not whatever the last option's method was (#243).
    `(progn (defclass ,name (viewer ,@superclasses) ,slots ,@(nreverse class-options))
            ,@(nreverse methods)
            ',name)))

;;; Open VIEWER, or a new viewer of class VIEWER made with INITARGS, on the
;;; surface: the tile with the focus is split along its longer side and the
;;; viewer put in the new half, with the focus; or, given SLOT, put in the
;;; slot of that name of a layout on the surface, in place of what is there
;;; (`ui-layouts.lisp`, #304). Without SLOT, a viewer whose class names a
;;; slot (`viewer-preferred-slot`, an inspector `:tools`) goes into it when
;;; the surface has one (#326). SLOT is not an initarg of the viewer. Made
;;; where it is called, placed by the command loop (#149); a slot that is on
;;; no layout is the caller's error. Answers the viewer.
(defun open-viewer (viewer &rest initargs &key slot &allow-other-keys)
  (when (and slot (not (%slot-entry slot)))
    (error "There is no slot ~S on the surface." slot))
  (let ((viewer (if (typep viewer 'viewer)
                    viewer
                    (apply #'make-instance viewer
                           (do ((tail initargs (cddr tail))
                                (kept nil))
                               ((endp tail) (nreverse kept))
                             (unless (eq (car tail) :slot)
                               (push (car tail) kept)
                               (push (cadr tail) kept)))))))
    (call-in-command-loop (lambda ()
                            (let ((slot (or slot
                                            (let ((preferred (viewer-preferred-slot viewer)))
                                              (and preferred (%slot-entry preferred)
                                                   preferred)))))
                              (if slot
                                  (%place-viewer-in-slot viewer slot)
                                  (%place-viewer viewer)))))
    viewer))

(defun %place-viewer (viewer)
  (unless (member viewer (%layout-viewers *surface*))
    (let ((beside (if (member %focused-viewer (%tile-viewers))
                      %focused-viewer
                      (car (last (%tile-viewers))))))
      (setq %zoomed nil)
      (set-layout (if beside
                      (%layout-replacing *surface* beside
                                         (list :split (%longer-side beside)
                                               (list 1 beside) (list 1 viewer)))
                      viewer))))
  (%focus-viewer viewer)
  viewer)

;;; Which way to split a viewer: side by side if it is at least as wide as
;;; it is high, or its size is not known.
(defun %longer-side (viewer)
  (let ((width (%tile-width (viewer-tile viewer)))
        (height (%tile-height (viewer-tile viewer))))
    (if (and width height (< width height)) :vertical :horizontal)))

;;; Give VIEWER the focus, on the page too.
(defun %focus-viewer (viewer)
  (let ((tile (viewer-tile viewer)))
    (setq %focused-viewer viewer
          %focused-record tile)
    (when (member viewer (%layout-viewers *surface*)) (setq %command-target viewer))
    ;; Which record within the tile is chosen when the page is told, after
    ;; the viewer has drawn: its first field, say (#302).
    (%queue-message (lambda ()
                      (let ((record (if (eq %focused-viewer viewer)
                                        (viewer-focus-record viewer)
                                        tile)))
                        (cond ((not (%record-shown record)) nil)
                              (t (when (eq %focused-viewer viewer)
                                   (setq %focused-record record))
                                 (list :focus (record-id record)))))))))

;;; Take VIEWER off the surface. A generic function, whose default simply
;;; closes: an application that holds unsaved work specialises it, or makes
;;; the commands that would close the viewer not apply (decided with #128:
;;; unsaved work is the application's policy, not the platform's).
(defgeneric close-viewer (viewer))
;;; In the command loop, whoever calls it (#234): the least specific
;;; `:around`, so an application's primary methods run there; an `:around`
;;; method of its own, being more specific, runs first, where it was
;;; called.
(defmethod close-viewer :around ((viewer viewer))
  (%in-command-loop (lambda () (call-next-method))))
(defmethod close-viewer ((viewer viewer))
  ;; A viewer in a layout's slot leaves the slot empty, which keeps the
  ;; focus; any other takes its tile away (#304).
  (let ((empty (%take-off-surface viewer)))
    (when (eq %focused-viewer viewer)
      (let ((next (or empty (car (%tile-viewers)))))
        (setq %focused-viewer nil)
        (when next (%focus-viewer next)))))
  viewer)

;;; What *Close* asks before it closes VIEWER, as `:confirm` asks (#303),
;;; or nil to close at once, the default. The platform's mechanism for
;;; unsaved work, as `close-viewer` is: whether there is any, and how to put
;;; it, is the application's (#128); the definition editor asks when its
;;; text has changes not installed (#324). A program that calls
;;; `close-viewer` itself is not asked.
(defgeneric viewer-close-question (viewer))
(defmethod viewer-close-question ((viewer viewer)) nil)

;;; The viewer *Split* puts in the other half: the environment says which
;;; (the listener, `listener.lisp`), since the platform knows no viewer.
(defvar *split-viewer-class* nil)

;;; ------------------------------------------------------------------------
;;; The window's own commands: every operation on a tile is a command
;;; (docs/design.md, *Viewers, desktops and layout*, input rule 1), so each
;;; is a decoration in the frame and also a key, a menu entry and a
;;; command-line command.

(define-command (zoom-tile :applies-to viewer :label "Zoom" :bar t
                           :when (or (eq %zoomed v) (consp *surface*)))
    (v)
  "Fill the surface with this tile, or put it back where it was."
  (%set-zoom (if (eq %zoomed v) nil v)))

(define-command (split-tile :applies-to viewer :label "Split" :bar t
                            :when *split-viewer-class*)
    (v)
  "Split this tile, with a new viewer in the other half."
  (setq %focused-viewer v)
  (%place-viewer (make-instance *split-viewer-class*)))

(define-command (close-tile :applies-to viewer :label "Close" :bar t
                            :when (%closable-p v) :confirm (viewer-close-question v))
    (v)
  "Close this tile; the last one stays, and a slot is left empty."
  (close-viewer v))

;;; The keyboard alone reaches every tile (#241): F6 and Shift-F6, the keys
;;; browsers and desktops use to move between the panes of a window
;;; (Ctrl-Tab is the browser's own).
(define-command (next-tile :applies-to viewer :keys (:f6)) (v)
  "Give the focus to the next tile."
  (%focus-tile-after v 1))

(define-command (previous-tile :applies-to viewer :keys ((:shift :f6))) (v)
  "Give the focus to the tile before this one."
  (%focus-tile-after v -1))

(defun %focus-tile-after (viewer step)
  (let* ((tiles (%tile-viewers))
         (at (or (position viewer tiles) 0))
         (next (nth (mod (+ at step) (length tiles)) tiles)))
    (when next
      (setq %focused-viewer next
            %command-target next)
      (focus-record (viewer-focus-record next)))))

;;; ------------------------------------------------------------------------
;;; The command line (#206, decision 8)
;;;
;;; Genera's command processor, small: an editor docked at the bottom of the
;;; surface, outside the tree of tiles. A command is typed by its name,
;;; `Step Forward`, or enough of its name to tell it from the others, and
;;; runs on the viewer that last had the focus among the tiles. One that
;;; does not apply says why, with its `:when` form. A command on a
;;; presentation type asks for its object, and the next click on a
;;; presentation of that type supplies it: CLIM's `accept`, without a
;;; process waiting inside it, since in a browser nothing may wait (rule 4).

(defclass command-line (viewer)
  ((editor :accessor %command-line-editor)
   ;; The text record under the editor where the command line answers.
   (answer :accessor %command-line-answer)
   ;; A command waiting for presentations to be clicked, `(command
   ;; argument...)` with the arguments given so far, or nil.
   (pending :initform nil :accessor %command-line-pending))
  (:default-initargs :display-time nil :title "Command line"))

(defmethod initialize-instance :after ((line command-line) &key)
  (let ((editor (make-instance 'editor-record :properties (list :keys '("Enter" "Escape"))))
        (row (make-block-record :layout :row))
        (prompt (make-block-record :ink +dim+ :style (make-text-style :fixed nil nil)))
        (answer (make-instance 'text-record :properties (list :ink +dim+ :note t))))
    (add-record prompt (%text-record "Command: "))
    (add-record row prompt)
    (add-record row editor)
    ;; *Help* beside it, for the list of what can be typed here (#335):
    ;; the command line is where a person who does not know the commands
    ;; looks first.
    (let ((help (find-command 'help)))
      (when help (add-record row (%command-button-record help line))))
    (add-record (viewer-record line) row)
    (add-record (viewer-record line) answer)
    (setf (%command-line-editor line) editor
          (%command-line-answer line) answer)))

;;; A file uploaded from the page goes on the image host, in place of one
;;; of the same name, and the command line says so (#306). An upload is an
;;; event, and events are not journalled (#219): the file is kept by the
;;; next snapshot, which the page takes when the world has been idle a
;;; moment.
(defun %receive-upload (event)
  (let ((name (event-file-name event))
        (text (event-text event)))
    (when (and name text (plusp (length name)))
      (%put-image-file name text)
      (when *command-line*
        (%command-line-say *command-line*
                           (format nil "~A is on the image host, ~D characters." name (length text)))))))

;;; No title and no buttons: the frame is empty, and the page hides it.
(defmethod display-viewer-frame ((line command-line) stream)
  (declare (ignore stream))
  nil)
(defmethod viewer-frame-cache-value ((line command-line)) (list :command-line))
(defmethod viewer-commands ((line command-line)) nil)
(defmethod viewer-focus-record ((line command-line)) (%command-line-editor line))

(defun %command-line-say (line text)
  (%replace-text (%command-line-answer line) text))

;;; The command TEXT names, without regard to case, and with any spaces
;;; around and between its words, as two values: the command, or nil and
;;; the commands it could mean. Asked in turn, the first that finds any
;;; decides: its title (*Step Back*) or its function's name (`step-back`,
;;; `rolodex::forget`); its label (*Inspect*); the start of its title. A
;;; name that could mean several was "no command" until #239, so a program
;;; that labelled a second command *Inspect* made the system's unreachable
;;; by its label; now the line names both.
(defun %find-typed-command (text)
  (let ((wanted (%single-spaced text)))
    (when (plusp (length wanted))
      (let ((found (or (%commands-where
                        (lambda (c)
                          (or (string-equal wanted (%command-title (command-name c)))
                              (%typed-symbol-p wanted (command-name c)))))
                       (%commands-where (lambda (c) (string-equal wanted (command-label c))))
                       (%commands-where
                        (lambda (c)
                          (let ((title (%command-title (command-name c))))
                            (and (<= (length wanted) (length title))
                                 (string-equal wanted title :end2 (length wanted)))))))))
        (if (cdr found) (values nil found) (values (car found) nil))))))

(defun %commands-where (test)
  (remove-if-not test %commands))

;;; TEXT with no spaces around it and one between words.
(defun %single-spaced (text)
  (let ((out (make-string-output-stream)) (space nil) (started nil))
    (dotimes (i (length text) (get-output-stream-string out))
      (let ((c (char text i)))
        (cond ((member c '(#\Space #\Tab)) (setq space started))
              (t (when space (write-char #\Space out) (setq space nil))
                 (write-char c out)
                 (setq started t)))))))

;;; Whether WANTED is SYMBOL's name, alone or after its package's name and
;;; one or two colons.
(defun %typed-symbol-p (wanted symbol)
  (let ((colon (position #\: wanted :from-end t)))
    (if (null colon)
        (string-equal wanted (symbol-name symbol))
        (let* ((first (position #\: wanted))
               (package (find-package (string-upcase (subseq wanted 0 first)))))
          (and package
               (eq package (symbol-package symbol))
               (string-equal (subseq wanted (+ colon 1)) (symbol-name symbol)))))))

;;; What the line says when TEXT could mean each of COMMANDS: their titles,
;;; in order, and a function's name where two share a title, since only that
;;; tells them apart; the first eight, and how many more.
(defun %could-mean (text commands)
  (let* ((titles (mapcar (lambda (c) (%command-title (command-name c))) commands))
         (named (sort (mapcar (lambda (c title)
                                (if (> (count title titles :test #'string=) 1)
                                    (format nil "~A (~(~S~))" title
                                            (let ((*package* (find-package "KEYWORD")))
                                              (command-name c)))
                                    title))
                              commands titles)
                      #'string<))
         (shown (if (> (length named) 8) (subseq named 0 8) named)))
    (format nil "~A could be: ~{~A~^, ~}~:[~;, and ~D more~]."
            (%single-spaced text) shown (> (length named) 8) (- (length named) 8))))

(defmethod viewer-input ((line command-line) (event key-press))
  (when (equal (event-key event) "Escape")
    (setf (%command-line-pending line) nil)
    (%command-line-say line "")
    (return-from viewer-input t))
  (when (equal (event-key event) "Enter")
    (let ((editor (%command-line-editor line)))
      (let ((text (editor-text editor)))
        (set-editor-text editor "")
        (%run-typed-command line text)))
    t))

(defun %run-typed-command (line text)
  (let ((pending (%command-line-pending line)))
    (setf (%command-line-pending line) nil)
    ;; While a command waits for an argument that can be typed, the line
    ;; typed is that argument (#327); Escape forgets the command.
    (if (and pending
             (%accepts-typed-p (%next-argument-type pending))
             (string/= (%single-spaced text) ""))
        (%supply-typed-argument line pending (string-trim '(#\Space #\Tab) text))
        (%run-command-text line text))))

(defun %run-command-text (line text)
  (multiple-value-bind (command candidates) (%find-typed-command text)
    ;; Nothing is named by the whole line: the start of it may name a
    ;; command, and the rest be its next argument, *New System shop*.
    (multiple-value-bind (command typed)
        (if (or command candidates) (values command nil) (%split-typed-command text))
      (let ((target (if (member %command-target (%tile-viewers)) %command-target (car (%tile-viewers)))))
        (cond ((string= (%single-spaced text) "") (%command-line-say line ""))
              (candidates (%command-line-say line (%could-mean text candidates)))
              ((null command)
               (%command-line-say line (format nil "There is no command named ~A." (%single-spaced text))))
              ((null (command-applies-to command))
               (%command-line-say line "")
               (funcall (command-name command)))
              ((%viewer-command-p command)
               (cond ((not (typep target (command-applies-to command)))
                      (%command-line-say line (format nil "~A does not apply to ~A."
                                                      (%command-title (command-name command))
                                                      (viewer-title target))))
                     ((not (%command-enabled-p command target))
                      (%command-line-say line (%command-why command
                                                             (nth-value 1 (%command-state command target)))))
                     (typed (%supply-typed-argument line (list command target) typed))
                     ((not (%single-argument-p command))
                      (%ask-for-argument line (list command target)))
                     (t (%command-line-say line "")
                        (%run-command-on command target))))
              (typed (%supply-typed-argument line (list command) typed))
              (t (%ask-for-argument line (list command))))))))

;;; ------------------------------------------------------------------------
;;; Typed arguments (#327)
;;;
;;; An argument can be given by typing it when the line can turn text into
;;; one of its type: a string type, whose text is the argument, or a type
;;; with its own `parse-input`, as the Rolodex's `email-address` and the
;;; systems' `system` have. This is the other half of CLIM's `accept`,
;;; which takes an object of a type either way, clicked or typed. Any
;;; other type is only clicked: reading arbitrary text as a Lisp object
;;; would make the command line a second listener.

(defun %accepts-typed-p (type)
  (and type
       (not (eq type t))
       (or (presentation-subtypep type 'string)
           (%find-presentation-method 'parse-input type))
       t))

;;; COMMAND's argument at INDEX, `(name type)`. The first argument of a
;;; command on a presentation type is written without one, `(card)`, and
;;; its type is what the command applies to.
(defun %command-argument (command index)
  (let ((argument (nth index (command-arguments command))))
    (if (and (eql index 0) argument (not (%viewer-command-p command)))
        (list (first argument) (or (command-applies-to command) t))
        argument)))

;;; The type of the next argument PENDING's command takes, `(command
;;; argument...)` holding those given.
(defun %next-argument-type (pending)
  (second (%command-argument (car pending) (length (cdr pending)))))

;;; The type of the first argument the command line asks COMMAND for: the
;;; one after the viewer for a command on a viewer, else its first; nil for
;;; one that takes none.
(defun %first-asked-type (command)
  (cond ((null (command-applies-to command)) nil)
        ((%viewer-command-p command) (second (%command-argument command 1)))
        (t (second (%command-argument command 0)))))

;;; A command whose whole title, label or function name begins TEXT, and
;;; is followed by more, as two values: the command, and the rest of TEXT,
;;; as typed but for the spaces around it. Only a command whose first
;;; argument asked can be typed; the longest name wins, so that *New
;;; System Draft* would be the command *New System Draft* if there were
;;; one, with nothing typed after it. Nil if none.
(defun %split-typed-command (text)
  (let ((wanted (%single-spaced text))
        (best nil)
        (words 0))
    (dolist (command %commands)
      (when (%accepts-typed-p (%first-asked-type command))
        (dolist (name (list (%command-title (command-name command))
                            (command-label command)
                            (symbol-name (command-name command))))
          (let ((length (length name)))
            (when (and (stringp name)
                       (> (length wanted) (+ length 1))
                       (char= (char wanted length) #\Space)
                       (string-equal wanted name :end1 length)
                       (> (%word-count name) words))
              (setq best command
                    words (%word-count name)))))))
    (if best
        (values best (%after-words text words))
        nil)))

(defun %word-count (name)
  (+ 1 (count #\Space (%single-spaced name))))

;;; TEXT after its first N words, without the spaces around it: the rest
;;; is kept as it was typed, two spaces inside a name included.
(defun %after-words (text n)
  (let ((at 0) (end (length text)))
    (dotimes (i n)
      (declare (ignorable i))
      (do () ((or (>= at end) (not (member (char text at) '(#\Space #\Tab))))) (setq at (+ at 1)))
      (do () ((or (>= at end) (member (char text at) '(#\Space #\Tab)))) (setq at (+ at 1))))
    (string-trim '(#\Space #\Tab) (subseq text at))))

;;; TEXT as the next argument PENDING's command takes: parsed by
;;; `parse-input`, and if it is not one of the argument's type, the line
;;; says why and keeps waiting for it, typed again or clicked.
(defun %supply-typed-argument (line pending text)
  (multiple-value-bind (value complaint)
      (handler-case (values (parse-input (%next-argument-type pending) text) nil)
        (parse-error (condition) (values nil (princ-to-string condition))))
    (if complaint
        (progn
          (setf (%command-line-pending line) pending)
          (%command-line-say line (format nil "~A ~A" complaint (%asking-text pending))))
        (%given-argument line (car pending) (append (cdr pending) (list value))))))

;;; COMMAND has been given GIVEN, what it applies to first: ask for the
;;; next argument, or run it, or say why it does not apply.
(defun %given-argument (line command given)
  (cond ((< (length given) (length (command-arguments command)))
         (%ask-for-argument line (cons command given)))
        (t (setf (%command-line-pending line) nil)
           (multiple-value-bind (enabled reason)
               (%command-state command (car given) (cdr given))
             (if enabled
                 (progn (%command-line-say line "")
                        (%run-command-on command (car given) (cdr given)))
                 (%command-line-say line (%command-why command reason)))))))

;;; Wait for the next argument PENDING's command takes, `(command argument
;;; ...)` holding those given: the next left press on a presentation of
;;; its type supplies it (#303), or, for a type that can be typed, the next
;;; line (#327).
(defun %ask-for-argument (line pending)
  (setf (%command-line-pending line) pending)
  (%command-line-say line (%asking-text pending)))

;;; Ask on the command line for the arguments PENDING's command still
;;; needs, as a button for it does, and give the line the focus.
(defun %ask-on-command-line (pending)
  (let ((line *command-line*))
    (unless line
      (error "~A needs the command line, and there is none."
             (%command-title (command-name (car pending)))))
    (%given-argument line (car pending) (cdr pending))
    (when (%command-line-pending line)
      (%focus-viewer line))))

(defun %asking-text (pending)
  (format nil "~A: ~A."
          (%command-title (command-name (car pending)))
          (%argument-asking-text (%command-argument (car pending) (length (cdr pending))))))

;;; How the line asks for ARGUMENT, `(name type)`: "click a card", "type a
;;; name", "type or click a system". A plain string is named by its
;;; parameter, since "type a string" says nothing.
(defun %argument-asking-text (argument)
  (let ((type (second argument)))
    (cond ((not (%accepts-typed-p type)) (format nil "click ~A" (%thing-text type)))
          ((presentation-subtypep type 'string)
           (format nil "type ~A" (%thing-text (if (eq type 'string) (first argument) type))))
          (t (format nil "type or click ~A" (%thing-text type))))))

;;; What is to be clicked, as the command line and the help name it:
;;; "anything shown", "a card", "an image file".
(defun %thing-text (type)
  (if (or (eq type t) (null type))
      "anything shown"
      (let ((name (substitute #\Space #\- (%type-heading type))))
        (format nil "~:[a~;an~] ~A" (find (char name 0) "aeiou") name))))

;;; A click on a presentation while the command line waits for one: if it
;;; is of the type the command wants next, it is that argument, and once
;;; the command has all it takes, it runs, or says why it does not apply.
;;; Whether the click was taken.
(defun %supply-pending-argument (event)
  (let* ((line *command-line*)
         (pending (and line (%command-line-pending line)))
         (presentation (and pending (event-presentation event))))
    (when presentation
      (let* ((command (car pending))
             (type (%next-argument-type pending)))
        (when (%presentation-matches-p presentation type)
          (%given-argument line command
                           (append (cdr pending) (list (presentation-object presentation))))
          t)))))
