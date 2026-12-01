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
   (raw-keys :initform nil :initarg :raw-keys :reader viewer-raw-keys)))

;;; A viewer's own record, the root of its tree, knows the viewer.
(defclass viewer-root (viewer-record)
  ((viewer :initarg :viewer :reader record-viewer)))

(defmethod initialize-instance :after ((viewer viewer) &key)
  (setf (slot-value viewer 'record)
        (make-instance 'viewer-root
                       :viewer viewer
                       ;; What the page must know of the viewer: whether it
                       ;; wants every key, and whether to send it a frame
                       ;; event at every animation frame (#148).
                       :properties (append (list :title (viewer-title viewer))
                                           (and (viewer-raw-keys viewer) (list :raw-keys t))
                                           (and (eq (viewer-display-time viewer) :every-frame)
                                                (list :every-frame t))))))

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

;;; Its commands, for menus and the command line: phase 5.
(defgeneric viewer-commands (viewer))
(defmethod viewer-commands ((viewer viewer)) nil)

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

;;; The viewer a record is in, if it is in one.
(defun record-viewer-of (record)
  (do ((r record (record-parent r)))
      ((null r) nil)
    (when (typep r 'viewer-root) (return (record-viewer r)))))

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
  ;; seconds since the last (#148).
  x y button action seconds)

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
      (let ((form (with-standard-io-syntax
                    (let ((*read-eval* nil)
                          (*package* (find-package "KEYWORD")))
                      (read-from-string text)))))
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
                             :seconds (of-type :seconds (lambda (n) (and (realp n) (>= n 0)))))))
            nil))
    (error () nil)))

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
;;; Anything it cannot read is skipped. What other processes posted is run
;;; first, and whenever they wake the loop with `(:posted)`.
(defun %next-event ()
  (do () (nil)
    (%run-posted)
    (let ((text (%await-event)))
      (cond ((null text) (return nil))
            ((equal text "(:posted)"))
            (t (let ((event (%parse-event text)))
                 (when event (return event))))))))

;;; ------------------------------------------------------------------------
;;; The surface and its layout (decision 8)
;;;
;;; The surface is a tree: a viewer, or `(:split direction (weight
;;; layout)...)`, direction `:horizontal` (side by side) or `:vertical`.
;;; Phase 4 shows one viewer; phase 6's window manager splits.

(defvar *surface* nil)
(defvar %focused-viewer nil)

