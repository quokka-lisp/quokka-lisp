;;;; Viewers, redisplay and the command loop (#139, phase 4 step E;
;;;; docs/display.md, decisions 4, 6 and 8).
;;;;
;;;; A **viewer** is what has a place on the screen: the listener, later an
;;;; inspector, a Rolodex, a game. The window manager knows one class,
;;;; `viewer`, and only through the small protocol of generic functions in
;;;; `docs/design.md` (*Viewers, desktops and layout*): its title, how it
;;;; draws, what it does with an event. What a viewer shows comes from its
;;;; subclass. Oberon divided the work the same way, between its `Viewers`
;;;; module, which knew rectangles and messages, and `TextFrames`, which knew
;;;; text; generic functions do here what Oberon's message records did.
;;;;
;;;; The **command loop** is the environment's top level: wait for an event,
;;;; hand it to the viewer it is for, then redraw every visible viewer that
;;;; redraws after commands, and send what changed. It runs in the main
;;;; process and waits only by asking the host, so a world with nothing to
;;;; do is idle (chapter 94).

;;; ------------------------------------------------------------------------
;;; The viewer protocol

(defclass viewer ()
  ((title :initform nil :initarg :title :accessor %viewer-title)
   (record :reader viewer-record)
   ;; When the viewer redraws: `:command-loop`, after every event, by
   ;; calling `display-viewer` again (CLIM's `:display-time`); or nil, never
   ;; by itself, for a viewer that keeps what was written to it, as the
   ;; listener does.
   (display-time :initform :command-loop :initarg :display-time
                 :accessor viewer-display-time)
   ;; The tile it is shown in: its frame and its own record (#206).
   (tile :reader viewer-tile)
   ;; What went wrong for it, as text, to be drawn once at the end of its
   ;; next drawing, which the drawing after reconciles away; and, for a
   ;; viewer drawn every frame, whether it has stopped being ticked after
   ;; an error, until an event draws it again (#232).
   (complaint :initform nil :accessor %viewer-complaint)
   (ticking-stopped :initform nil :accessor %viewer-ticking-stopped)
   ;; The fields its last drawing drew, with what the person typed into
   ;; them (`ui-fields.lisp`, #302).
   (fields :initform nil :accessor %viewer-fields)
   ;; The `updating-output` records its last drawing made at the top, in
   ;; order, for the next drawing to find again (`ui-presentations.lisp`,
   ;; #299).
   (updating :initform nil :accessor %viewer-updating-output)))

;;; A viewer's own record, the root of its tree, knows the viewer.
(defclass viewer-root (viewer-record)
  ((viewer :initarg :viewer :reader record-viewer)))

;;; ------------------------------------------------------------------------
;;; Tiles and their frames (#206; #150, the second decision)
;;;
;;; A viewer is shown in a **tile**: a record holding the tile's frame (its
;;; title and its command bar) and then the viewer's own record. The frame
;;; is drawn by Lisp, by the generic function `display-viewer-frame`, and
;;; redrawn by reconciliation after every command, as a viewer's contents
;;; are; the page only lays out what it is given. So changing how tiles look
;;; is a method, which is what `docs/design.md` promised and what the page's
;;; own title bar of phase 4 could not offer. The tile also carries what the
;;; page must know of the viewer as a whole: the keys its commands want,
;;; whether it wants every key, and whether to send it a frame event at
;;; every animation frame (#148).

(defclass tile-record (container-record)
  ((viewer :initarg :viewer :reader record-viewer)
   (frame :initarg :frame :reader %tile-frame)
   ;; Its size on the page in logical pixels, as the page last reported
   ;; it, or nil: where a new viewer splits it (#207).
   (width :initform nil :accessor %tile-width)
   (height :initform nil :accessor %tile-height)
   ;; What its frame showed when last drawn (`viewer-frame-cache-value`).
   (frame-value :initform nil :accessor %tile-frame-value)))
(defmethod record-kind ((record tile-record)) :tile)

;;; The frame: the title, then the command bar's buttons.
(defclass frame-record (block-record) ())
(defmethod record-kind ((record frame-record)) :frame)

(defmethod initialize-instance :after ((viewer viewer) &key)
  (let* ((root (make-instance 'viewer-root :viewer viewer))
         (frame (make-instance 'frame-record))
         (tile (make-instance 'tile-record
                              :viewer viewer :frame frame
                              :properties (append (and (eq (viewer-display-time viewer) :every-frame)
                                                       (list :every-frame t))
                                                  (%minimum-size-property viewer)))))
    ;; The title is asked for when the frame is drawn, never here: a
    ;; viewer's title may read a slot its own `:after` method fills, and
    ;; that runs after this one (#207).
    (add-record tile frame)
    (add-record tile root)
    (setf (slot-value viewer 'record) root
          (slot-value viewer 'tile) tile)))

;;; The smallest a tile may be made, in logical pixels, as the page is to
;;; keep it: the page gives the tile's element a minimum width and height,
;;; so a split shrinks the tile beside it instead (#210). Dragging a border
;;; is the window manager's, which will read the same property.
(defun %minimum-size-property (viewer)
  (multiple-value-bind (width height) (viewer-minimum-size viewer)
    (if (or (plusp width) (plusp height))
        (list :minimum-size (list width height))
        nil)))

;;; Draw the tile's frame into STREAM: the window manager's drawing of a
;;; viewer's frame (`docs/design.md`, *Viewers, desktops and layout*). The
;;; default, in `ui-commands.lisp`, draws the title and the command bar; a
;;; method changes how tiles look.
(defgeneric display-viewer-frame (viewer stream))

;;; What the frame shows, as data: the frame is drawn again only when this
;;; changes (by `equal`), which after most events it has not. This is CLIM's
;;; *cache value* (`updating-output :cache-value`): drawing a frame makes
;;; half a dozen records, and making a record is not cheap. The default, in
;;; `ui-commands.lisp`, is the title and each bar command's label and
;;; whether it applies; a method on `display-viewer-frame` that shows
;;; something else adds that here too, or answers nil, which means "always
;;; draw it again".
(defgeneric viewer-frame-cache-value (viewer))

;;; The viewer whose frame is being drawn and that cache value, while it is,
;;; for the default frame to draw from.
(defvar %frame-value nil)

;;; Draw VIEWER's frame again, if what it shows changed, and tell the page
;;; the keys its commands now want.
(defun %redisplay-frame (viewer)
  (let* ((tile (viewer-tile viewer))
         (frame (%tile-frame tile))
         (value (viewer-frame-cache-value viewer)))
    (let ((old (%tile-frame-value tile)))
      (unless (and value (equal value old))
        (setf (%tile-frame-value tile) value)
        (unless (and (consp value) (consp old)
                     (%default-frame-p viewer)
                     (%refresh-frame frame old value))
          (let ((%record-drawer nil)
                (%frame-value (cons viewer value)))
            (let ((fresh (make-instance 'frame-record)))
              (display-viewer-frame viewer (make-record-stream fresh))
              (%reconcile-children frame frame fresh))))))
    (let ((keys (%viewer-key-names viewer)))
      (unless (equal keys (getf (record-properties tile) :keys))
        (if (%record-shown tile)
            (setf (record-property tile :keys) keys)
            (setf (getf (record-properties tile) :keys) keys))))
    ;; What it is sent only when it asks: every key, the pointer's movement.
    (let ((events (%viewer-wanted-events viewer)))
      (unless (equal events (getf (record-properties tile) :events))
        (if (%record-shown tile)
            (setf (record-property tile :events) events)
            (setf (getf (record-properties tile) :events) events))))
    frame))

;;; Called at every frame the page shows, with the seconds since the last,
;;; for a viewer whose display time is `:every-frame`, before it is drawn
;;; again: where a game moves things on. By default nothing happens.
(defgeneric viewer-tick (viewer seconds))
(defmethod viewer-tick ((viewer viewer) seconds)
  (declare (ignore seconds))
  nil)

(defgeneric viewer-title (viewer))
(defmethod viewer-title ((viewer viewer))
  (or (%viewer-title viewer)
      (string-capitalize (symbol-name (class-name (class-of viewer))))))

;;; Draw the viewer's contents into STREAM, as output records. Called with
;;; a fresh stream at each redisplay; must change nothing (design, *The frame
;;; hook*), since every visible viewer redraws after any event.
(defgeneric display-viewer (viewer stream))
(defmethod display-viewer ((viewer viewer) stream)
  (declare (ignore stream))
  nil)

;;; An event for the viewer (`event` and its classes, below): true if the
;;; viewer used it, and false to leave it to the platform. A viewer has a
;;; method for each class of event it wants, and the page is told which
;;; those are (#242).
(defgeneric viewer-input (viewer event))
(defmethod viewer-input ((viewer viewer) event)
  (declare (ignore event))
  nil)

;;; The default method, found right after it is defined: a viewer with no
;;; other method wants nothing the page sends only when asked.
(defvar %default-input-methods
  (list (find-method #'viewer-input nil (list (find-class 'viewer) (find-class t)))))

;;; The record that takes the focus when the keyboard moves to VIEWER's
;;; tile (#241): by default its first field (#302), so that a form can be
;;; typed into at once, or else the tile itself, whose keys then come to
;;; the viewer; the listener answers its form.
(defgeneric viewer-focus-record (viewer))
(defmethod viewer-focus-record ((viewer viewer))
  (or (%first-field-record viewer) (viewer-tile viewer)))

;;; The package VIEWER is drawn in: `*package*` while `display-viewer`
;;; runs, so that `present` and `~S` print the names of its own program
;;; without a prefix, `card` and not `rolodex::card` (#242). By default the
;;; package its class is named in; the environment's own viewers, which
;;; show a person's objects, draw in the command loop's.
(defgeneric viewer-package (viewer))
(defmethod viewer-package ((viewer viewer))
  (or (symbol-package (class-name (class-of viewer))) *package*))

;;; Its commands, for its command bar, its keys, its menu and the command
;;; line: by default, the commands defined for its class and the classes it
;;; inherits from (`ui-commands.lisp`).
(defgeneric viewer-commands (viewer))

;;; How small it can usefully be, in logical pixels, as two values.
(defgeneric viewer-minimum-size (viewer))
(defmethod viewer-minimum-size ((viewer viewer)) (values 0 0))

;;; The command loop is starting again after the computation it ran was
;;; abandoned (a Stop from the page, or a failure of the machine), which
;;; runs no `unwind-protect` cleanups: a viewer puts right whatever state a
;;; cleanup would have (review of #141). Called by `show-surface`.
(defgeneric viewer-restarted (viewer))
(defmethod viewer-restarted ((viewer viewer)) nil)

;;; What restores it, as plain data: phase 6's saving and templates.
(defgeneric viewer-state (viewer))
(defmethod viewer-state ((viewer viewer)) nil)

;;; The viewer a record is in, if it is in one: in its contents, or in its
;;; tile's frame or menu.
(defun record-viewer-of (record)
  (do ((r record (record-parent r)))
      ((null r) nil)
    (when (or (typep r 'viewer-root) (typep r 'tile-record)) (return (record-viewer r)))))

;;; A viewer prints with its title, as the listener shows what `open-viewer`
;;; returned: `#<HANOI-VIEWER Tower of Hanoi · move 0 of 15>`. A title that
;;; cannot be had is left out rather than an error in the printer.
(defmethod print-object ((viewer viewer) stream)
  (print-unreadable-object (viewer stream :type t)
    (let ((title (handler-case (viewer-title viewer) (error () nil))))
      (when (stringp title) (write-string title stream))))
  viewer)

;;; ------------------------------------------------------------------------
;;; Events (#242, phase 6 step B3)
;;;
;;; An event comes from the page as an S-expression (`docs/display.md`,
;;; *Message reference*) and is read into an instance of one of the classes
;;; below. A viewer handles the events it wants by methods on
;;; `viewer-input` specialised on the event's class, as CLIM's
;;; `handle-event` is:
;;;
;;;   (defmethod viewer-input ((game hop-game) (event key-down)) ...)
;;;
;;; The viewer is asked first for every event, and the platform does what it
;;; does by default (a command's key, its menu on a right press, a drop into
;;; an editor) only when the viewer's method answers false. The methods are
;;; also how the page learns what to send: a tile whose viewer has a method
;;; for `key-down` or `key-up` is sent every key, and one with a method for
;;; `pointer-move` the pointer's movement (`%viewer-wanted-events`). So a
;;; method on `event` itself, or on no class at all, asks for everything.
;;;
;;; Until phase 6 an event was one structure with a `kind`, a viewer's one
;;; method took it apart with `case`, and the platform handled a right
;;; press, a click, a drop and a resize before the viewer was asked: a game
;;; could not use the right button, and a viewer could not learn its size
;;; (#242).
;;;
;;; `event-key` is the character or name a key produces, `event-position`
;;; the key's place on the keyboard as a keyword (`:key-a`, `:arrow-left`),
;;; which a game uses so its keys do not move with the keyboard's layout
;;; (design, *Keys*).

(defclass event ()
  ;; The record the event happened at, or nil.
  ((target :initarg :target :initform nil :reader event-target)
   ;; The modifiers held: `:shift`, `:control`, `:alt`, `:meta`.
   (modifiers :initarg :modifiers :initform nil :reader event-modifiers)))

;;; A key. In an editor, where its caret was, in characters.
(defclass keyboard-event (event)
  ((key :initarg :key :initform nil :reader event-key)
   (code :initarg :code :initform nil :reader event-code)
   (repeat :initarg :repeat :initform nil :reader event-repeat-p)
   (start :initarg :start :initform nil :reader event-start)
   (end :initarg :end :initform nil :reader event-end)))

;;; A key the world asked the page for by name: one an editor's key table
;;; names, or a command's key.
(defclass key-press (keyboard-event) ())
;;; Every key as it goes down and as it comes up, to a viewer with a method
;;; for them: what a game wants. Holding a key repeats its `key-down`.
(defclass key-down (keyboard-event) ())
(defclass key-up (keyboard-event) ())

;;; The pointer, at X and Y in the target's own coordinates: logical pixels
;;; from its corner, or the drawing's units in a drawing. BUTTON is 0 for
;;; the main button, 2 for the other.
(defclass pointer-event (event)
  ((x :initarg :x :initform nil :reader event-x)
   (y :initarg :y :initform nil :reader event-y)
   (button :initarg :button :initform nil :reader event-button)))
(defclass pointer-press (pointer-event) ())
(defclass pointer-release (pointer-event) ())
;;; Sent only to a viewer with a method for it, at most once a frame.
(defclass pointer-move (pointer-event) ())

;;; A button record pressed.
(defclass click (event) ())

;;; The text of an editor changed: TEXT is what it is now, and START and END
;;; are where the caret is. The page says the whole text or, from its second
;;; report on, a change to a text it reported before: CHANGE is `(since number
;;; from to inserted)`, the text of report SINCE with INSERTED in place of its
;;; characters FROM to TO. NUMBER counts an editor's reports, and a whole text
;;; says its own. SINCE is the one before it, or an earlier one when the host
;;; made one change of several that waited. One list, since reading a keyword
;;; costs more than reading a number (#309).
(defclass edit (event)
  ((text :initarg :text :initform nil :reader event-text :writer %set-event-text)
   (start :initarg :start :initform nil :reader event-start)
   (end :initarg :end :initform nil :reader event-end)
   (number :initarg :number :initform nil :reader %edit-number)
   (change :initarg :change :initform nil :reader %edit-change)))

;;; A Cmd-click (Ctrl-click off a Mac) on a place in an editor's text.
(defclass editor-point (event)
  ((start :initarg :start :initform nil :reader event-start)
   (end :initarg :end :initform nil :reader event-end)))

;;; A presentation dragged here: SOURCE is the record that was dragged,
;;; START the place in an editor's text where it was let go.
(defclass drop (event)
  ((source :initarg :source :initform nil :reader event-source)
   (start :initarg :start :initform nil :reader event-start)))

;;; The tile is this size now, in logical pixels.
(defclass resize (event)
  ((width :initarg :width :initform nil :reader event-width)
   (height :initarg :height :initform nil :reader event-height)))

;;; A file the person chose after *Upload File*: its NAME, without the
;;; folder it came from, and its TEXT (#306). It goes on the image host
;;; before any viewer is asked.
(defclass upload (event)
  ((name :initarg :name :initform nil :reader event-file-name)
   (text :initarg :text :initform nil :reader event-text)))

;;; The page shows a frame, SECONDS after the last (#148). It goes to
;;; `viewer-tick`, never to `viewer-input`.
(defclass %frame-event (event)
  ((seconds :initarg :seconds :initform 0 :reader event-seconds)))

;;; The page could not read what the world sent, and asks for everything
;;; again (#240). It goes to no viewer: the command loop sends the surface.
(defclass %resend-event (event) ())

;;; The person dragged the gap between two tiles of a split and let go
;;; (#337): the first tile of each part of the split, by its number, and
;;; each part's size along the split in logical pixels. It goes to no
;;; viewer: the command loop makes the sizes the split's weights.
(defclass %split-event (event)
  ((tiles :initarg :tiles :initform nil :reader %event-split-tiles)
   (sizes :initarg :sizes :initform nil :reader %event-split-sizes)))

;;; What the page around the world has to say, to no viewer: the command
;;; loop hands it to `%host-event`, for which the environment has methods.
;;; The platform knows none, and a world without the environment, an
;;; exported application's (#329), lets them pass.
(defclass %host-event (event) ())

(defgeneric %host-event (event))
(defmethod %host-event ((event %host-event)) nil)

;;; The page's save points for this world (#328, `history.lisp`): whether
;;; it keeps any, and each as `(id name time)`. Sent when the page opens the
;;; world and after each change.
(defclass %save-points-event (%host-event)
  ((kept :initarg :kept :initform nil :reader %event-save-points-kept)
   (points :initarg :points :initform nil :reader %event-save-points)))

;;; The page has made a web page of a system (#329, `export.lisp`), saved
;;; as FILE, or could not, and PROBLEM says why.
(defclass %page-exported-event (%host-event)
  ((file :initarg :file :initform nil :reader %event-page-file)
   (problem :initarg :problem :initform nil :reader %event-page-problem)))

(defun event-position (event)
  (let ((code (event-code event)))
    (if (stringp code) (%code-keyword code) nil)))

;;; "ArrowLeft" → :ARROW-LEFT, "KeyA" → :KEY-A.
(defun %code-keyword (code)
  (let ((out (make-string-output-stream)))
    (dotimes (i (length code))
      (let ((c (char code i)))
        (when (and (> i 0) (upper-case-p c)) (write-char #\- out))
        (write-char (char-upcase c) out)))
    (%intern-keyword (get-output-stream-string out))))

;;; Is a modifier held? `:shift`, `:control`, `:alt`, `:meta`.
(defun event-modifier-p (event modifier)
  (if (member modifier (event-modifiers event)) t nil))

;;; The class each of the page's messages is read into. `:pointer` is a
;;; press or a release by its `:action`.
(defvar %event-classes
  '((:key . key-press) (:key-down . key-down) (:key-up . key-up)
    (:pointer-move . pointer-move) (:click . click) (:edit . edit) (:point . editor-point)
    (:drop . drop) (:resize . resize) (:frame . %frame-event) (:upload . upload)
    (:resend . %resend-event) (:split-sizes . %split-event)
    (:save-points . %save-points-event) (:page-exported . %page-exported-event)))

;;; The text of an event as an event. Read with the standard syntax and no
;;; `#.`, since the text comes from outside; anything malformed, or of a
;;; kind the world does not know, is no event at all.
(defun %parse-event (text)
  ;; Everything, the reading and the taking apart, is under the handler: a
  ;; property list that is not one (`(:key :key "a" . 5)`) is no event,
  ;; and not an error in the command loop (review of #139).
  (handler-case
      (let ((form (%read-event-text text)))
        (if (and (consp form) (keywordp (car form))
                 (listp (cdr form)) (evenp (list-length (cdr form))))
            (let* ((plist (cdr form))
                   (class (if (eq (car form) :pointer)
                              (case (getf plist :action)
                                (:down 'pointer-press)
                                (:up 'pointer-release)
                                (t nil))
                              (cdr (assoc (car form) %event-classes)))))
              (and class (%make-event class plist)))
            nil))
    (error () nil)))

;;; An event of CLASS from the page's property list, with each value of the
;;; kind its slot takes, or nil.
(defun %make-event (class plist)
  (flet ((of-type (key test) (let ((v (getf plist key))) (if (funcall test v) v nil)))
         (record (key) (let ((id (getf plist key))) (if (integerp id) (find-record id) nil))))
    (let ((place (lambda (n) (and (integerp n) (>= n 0))))
          (size (lambda (n) (and (realp n) (>= n 0))))
          (target (record :target))
          (modifiers (remove-if-not #'keywordp (of-type :modifiers #'%short-proper-list-p))))
      (case class
        ((key-press key-down key-up)
         (make-instance class :target target :modifiers modifiers
                              :key (of-type :key #'stringp) :code (of-type :code #'stringp)
                              :repeat (if (getf plist :repeat) t nil)
                              :start (of-type :start place) :end (of-type :end place)))
        ((pointer-press pointer-release pointer-move)
         (make-instance class :target target :modifiers modifiers
                              :x (of-type :x #'realp) :y (of-type :y #'realp)
                              :button (of-type :button #'integerp)))
        (edit (make-instance 'edit :target target :text (of-type :text #'stringp)
                                   :start (of-type :start place) :end (of-type :end place)
                                   :number (of-type :number place)
                                   :change (of-type :change #'%edit-change-p)))
        (editor-point (make-instance 'editor-point :target target :modifiers modifiers
                                                   :start (of-type :start place)
                                                   :end (of-type :end place)))
        (drop (make-instance 'drop :target target :source (record :source)
                                   :start (of-type :start place)))
        (resize (make-instance 'resize :target target :width (of-type :width size)
                                       :height (of-type :height size)))
        (%frame-event (make-instance '%frame-event :seconds (or (of-type :seconds size) 0)))
        (upload (make-instance 'upload :name (of-type :name #'stringp)
                                       :text (of-type :text #'stringp)))
        (%split-event
         (let ((tiles (of-type :tiles #'%short-proper-list-p))
               (sizes (of-type :sizes #'%short-proper-list-p)))
           (make-instance '%split-event
                          :tiles (and (every #'integerp tiles) tiles)
                          :sizes (and (every (lambda (n) (and (integerp n) (plusp n))) sizes)
                                      sizes))))
        (%save-points-event
         (make-instance '%save-points-event :kept (if (getf plist :kept) t nil)
                                            :points (of-type :points #'%short-proper-list-p)))
        (%page-exported-event
         (make-instance '%page-exported-event :file (of-type :file #'stringp)
                                              :problem (of-type :problem #'stringp)))
        (t (make-instance class :target target :modifiers modifiers))))))

;;; Is this what an edit's `:change` may be, `(since number from to inserted)`?
;;; Asked for every key, so written out: `every` parses its arguments.
(defun %edit-change-p (value)
  (and (%short-proper-list-p value)
       (eq (list-length value) 5)
       (%edit-place-p (first value))
       (%edit-place-p (second value))
       (%edit-place-p (third value))
       (%edit-place-p (fourth value))
       (stringp (fifth value))))

(defun %edit-place-p (value) (and (integerp value) (>= value 0)))

;;; ------------------------------------------------------------------------
;;; Reading an event
;;;
;;; An event is a list of keywords, integers, doubles, strings, t, nil and
;;; lists of those, as the page's `print` writes them. The Lisp reader read
;;; it, under the standard syntax and with no `#.`, and took 3.3 ms of a
;;; key's 28 natively (#169); this reads just those kinds, in one pass, and
;;; anything else in the text makes it no event at all. Nothing is ever
;;; evaluated, and no symbol but a keyword is made.

(defun %read-event-text (text)
  (let ((count (length text)))
    (multiple-value-bind (form at) (%read-event-item text (%skip-blanks text 0 count) count)
      (if (and (not (eq form '%invalid)) (eq (%skip-blanks text at count) count))
          form
          nil))))

(defun %skip-blanks (text at count)
  (if (and (< at count) (%event-blank-p (char text at)))
      (%skip-blanks text (+ at 1) count)
      at))

;;; Characters are immediate, so `eq` compares them; `member` would parse
;;; its keywords once for every character read.
(defun %event-blank-p (c)
  (or (eq c #\Space) (eq c #\Tab) (eq c #\Newline) (eq c #\Return)))

;;; The item starting at AT, and where it ends; `%invalid` for anything
;;; this reader does not take. Tokens are read where they lie in TEXT, not
;;; cut out first: `subseq`, `string-upcase` and `parse-integer` each cost
;;; more than reading a whole token this way (#169).
(defun %read-event-item (text at count)
  (if (>= at count)
      (values '%invalid at)
      (let ((c (char text at)))
        (cond ((eq c #\() (%read-event-list text (+ at 1) count nil))
              ((eq c #\") (%read-event-string text (+ at 1) count))
              (t (let ((end (%token-end text at count)))
                   (values (%event-token text at end) end)))))))

(defun %read-event-list (text at count items)
  (let ((at (%skip-blanks text at count)))
    (cond ((>= at count) (values '%invalid at))
          ((eq (char text at) #\)) (values (nreverse items) (+ at 1)))
          (t (multiple-value-bind (item end) (%read-event-item text at count)
               (if (eq item '%invalid)
                   (values '%invalid end)
                   (%read-event-list text end count (cons item items))))))))

;;; A string after its opening quote, and where it ends.
(defun %read-event-string (text at count)
  (%read-event-runs text at count nil nil 0))

;;; The string is the runs of TEXT between its escapes, each escaped
;;; character a run of one, found and copied by the string primitives a
;;; chunk at a time (#236). An editor's whole text came in every `:edit`
;;; until #309, and still comes in the first; read a character at a time it cost 120 steps a character, 260 with
;;; a documentation string in it. RUNS are the ranges found so far, newest
;;; first, and LENGTH their total; QUOTE is the next `"` from AT, kept while
;;; it is still ahead, so a run of escapes does not search for it again.
(defun %read-event-runs (text at count quote runs length)
  (let ((quote (if (and quote (>= quote at)) quote (%position-of-char #\" text at count))))
    (if (null quote)
        (values '%invalid count)
        (let ((escape (%position-of-char #\\ text at quote)))
          (if (null escape)
              (values (%join-runs text (cons (cons at quote) runs) (+ length (- quote at)))
                      (+ quote 1))
              ;; The escaped character is before QUOTE, or is it.
              (%read-event-runs text (+ escape 2) count quote
                                (cons (cons (+ escape 1) (+ escape 2)) (cons (cons at escape) runs))
                                (+ length (- escape at) 1)))))))

;;; One string of LENGTH characters, the RUNS of TEXT, newest first, so it
;;; is filled from its end.
(defun %join-runs (text runs length)
  (%copy-runs text runs (%make-string length #\Space) length))

(defun %copy-runs (text runs string end)
  (if (null runs)
      string
      (let* ((run (car runs))
             (start (- end (- (cdr run) (car run)))))
        (%copy-chars text (car run) (cdr run) string start)
        (%copy-runs text (cdr runs) string start))))

;;; The characters of TEXT from START to END as a new string, in upper case
;;; if UPCASE, which only a short token asks for.
(defun %copy-range (text start end upcase)
  (if upcase
      (%copy-event-chars (%make-string (- end start) #\Space) text start end 0 upcase)
      (%copy-chars text start end (%make-string (- end start) #\Space) 0)))

(defun %copy-event-chars (copy text i end j upcase)
  (if (>= i end)
      copy
      (let ((c (char text i)))
        (setf (aref copy j) (if upcase (char-upcase c) c))
        (%copy-event-chars copy text (+ i 1) end (+ j 1) upcase))))

(defun %token-end (text at count)
  (if (and (< at count)
           (let ((c (char text at)))
             (not (or (%event-blank-p c) (eq c #\() (eq c #\)) (eq c #\")))))
      (%token-end text (+ at 1) count)
      at))

;;; The token from START to END: a keyword, t, nil, an integer or a double.
(defun %event-token (text start end)
  (let ((count (- end start))
        (first (char text start)))
    (cond ((and (eq first #\:) (> count 1))
           (%intern-keyword (%copy-range text (+ start 1) end t)))
          ((and (eq count 1) (char-equal first #\t)) t)
          ((and (eq count 3) (char-equal first #\n) (char-equal (char text (+ start 1)) #\i)
                (char-equal (char text (+ start 2)) #\l))
           nil)
          (t (let* ((negative (eq first #\-))
                    (digits (if (or negative (eq first #\+)) (+ start 1) start)))
               (cond ((and (< digits end) (< (- end digits) 16) (%all-digits-p text digits end))
                      (let ((n (%event-digits-value text digits end 0)))
                        (if negative (- n) n)))
                     ((%float-range-p text start end)
                      (%parse-double (%copy-range text start end nil)))
                     (t '%invalid)))))))

(defun %all-digits-p (text at end)
  (or (eq at end)
      (and (digit-char-p (char text at)) (%all-digits-p text (+ at 1) end))))

(defun %event-digits-value (text at end n)
  (if (eq at end)
      n
      (%event-digits-value text (+ at 1) end (+ (* n 10) (digit-char-p (char text at))))))

;;; Digits with a sign, a point or an exponent, as the page writes a
;;; fraction: `3.5`, `-0.25`, `1e-7`.
(defun %float-range-p (text at end)
  (and (< at end)
       (%float-chars-p text at end nil)))

(defun %float-chars-p (text at end digit)
  (if (eq at end)
      digit
      (let ((c (char text at)))
        (cond ((digit-char-p c) (%float-chars-p text (+ at 1) end t))
              ((or (eq c #\-) (eq c #\+) (eq c #\.) (eq c #\e) (eq c #\E))
               (%float-chars-p text (+ at 1) end digit))
              (t nil)))))

;;; ------------------------------------------------------------------------
;;; Posting to the command loop (phase 5 step D, #149)
;;;
;;; Output records belong to the command loop, which runs in the main
;;; process: only it creates, changes or removes records and flushes the
;;; display. Another process that wants something on the screen posts a
;;; thunk, which the command loop runs between events, followed by
;;; redisplay, as it runs a command; viewer code holds no lock. This is the
;;; rule of CLIM's event queue, and of most toolkits (Swing's `invokeLater`
;;; and `invokeAndWait`). The other choice was one lock around every record
;;; operation and every flush, which every operation would pay for, and
;;; under which a viewer could still see another process's half-finished
;;; change.

;;; What was posted and not yet run, newest first, in a cell that only an
;;; atomic compare-and-swap changes, so that two processes posting at once
;;; lose nothing. Each entry is the thunk and whether the viewers are drawn
;;; again after it.
(defvar %posted-thunks (vector nil))

;;; Set by the machine's `%post-event` when it found the command loop not
;;; waiting; its next `%await-event` then answers `(:posted)` at once.
(defvar %event-posted nil)

;;; Queue THUNK for the command loop, and wake it. After it, as after a
;;; command, every visible viewer is drawn again, unless REDISPLAY is nil:
;;; then the display is only flushed. A thunk that only adds to records
;;; already on the page needs no more, and the listener's output is such a
;;; thunk every `%lines-a-flush` lines: drawing every viewer after each
;;; drew one beside the listener a hundred times for 2,000 printed lines
;;; (#235).
(defun post-to-command-loop (thunk &key (redisplay t))
  (let ((entry (cons thunk redisplay)))
    (do () ((let ((old (svref %posted-thunks 0)))
              (eq old (%compare-and-swap-svref %posted-thunks 0 old (cons entry old)))))))
  (%post-event)
  ;; Replay waits on the queue itself (`%replay-listener-form`).
  (%process-wake %posted-thunks)
  nil)

;;; Run THUNK in the command loop and answer its values: at once in the
;;; command loop itself, and from another process by posting it and waiting
;;; (parked, #147) until it has run. An error in THUNK is the command
;;; loop's, reported in the focused viewer; the caller gets no values.
(defun call-in-command-loop (thunk)
  (if (%process-main-p (%current-process))
      (funcall thunk)
      (let ((done (vector nil nil)))
        (post-to-command-loop
         (lambda ()
           (unwind-protect (setf (svref done 1) (multiple-value-list (funcall thunk)))
             (setf (svref done 0) t)
             (%process-wake done))))
        (%wait-until (lambda () (svref done 0)) :on done)
        (values-list (svref done 1)))))

;;; Everything posted so far, oldest first, taken off the queue at once:
;;; each entry a thunk and whether to redraw after it.
(defun %take-posted ()
  (do () (nil)
    (let ((old (svref %posted-thunks 0)))
      (when (eq old (%compare-and-swap-svref %posted-thunks 0 old nil))
        (return (reverse old))))))

;;; Run what was posted, each as a command is run, and redisplay once after
;;; them all if any of them asked for it, else only flush; whether there was
;;; anything.
(defun %run-posted ()
  (let ((entries (%take-posted))
        (redisplay nil))
    (when entries
      (dolist (entry entries)
        (%run-command (car entry))
        (when (cdr entry) (setq redisplay t)))
      (if redisplay (%after-event) (flush-display))
      t)))

;;; The next event from the host, or nil when the host will never have one.
;;; Anything it cannot read is skipped, with a line on the host's error
;;; console (not `*error-output*`, which a form waiting for a line inside
;;; the listener has bound to the listener):
;;; an event the page and the world disagree about is the page's mistake or
;;; the world's, and dropping it in silence once hid that no event with a
;;; fraction ever arrived (#229). What other processes posted is run first,
;;; and whenever they wake the loop with `(:posted)`.
(defun %next-event ()
  (do () (nil)
    (%run-posted)
    (let ((text (%await-event)))
      (cond ((null text) (return nil))
            ((equal text "(:posted)"))
            (t (let ((event (%parse-event text)))
                 (if event
                     (return event)
                     (format %error-console "~&; an event the world cannot read was dropped: ~A~%"
                             (if (> (length text) 200) (subseq text 0 200) text)))))))))

;;; ------------------------------------------------------------------------
;;; The surface and its layout (decision 8)
;;;
;;; The surface is a tree: a viewer, or `(:split direction (weight
;;; layout)...)`, direction `:horizontal` (side by side) or `:vertical`.
;;; `open-viewer` splits it (#207). It is the tree of the desktop shown;
;;; switching desktops saves it and loads another (`ui-desktops.lisp`,
;;; #326). One viewer can be **zoomed** to
;;; fill the surface for a while: the tree under it does not change, so
;;; zooming again puts every tile back where it was.

(defvar *surface* nil)

;;; Run THUNK where the page is changed (#234): at once in the command
;;; loop, and where there is no page, a world at a terminal; from a form's
;;; thread or any other process, in the command loop, waiting for it. The
;;; functions a person calls to change the page go through this, as
;;; `open-viewer` always did: the first thing anyone types after it is
;;; `close-viewer`, and the Hanoi tutorial's last exercise calls `redisplay`
;;; from a thread of its own.
(defun %in-command-loop (thunk)
  (if (or (null *surface*) (%process-main-p (%current-process)))
      (funcall thunk)
      (call-in-command-loop thunk)))
(defvar %focused-viewer nil)
(defvar %zoomed nil)
;;; The command line, docked under the tiles, and the viewer a command typed
;;; there runs on: the one that last had the focus among the tiles
;;; (`ui-commands.lisp`).
(defvar *command-line* nil)
(defvar %command-target nil)
;;; The strip of desktops, docked above the tiles (`ui-desktops.lisp`).
(defvar *desktop-strip* nil)

;;; What the page shows: the zoomed viewer alone, or the whole tree, with
;;; the strip of desktops docked above it and the command line under it if
;;; there are those (`ui-desktops.lisp`, `ui-commands.lisp`); a weight of 0
;;; is the page's sign for "as high as its contents".
(defun %shown-layout ()
  (let ((tiles (if (and %zoomed (member %zoomed (%layout-viewers *surface*)))
                   %zoomed
                   *surface*)))
    (if (and tiles (or *command-line* *desktop-strip*))
        (list* :split :vertical
               (append (and *desktop-strip* (list (list 0 *desktop-strip*)))
                       (list (list 1 tiles))
                       (and *command-line* (list (list 0 *command-line*)))))
        tiles)))

;;; The viewers in tiles on the page: the visible ones but the docked ones.
(defun %tile-viewers ()
  (remove *desktop-strip* (remove *command-line* (visible-viewers))))

(defun %layout-viewers (layout)
  (cond ((null layout) nil)
        ((typep layout 'viewer) (list layout))
        (t (mapcan (lambda (part) (%layout-viewers (cadr part))) (cddr layout)))))

;;; The viewers on the page, or in LAYOUT. A viewer a zoomed one hides is
;;; not visible: it is not drawn, and does not tick (design, *Viewers nobody
;;; sees*).
(defun visible-viewers (&optional (layout (%shown-layout)))
  (%layout-viewers layout))

(defun focused-viewer () %focused-viewer)

;;; The layout as the renderer reads it. A tile the page has is named by
;;; its number alone, so it keeps its contents; one it does not have, or
;;; every one if WHOLE, is sent whole, which marks it as on the page.
(defun %layout-node (layout whole)
  (cond ((null layout) nil)
        ((typep layout 'viewer)
         (let ((tile (viewer-tile layout)))
           (if (or whole (not (%record-shown tile)))
               (record-node tile)
               (list :tile (record-id tile) nil))))
        (t (list* :split (cadr layout)
                  (mapcar (lambda (part) (list (car part) (%layout-node (cadr part) whole)))
                          (cddr layout))))))

;;; Which display protocol this world speaks, said with every `:reset`
;;; (`docs/display.md`). A page that knows an older one says so, where it
;;; would otherwise draw what it understood and stay silent about the rest.
;;; Raised when a message changes its meaning; a new kind of message or of
;;; node does not need it, since a page draws what it does not know plainly.
;;; 2: a viewer is shown in a tile whose frame the world draws (#206).
;;; 3: an edit may say what changed since the last one (#309). A page sends
;;; the whole text to a world that speaks an older one.
;;; A `defparameter`, so that an older world rebuilt from newer sources says
;;; what it speaks now.
(defparameter %display-protocol 3)

;;; Show LAYOUT, from nothing: what the page is told when the environment
;;; starts and after an interrupt, since a page that was reloaded or a
;;; command loop that was abandoned may have lost anything.
(defun show-surface (layout)
  (setq *surface* layout)
  (%send-surface t)
  layout)

;;; Send the surface to the page whole, as if it had shown nothing, each
;;; viewer told first that it was restarted when RESTART is true. The page's
;;; `(:resend)` asks for this without RESTART (#240): the page lost only what
;;; it was sent, and the listener's `viewer-restarted` puts back its state
;;; as if no form were running when none is alive.
(defun %send-surface (restart)
  (unless (member %focused-viewer (visible-viewers))
    (setq %focused-viewer (car (%tile-viewers))))
  (clrhash %shown-records)
  (setq %display-queue nil)
  (dolist (viewer (%layout-viewers *surface*))
    (%mark-shown (viewer-tile viewer) nil)
    (setf (%tile-frame-value (viewer-tile viewer)) nil))
  ;; Every viewer is told it was restarted, not only the visible ones: a
  ;; listener a zoom hides, or on a desktop out of sight, may have been
  ;; abandoned inside a form as much as one in sight (#326).
  (when restart
    (dolist (viewer (append (visible-viewers)
                            (remove-if (lambda (viewer) (member viewer (visible-viewers)))
                                       (%layout-viewers *surface*))
                            (%other-desktops-viewers)))
      (%run-command (lambda () (viewer-restarted viewer)) viewer)))
  (dolist (viewer (visible-viewers))
    ;; Each as a command: an error in `viewer-restarted` or `display-viewer`
    ;; is reported in the viewer and the surface is shown all the same.
    ;; Outside any handler, it ended the program, which was started again
    ;; and failed again, and was stopped after three tries (#157, #230).
    (%run-command (lambda () (%redisplay-frame viewer)) viewer)
    (when (viewer-display-time viewer)
      (%run-command (lambda () (%redisplay-contents viewer)) viewer)))
  ;; The theme first, so that the page has every ink before it draws.
  (%queue-message (lambda () (%theme-message *theme*)))
  (%queue-message (lambda () (list :reset (%layout-node (%shown-layout) t)
                                   :protocol %display-protocol)))
  ;; Nothing has the focus yet, when the environment starts on a surface of
  ;; its own: the focused viewer chooses, now that it has drawn, so that a
  ;; form can be typed into at once and any other tile takes the keys
  ;; (#302, #241).
  (when (and (null %focused-record) %focused-viewer)
    (setq %focused-record (viewer-focus-record %focused-viewer)))
  (when %focused-record
    (push (list :focus %focused-record) %display-queue)))

;;; Arrange the viewers again, keeping their contents. A viewer that leaves
;;; the page is marked as gone from it, so that it is sent whole when it
;;; comes back: the page forgets what a layout leaves out.
(defun set-layout (layout)
  (%in-command-loop
   (lambda ()
     (let ((before (visible-viewers)))
       (setq *surface* layout)
       (unless (member %zoomed (%layout-viewers layout)) (setq %zoomed nil))
       (%relayout before))))
  layout)

(defun %relayout (before)
  (let ((after (visible-viewers)))
    (dolist (viewer before)
      (unless (member viewer after) (%mark-shown (viewer-tile viewer) nil)))
    (unless (member %focused-viewer after)
      (setq %focused-viewer (car (%tile-viewers))))
    (%queue-message (lambda () (list :layout (%layout-node (%shown-layout) nil))))))

;;; Make SIZES the weights of the split whose parts begin with the tiles
;;; numbered TILES, as the page reports when a drag of the gap between two
;;; of them ends (#337). The page has moved the tiles already; the world
;;; keeps the sizes, so that the next layout it sends, a desktop switched
;;; back to, and a reload have them. A split is a list with no identity of
;;; its own, and a tile is in one part only, so the first tiles of its
;;; parts name it. If the layout changed since the drag began and no split
;;; matches, the page is sent the layout as the world has it.
(defun %resize-split (tiles sizes)
  (let ((layout (and (cdr tiles) (eql (length tiles) (length sizes))
                     (%split-with-sizes *surface* tiles sizes))))
    (if layout
        (setq *surface* layout)
        (%relayout (visible-viewers)))))

;;; LAYOUT with the split whose parts begin with TILES weighted by SIZES, or
;;; nil if it has no such split.
(defun %split-with-sizes (layout tiles sizes)
  (if (or (null layout) (typep layout 'viewer))
      nil
      (let ((parts (cddr layout)))
        (if (equal (mapcar #'%layout-first-tile parts) tiles)
            (list* :split (cadr layout)
                   (mapcar (lambda (part size) (list size (cadr part))) parts sizes))
            (let* ((found nil)
                   (changed (mapcar (lambda (part)
                                      (let ((inner (and (not found)
                                                        (%split-with-sizes (cadr part) tiles sizes))))
                                        (if inner
                                            (progn (setq found t) (list (car part) inner))
                                            part)))
                                    parts)))
              (and found (list* :split (cadr layout) changed)))))))

;;; The number of the first tile in a part of a split.
(defun %layout-first-tile (part)
  (let* ((viewer (car (%layout-viewers (cadr part))))
         (tile (and viewer (viewer-tile viewer))))
    (and tile (record-id tile))))

;;; Zoom VIEWER, or with nil, put the zoomed one back.
(defun %set-zoom (viewer)
  (let ((before (visible-viewers)))
    (setq %zoomed viewer)
    (%relayout before)))

;;; LAYOUT with OLD replaced by NEW (nil: taken out; a split left with one
;;; part becomes that part).
(defun %layout-replacing (layout old new)
  (cond ((eq layout old) new)
        ((or (null layout) (typep layout 'viewer)) layout)
        (t (let ((parts nil))
             (dolist (part (cddr layout))
               (let ((inner (%layout-replacing (cadr part) old new)))
                 (when inner (push (list (car part) inner) parts))))
             (setq parts (nreverse parts))
             (cond ((null parts) nil)
                   ((null (cdr parts)) (cadr (car parts)))
                   (t (list* :split (cadr layout) parts)))))))

;;; ------------------------------------------------------------------------
;;; Redisplay by reconciliation (decision 4)
;;;
;;; A viewer that redraws after commands draws itself again into fresh
;;; records, and the fresh tree is compared with the one on the page. Where
;;; a fresh record is of the same kind as the old one in its place (or has
;;; the same key), the fresh one stays and takes the old one's identity
;;; (#157): the page knows records only by number, so it sees the same
;;; record changed, and only what differs is sent. Keeping the fresh record,
;;; and not the old one with the fresh one's properties copied into it,
;;; means every slot is as last drawn (a presentation's object, the
;;; function that drew it), and a record `display-viewer` kept a pointer to
;;; is the one on the page. This is the reconciliation React
;;; made familiar in 2013 for its "virtual DOM" (React's documentation,
;;; *Reconciliation*), done here over output records, as CLIM's incremental
;;; redisplay compares records and not what is on the screen. An editor
;;; that keeps its identity keeps its node in the page, and so its caret.

(defun redisplay (viewer)
  (%in-command-loop (lambda () (%redisplay-contents viewer) (flush-display)))
  viewer)

;;; ------------------------------------------------------------------------
;;; When something done for a viewer fails (#232)
;;;
;;; A command run on a viewer, its drawing, or its tick may signal an error
;;; nobody handles. The command loop gives it to the viewer it happened in,
;;; never to whichever viewer has the focus, and goes on: each viewer is
;;; drawn as a command of its own, so one whose `display-viewer` signals
;;; stops no other from being drawn. A typo in `display-viewer` is the first
;;; mistake of anyone following a tutorial; until #232 it left every viewer
;;; after it undrawn, and the message went to the focused one and stayed.
;;;
;;; What is done with the error is a generic function, so that an
;;; application decides: show it, log it, offer to send it somewhere.

;;; True in a form the listener runs, whose errors are its own (below,
;;; *The command loop*); and the viewer an error in a command is for,
;;; while one runs on it (`%run-command`).
(defvar %listener-evaluating nil)
(defvar %erring-viewer nil)

(defgeneric viewer-error (viewer condition))

;;; The default shows the condition's text in red at the end of the
;;; viewer's next drawing, once: the drawing after it does not have it, and
;;; reconciliation takes it away. A drawing that itself failed shows only
;;; the text, in place of the half-drawn contents. A viewer that is never
;;; drawn again by itself (display time nil, as the listener's) has the
;;; line written at its end, as there is no next drawing to put it in.
(defmethod viewer-error ((viewer viewer) condition)
  (let ((text (%condition-text condition)))
    (if (viewer-display-time viewer)
        (setf (%viewer-complaint viewer) text)
        (let ((stream (make-record-stream (viewer-record viewer))))
          (with-ink (stream +error+)
            (format stream "~&; ~A~%" text))))))

;;; Draw VIEWER's contents into a fresh root and answer it, with its
;;; complaint, if it has one, at the end. If `display-viewer` signals, or
;;; fills the heap (as in `%run-command`), the condition goes to `viewer-error`, and the contents become the complaint
;;; alone; if that made none, the answer is nil and the viewer keeps what it
;;; showed. A drawing that fails stops a viewer drawn every frame from being
;;; ticked (`%tick-viewers`). In a form the listener runs, the error is the
;;; form's, for its debugger.
;;; The fields drawn so far in the viewer being drawn, in a list's car
;;; (`ui-fields.lisp`).
(defvar %fields-drawn nil)

;;; The viewer whose contents are being drawn, for `command-button` and
;;; `text-field`. Proclaimed above `%draw-contents`, which binds it: below
;;; it, as it was until #302, the binding there was lexical, and a field
;;; drawn never found its viewer.
(defvar %drawing-viewer nil)

;;; Where `updating-output` looks for the record it made last time, and
;;; notes the ones it makes now: a vector of the last drawing's records at
;;; this level, the tail to look from next, this drawing's records, newest
;;; first, and how many it has made, for the ids it numbers itself (#299).
;;; Nil outside a viewer's drawing.
(defvar %output-scope nil)

(defun %make-output-scope (previous)
  (vector previous previous nil 0))

(defun %draw-contents (viewer)
  (let* ((fresh (make-instance 'viewer-root :viewer viewer))
         (fields (list nil))
         (scope (%make-output-scope (%viewer-updating-output viewer)))
         (drawn (block drawing
                  (handler-bind ((serious-condition
                                   (lambda (condition)
                                     (unless %listener-evaluating
                                       (viewer-error viewer condition)
                                       (return-from drawing nil)))))
                    (let ((*standard-output* (make-record-stream fresh))
                          (%drawing-viewer viewer)
                          (%fields-drawn fields)
                          (%output-scope scope)
                          (*package* (viewer-package viewer)))
                      (display-viewer viewer *standard-output*))
                    t))))
    ;; The fields this drawing drew are the viewer's; one not drawn again
    ;; is forgotten, with whatever was typed into it.
    (when drawn
      (setf (%viewer-fields viewer) (car fields)
            (%viewer-updating-output viewer) (nreverse (svref scope 2))))
    (unless drawn
      (setf (%viewer-ticking-stopped viewer) t)
      (setq fresh (and (%viewer-complaint viewer)
                       (make-instance 'viewer-root :viewer viewer))))
    (when (and fresh (%viewer-complaint viewer))
      (let ((stream (make-record-stream fresh)))
        (with-ink (stream +error+)
          (format stream "~&; ~A~%" (%viewer-complaint viewer))))
      (setf (%viewer-complaint viewer) nil))
    (values fresh drawn)))

;;; Draw VIEWER's contents again and reconcile them with what the page
;;; has; true if `display-viewer` finished (`%draw-contents`).
(defun %redisplay-contents (viewer)
  (let ((root (viewer-record viewer)))
    (multiple-value-bind (fresh drawn) (%draw-contents viewer)
      (when fresh (%reconcile-children root root fresh))
      drawn)))

;;; FRESH stands for OLD from now on, which is of the same kind: it takes
;;; OLD's identity and what the page has of it, and the page is told what
;;; differs. Answers FRESH.
(defun %reconcile (old fresh)
  (%take-identity fresh old)
  ;; Properties: compared with what the page has, OLD's; as they are
  ;; first, which after most redisplays is all it takes, and only if they
  ;; differ as the page would read them (turning every property into its
  ;; wire value was half of what reconciling a drawing cost).
  (let ((wanted (record-properties fresh)))
    (unless (equal (record-properties old) wanted)
      (setf (record-properties fresh) (copy-list (record-properties old)))
      (unless (equal (%public-properties old) (mapcar #'%wire-value wanted))
        (%set-properties fresh wanted))
      (setf (record-properties fresh) wanted)))
  (%reconcile-contents fresh old)
  fresh)

;;; What FRESH has beyond its properties, compared with OLD's: a text's
;;; characters, an editor's text and caret, a container's children. Which
;;; of these a record has depends on its class alone, so it is worked out
;;; once per class and kept (`%record-sort`): a `typecase` asked three
;;; class questions every time, and a generic function called on a dozen
;;; classes in turn missed its inline cache nearly every time (#169).
(defun %reconcile-contents (fresh old)
  (case (%record-sort fresh)
    (:text
     (if (string= (record-text old) (record-text fresh))
         (setf (%text-sent fresh) (%text-sent old))
         (progn (setf (%text-sent fresh) nil)
                (%note-change fresh '(:text)))))
    (:editor
     ;; The page goes on reporting changes to what it reported last.
     (setf (%editor-reported fresh) (%editor-reported old))
     (if (string= (editor-text old) (editor-text fresh))
         ;; The caret stays where the person left it.
         (setf (editor-start fresh) (editor-start old)
               (editor-end fresh) (editor-end old))
         (set-editor-text fresh (editor-text fresh))))
    ((:container :presentation) (%reconcile-children fresh old fresh))
    (t nil)))

(defvar %record-sorts (make-hash-table :test 'eq))

(defun %record-sort (record)
  (let ((class (class-of record)))
    (or (gethash class %record-sorts)
        (setf (gethash class %record-sorts)
              (cond ((typep record 'text-record) :text)
                    ((typep record 'editor-record) :editor)
                    ((typep record 'presentation-record) :presentation)
                    ((typep record 'container-record) :container)
                    (t :other))))))

;;; FRESH takes OLD's number, and what the page knows by it: whether it is
;;; shown, the table events find records in, the focus, and any note queued
;;; about OLD, which is now about FRESH. OLD is shown no more.
(defun %take-identity (fresh old)
  (setf (slot-value fresh 'id) (record-id old))
  (setf (%record-shown fresh) (%record-shown old)
        (%record-noted fresh) (%record-noted old))
  (when (eq (%record-shown old) t)
    (setf (gethash (record-id old) %shown-records) fresh))
  (when (eq %focused-record old) (setq %focused-record fresh))
  (when %display-queue
    (%renote old fresh %display-queue))
  (setf (%record-shown old) nil
        (%record-noted old) nil))

;;; Each queued note about OLD made a note about FRESH. A note is a short
;;; flat list, `(:set record name)` or `(:add parent child)`, so only its
;;; elements are looked at: `subst` walked into every property list in the
;;; queue, once for every record reconciled (#169).
(defun %renote (old fresh notes)
  (dolist (note notes)
    (do ((tail note (cdr tail)))
        ((atom tail))
      (when (eq (car tail) old) (setf (car tail) fresh)))))

;;; Replace RECORD's properties with PLIST, telling the page each one that
;;; changed; one that is gone is sent as nil.
(defun %set-properties (record plist)
  (let ((old (record-properties record))
        (changed nil))
    (do ((tail plist (cddr tail)))
        ((endp tail))
      (unless (equal (getf old (car tail) '%none) (cadr tail))
        (push (car tail) changed)))
    (do ((tail old (cddr tail)))
        ((endp tail))
      (when (eq (getf plist (car tail) '%none) '%none)
        (push (car tail) changed)))
    (setf (record-properties record) (copy-list plist))
    (dolist (name (nreverse changed))
      (%note-change record (list :set name)))))

;;; Does RECORD say who it is, so that it can be found wherever it moved
;;; to? A record with a key does, and so does a presentation: it stands for
;;; its object, as a disk of the Tower of Hanoi stands for its number.
(defun %identified-p (record)
  (or (record-key record) (eq (%record-sort record) :presentation)))

;;; Can OLD stand for FRESH? Same class, and so the same kind, and the same
;;; key; for a presentation with no key, the same type and an `eql` object,
;;; as CLIM's `updating-output` compares its unique ids with `eql` unless
;;; told otherwise. `equal` on the objects could walk a large structure, or
;;; a circular one forever. Asking each its kind as well, a generic
;;; function called on a dozen classes in turn, cost more than the rest of
;;; the test (#169).
(defun %same-record-p (old fresh)
  (and (eq (class-of old) (class-of fresh))
       (let ((key (record-key fresh)))
         (if (or key (not (eq (%record-sort fresh) :presentation)))
             ;; Most keys are nil, and `equal` is a call.
             (let ((old-key (record-key old)))
               (or (eq old-key key) (equal old-key key)))
             (and (null (record-key old))
                  (eq (%record-slot old 9 type) (%record-slot fresh 9 type))
                  (let ((a (%record-slot old 8 object)) (b (%record-slot fresh 8 object)))
                    (or (eq a b) (eql a b))))))))

;;; TARGET, which stays, is to hold the children FRESH was drawn with, where
;;; the page has OLD's (TARGET is OLD for a viewer's root, FRESH below it).
;;; Each fresh child that matches an old one takes that one's identity;
;;; old ones nothing matched are removed; and the fewest are moved to put
;;; the rest in order, each change told to the page.
;;;
;;; A child that says who it is (`%identified-p`) is matched wherever it
;;; was. The others are matched in order with old children of their own
;;; kind, skipping the rest: a disk leaving the middle of a drawing then
;;; leaves the pegs after it matched with themselves. Matching them by
;;; their place among all the children, as this did first, shifted every
;;; one after the disk onto a record of another kind, and they were all
;;; taken away and sent again.
;;;
;;; Both searches begin where the last match of their sort left off, since
;;; nearly every redisplay draws its children in the order it drew them
;;; last: then each child is found at the first place tried, and the whole
;;; is linear in the number of children. An old child once matched is
;;; marked in TAKEN, a vector by place, so asking whether it is taken
;;; costs one step. Until #231 an identified child searched from the front
;;; every time, and asked of each old child whether a list of those
;;; already matched held it: a hundred presented rows cost 7.2 M steps an
;;; event, a hundred rows with a button 28 M, against 50 ms for phase 6.
;;; A table from object to old child was the other way to find a moved
;;; one, but an object with identity hashes by its type alone in Quokka
;;; (never by its address, which a collection changes), so a hundred cards
;;; would all fall in one bucket: the table would be the same search.
(defun %reconcile-children (target old fresh)
  (let* ((olds (record-children old))
         (freshes (record-children fresh))
         (taken (%make-vector (length olds) nil))
         ;; Where the next unidentified child begins looking, and its place.
         (cursor olds)
         (cursor-place 0)
         ;; And where the next identified one does.
         (found olds)
         (found-place 0)
         (pairs
           ;; For each fresh child, `(match place . child)`: the old one it
           ;; will stand for, if any, and that one's place among OLD's.
           (mapcar (lambda (child)
                     (multiple-value-bind (match place)
                         (if (%identified-p child)
                             (multiple-value-bind (tail place)
                                 (%find-identified child olds found found-place taken)
                               (if tail
                                   (progn (setq found (cdr tail)
                                                found-place (+ place 1))
                                          (values (car tail) place))
                                   (values nil nil)))
                             (multiple-value-bind (tail skipped)
                                 (%find-in-order child cursor 0)
                               (if tail
                                   (let ((place (+ cursor-place skipped)))
                                     (setq cursor (cdr tail)
                                           cursor-place (+ place 1))
                                     (values (car tail) place))
                                   (values nil nil))))
                       (when match (setf (svref taken place) t))
                       (list* match place child)))
                   freshes)))
    ;; TARGET begins as the page has it: OLD's children.
    (%set-children target olds)
    ;; Each match: the fresh child takes the old one's identity and place.
    (let* ((places (mapcar #'cadr pairs))
           (wanted (mapcar (lambda (pair)
                             (let ((match (car pair)) (child (cddr pair)))
                               (if match
                                   ;; `updating-output` put the old record
                                   ;; itself back: it is the page's already.
                                   (let ((survivor (if (eq match child)
                                                       child
                                                       (%reconcile match child))))
                                     (%swap-in target match survivor (cadr pair))
                                     survivor)
                                   child)))
                           pairs)))
      ;; Old children no fresh one matched go.
      (let ((place 0))
        (dolist (o olds)
          (unless (svref taken place) (remove-record o))
          (setq place (+ place 1))))
      ;; Survivors out of order are taken out, to go back in their places.
      (let ((staying (%staying places)))
        (do ((tail wanted (cdr tail))
             (stays staying (cdr stays))
             (pairs pairs (cdr pairs)))
            ((endp tail))
          (when (and (car (car pairs)) (not (car stays)))
            (remove-record (car tail)))))
      ;; Then put each in its place: one already there stays; one new, or
      ;; taken out above, is inserted there.
      (let ((i 0))
        (dolist (child wanted)
          (let ((children (%record-children target)))
            (unless (and (< i (length children)) (eq (aref children i) child))
              (when (record-parent child)
                (cond ((eq (record-parent child) target) (remove-record child))
                      ;; A record `updating-output` put back that is no
                      ;; longer where it was: the page is told it went, and
                      ;; is given it again in its new place.
                      ((eq (%record-shown child) t) (remove-record child))
                      (t (%detach child))))
              (insert-record target child i)))
          (setq i (+ i 1)))))
    ;; Every fresh child now belongs to TARGET; the fresh tree they were
    ;; drawn in, when it is not TARGET itself, is thrown away.
    (unless (eq target fresh)
      (setf (fill-pointer (%record-children fresh)) 0))
    target))

;;; The tail of OLDS whose head is the first old child not yet TAKEN that
;;; CHILD can stand for, and its place: looking from FROM, at place AT, to
;;; the end, and then from the front up to FROM.
(defun %find-identified (child olds from at taken)
  (multiple-value-bind (tail place) (%find-untaken child from at taken nil)
    (if tail
        (values tail place)
        (%find-untaken child olds 0 taken from))))

;;; The first tail from TAIL, at place PLACE, and before STOP, whose head is
;;; not TAKEN and can stand for CHILD; and its place.
(defun %find-untaken (child tail place taken stop)
  (cond ((or (endp tail) (eq tail stop)) (values nil nil))
        ((and (not (svref taken place)) (%same-record-p (car tail) child))
         (values tail place))
        (t (%find-untaken child (cdr tail) (+ place 1) taken stop))))

;;; The first tail of OLDS whose head CHILD can stand for, and how many it
;;; passed over, counting from SKIPPED.
(defun %find-in-order (child olds skipped)
  (cond ((endp olds) (values nil nil))
        ((%same-record-p (car olds) child) (values olds skipped))
        (t (%find-in-order child (cdr olds) (+ skipped 1)))))

;;; Which matched children can stay where they are. PLACES has, for each
;;; fresh child in order, the place of the old child it matched, or nil for
;;; a new one. The children that stay are a longest subsequence whose old
;;; places rise from left to right, since those are already in the order
;;; wanted; every other one moves. This is the *longest increasing
;;; subsequence*, found by *patience sorting* (Knuth, TAOCP vol. 3, 5.1.4;
;;; Vue 3 moves the children of a node by the same rule). Answers a list,
;;; parallel to PLACES, true for each child that stays.
;;;
;;; Usually nothing moved and the places already rise, which is checked
;;; first. Otherwise, `tails` holds, for each length a rising run has been
;;; found to have, the index of the smallest place one of that length ends
;;; in; each place either extends the longest run or improves the end of a
;;; shorter one, found by binary search; and `before` links each place to
;;; the one ahead of it in its run, so the longest is read back from its
;;; end.
(defun %staying (places)
  (if (%rising-p places -1)
      places
      ;; Plain vectors and a count: `coerce` and `make-array` with keywords
      ;; cost more than the search (#169).
      (let* ((count (length places))
             (place (make-array count))
             (before (make-array count))
             (tails (make-array count))
             (found 0)
             (chain nil)
             (stay nil))
        (let ((i 0))
          (dolist (p places)
            (setf (aref place i) p (aref before i) nil)
            (setq i (+ i 1))))
        (dotimes (i count)
          (let ((p (aref place i)))
            (when p
              (let ((low 0) (high found))
                (do () ((>= low high))
                  ;; `%quotient`, the machine's division: `ash` and
                  ;; `floor` take the general integer path, forty times
                  ;; dearer, and both operands here are positive.
                  (let ((middle (%quotient (+ low high) 2)))
                    (if (< (aref place (aref tails middle)) p)
                        (setq low (+ middle 1))
                        (setq high middle))))
                (when (> low 0) (setf (aref before i) (aref tails (- low 1))))
                (setf (aref tails low) i)
                (when (= low found) (setq found (+ found 1)))))))
        ;; The longest run, read back from its end, comes out in order.
        (do ((i (aref tails (- found 1)) (aref before i)))
            ((null i))
          (push i chain))
        (dotimes (i count)
          (if (and chain (= i (car chain)))
              (progn (push t stay) (pop chain))
              (push nil stay)))
        (nreverse stay))))

;;; Do the places in PLACES that are not nil rise, all of them above LAST?
(defun %rising-p (places last)
  (cond ((endp places) t)
        ((null (car places)) (%rising-p (cdr places) last))
        ((> (car places) last) (%rising-p (cdr places) (car places)))
        (t nil)))

;;; Make RECORDS the children of TARGET, quietly: this is what the page has.
;;; TARGET's own vector is reused; RECORDS is a list made before.
(defun %set-children (target records)
  (let ((children (%record-children target)))
    (setf (fill-pointer children) 0)
    (dolist (record records)
      (vector-push-extend record children)
      (setf (record-parent record) target))
    children))

;;; SURVIVOR in OLD's place among TARGET's children, AT, quietly: the page
;;; sees one record by one number.
(defun %swap-in (target old survivor at)
  (let ((children (%record-children target)))
    (when (record-parent survivor)
      (unless (eq (record-parent survivor) target) (%detach survivor)))
    (when at (setf (aref children at) survivor))
    (setf (record-parent survivor) target)
    (unless (eq old survivor) (setf (record-parent old) nil))))

;;; Take a fresh record out of the fresh tree it was drawn in, which is
;;; thrown away, without telling the page about a tree it never saw. Only
;;; the record's parent is cleared: the fresh parent's vector of children
;;; is emptied once, when the reconciliation is done with it. Taking each
;;; child out of that vector as it went, shifting the rest down, made a
;;; redisplay of a hundred rows quadratic a second time (#231).
(defun %detach (record)
  (setf (record-parent record) nil))

;;; ------------------------------------------------------------------------
;;; The command loop (decision 6)

;;; The whole text of EDITOR after EVENT, an edit, or nil if the event does
;;; not say. A change is to the text the page reported last, and not to the
;;; editor's: the world may have changed that since, by a Tab, and the page
;;; had not heard of it when the person typed on. The page's reports come in
;;; order, so the two agree on what the last one was, unless one was lost: a
;;; Stop throws away what was typed before it. The numbers show that, and the
;;; page is asked for the whole text.
(defun %reported-text (editor event)
  (let* ((last (%editor-reported editor))
         (change (%edit-change event))
         (number (if change (second change) (or (%edit-number event) 0)))
         (text (or (event-text event)
                   (and last change
                        (eql (first change) (car last))
                        (<= (third change) (fourth change) (length (cdr last)))
                        (%spliced-text (cdr last) (third change) (fourth change)
                                       (fifth change))))))
    (cond (text (setf (%editor-reported editor) (cons number text)))
          (change (setf (%editor-reported editor) nil)
                  (let ((id (record-id editor)))
                    (%queue-message (lambda () (list :report id))))))
    text))

;;; Handle one event: an edit updates its editor first, as the page already
;;; shows it; then the viewer it is for is given it. An event for no record
;;; goes to the focused viewer. What the platform itself does with an event
;;; comes first: a click on a button presses it, a press anywhere but in an
;;; open menu closes the menu, a right press opens one, a new size is noted
;;; (`ui-commands.lisp`); a key the viewer does not use goes to its
;;; commands. The answer is true if the event was used.
(defun %dispatch-event (event)
  (let* ((target (event-target event))
         (viewer (if target (record-viewer-of target) %focused-viewer))
         (editor (and (typep target 'editor-record) target)))
    ;; An error in what the event does is the viewer's it was for.
    (setq %erring-viewer viewer)
    ;; A release dismisses nothing: the press it ends has done whatever
    ;; dismissing there was, and the release of the right press that just
    ;; opened a menu, over the presentation and not the menu, closed it
    ;; before the page drew it (#319).
    (when (typep event '(or click pointer-press key-press key-down editor-point))
      (%close-menu-unless-in target)
      (%close-dialog-unless-in target)
      (%close-completion-unless-in target))
    ;; What the page reports, the records keep, before anyone is asked: an
    ;; editor's text and caret, a tile's size.
    (typecase event
      (edit
       (when editor (%set-event-text (%reported-text editor event) event))
       ;; Nobody is told of a change that could not be placed: the page sends
       ;; the whole text next, and that is an edit like any other. One to an
       ;; editor that is gone has no text to be a change to.
       (when (and (%edit-change event) (null (event-text event)))
         (return-from %dispatch-event nil))
       (when (and editor (event-text event))
         (set-editor-text editor (event-text event)
                          :start (or (event-start event) (length (event-text event)))
                          :end (or (event-end event) (event-start event)
                                   (length (event-text event)))
                          :notify nil)
         ;; An open completion list narrows as the person types (#201).
         (%completion-edited editor)))
      ((or key-press editor-point)
       ;; A key in an editor says where the caret is, which may have moved
       ;; since the last edit.
       (when (and editor (integerp (event-start event)))
         (setf (editor-start editor) (event-start event)
               (editor-end editor) (if (integerp (event-end event))
                                       (event-end event)
                                       (event-start event)))))
      (resize (%note-size target event))
      (upload (%receive-upload event)))
    ;; Two states the platform is in the middle of take their events before
    ;; the viewer: an open completion list its keys and a press on a row,
    ;; and a command waiting at the command line for an argument a press.
    (when (or (and editor (typep event 'key-press) (%completion-key editor event))
              (and (typep event 'pointer-press)
                   (or (%completion-pointer event)
                       (and (eql (event-button event) 0) (%supply-pending-argument event)))))
      (return-from %dispatch-event t))
    (when viewer
      (when (member viewer (visible-viewers)) (setq %focused-viewer viewer))
      ;; A command typed at the command line runs on the tile that had the
      ;; focus last.
      (when (member viewer (%layout-viewers *surface*)) (setq %command-target viewer)))
    (or (and viewer (viewer-input viewer event))
        (%platform-input viewer event))))

;;; What an editor does when the page says its text changed, the record
;;; holding the new text already: nothing, for most, the page having done
;;; it; a field writes its place (`ui-fields.lisp`). Whether the viewers
;;; should be drawn again.
(defgeneric %editor-edited (editor))
(defmethod %editor-edited ((editor editor-record)) nil)

;;; What the platform does with an event the viewer did not use (#242): a
;;; button's action, the menu on a right press, a presentation dropped
;;; into an editor, help while you type in a Lisp editor, a command's key.
;;; Whether something was done.
(defun %platform-input (viewer event)
  (let* ((target (event-target event))
         (editor (and (typep target 'editor-record) target)))
    (typecase event
      (click (%click target))
      (drop (%drop target event))
      (pointer-press (%platform-pointer event viewer))
      (editor-point (and editor (%editing-event editor event)))
      (key-press (or (and editor (%editing-event editor event))
                     (and viewer (%run-key-command viewer event))))
      (key-down (and viewer (%run-key-command viewer event)))
      (edit (and editor (%editor-edited editor)))
      (t nil))))

;;; The events a viewer's class has methods for, of those the page sends
;;; only when asked (`key-down`, `key-up`, `pointer-move`), as the keywords
;;; the page reads: what its tile announces. A method on a class above
;;; these (`keyboard-event`, `event`, or none) counts for each of them.
;;; Kept for each class until a method is added or removed (which makes the
;;; generic function a new list of methods) or a class changes (the
;;; dispatch epoch). Asked at every drawing of a frame; a hit costs about
;;; 400 steps, which is less than keeping it on the tile did, since a
;;; slot's reader is a generic function.
(defvar %wanted-events (make-hash-table :test 'eq))
(defvar %event-prototypes nil)

(defun %viewer-wanted-events (viewer)
  (let* ((methods (%gf-methods #'viewer-input))
         (class (class-of viewer))
         (kept (gethash class %wanted-events)))
    (if (and kept (eq (car kept) methods) (eq (cadr kept) %dispatch-epoch))
        (cddr kept)
        ;; The epoch is read before the events are worked out (#254).
        (let ((wanted nil)
              (epoch %dispatch-epoch))
          (unless %event-prototypes
            (setq %event-prototypes (list (cons :pointer-move (make-instance 'pointer-move))
                                          (cons :key-up (make-instance 'key-up))
                                          (cons :key-down (make-instance 'key-down)))))
          (dolist (entry %event-prototypes)
            (when (some (lambda (method) (not (member method %default-input-methods)))
                        (compute-applicable-methods #'viewer-input (list viewer (cdr entry))))
              (push (car entry) wanted)))
          (setf (gethash class %wanted-events) (list* methods epoch wanted))
          wanted))))

;;; Its tile's size on the page, in logical pixels, as two values, or nil
;;; before the page has said. A `resize` event comes when it changes.
(defun viewer-size (viewer)
  (let ((tile (viewer-tile viewer)))
    (if (%tile-width tile)
        (values (%tile-width tile) (%tile-height tile))
        nil)))

;;; What the environment adds to the platform, each a function's name, or
;;; nil in a world without the environment, an exported application's
;;; (`application.lisp`, #329): the platform knows no viewer. What to do as
;;; the command loop starts, which is replaying the journals
;;; (`journals.lisp`; an application notes that it started); telling the page
;;; how many definitions are not committed, after each event and, with true,
;;; as the loop starts (`history.lisp`); and showing an object in the
;;; inspector (`inspector.lisp`).
(defvar %loop-start-function nil)
;;; What to do before that, when there may be no surface yet: an exported
;;; application takes up the data the page kept (`kept-data.lisp`, #344).
(defvar %before-surface-function nil)
(defvar %uncommitted-function nil)
(defvar %inspect-function nil)

;;; After an event: every visible viewer that redraws after commands does,
;;; every frame is drawn again (a title, or whether a command applies, may
;;; have changed), and the page is told what changed.
;;; Each viewer, and each frame, is drawn as a command of its own, so that
;;; one that signals stops no other (#232). A viewer drawn well by an event
;;; is ticked again if an error had stopped it.
(defun %after-event ()
  (dolist (viewer (visible-viewers))
    (when (member (viewer-display-time viewer) '(:command-loop :every-frame))
      (%run-command (lambda ()
                      (when (%redisplay-contents viewer)
                        (setf (%viewer-ticking-stopped viewer) nil)))
                    viewer))
    (%run-command (lambda () (%redisplay-frame viewer)) viewer))
  (when %uncommitted-function (funcall %uncommitted-function))
  (flush-display))

;;; A frame: every visible viewer that draws every frame moves on and is
;;; drawn again; nothing else is (#148). One whose tick or drawing signals
;;; is told once, drawn with the complaint, and not ticked again until an
;;; event draws it: an error every frame added a line every frame, without
;;; bound (#232).
(defun %tick-viewers (seconds)
  (dolist (viewer (visible-viewers))
    (when (and (eq (viewer-display-time viewer) :every-frame)
               (not (%viewer-ticking-stopped viewer)))
      (multiple-value-bind (result failed)
          (%run-command (lambda ()
                          (viewer-tick viewer seconds)
                          (%redisplay-contents viewer))
                        viewer)
        (declare (ignore result))
        (when failed
          (%run-command (lambda () (%redisplay-contents viewer)) viewer)
          (setf (%viewer-ticking-stopped viewer) t)))))
  (flush-display))

;;; One event, with an `abort` restart that returns to the loop: an error a
;;; viewer does not handle is reported in the viewer and forgotten, and the
;;; loop goes on. Not an error in a form the listener is running, which is
;;; the listener's to show, or its debugger's (`%listener-evaluating`,
;;; proclaimed with `viewer-error`, before the first function that reads
;;; it).

(defun %handle-event (event)
  ;; A key, or anything else that may be a command, is followed by
  ;; redisplay. An edit is the page saying what was typed, once for every
  ;; character: the editor record has it already, and the viewers are drawn
  ;; again only if the one it was for says it used it (`viewer-input`
  ;; answering true). Redrawing every viewer for every character cost a
  ;; list of a hundred rows two seconds a keystroke (#167).
  ;; The event is a command of its own and the drawing after it others
  ;; (#232): a command that fails is still followed by a drawing, which
  ;; shows its complaint and what it changed before it failed.
  (cond
    ((typep event '%frame-event) (%tick-viewers (event-seconds event)))
    ((typep event '%resend-event) (%send-surface nil) (flush-display))
    ((typep event '%split-event)
     (%resize-split (%event-split-tiles event) (%event-split-sizes event))
     (flush-display))
    ;; The history viewer lists the save points, and is drawn again.
    ((typep event '%host-event)
     (%run-command (lambda () (%host-event event)))
     (%after-event))
    (t (multiple-value-bind (used failed) (%run-command (lambda () (%dispatch-event event)))
         (if (or used failed (not (typep event '(or edit resize pointer-move key-up))))
             (%after-event)
             (flush-display))))))

;;; Run THUNK as a command for VIEWER: an error it does not handle goes to
;;; `viewer-error` for the viewer it happened in (a command run on a viewer
;;; binds `%erring-viewer`), else VIEWER, else the focused one; and the loop
;;; goes on. Answers THUNK's value, or nil and true when it failed. A full
;;; heap, which is a `storage-condition` and no `error`, is reported the same
;;; way: let through, it ended the loop, which the host started again without
;;; a word where the person looks (#329).
(defun %run-command (thunk &optional viewer)
  (let ((%erring-viewer viewer))
    (restart-case
        (handler-bind ((serious-condition
                         (lambda (condition)
                           (unless %listener-evaluating
                             (%report-command-error condition)
                             (invoke-restart 'abort)))))
          (values (funcall thunk) nil))
      (abort ()
        :report "Return to the command loop."
        (values nil t)))))

;;; Give CONDITION to the viewer it happened in. An error in an application's
;;; own `viewer-error` is not given to it again: it is written on the error
;;; console, which is always there.
(defun %report-command-error (condition)
  (let ((viewer (or %erring-viewer %focused-viewer)))
    (when viewer
      (handler-case (viewer-error viewer condition)
        (error (failure)
          (format %error-console "~&; viewer-error failed on ~A: ~A~%"
                  (%condition-text condition) (%condition-text failure)))))))

;;; Run events until DONE returns true or the host has no more; whether DONE
;;; did. The command loop runs one with a DONE that never does; a read the
;;; command loop's own process makes runs one inside it, so that editing,
;;; and the other viewers, go on while it waits. A listener form runs in a
;;; thread of its own and parks instead (`%await-line`); in phase 4 every
;;; form's read ran this loop (decision 6, since revised).
(defun read-event-loop (done)
  (do ()
      ((funcall done) t)
    (let ((event (%next-event)))
      (if event
          (%handle-event event)
          (return nil)))))

;;; The environment's top level, which a page starts by name (chapter 94):
;;; show the surface, then handle events for as long as there are any.
(defvar *environment-surface* nil)

(defun %run-environment (ignored)
  (declare (ignore ignored))
  (when %before-surface-function (funcall %before-surface-function))
  (unless *surface*
    (setq *surface* (and *environment-surface* (funcall *environment-surface*))))
  ;; What the journals hold that the snapshot does not (#209).
  (when %loop-start-function (funcall %loop-start-function))
  (show-surface *surface*)
  ;; How many definitions are not committed, for the start page (#328).
  (when %uncommitted-function (funcall %uncommitted-function t))
  (flush-display)
  (read-event-loop (lambda () nil))
  :no-more-events)
