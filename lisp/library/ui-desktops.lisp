;;;; ui-desktops.lisp — desktops, and switching between them (phase 7 step C, #326)
;;;;
;;;; A desktop is a named surface: a tree of viewers with its zoom, its
;;;; focus and its layout's slots, and you switch between desktops as
;;;; between tasks. This is the idea of Rooms, which Austin Henderson and
;;;; Stuart Card built for Interlisp-D at Xerox PARC in 1986 (docs/design.md,
;;;; *Viewers, desktops and layout*). A viewer lives on one desktop.
;;;;
;;;; The desktop being shown keeps its state where one surface always kept
;;;; it, in `*surface*`, `%zoomed`, `%focused-viewer`, `%command-target` and
;;;; `%surface-slots`. Switching saves those into the desktop being left and
;;;; loads them from the one shown, as an operating system saves one
;;;; process's registers and loads the next one's (a context switch). The
;;;; other way, making each of those variables a reader of the current
;;;; desktop, is the truer model, but every walk of the surface (the page,
;;;; Close, F6, the slots, the browser looking for itself) would go through
;;;; one more step at every redisplay, and none of them has to know that
;;;; desktops exist (decision 1 of #326).
;;;;
;;;; A viewer on a desktop out of sight is not visible, exactly as one a
;;;; zoom hides: it is not drawn and does not tick, and it is sent whole to
;;;; the page when its desktop is shown again (`%relayout`). The desktops
;;;; are objects in the heap, so the snapshot a page takes keeps each one's
;;;; tree and zoom across a reload.

(defclass desktop ()
  ((name :initarg :name :accessor %desktop-name)
   ;; What the globals above hold while the desktop is not shown; while it
   ;; is, the globals are the truth and these are stale.
   (surface :initform nil :accessor %desktop-surface)
   (zoomed :initform nil :accessor %desktop-zoomed)
   (focused :initform nil :accessor %desktop-focused)
   (target :initform nil :accessor %desktop-target)
   (slots :initform nil :accessor %desktop-slots)
   ;; The system whose application the desktop was opened for, or nil
   ;; (*Start Application*, #327).
   (system :initform nil :accessor %desktop-system)))

(defmethod print-object ((desktop desktop) stream)
  (print-unreadable-object (desktop stream :type t)
    (write-string (%desktop-name desktop) stream)))

;;; The desktops, in the order the strip shows them; the one shown; and
;;; how many have been made, which numbers the next one's name, so that
;;; two desktops never get the same name by themselves.
(defvar %desktops nil)
(defvar %current-desktop nil)
(defvar %desktops-made 0)

;;; The first desktop is made when anything first asks for the desktops:
;;; the surface the environment started with becomes *Desktop 1*.
(defun current-desktop ()
  (unless %current-desktop
    (setq %desktops-made 1
          %current-desktop (make-instance 'desktop :name "Desktop 1")
          %desktops (list %current-desktop)))
  %current-desktop)

(defun desktops ()
  (current-desktop)
  (copy-list %desktops))

(defun desktop-name (desktop) (%desktop-name desktop))

;;; Renaming a desktop shows on the strip. There is no command for it
;;; yet, though the command line takes typed text as an argument (#327).
(defun (setf desktop-name) (name desktop)
  (unless (stringp name)
    (error "A desktop's name is a string, not ~S." name))
  (setf (%desktop-name desktop) name)
  (%redraw-desktop-strip)
  name)

;;; The desktop VIEWER is on, or nil.
(defun %desktop-of (viewer)
  (if (member viewer (%layout-viewers *surface*))
      (current-desktop)
      (find-if (lambda (desktop)
                 (and (not (eq desktop %current-desktop))
                      (member viewer (%layout-viewers (%desktop-surface desktop)))))
               %desktops)))

;;; Every viewer on a desktop out of sight, for `viewer-restarted` after a
;;; Stop (`%send-surface`).
(defun %other-desktops-viewers ()
  (mapcan (lambda (desktop)
            (if (eq desktop %current-desktop)
                nil
                (%layout-viewers (%desktop-surface desktop))))
          %desktops))

;;; Take VIEWER off a desktop out of sight, as `close-viewer` takes one off
;;; the surface: its slot is left empty, or its tile goes. The last tile of
;;; the desktop stays.
(defun %take-off-hidden-desktop (viewer)
  (let* ((desktop (%desktop-of viewer))
         (surface (%desktop-surface desktop))
         (entry (rassoc viewer (%desktop-slots desktop)))
         (empty (and entry (make-instance 'empty-slot :name (car entry)))))
    (when (or entry (not (eq surface viewer)))
      (when entry (setf (cdr entry) empty))
      (let ((left (%layout-replacing surface viewer empty)))
        (setf (%desktop-surface desktop) left)
        (when (eq (%desktop-zoomed desktop) viewer) (setf (%desktop-zoomed desktop) nil))
        (when (eq (%desktop-target desktop) viewer)
          (setf (%desktop-target desktop) (or empty (car (%layout-viewers left)))))))))

;;; ------------------------------------------------------------------------
;;; Switching

;;; The focus kept is a tile's: a click on the strip, or a command typed on
;;; the command line, gives the focus to that docked viewer, which is on
;;; every desktop and no tile of this one; the tile last used is then the
;;; command target. Kept as it was, the focus came back to the first tile.
(defun %save-desktop (desktop)
  (setf (%desktop-surface desktop) *surface*
        (%desktop-zoomed desktop) %zoomed
        (%desktop-focused desktop) (if (member %focused-viewer (%tile-viewers))
                                       %focused-viewer
                                       %command-target)
        (%desktop-target desktop) %command-target
        (%desktop-slots desktop) %surface-slots))

;;; Show DESKTOP in place of the current one, in the command loop. The
;;; viewers that leave the page are marked as gone from it, and the page is
;;; told the new tree (`%relayout`, as a zoom does); the focus goes back to
;;; the viewer that had it there.
(define-command (show-desktop :applies-to desktop :label "Show") (desktop)
  "Show this desktop in place of the one shown."
  (unless (member desktop (desktops))
    (error "~S is not one of the desktops." desktop))
  (%in-command-loop
   (lambda ()
     (let ((current (current-desktop)))
       (unless (eq desktop current)
         (let ((before (visible-viewers)))
           (%save-desktop current)
           (setq %current-desktop desktop
                 *surface* (%desktop-surface desktop)
                 %zoomed (%desktop-zoomed desktop)
                 %focused-viewer nil
                 %command-target (%desktop-target desktop)
                 %surface-slots (%desktop-slots desktop))
           (%relayout before)
           (let ((focus (%desktop-focused desktop))
                 (tiles (%tile-viewers)))
             (when tiles
               (%focus-viewer (if (member focus tiles) focus (car tiles)))))
           (%redraw-desktop-strip))))))
  desktop)

;;; The desktop STEP places after the current one, round the strip.
(defun %desktop-after (step)
  (let* ((all (desktops))
         (at (position (current-desktop) all)))
    (nth (mod (+ at step) (length all)) all)))

;;; ------------------------------------------------------------------------
;;; Making a desktop

;;; Make a desktop named NAME (*Desktop 2*, *Desktop 3*, ... by default),
;;; after the others, and show it. With LAYOUT, the name of a layout
;;; template (`define-layout`), its tree is the template's with every slot
;;; empty, and `open-viewer`'s `:slot` places into them: this is what
;;; starting an application does (step D). Without it, the desktop holds a
;;; new viewer of the class *Split* uses, the listener in the environment,
;;; or where there is none, an empty slot `:main`. Answers the desktop.
(defun open-desktop (&key name layout)
  (let ((spec (and layout (or (gethash layout %layouts)
                              (error "There is no layout named ~S." layout))))
        (desktop (make-instance 'desktop :name (or name (%next-desktop-name)))))
    (unless (stringp (%desktop-name desktop))
      (error "A desktop's name is a string, not ~S." name))
    (%in-command-loop (lambda () (%place-desktop desktop spec)))
    desktop))

(defun %next-desktop-name ()
  (current-desktop)
  (format nil "Desktop ~D" (setq %desktops-made (+ %desktops-made 1))))

(defun %place-desktop (desktop spec)
  (current-desktop)
  (let* ((made nil)
         (note (lambda (name viewer) (push (cons name viewer) made)))
         (tree (cond (spec (%layout-tree spec note))
                     (*split-viewer-class* (make-instance *split-viewer-class*))
                     (t (%layout-tree '(:slot :main) note)))))
    (setq made (nreverse made))
    (setf (%desktop-surface desktop) tree
          (%desktop-slots desktop) made
          (%desktop-focused desktop) (if made (cdr (car made)) tree))
    (setq %desktops (append %desktops (list desktop)))
    (show-desktop desktop)))

;;; ------------------------------------------------------------------------
;;; Closing a desktop

;;; What *Close Desktop* asks first: the first question a viewer on the
;;; desktop asks before it is closed (the definition editor's unsaved
;;; text), or nil.
(defun %desktop-close-question (desktop)
  (let ((viewers (if (eq desktop %current-desktop)
                     (%layout-viewers *surface*)
                     (%layout-viewers (%desktop-surface desktop)))))
    (dolist (viewer viewers nil)
      (let ((question (viewer-close-question viewer)))
        (when question (return question))))))

;;; Close DESKTOP: show it, close each viewer on it with `close-viewer`,
;;; which an application may specialise, and if none stayed, take the
;;; desktop away and show the one before it. A desktop that a viewer
;;; refused to leave stays. Answers true if it went.
(defun %close-desktop (desktop)
  (show-desktop desktop)
  (dolist (viewer (%layout-viewers *surface*))
    (unless (%empty-slot-p viewer) (close-viewer viewer)))
  (when (every #'%empty-slot-p (%layout-viewers *surface*))
    (let ((next (or (cadr (member desktop (reverse %desktops)))
                    (cadr (member desktop %desktops)))))
      (show-desktop next)
      (setq %desktops (remove desktop %desktops))
      (setf (%desktop-surface desktop) nil
            (%desktop-slots desktop) nil
            (%desktop-focused desktop) nil
            (%desktop-target desktop) nil
            (%desktop-zoomed desktop) nil
            (%desktop-system desktop) nil)
      (%redraw-desktop-strip)
      t)))

;;; ------------------------------------------------------------------------
;;; The commands (decision 2 of #326)
;;;
;;; F6 moves between the tiles of a desktop, so F8 moves between desktops.
;;; F7 turns on caret browsing in Chrome and Firefox; the browser keeps
;;; Ctrl-Tab and Ctrl-PageUp/PageDown, its tab keys, to itself; macOS
;;; keeps Ctrl-arrows for its Spaces and Ctrl-F6 for its keyboard
;;; navigation, which is what Windows gives the next document window.

(define-command (new-desktop :applies-to viewer) (v)
  "Open a new desktop, with a listener on it, and show it."
  (declare (ignore v))
  (open-desktop))

;;; Whether there is another desktop; if not, REASON is why a command on
;;; the desktops does not apply, as Close says why (`%closable-p`).
(defun %other-desktop-p (reason)
  (or (cdr %desktops)
      (progn (setq %unmet-reason reason) nil)))

(define-command (next-desktop :applies-to viewer :keys (:f8)
                              :when (%other-desktop-p "there is only one desktop."))
    (v)
  "Show the next desktop."
  (declare (ignore v))
  (show-desktop (%desktop-after 1)))

(define-command (previous-desktop :applies-to viewer :keys ((:shift :f8))
                                  :when (%other-desktop-p "there is only one desktop."))
    (v)
  "Show the desktop before this one."
  (declare (ignore v))
  (show-desktop (%desktop-after -1)))

;;; On a viewer, as Close is: the desktop it is on, which from the command
;;; line is the one shown. The last desktop stays, as the last tile does.
(define-command (close-desktop :applies-to viewer
                               :when (%other-desktop-p "the last desktop stays.")
                               :confirm (%desktop-close-question
                                         (or (%desktop-of v) (current-desktop))))
    (v)
  "Close this desktop and every viewer on it."
  (%close-desktop (or (%desktop-of v) (current-desktop))))

;;; ------------------------------------------------------------------------
;;; The strip (decision 4 of #326)
;;;
;;; Docked above the tiles, as the command line is docked under them
;;; (`%shown-layout`): a button for each desktop, the one shown marked and
;;; not a button, and a `+` for *New Desktop*. It is a viewer drawn from
;;; ordinary records, so the page learns nothing new. It is shown even with
;;; one desktop: a desktop out of sight is one you forget is there, and the
;;; `+` is how anyone finds out that desktops exist.
;;;
;;; It draws only when the desktops change (display time nil), where a
;;; viewer drawn after every event would cost every key typed anywhere.

(defclass desktop-strip (viewer) ()
  (:default-initargs :display-time nil :title "Desktops"))

(defmethod initialize-instance :after ((strip desktop-strip) &key)
  (%redisplay-contents strip))

(defmethod display-viewer ((strip desktop-strip) stream)
  (let ((row (make-block-record :layout :row :style (make-text-style :fixed nil nil))))
    (add-record (stream-container stream) row)
    (setf (%stream-current stream) nil)
    ;; Each desktop in a block keyed by it, so that a desktop's place on the
    ;; page is its own when another comes or goes: matched by order, the
    ;; buttons and names traded places and texts at every switch.
    (dolist (desktop (desktops))
      (let* ((block (make-instance 'block-record :key (list :desktop desktop)))
             (out (make-record-stream block)))
        (add-record row block)
        (if (eq desktop %current-desktop)
            (with-ink (out +accent+) (write-string (desktop-name desktop) out))
            (command-button out (list 'show-desktop :label (desktop-name desktop))
                            desktop))
        (write-string "  " out)))
    (let ((out (make-record-stream row)))
      (command-button out '(new-desktop :label "+")))))

;;; No title and no buttons, as the command line has none: the page hides
;;; an empty frame.
(defmethod display-viewer-frame ((strip desktop-strip) stream)
  (declare (ignore stream))
  nil)
(defmethod viewer-frame-cache-value ((strip desktop-strip)) (list :desktop-strip))
(defmethod viewer-commands ((strip desktop-strip)) nil)

(defun %redraw-desktop-strip ()
  (when *desktop-strip*
    (%in-command-loop (lambda () (%redisplay-contents *desktop-strip*)))))