(defun visible-viewers (&optional (layout *surface*))
  (cond ((null layout) nil)
        ((typep layout 'viewer) (list layout))
        (t (mapcan (lambda (part) (visible-viewers (cadr part))) (cddr layout)))))

(defun focused-viewer () %focused-viewer)

;;; The layout as the renderer reads it; with each viewer's contents if
;;; WHOLE, which marks them all as on the page.
(defun %layout-node (layout whole)
  (cond ((null layout) nil)
        ((typep layout 'viewer)
         (if whole
             (record-node (viewer-record layout))
             (let ((record (viewer-record layout)))
               (list :viewer (record-id record) (list :title (viewer-title layout))))))
        (t (list* :split (cadr layout)
                  (mapcar (lambda (part) (list (car part) (%layout-node (cadr part) whole)))
                          (cddr layout))))))

;;; Which display protocol this world speaks, said with every `:reset`
;;; (`docs/display.md`). A page that knows an older one says so, where it
;;; would otherwise draw what it understood and stay silent about the rest.
;;; Raised when a message changes its meaning; a new kind of message or of
;;; node does not need it, since a page draws what it does not know plainly.
(defvar %display-protocol 1)

;;; Show LAYOUT, from nothing: what the page is told when the environment
;;; starts and after an interrupt, since a page that was reloaded or a
;;; command loop that was abandoned may have lost anything.
(defun show-surface (layout)
  (setq *surface* layout)
  (unless (member %focused-viewer (visible-viewers layout))
    (setq %focused-viewer (car (visible-viewers layout))))
  (clrhash %shown-records)
  (setq %display-queue nil)
  (dolist (viewer (visible-viewers layout))
    (viewer-restarted viewer)
    (%mark-shown (viewer-record viewer) nil)
    ;; As a command: an error in `display-viewer` is reported in the viewer
    ;; and the surface is shown all the same. Outside any handler, it ended
    ;; the program, which was started again and failed again, and was
    ;; stopped after three tries (#157).
    (when (viewer-display-time viewer)
      (%run-command (lambda () (%redisplay-contents viewer)))))
  (%queue-message (lambda () (list :reset (%layout-node *surface* t) :protocol %display-protocol)))
  (when %focused-record
    (push (list :focus %focused-record) %display-queue))
  layout)

;;; Arrange the viewers again, keeping their contents.
(defun set-layout (layout)
  (setq *surface* layout)
  (%queue-message (lambda () (list :layout (%layout-node *surface* nil))))
  layout)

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

(defun %redisplay-contents (viewer)
  (let* ((root (viewer-record viewer))
         (fresh (make-instance 'viewer-root :viewer viewer))
         (stream (make-record-stream fresh)))
    (let ((*standard-output* stream))
      (display-viewer viewer stream))
    (%reconcile-children root root fresh)
    root))

;;; FRESH stands for OLD from now on, which is of the same kind: it takes
;;; OLD's identity and what the page has of it, and the page is told what
;;; differs. Answers FRESH.
(defun %reconcile (old fresh)
  (%take-identity fresh old)
  ;; Properties: compared with what the page has, OLD's.
  (let ((wanted (record-properties fresh)))
    (setf (record-properties fresh) (copy-list (record-properties old)))
    (unless (equal (%public-properties old) (mapcar #'%wire-value wanted))
      (%set-properties fresh wanted))
    (setf (record-properties fresh) wanted))
  (typecase fresh
    (text-record
     (if (string= (record-text old) (record-text fresh))
         (setf (%text-sent fresh) (%text-sent old))
         (progn (setf (%text-sent fresh) nil)
                (%note-change fresh '(:text)))))
    (editor-record
     (if (string= (editor-text old) (editor-text fresh))
         ;; The caret stays where the person left it.
         (setf (editor-start fresh) (editor-start old)
               (editor-end fresh) (editor-end old))
         (set-editor-text fresh (editor-text fresh))))
    (container-record (%reconcile-children fresh old fresh)))
  fresh)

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
    (setq %display-queue (subst fresh old %display-queue)))
  (setf (%record-shown old) nil
        (%record-noted old) nil))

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

;;; Can OLD stand for FRESH? Same kind and same key.
(defun %same-record-p (old fresh)
  (and (eq (record-kind old) (record-kind fresh))
       (eq (class-of old) (class-of fresh))
       (equal (record-key old) (record-key fresh))))

;;; TARGET, which stays, is to hold the children FRESH was drawn with, where
;;; the page has OLD's (TARGET is OLD for a viewer's root, FRESH below it).
;;; Each fresh child that matches an old one takes that one's identity and
;;; its place; old ones nothing matched are removed, and the rest are put in
;;; order, each change told to the page.
(defun %reconcile-children (target old fresh)
  (let* ((olds (record-children old))
         (freshes (record-children fresh))
         (used nil)
         (pairs
           ;; For each fresh child, the old one it will stand for, if any.
           (let ((i 0))
             (mapcar (lambda (child)
                       (let ((match (if (record-key child)
                                        (find-if (lambda (o) (and (not (member o used))
                                                                  (%same-record-p o child)))
                                                 olds)
                                        (let ((o (nth i olds)))
                                          (if (and o (not (member o used))
                                                   (%same-record-p o child))
                                              o
                                              nil)))))
                         (setq i (+ i 1))
                         (when match (push match used))
                         (cons match child)))
                     freshes))))
    ;; TARGET begins as the page has it: OLD's children.
    (%set-children target olds)
    ;; Each match: the fresh child takes the old one's identity and place.
    (let ((wanted (mapcar (lambda (pair)
                            (let ((match (car pair)) (child (cdr pair)))
                              (if match
                                  (let ((survivor (%reconcile match child)))
                                    (%swap-in target match survivor)
                                    survivor)
                                  child)))
                          pairs)))
      ;; Old children no fresh one matched go.
      (dolist (o olds)
        (unless (member o used) (remove-record o)))
      ;; Then put each in its place: one already there stays; one out of
      ;; place, or new, is inserted there.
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
    target))

;;; Make RECORDS the children of TARGET, quietly: this is what the page has.
(defun %set-children (target records)
  (let ((children (make-array (max 4 (length records)) :adjustable t :fill-pointer 0)))
    (dolist (record records)
      (vector-push-extend record children)
      (setf (record-parent record) target))
    (setf (slot-value target 'children) children)))

;;; SURVIVOR in OLD's place among TARGET's children, quietly: the page sees
;;; one record by one number.
(defun %swap-in (target old survivor)
  (let* ((children (%record-children target))
         (at (position old children)))
    (when (record-parent survivor)
      (unless (eq (record-parent survivor) target) (%detach survivor)))
    (when at (setf (aref children at) survivor))
    (setf (record-parent survivor) target
          (record-parent old) nil)))

;;; Take a fresh record out of the fresh tree it was drawn in, which is
;;; thrown away, without telling the page about a tree it never saw.
(defun %detach (record)
  (let* ((parent (record-parent record))
         (children (%record-children parent))
         (at (position record children)))
    (when at
      (do ((i at (+ i 1)))
          ((>= i (- (length children) 1)))
        (setf (aref children i) (aref children (+ i 1))))
      (decf (fill-pointer children)))
    (setf (record-parent record) nil)))

;;; ------------------------------------------------------------------------
;;; The command loop (decision 6)

;;; Handle one event: an edit updates its editor first, as the page already
;;; shows it; then the viewer it is for is given it. An event for no record
;;; goes to the focused viewer.
(defun %dispatch-event (event)
  (let* ((target (event-target event))
         (viewer (if target (record-viewer-of target) %focused-viewer)))
    (when (and (eq (event-kind event) :edit) (typep target 'editor-record)
               (event-text event))
      (set-editor-text target (event-text event)
                       :start (or (event-start event) (length (event-text event)))
                       :end (or (event-end event) (event-start event)
                                (length (event-text event)))
                       :notify nil))
    ;; A key in an editor says where the caret is, which may have moved
    ;; since the last edit.
    (when (and (eq (event-kind event) :key) (typep target 'editor-record)
               (integerp (event-start event)))
      (setf (editor-start target) (event-start event)
            (editor-end target) (if (integerp (event-end event))
                                    (event-end event)
                                    (event-start event))))
    (when viewer
      (when (member viewer (visible-viewers)) (setq %focused-viewer viewer))
      (viewer-input viewer event))))

;;; After an event: every visible viewer that redraws after commands does,
;;; and the page is told what changed.
(defun %after-event ()
  (dolist (viewer (visible-viewers))
    (when (member (viewer-display-time viewer) '(:command-loop :every-frame))
      (%redisplay-contents viewer)))
  (flush-display))

;;; A frame: every visible viewer that draws every frame moves on and is
;;; drawn again; nothing else is (#148).
(defun %tick-viewers (seconds)
  (dolist (viewer (visible-viewers))
    (when (eq (viewer-display-time viewer) :every-frame)
      (viewer-tick viewer seconds)
      (%redisplay-contents viewer)))
  (flush-display))

;;; One event, with an `abort` restart that returns to the loop: an error a
;;; viewer does not handle is reported in the viewer and forgotten, and the
;;; loop goes on. Not an error in a form the listener is running, which is
;;; the listener's to show, or its debugger's (`%listener-evaluating`).
(defvar %listener-evaluating nil)

(defun %handle-event (event)
  ;; A key, or anything else that may be a command, is followed by
  ;; redisplay. An edit is the page saying what was typed, once for every
  ;; character: the editor record has it already, and the viewers are drawn
  ;; again only if the one it was for says it used it (`viewer-input`
  ;; answering true). Redrawing every viewer for every character cost a
  ;; list of a hundred rows two seconds a keystroke (#167).
  (%run-command (lambda ()
                  (cond ((eq (event-kind event) :frame)
                         (%tick-viewers (or (event-seconds event) 0)))
                        ((or (%dispatch-event event) (not (eq (event-kind event) :edit)))
                         (%after-event))
                        (t (flush-display))))))

;;; Run THUNK as a command: an error it does not handle is reported in the
;;; focused viewer, and the loop goes on.
(defun %run-command (thunk)
  (restart-case
      (handler-bind ((error (lambda (condition)
                              (unless %listener-evaluating
                                (%report-command-error condition)
                                (invoke-restart 'abort)))))
        (funcall thunk))
    (abort ()
      :report "Return to the command loop."
      (flush-display)
      nil)))

;;; Where a command's error is shown: at the end of the focused viewer.
(defun %report-command-error (condition)
  (let ((viewer %focused-viewer))
    (when viewer
      (let ((stream (make-record-stream (viewer-record viewer))))
        (with-ink (stream +error+)
          (format stream "~&; ~A~%" (%condition-text condition)))))))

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
  (show-surface *surface*)
  (flush-display)
  (read-event-loop (lambda () nil))
  :no-more-events)
