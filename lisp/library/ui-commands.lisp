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

;;; `(define-command (name &key applies-to label keys bar when documentation)
;;;    lambda-list body...)`. The first parameter is what the command
;;; applies to: the viewer, or the object of the presentation it was
;;; chosen on. A parameter may be written `(name type)`, CLIM's form, the
;;; type a form evaluated when the command is defined. WHEN is a form, in
;;; which the first parameter is bound.
(defmacro define-command (name-and-options lambda-list &body body)
  (let* ((name (if (consp name-and-options) (car name-and-options) name-and-options))
         (options (if (consp name-and-options) (cdr name-and-options) nil))
         (parameters (mapcar (lambda (p) (if (consp p) (car p) p)) lambda-list))
         (first (car parameters))
         (test (getf options :when)))
    (do ((tail options (cddr tail)))
        ((endp tail))
      (unless (member (car tail) '(:applies-to :label :keys :bar :when :documentation))
        (error "~S is not an option of define-command" (car tail))))
    `(progn
       (defun ,name ,parameters ,@body)
       (%define-command ',name
                        :applies-to ',(getf options :applies-to)
                        :label ,(getf options :label)
                        :keys ',(getf options :keys)
                        :bar ,(getf options :bar)
                        :when ,(cond ((null test) nil)
                                     (first `(lambda (,first) (declare (ignorable ,first)) ,test))
                                     (t `(lambda (ignored) (declare (ignore ignored)) ,test)))
                        :when-form ',test
                        :documentation ,(getf options :documentation)
                        :arguments (list ,@(mapcar (lambda (p)
                                                     (if (consp p)
                                                         `(list ',(car p) ,(cadr p))
                                                         `(list ',p t)))
                                                   lambda-list)))
       ',name)))

(defun %define-command (name &key applies-to label keys bar when when-form documentation
                                arguments)
  (let ((command (%make-command :name name :applies-to applies-to
                                :label (or label (%command-title name))
                                :keys keys :page-keys (mapcar #'%page-key-name keys)
                                :bar bar :when when :when-form when-form
                                :documentation documentation :arguments arguments))
        (old (member name %commands :key #'command-name)))
    (if old
        (setf (car old) command)
        (setq %commands (append %commands (list command))))
    (setq %commands-epoch (list :commands))
    name))

;;; The command named NAME, or nil.
(defun find-command (name)
  (find name %commands :key #'command-name))

;;; A command's name as the command line takes it: STEP-FORWARD is "Step
;;; Forward".
(defun %command-title (name)
  (substitute #\Space #\- (string-capitalize (symbol-name name))))

;;; Does the command take more than what it applies to? Such a command is
;;; run from the command line, which asks for the rest; a button, a key or
;;; a menu has nothing to give it.
(defun %single-argument-p (command)
  (null (cdr (command-arguments command))))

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
        (let ((commands (%compute-viewer-commands class)))
          (setf (gethash class %class-commands)
                (list* %commands-epoch %dispatch-epoch commands))
          commands))))

(defun %compute-viewer-commands (class)
  (let ((precedence (%class-ancestors class))
        (ranked nil))
    (dolist (command %commands)
      (when (%viewer-command-p command)
        (let ((at (position (find-class (command-applies-to command)) precedence)))
          (when at (push (cons at command) ranked)))))
    (mapcar #'cdr (stable-sort (nreverse ranked) #'< :key #'car))))

;;; The commands a presentation can be given to, in the order they were
;;; defined.
(defun %presentation-commands (presentation)
  (remove-if-not (lambda (command)
                   (and (command-applies-to command)
                        (not (%viewer-command-p command))
                        (%presentation-matches-p presentation (command-applies-to command))))
                 %commands))

;;; Why a command's `:when` said no, when it knows better than "the form
;;; is false": `viewer-fields-valid-p` leaves the first complaint here.
(defvar %unmet-reason nil)

;;; Does COMMAND make sense for OBJECT now? A `:when` that signals says no.
(defun %command-enabled-p (command object)
  (let ((test (command-when command)))
    (or (null test)
        (handler-case (and (funcall test object) t)
          (error () nil)))))

;;; Whether COMMAND makes sense for OBJECT now, and if not, the reason its
;;; `:when` left (`viewer-fields-valid-p` leaves one), or nil. The frame
;;; asks this of every bar command at every redisplay, so it formats
;;; nothing: building the sentence here took a frame's redisplay from
;;; 5,184 steps to 81,686 (#302).
(defun %command-state (command object)
  (let ((%unmet-reason nil))
    (if (%command-enabled-p command object)
        (values t nil)
        (values nil %unmet-reason))))

;;; Why COMMAND does not apply, as the command line says it and a button's
;;; hover text shows it (#302): REASON, the one its `:when` left, or else
;;; the form that was false.
(defun %command-why (command reason)
  (format nil "~A does not apply now: ~A"
          (%command-title (command-name command))
          (or reason
              ;; The form as it was written, in its own package.
              (let ((*package* (or (symbol-package (command-name command)) *package*)))
                (format nil "~S is false." (command-when-form command))))))

;;; Run COMMAND on OBJECT, if it makes sense; whether it ran.
(defun %run-command-on (command object)
  (when (%command-enabled-p command object)
    ;; An error in a command run on a viewer is that viewer's, wherever the
    ;; command was asked for: the command line, a menu, a key (#232).
    (let ((%erring-viewer (if (typep object 'viewer) object %erring-viewer)))
      (if (command-arguments command)
          (funcall (command-name command) object)
          (funcall (command-name command))))
    t))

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
(defun %command-button-record (command object &optional label (enabled :ask) reason)
  (multiple-value-bind (enabled reason)
      (if (eq enabled :ask) (%command-state command object) (values enabled reason))
    (let ((why (if enabled nil (%command-why command reason)))
          (button (%make-button (or label (command-label command))
                                enabled
                                (lambda () (%run-command-on command object))
                                (command-name command))))
      (when why
        (setf (record-properties button)
              (append (record-properties button) (list :why why))))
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
(defun command-button (stream name &key label (object %drawing-viewer))
  (let ((command (or (find-command name) (error "there is no command named ~S" name)))
        (target (stream-record-stream (if (member stream '(t nil)) *standard-output* stream))))
    (unless target (error "~S cannot show a button" stream))
    (add-record (stream-container target) (%command-button-record command object label))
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
         (frame (stream-container stream))
         (title (make-instance 'text-record :properties (list :title t))))
    (let ((text (if value (car value) (%title-text (viewer-title viewer)))))
      (%extend-text title text 0 (length text)))
    (add-record frame title)
    (dolist (command (viewer-commands viewer))
      (when (and (command-bar command) (%single-argument-p command))
        (let ((state (and value (member (command-name command) (cdr value)))))
          ;; Made in a function of its own: a closure made here would
          ;; share `dolist`'s one variable and find it nil when clicked.
          (add-record frame (%command-button-record command viewer nil
                                                    (if state (third state) :ask)
                                                    (and state (fourth state)))))))))

;;; A title as text: a string as it is, anything else as `princ` writes it.
(defun %title-text (title)
  (if (stringp title) title (princ-to-string title)))

;;; The title, and each bar command with whether it applies now and, if
;;; not, the reason its `:when` left.
(defmethod viewer-frame-cache-value ((viewer viewer))
  (cons (%title-text (viewer-title viewer))
        (mapcan (lambda (command)
                  (if (and (command-bar command) (%single-argument-p command))
                      (multiple-value-bind (enabled reason) (%command-state command viewer)
                        (list (command-name command) (command-label command) enabled reason))
                      nil))
                (viewer-commands viewer))))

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
  (let ((class (class-of viewer)))
    (unless (eq (car %default-frame-classes) %dispatch-epoch)
      (setq %default-frame-classes (list %dispatch-epoch)))
    (let ((entry (assoc class (cdr %default-frame-classes) :test #'eq)))
      (if entry
          (cdr entry)
          (let ((answer (and (every (lambda (m) (%member-eq m %default-frame-methods))
                                    (compute-applicable-methods #'display-viewer-frame
                                                                (list viewer nil)))
                             (every (lambda (m) (%member-eq m %default-frame-methods))
                                    (compute-applicable-methods #'viewer-frame-cache-value
                                                                (list viewer))))))
            (push (cons class answer) (cdr %default-frame-classes))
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
      (do ((states (cdr new) (cdddr states)))
          ((null states) t)
        (let ((button (%bar-button children count (first states)))
              (enabled (if (third states) t nil)))
          (unless (eq enabled (record-property button :enabled))
            (setf (record-property button :enabled) enabled)))))))

;;; Whether two bars' states, `(name label applies ...)`, name the same
;;; commands with the same labels.
(defun %same-bar-p (old new)
  (cond ((null old) (null new))
        ((null new) nil)
        (t (and (eq (first old) (first new))
                (equal (second old) (second new))
                (%same-bar-p (cdddr old) (cdddr new))))))

;;; Whether the frame's CHILDREN have a button for every command in STATES.
(defun %bar-buttons-p (children count states)
  (or (null states)
      (and (%bar-button children count (first states))
           (%bar-buttons-p children count (cdddr states)))))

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
    (concatenate 'string
                 (if (member :control modifiers) "Control+" "")
                 (if (member :alt modifiers) "Alt+" "")
                 (if (member :shift modifiers) "Shift+" "")
                 (if (member :meta modifiers) "Meta+" "")
                 (%page-key key))))

;;; :ARROW-RIGHT → "ArrowRight", :ENTER → "Enter", :A → "a", :SPACE → " ".
(defun %page-key (key)
  (let ((name (symbol-name key)))
    (cond ((= (length name) 1) (string-downcase name))
          ((string= name "SPACE") " ")
          (t (remove #\- (string-capitalize name))))))

;;; The keys VIEWER's commands want, in the page's names. Asked after every
;;; event, and the answer changes only when a command is defined, so it is
;;; kept for each class until one is (`%commands-epoch`, a fresh cons).
(defvar %key-names (make-hash-table :test 'eq))

(defun %viewer-key-names (viewer)
  (let ((kept (gethash (class-of viewer) %key-names)))
    (if (and kept (eq (car kept) %commands-epoch))
        (cdr kept)
        (let ((names nil))
          (dolist (command (viewer-commands viewer))
            (when (%single-argument-p command)
              (dolist (key (command-page-keys command))
                (pushnew key names :test #'string=))))
          (setq names (nreverse names))
          (setf (gethash (class-of viewer) %key-names) (cons %commands-epoch names))
          names))))

;;; An event's key in the page's names: the key itself when no modifier is
;;; held, as nearly always.
(defun %event-key-name (event)
  (let ((key (event-key event))
        (modifiers (event-modifiers event)))
    (and (stringp key)
         (if (null modifiers)
             key
             (concatenate 'string
                      (if (member :control modifiers) "Control+" "")
                      (if (member :alt modifiers) "Alt+" "")
                      (if (member :shift modifiers) "Shift+" "")
                      (if (member :meta modifiers) "Meta+" "")
                      key)))))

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
  (when (and %open-menu
             (not (do ((r target (record-parent r)))
                      ((null r) nil)
                    (when (eq r %open-menu) (return t)))))
    (%close-menu)))

;;; Open a menu in VIEWER's tile: HEADING, then a button for each command
;;; on OBJECT that takes nothing else.
(defun %open-command-menu (viewer heading commands object)
  (%close-menu)
  (let* ((%record-drawer nil)
         (menu (make-instance 'menu-record)))
    (let ((title (make-instance 'text-record :properties (list :title t))))
      (%extend-text title heading 0 (length heading))
      (add-record menu title))
    (dolist (command commands)
      (when (%single-argument-p command)
        (let ((button (%command-button-record command object)))
          (let ((run (%button-action button)))
            (setf (slot-value button 'action)
                  (lambda () (%close-menu) (funcall run))))
          (add-record menu button))))
    (add-record (viewer-tile viewer) menu)
    (setq %open-menu menu)))

;;; What the platform does with a press: a right press over a presentation
;;; opens the menu of what can be done with its object, and elsewhere in a
;;; viewer the menu of the viewer's commands. Whether it did.
(defun %platform-pointer (event viewer)
  (when (and viewer (eql (event-button event) 2))
    (let ((presentation (event-presentation event)))
      (if presentation
          (%open-command-menu viewer
                              (%type-heading (presentation-type presentation))
                              (%presentation-commands presentation)
                              (presentation-object presentation))
          (%open-command-menu viewer (format nil "~A" (viewer-title viewer))
                              (viewer-commands viewer) viewer))
      t)))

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
    `(progn (defclass ,name (viewer ,@superclasses) ,slots ,@(nreverse class-options))
            ,@(nreverse methods))))

;;; Open VIEWER, or a new viewer of class VIEWER made with INITARGS, on the
;;; surface: the tile with the focus is split along its longer side and the
;;; viewer put in the new half, with the focus. Made where it is called,
;;; placed by the command loop (#149). Answers the viewer.
(defun open-viewer (viewer &rest initargs)
  (let ((viewer (if (typep viewer 'viewer) viewer (apply #'make-instance viewer initargs))))
    (call-in-command-loop (lambda () (%place-viewer viewer)))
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
(defmethod close-viewer ((viewer viewer))
  (when (eq %zoomed viewer) (setq %zoomed nil))
  (set-layout (%layout-replacing *surface* viewer nil))
  (when (eq %focused-viewer viewer)
    (let ((next (car (%tile-viewers))))
      (setq %focused-viewer nil)
      (when next (%focus-viewer next))))
  viewer)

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
                            :when (consp *surface*))
    (v)
  "Close this tile; the last one stays."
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
   ;; A command waiting for a presentation to be clicked, or nil.
   (pending :initform nil :accessor %command-line-pending))
  (:default-initargs :display-time nil :title "Command line"))

(defmethod initialize-instance :after ((line command-line) &key)
  (let ((editor (make-instance 'editor-record :properties (list :keys '("Enter" "Escape"))))
        (row (make-block-record :layout :row))
        (prompt (make-block-record :ink +dim+ :style (make-text-style :fixed nil nil)))
        (answer (make-instance 'text-record :properties (list :ink +dim+ :note t))))
    (let ((text "Command: ")
          (run (make-text-record)))
      (%extend-text run text 0 (length text))
      (add-record prompt run))
    (add-record row prompt)
    (add-record row editor)
    (add-record (viewer-record line) row)
    (add-record (viewer-record line) answer)
    (setf (%command-line-editor line) editor
          (%command-line-answer line) answer)))

;;; No title and no buttons: the frame is empty, and the page hides it.
(defmethod display-viewer-frame ((line command-line) stream)
  (declare (ignore stream))
  nil)
(defmethod viewer-frame-cache-value ((line command-line)) (list :command-line))
(defmethod viewer-commands ((line command-line)) nil)

(defun %command-line-say (line text)
  (%replace-text (%command-line-answer line) text))

;;; The command TEXT names, without regard to case or spaces around it: its
;;; title; or the label of exactly one command (*Inspect*); or the start of
;;; exactly one command's title.
(defun %find-typed-command (text)
  (let ((wanted (string-trim " " text)))
    (or (find-if (lambda (c) (string-equal wanted (%command-title (command-name c)))) %commands)
        (let ((labelled (remove-if-not (lambda (c) (string-equal wanted (command-label c)))
                                       %commands)))
          (and labelled (null (cdr labelled)) (car labelled)))
        (let ((matches (remove-if-not
                        (lambda (c)
                          (let ((title (%command-title (command-name c))))
                            (and (plusp (length wanted))
                                 (<= (length wanted) (length title))
                                 (string-equal wanted title :end2 (length wanted)))))
                        %commands)))
          (and matches (null (cdr matches)) (car matches))))))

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
  (setf (%command-line-pending line) nil)
  (let ((command (%find-typed-command text))
        (target (if (member %command-target (%tile-viewers)) %command-target (car (%tile-viewers)))))
    (cond ((string= (string-trim " " text) "") (%command-line-say line ""))
          ((null command)
           (%command-line-say line (format nil "There is no command named ~A." (string-trim " " text))))
          ((not (%single-argument-p command))
           (%command-line-say line (format nil "~A takes more than one argument, which the command line cannot ask for yet."
                                           (%command-title (command-name command)))))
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
                 (t (%command-line-say line "")
                    (%run-command-on command target))))
          (t (setf (%command-line-pending line) command)
             (%command-line-say line (format nil "~A: click ~A."
                                             (%command-title (command-name command))
                                             (if (eq (command-applies-to command) t)
                                                 "anything shown"
                                                 (format nil "a ~A" (%type-heading (command-applies-to command))))))))))

;;; A click on a presentation while the command line waits for one: if it
;;; is of the type the command wants, the command runs on its object.
;;; Whether the click was taken.
(defun %supply-pending-argument (event)
  (let* ((line *command-line*)
         (command (and line (%command-line-pending line)))
         (presentation (and command (event-presentation event))))
    (when (and presentation (%presentation-matches-p presentation (command-applies-to command)))
      (setf (%command-line-pending line) nil)
      (%command-line-say line "")
      (%run-command-on command (presentation-object presentation))
      t)))
