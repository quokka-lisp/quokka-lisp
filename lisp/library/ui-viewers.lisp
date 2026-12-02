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
   ;; True for a viewer that is given every key as it goes down and up
   ;; (`:key-down`, `:key-up`), as a game wants, rather than the keys its
   ;; editors' tables name (#148).
   (raw-keys :initform nil :initarg :raw-keys :reader viewer-raw-keys)
   ;; The tile it is shown in: its frame and its own record (#206).
   (tile :reader viewer-tile)
   ;; What went wrong for it, as text, to be drawn once at the end of its
   ;; next drawing, which the drawing after reconciles away; and, for a
   ;; viewer drawn every frame, whether it has stopped being ticked after
   ;; an error, until an event draws it again (#232).
   (complaint :initform nil :accessor %viewer-complaint)
   (ticking-stopped :initform nil :accessor %viewer-ticking-stopped)))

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
                              :properties (append (and (viewer-raw-keys viewer) (list :raw-keys t))
                                                  (and (eq (viewer-display-time viewer) :every-frame)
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

;;; A key or an edit for the viewer, as an `event`. True if the viewer used
;;; it.
(defgeneric viewer-input (viewer event))
(defmethod viewer-input ((viewer viewer) event)
  (declare (ignore event))
  nil)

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
;;; Events
;;;
;;; An event comes from the page as an S-expression (`docs/display.md`,
;;; *Message reference*) and is read into one of these. `event-key` is the
;;; character or name a key produces, `event-position` the key's place on
;;; the keyboard as a keyword (`:key-a`, `:arrow-left`), which a game uses
;;; so its keys do not move with the keyboard's layout (design, *Keys*).

(defstruct (event (:constructor %make-event))
  kind target key code modifiers repeat text start end
  ;; A pointer event's place, button and `:down` or `:up`; a frame event's
  ;; seconds since the last (#148); a `:resize` event's size (#207).
  x y button action seconds width height
  ;; The record a `:drop` brought, a presentation dragged (#210).
  source)

(defun event-position (event)
  (let ((code (event-code event)))
    (if (stringp code) (%code-keyword code) nil)))

(defun event-repeat-p (event) (event-repeat event))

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

;;; The text of an event as an event. Read with the standard syntax and no
;;; `#.`, since the text comes from outside; anything malformed is no
;;; event at all.
(defun %parse-event (text)
  ;; Everything, the reading and the taking apart, is under the handler: a
  ;; property list that is not one (`(:key :key "a" . 5)`) is no event,
  ;; and not an error in the command loop (review of #139).
  (handler-case
      (let ((form (%read-event-text text)))
        (if (and (consp form) (keywordp (car form))
                 (listp (cdr form)) (evenp (list-length (cdr form))))
            (let ((plist (cdr form)))
              (flet ((of-type (key test) (let ((v (getf plist key))) (if (funcall test v) v nil))))
                (%make-event :kind (car form)
                             :target (let ((id (getf plist :target)))
                                       (if (integerp id) (find-record id) nil))
                             :key (of-type :key #'stringp)
                             :code (of-type :code #'stringp)
                             :modifiers (remove-if-not #'keywordp
                                                       (of-type :modifiers #'%proper-list-p))
                             :repeat (getf plist :repeat)
                             :text (of-type :text #'stringp)
                             :start (of-type :start (lambda (n) (and (integerp n) (>= n 0))))
                             :end (of-type :end (lambda (n) (and (integerp n) (>= n 0))))
                             :x (of-type :x #'realp)
                             :y (of-type :y #'realp)
                             :button (of-type :button #'integerp)
                             :action (of-type :action #'keywordp)
                             :seconds (of-type :seconds (lambda (n) (and (realp n) (>= n 0))))
                             :width (of-type :width (lambda (n) (and (realp n) (>= n 0))))
                             :height (of-type :height (lambda (n) (and (realp n) (>= n 0))))
                             :source (let ((id (getf plist :source)))
                                       (if (integerp id) (find-record id) nil)))))
            nil))
    (error () nil)))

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

;;; A string after its opening quote: copied as it lies if it has no
;;; backslash, which a page's strings nearly never have.
(defun %read-event-string (text at count)
  (let ((close (%position-of-char #\" text at count)))
    (cond ((null close) (values '%invalid count))
          ((not (%position-of-char #\\ text at close))
           (values (%copy-range text at close nil) (+ close 1)))
          (t (%read-escaped-string text at count (make-string-output-stream))))))

(defun %read-escaped-string (text at count out)
  (if (>= at count)
      (values '%invalid at)
      (let ((c (char text at)))
        (cond ((eq c #\") (values (get-output-stream-string out) (+ at 1)))
              ((and (eq c #\\) (< (+ at 1) count))
               (write-char (char text (+ at 1)) out)
               (%read-escaped-string text (+ at 2) count out))
              (t (write-char c out)
                 (%read-escaped-string text (+ at 1) count out))))))

;;; The characters of TEXT from START to END as a new string, in upper case
;;; if UPCASE.
(defun %copy-range (text start end upcase)
  (%copy-event-chars (%make-string (- end start) #\Space) text start end 0 upcase))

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
;;; lose nothing.
(defvar %posted-thunks (vector nil))

;;; Set by the machine's `%post-event` when it found the command loop not
;;; waiting; its next `%await-event` then answers `(:posted)` at once.
(defvar %event-posted nil)

;;; Queue THUNK for the command loop, and wake it.
(defun post-to-command-loop (thunk)
  (do () ((let ((old (svref %posted-thunks 0)))
            (eq old (%compare-and-swap-svref %posted-thunks 0 old (cons thunk old))))))
  (%post-event)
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

;;; Everything posted so far, oldest first, taken off the queue at once.
(defun %take-posted ()
  (do () (nil)
    (let ((old (svref %posted-thunks 0)))
      (when (eq old (%compare-and-swap-svref %posted-thunks 0 old nil))
        (return (reverse old))))))

;;; Run what was posted, each as a command is run, and redisplay once after
;;; them all; whether there was anything.
(defun %run-posted ()
  (let ((thunks (%take-posted)))
    (when thunks
      (dolist (thunk thunks) (%run-command thunk))
      (%after-event)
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
;;; `open-viewer` splits it (#207); the window manager proper, with
;;; desktops and templates, is phase 8's. One viewer can be **zoomed** to
;;; fill the surface for a while: the tree under it does not change, so
;;; zooming again puts every tile back where it was.

(defvar *surface* nil)
(defvar %focused-viewer nil)
(defvar %zoomed nil)
;;; The command line, docked under the tiles, and the viewer a command typed
;;; there runs on: the one that last had the focus among the tiles
;;; (`ui-commands.lisp`).
(defvar *command-line* nil)
(defvar %command-target nil)

;;; What the page shows: the zoomed viewer alone, or the whole tree, with
;;; the command line docked under it if there is one (`ui-commands.lisp`); a
;;; weight of 0 is the page's sign for "as high as its contents".
(defun %shown-layout ()
  (let ((tiles (if (and %zoomed (member %zoomed (%layout-viewers *surface*)))
                   %zoomed
                   *surface*)))
    (if (and *command-line* tiles)
        (list :split :vertical (list 1 tiles) (list 0 *command-line*))
        tiles)))

;;; The viewers in tiles on the page: the visible ones but the command line.
(defun %tile-viewers ()
  (remove *command-line* (visible-viewers)))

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
(defvar %display-protocol 2)

;;; Show LAYOUT, from nothing: what the page is told when the environment
;;; starts and after an interrupt, since a page that was reloaded or a
;;; command loop that was abandoned may have lost anything.
(defun show-surface (layout)
  (setq *surface* layout)
  (unless (member %focused-viewer (visible-viewers))
    (setq %focused-viewer (car (%tile-viewers))))
  (clrhash %shown-records)
  (setq %display-queue nil)
  (dolist (viewer (%layout-viewers layout))
    (%mark-shown (viewer-tile viewer) nil)
    (setf (%tile-frame-value (viewer-tile viewer)) nil))
  (dolist (viewer (visible-viewers))
    ;; Each as a command: an error in `viewer-restarted` or `display-viewer`
    ;; is reported in the viewer and the surface is shown all the same.
    ;; Outside any handler, it ended the program, which was started again
    ;; and failed again, and was stopped after three tries (#157, #230).
    (%run-command (lambda () (viewer-restarted viewer)))
    (%run-command (lambda () (%redisplay-frame viewer)))
    (when (viewer-display-time viewer)
      (%run-command (lambda () (%redisplay-contents viewer)))))
  ;; The theme first, so that the page has every ink before it draws.
  (%queue-message (lambda () (%theme-message *theme*)))
  (%queue-message (lambda () (list :reset (%layout-node (%shown-layout) t)
                                   :protocol %display-protocol)))
  (when %focused-record
    (push (list :focus %focused-record) %display-queue))
  layout)

;;; Arrange the viewers again, keeping their contents. A viewer that leaves
;;; the page is marked as gone from it, so that it is sent whole when it
;;; comes back: the page forgets what a layout leaves out.
(defun set-layout (layout)
  (let ((before (visible-viewers)))
    (setq *surface* layout)
    (unless (member %zoomed (%layout-viewers layout)) (setq %zoomed nil))
    (%relayout before))
  layout)

(defun %relayout (before)
  (let ((after (visible-viewers)))
    (dolist (viewer before)
      (unless (member viewer after) (%mark-shown (viewer-tile viewer) nil)))
    (unless (member %focused-viewer after)
      (setq %focused-viewer (car (%tile-viewers))))
    (%queue-message (lambda () (list :layout (%layout-node (%shown-layout) nil))))))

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
  (%redisplay-contents viewer)
  (flush-display)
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
;;; complaint, if it has one, at the end. If `display-viewer` signals, the
;;; error goes to `viewer-error`, and the contents become the complaint
;;; alone; if that made none, the answer is nil and the viewer keeps what it
;;; showed. A drawing that fails stops a viewer drawn every frame from being
;;; ticked (`%tick-viewers`). In a form the listener runs, the error is the
;;; form's, for its debugger.
(defun %draw-contents (viewer)
  (let* ((fresh (make-instance 'viewer-root :viewer viewer))
         (drawn (block drawing
                  (handler-bind ((error (lambda (condition)
                                          (unless %listener-evaluating
                                            (viewer-error viewer condition)
                                            (return-from drawing nil)))))
                    (let ((*standard-output* (make-record-stream fresh))
                          (%drawing-viewer viewer))
                      (display-viewer viewer *standard-output*))
                    t))))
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

;;; The viewer whose contents are being drawn, for `command-button`.
(defvar %drawing-viewer nil)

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
                                   (let ((survivor (%reconcile match child)))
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
                (if (eq (record-parent child) target)
                    (remove-record child)
                    (%detach child)))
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
    (setf (record-parent survivor) target
          (record-parent old) nil)))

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
         (kind (event-kind event)))
    ;; An error in what the event does is the viewer's it was for.
    (setq %erring-viewer viewer)
    (when (member kind '(:click :pointer :key :key-down :point))
      (%close-menu-unless-in target)
      (%close-completion-unless-in target))
    (case kind
      (:click (return-from %dispatch-event (%click target)))
      (:drop (return-from %dispatch-event (%drop target event)))
      (:resize (return-from %dispatch-event (%note-size target event))))
    (when (and (eq kind :pointer)
               (or (%completion-pointer event) (%platform-pointer event viewer)))
      (return-from %dispatch-event t))
    (when (and (eq (event-kind event) :edit) (typep target 'editor-record)
               (event-text event))
      (set-editor-text target (event-text event)
                       :start (or (event-start event) (length (event-text event)))
                       :end (or (event-end event) (event-start event)
                                (length (event-text event)))
                       :notify nil)
      ;; An open completion list narrows as the person types (#201).
      (%completion-edited target))
    ;; A key in an editor says where the caret is, which may have moved
    ;; since the last edit.
    (when (and (member (event-kind event) '(:key :point)) (typep target 'editor-record)
               (integerp (event-start event)))
      (setf (editor-start target) (event-start event)
            (editor-end target) (if (integerp (event-end event))
                                    (event-end event)
                                    (event-start event))))
    ;; Help while you type (step H, `ui-editing.lisp`): the same in every
    ;; Lisp editor, so asked before the viewer.
    (when (and (typep target 'editor-record) (member kind '(:key :point))
               (%editing-event target event))
      (return-from %dispatch-event t))
    (when viewer
      (when (member viewer (visible-viewers)) (setq %focused-viewer viewer))
      ;; A command typed at the command line runs on the tile that had the
      ;; focus last.
      (when (member viewer (%layout-viewers *surface*)) (setq %command-target viewer))
      (or (viewer-input viewer event)
          (and (eq kind :key) (%run-key-command viewer event))))))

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
  (if (eq (event-kind event) :frame)
      (%tick-viewers (or (event-seconds event) 0))
      (multiple-value-bind (used failed) (%run-command (lambda () (%dispatch-event event)))
        (if (or used failed (not (member (event-kind event) '(:edit :resize))))
            (%after-event)
            (flush-display)))))

;;; Run THUNK as a command for VIEWER: an error it does not handle goes to
;;; `viewer-error` for the viewer it happened in (a command run on a viewer
;;; binds `%erring-viewer`), else VIEWER, else the focused one; and the loop
;;; goes on. Answers THUNK's value, or nil and true when it failed.
(defun %run-command (thunk &optional viewer)
  (let ((%erring-viewer viewer))
    (restart-case
        (handler-bind ((error (lambda (condition)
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
;;; did. The command loop runs one with a DONE that never does; a stream
;;; waiting for a line runs one inside a form (decision 6), so that editing,
;;; and the other viewers, go on while the form waits.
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
  (unless *surface*
    (setq *surface* (and *environment-surface* (funcall *environment-surface*))))
  ;; What the journals hold that the snapshot does not (#209).
  (%replay-journals)
  (show-surface *surface*)
  (flush-display)
  (read-event-loop (lambda () nil))
  :no-more-events)
