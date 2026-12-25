;;;; The listener (#141, phase 4 step G; docs/design.md, *The listener*).
;;;;
;;;; The first viewer, and the environment's first program, in the package
;;;; `QUOKKA-ENV`. It looks like the transcripts in the books, a prompt such
;;;; as `CL-USER>` followed by forms and their results, but the transcript
;;;; is live text: every form in it stays an editor, and any of them can be
;;;; changed and run again. A form that was edited does not run in place. It
;;;; runs as a new entry at the bottom, the old results are struck through,
;;;; and notes point each to the other, because in Lisp the order matters
;;;; and the transcript should stay a true record of what ran, in the order
;;;; it ran (docs/design.md decided this over a notebook's running in place).
;;;;
;;;; The listener is a *recorded* viewer (docs/display.md, decision 4): it
;;;; keeps what was written to it, and changes an entry only when something
;;;; says so. A form runs in a thread of its own (#148, phase 5 step D),
;;;; with the standard streams bound to the listener's own stream, so the
;;;; command loop goes on turning while it computes: other viewers redraw,
;;;; and an error stops the form's thread, in the debugger, and not the
;;;; screen. Records belong to the command loop (#149), so what the form
;;;; prints is handed to it, a line or a flush at a time, and what the form
;;;; reads, `read-line` or the debugger's prompt, is typed into its entry
;;;; while the thread waits for the line. Phase 4 ran the form inside the
;;;; command that handled the key (docs/display.md, decision 6), because a
;;;; thread that waited by polling kept the world from ever resting; #147
;;;; took that reason away.

;;; ------------------------------------------------------------------------
;;; Entries

;;; One form and what became of it: its records, the text that ran, and its
;;; number. PACKAGE is nil for an entry read in the listener's package, as
;;; one typed is, and leaves the listener in the package it ends in; or the
;;; package it is read in whatever the listener's is, which it leaves the
;;; listener's as it was: an install from the definition editor (#324).
(defstruct (listener-entry (:constructor %make-listener-entry))
  block prompt editor output values notes ran number package)

(defclass listener (viewer)
  ((transcript :accessor %listener-transcript)
   (entries :initform nil :accessor %listener-entries)
   (count :initform 0 :accessor listener-count)
   (package :initform (find-package "COMMON-LISP-USER") :accessor listener-package)
   (stream :accessor %listener-stream)
   ;; True while a form runs, so that Enter in another entry does not start
   ;; a second form inside the first.
   (busy :initform nil :accessor %listener-busy)
   ;; The thread running it.
   (thread :initform nil :accessor %listener-thread)
   ;; Where Up and Down are in the history (#200): nil when the entry at
   ;; the bottom shows what was typed, else how many forms back; and what
   ;; was typed, kept unsent until Down brings it back.
   (history-place :initform nil :accessor %history-place)
   (history-draft :initform "" :accessor %history-draft)
   ;; The entries a reload brought back without running them again, oldest
   ;; first, until Run Again runs them (#220).
   (not-run :initform nil :accessor %listener-not-run))
  (:default-initargs :title "Listener" :display-time nil))

(defmethod initialize-instance :after ((listener listener) &key)
  (let ((transcript (make-block-record)))
    (setf (%listener-transcript listener) transcript)
    (add-record (viewer-record listener) transcript)
    (setf (%listener-stream listener) (make-instance 'listener-stream :listener listener))
    (%new-entry listener)))

;;; The keys an entry's editor gives the listener rather than the browser,
;;; besides a Lisp editor's own (`ui-editing.lisp`). Shift-Enter is not
;;; among them, so it makes a plain new line, where Enter in a form not
;;; finished makes an indented one (#322).
(defvar %listener-keys '("Enter" "Meta+Enter" "Control+Enter"))

;;; And the entry at the bottom also recalls earlier forms (#200): Up on the
;;; editor's first line and Down on its last, as in Chrome's console and
;;; Jupyter, so that a form of several lines can still be walked with the
;;; arrows; and Alt-p and Alt-n wherever the caret is, as SLIME's Meta-p and
;;; Meta-n. The condition on the caret is checked by the page, which cannot
;;; ask first: Lisp says when, the page only looks (docs/display.md,
;;; decision 5).
(defvar %history-keys
  '(("ArrowUp" :caret :first-line) ("ArrowDown" :caret :last-line) "Alt+p" "Alt+n"))

;;; The prompt in front of each form. A generic function, so that a person
;;; can change it from inside the world and see the next prompt change, as
;;; mock-up 03 does.
(defgeneric listener-prompt (listener stream))
(defmethod listener-prompt ((listener listener) stream)
  (format stream "~A> " (%short-package-name *package*)))

;;; A package's shortest name, as SBCL's REPL shows it: `CL-USER`.
(defun %short-package-name (package)
  (let ((best (package-name package)))
    (dolist (nickname (package-nicknames package) best)
      (when (< (length nickname) (length best)) (setq best nickname)))))

;;; The entry at the bottom, waiting for a form.
(defun %input-entry (listener) (car (%listener-entries listener)))

;;; Draw LISTENER's prompt into the record PROMPT, in PACKAGE. A prompt
;;; method is a person's code, and the file invites them to write one: one
;;; that signals must never stop the entry being made, or the listener has
;;; no input and cannot be mended from inside (#230). So it is drawn under
;;; a handler, and a failure draws a plain `> ` and answers the error's
;;; text, which the caller shows under the entry.
(defun %draw-prompt (listener prompt package)
  (handler-case (let ((*package* package))
                  (listener-prompt listener (make-record-stream prompt))
                  nil)
    (error (condition)
      (clear-records prompt)
      (write-string "> " (make-record-stream prompt))
      (format nil "listener-prompt failed: ~A" (%condition-text condition)))))

;;; A new entry at the bottom, its prompt drawn in the listener's package,
;;; and the caret in its editor.
(defun %new-entry (listener)
  (let* ((block (make-block-record))
         (prompt (make-block-record :style (make-text-style :fixed nil nil) :ink +accent+))
         (editor (make-lisp-editor :package (listener-package listener)
                                   :keys (append %listener-keys %history-keys)))
         (entry (%make-listener-entry :block block :prompt prompt :editor editor
                                      :number (setf (listener-count listener)
                                                    (+ (listener-count listener) 1)))))
    ;; The prompt and the form side by side, a row: layout in Lisp's terms
    ;; (docs/display.md), which the renderer draws as it likes.
    (let ((line (make-block-record :layout :row)))
      (add-record line prompt)
      (let ((failed (%draw-prompt listener prompt (listener-package listener))))
        (add-record line editor)
        (add-record block line)
        (when failed (%note-entry entry failed))))
    (add-record (%listener-transcript listener) block)
    ;; The entry that was at the bottom recalls no more.
    (let ((old (%input-entry listener)))
      (when old (%set-lisp-editor-keys (listener-entry-editor old) %listener-keys)))
    (setf (%history-place listener) nil
          (%history-draft listener) "")
    (push entry (%listener-entries listener))
    ;; The caret goes into the new form only if the listener has the focus:
    ;; a form that opened a viewer gave the focus to it (#207).
    (when (member (focused-viewer) (list nil listener))
      (focus-record editor))
    entry))

(defun %entry-of (listener editor)
  (find editor (%listener-entries listener) :key #'listener-entry-editor))

;;; A line of small text under an entry, such as where it ran again.
(defun %note-entry (entry text)
  (let ((note (make-block-record :note t)))
    (add-record note (%text-record text))
    (add-record (listener-entry-block entry) note)
    (push note (listener-entry-notes entry))
    note))

;;; ------------------------------------------------------------------------
;;; Keys

;;; Moved to by the keyboard (F6), the listener gives the focus to the line
;;; a running form reads, or else to the form at the bottom (#241).
(defmethod viewer-focus-record ((listener listener))
  (let ((input (%input-entry listener)))
    (cond ((%reading-editor listener))
          (input (listener-entry-editor input))
          (t (call-next-method)))))

(defmethod viewer-input ((listener listener) (event key-press))
  (let ((target (event-target event)))
    (cond ;; A line a running form is reading.
          ((and target (eq target (%reading-editor listener)))
           (when (equal (event-key event) "Enter")
             (%enter-line listener target)
             t))
          ((not (typep target 'editor-record)) nil)
          (t (let ((entry (%entry-of listener target))
                   (run (or (event-modifier-p event :meta) (event-modifier-p event :control))))
               (cond ((null entry) nil)
                     ;; Up and Down, or Alt-p and Alt-n, at the bottom.
                     ((and (eq entry (%input-entry listener)) (%history-direction event))
                      (%recall listener entry (%history-direction event))
                      t)
                     ((not (equal (event-key event) "Enter")) nil)
                     ;; While a form runs, no other starts inside it.
                     ((%listener-busy listener) t)
                     ;; Enter at the bottom runs a whole form, and makes a
                     ;; new line, indented, in one that is not finished.
                     ((and (not run) (eq entry (%input-entry listener)))
                      (if (%source-complete-p (editor-text target))
                          (%run-input listener entry)
                          (%newline-and-indent target))
                      t)
                     ;; Cmd-Enter runs a form anywhere.
                     (run
                      (if (eq entry (%input-entry listener))
                          (%run-input listener entry)
                          (%run-again listener entry))
                      t)
                     (t (%newline-and-indent target) t)))))))

;;; ------------------------------------------------------------------------
;;; History (#200)

;;; Which way a key goes through the history: `:older`, `:newer` or nil.
;;; Alt-p is known by its place on the keyboard, since Option-p on a Mac is
;;; `π`.
(defun %history-direction (event)
  (let ((key (event-key event))
        (modifiers (event-modifiers event)))
    (cond ((and (null modifiers) (equal key "ArrowUp")) :older)
          ((and (null modifiers) (equal key "ArrowDown")) :newer)
          ((not (equal modifiers '(:alt))) nil)
          ((or (eq (event-position event) :key-p) (equal key "p")) :older)
          ((or (eq (event-position event) :key-n) (equal key "n")) :newer)
          (t nil))))

;;; The forms of the transcript's entries, newest first, a form entered
;;; twice in a row kept once. A form that failed to read or signalled an
;;; error is kept too: that is often the one you want to fix.
(defun %listener-history (listener)
  (let ((ran (sort (remove-if-not #'listener-entry-ran (copy-list (%listener-entries listener)))
                   #'> :key #'listener-entry-number))
        (forms nil))
    (dolist (entry ran (nreverse forms))
      (unless (equal (listener-entry-ran entry) (car forms))
        (push (listener-entry-ran entry) forms)))))

;;; Show the next older or newer form in ENTRY's editor. What was typed is
;;; kept when Up is first pressed, and comes back at the newest end, as
;;; readline keeps it. The caret goes where another press of the same key
;;; goes on: to the end of the first line after Up, to the end after Down.
(defun %recall (listener entry direction)
  (let* ((editor (listener-entry-editor entry))
         (history (%listener-history listener))
         (place (%history-place listener))
         (next (if (eq direction :older)
                   (if place (+ place 1) 0)
                   (if place (- place 1) nil))))
    (when (and next (< next (length history)))
      (when (null place) (setf (%history-draft listener) (editor-text editor)))
      (setf (%history-place listener) (if (< next 0) nil next))
      (let ((text (if (< next 0) (%history-draft listener) (nth next history))))
        (set-editor-text editor text
                         :start (if (eq direction :older)
                                    (or (position #\Newline text) (length text))
                                    (length text)))))))

;;; Run the form at the bottom, and open a new entry under it once it has
;;; run, however it is left (the debugger's "Return to the listener"
;;; included, review of #141).
(defun %run-input (listener entry)
  (unless (%blank-p (editor-text (listener-entry-editor entry)))
    (%run-entry listener entry (lambda () (%new-entry listener)))))

;;; After the environment started again: after Stop, which abandoned the
;;; command loop, or on a world opened from a snapshot. A form's thread that
;;; is alive is left to go on (#224). On a world opened from a snapshot it
;;; is the form the snapshot caught waiting, for a line or in the debugger,
;;; which the page checkpoints since the world is idle; it waits at its line
;;; as it did, and the line typed there is what it reads. After Stop it was
;;; told to end, and its end opens the new entry, as any form's does. This
;;; method ended it, which on a reopened world left its line on the screen
;;; with no keys and a new prompt under it, and the thread waiting for ever.
;;; With no form running, nothing reads, and the entry at the bottom waits
;;; for a form.
(defmethod viewer-restarted ((listener listener))
  (let ((stream (%listener-stream listener))
        (thread (%listener-thread listener)))
    (cond ((and thread (thread-alive-p thread))
           ;; A line read with no thread to give it to was read by the
           ;; command loop itself, which is gone.
           (unless (%reading-out stream)
             (%forget-reading-line stream)))
          (t
           (setf (%listener-busy listener) nil
                 (%listener-thread listener) nil)
           (%debugging-over listener)
           (%clear-pending stream)
           (%forget-reading-line stream)
           (setf (%listener-current-output stream) nil)
           (%clear-line-buffer stream)
           (let ((input (%input-entry listener)))
             (if (and input (listener-entry-ran input))
                 (%new-entry listener)
                 (when input (focus-record (listener-entry-editor input)))))))))

;;; ------------------------------------------------------------------------
;;; A form in the debugger (#331)
;;;
;;; The debugger's tile (`debugger-viewer.lisp`), its restarts in the
;;; transcript and the definition editor's *Install* act on the stopped
;;; form by entering a line at its prompt, as if it had been typed. So what
;;; they do is in the transcript, and in the journal with the form's other
;;; answers (#219), and a reload that runs the form again does it again. A
;;; second way in, a function called in the form's thread, say, would have
;;; needed a journal of its own.

;;; The listeners with a form in the debugger, so that a frame or a restart
;;; shown anywhere leads back to its own.
(defvar %debugging-listeners nil)

;;; In the command loop, as SESSION's prompt is about to be shown. The
;;; button is for the innermost debugger, under what it said, so it moves
;;; when a debugger opens inside another, and back when that one is left.
(defun %note-debugging (stream out session)
  (setf (%listener-prompting stream) t)
  (pushnew (%stream-listener stream) %debugging-listeners)
  (unless (eq session (%listener-session stream))
    (%remove-debug-button stream)
    (setf (%listener-offers stream) (append (debug-session-offers session)
                                            (%listener-offers stream))
          (debug-session-offers session) nil)
    (setf (%listener-session stream) session)
    (let ((row (make-block-record :layout :row)))
      (add-record row (%command-button-record (find-command 'open-debugger)
                                              (%stream-listener stream)))
      (add-record (stream-container out) row)
      (setf (%stream-current out) nil
            (%listener-debug-button stream) row)))
  (%run-when-prompted stream))

(defun %run-when-prompted (stream)
  (let ((then (%listener-when-prompted stream)))
    (setf (%listener-when-prompted stream) nil)
    (when then (funcall then))))

(defun %remove-debug-button (stream)
  (let ((row (%listener-debug-button stream)))
    (when (and row (record-parent row)) (remove-record row))
    (setf (%listener-debug-button stream) nil)))

;;; The restarts shown in the transcript are over with their form: each
;;; line stays, as a presentation of its own text. A restart is a closure,
;;; and through it the transcript, and every snapshot, would have kept the
;;; condition and the variables of each form that ever failed.
(defun %forget-offers (stream)
  (dolist (offer (%listener-offers stream))
    (setf (slot-value offer 'object) (%records-text offer)
          (slot-value offer 'type) 'string))
  (setf (%listener-offers stream) nil))

;;; In the command loop, once the form has ended, however it did: nothing
;;; is being debugged, and the session, with every frame it holds, goes.
(defun %debugging-over (listener)
  (let ((stream (%listener-stream listener)))
    (setq %debugging-listeners (remove listener %debugging-listeners))
    (setf (%listener-prompting stream) nil
          (%entered-elsewhere stream) nil
          (%prompt-draft stream) nil)
    (%forget-offers stream)
    (when (%listener-session stream)
      (%remove-debug-button stream)
      (setf (%listener-session stream) nil)
      (%close-debugger-tiles listener))
    (%run-when-prompted stream)))

;;; Is a line being read in LISTENER that is not a debugger's command: a
;;; value a restart asks for, or the program's own `read-line`?
(defun %reads-a-line-p (listener)
  (let ((stream (%listener-stream listener)))
    (and (%listener-reading-editor stream) (not (%listener-prompting stream)))))

;;; Is a debugger's prompt waiting for a line in LISTENER?
(defun %debugger-waits-p (listener)
  (let ((stream (%listener-stream listener)))
    (and (%listener-prompting stream) (%listener-reading-editor stream) t)))

;;; Enter TEXT at the debugger's prompt. What was typed there and not
;;; entered is kept for the next prompt. THEN runs in the command loop when
;;; the debugger prompts again, this one or one that opened inside it, or
;;; when the form ends.
(defun %enter-at-debugger (listener text &optional then)
  (let* ((stream (%listener-stream listener))
         (editor (%listener-reading-editor stream)))
    (setf (%listener-when-prompted stream) then
          (%entered-elsewhere stream) (not (eq %focused-viewer listener))
          (%prompt-draft stream) (if (%blank-p (editor-text editor))
                                     nil
                                     (editor-text editor)))
    (set-editor-text editor text)
    (%enter-line listener editor)))

;;; What goes in front of TEXT, entered at SESSION's prompt, for a frame
;;; chosen in the tile: the debugger's own `frame n`, which makes it the
;;; current one there too. The prompt has a current frame, which `return`
;;; and `up` work on; were it another than the one shown chosen, `return 42`
;;; would return from a frame nobody was looking at. A number takes a
;;; restart, for which the frame does not matter, and a blank line is
;;; nothing. After any other line the choice is used up, and the tile shows
;;; the prompt's own frame again: a choice kept, even one the prompt already
;;; had, was put in front of every later line and undid each `up`.
(defun %chosen-frame-command (session text)
  (let ((chosen (debug-session-chosen session)))
    (if (or (null chosen)
            (every (lambda (c) (or (digit-char-p c) (%blank-p (string c)))) text))
        ""
        (progn (setf (debug-session-chosen session) nil)
               (if (eql chosen (debug-session-frame session))
                   ""
                   (format nil "frame ~D~%" chosen))))))

;;; The restarts a debugger lists in the transcript are presentations, and
;;; a click on one takes it.
(defmethod viewer-input ((listener listener) (event pointer-press))
  (let ((presentation (and (eql (event-button event) 0) (event-presentation event))))
    (when (and presentation (typep (presentation-object presentation) 'restart))
      (%run-command-on (find-command 'choose-restart) (presentation-object presentation))
      t)))

;;; A line no one will read: it stays on the screen as a record of what was
;;; typed, and takes no more keys.
(defun %forget-reading-line (stream)
  (let ((reading (%listener-reading-editor stream)))
    (when reading
      (setf (record-property reading :readonly) t)
      (setf (record-property reading :keys) nil)))
  (setf (%listener-reading-editor stream) nil
        (%listener-prompting stream) nil
        (%reading-out stream) nil))

(defun %blank-p (text)
  (every (lambda (c) (member c '(#\Space #\Tab #\Newline #\Return))) text))

;;; Run an earlier entry's form again (design, *The listener*): as a new
;;; entry above the one waiting at the bottom, with the old entry's results
;;; struck through and a note on each saying where the other is.
(defun %run-again (listener old)
  (let* ((text (editor-text (listener-entry-editor old)))
         (input (%input-entry listener))
         (entry (%new-entry-before listener input text)))
    (when (listener-entry-package old)
      (%pin-entry listener entry (listener-entry-package old)))
    (dolist (record (list (listener-entry-output old) (listener-entry-values old)))
      (when record (setf (record-property record :strike) t)))
    (%note-entry old (if (equal text (listener-entry-ran old))
                         "ran again below"
                         "edited · ran again below"))
    (let ((entries (%record-children (%listener-transcript listener))))
      (%note-entry entry (format nil "↑ from ~D form~:P up"
                                 (- (position (listener-entry-block entry) entries)
                                    (position (listener-entry-block old) entries)))))
    (%run-entry listener entry (lambda () (focus-record (listener-entry-editor input))))))

;;; Run TEXT as a new entry above the form waiting at the bottom, read in
;;; PACKAGE and leaving the listener's package as it is, with NOTE under it
;;; (#324); with PACKAGE nil, read in the listener's package, as if typed.
;;; THEN, unless it is nil, runs in the command loop when it is done. The focus stays
;;; where it is: the definition editor that asked keeps it.
(defun %run-text-in-listener (listener text package note then)
  (let* ((input (%input-entry listener))
         (entry (%new-entry-before listener input text)))
    ;; Without a package, the entry is read in the listener's, and an
    ;; `in-package` in it changes the listener's (*New System*, #327).
    (when package (%pin-entry listener entry package))
    (when note (%note-entry entry note))
    (%run-entry listener entry then)))

;;; Make ENTRY one read in PACKAGE, its prompt saying so.
(defun %pin-entry (listener entry package)
  (setf (listener-entry-package entry) package
        (editor-package (listener-entry-editor entry)) package)
  (let ((prompt (listener-entry-prompt entry)))
    (clear-records prompt)
    (let ((failed (%draw-prompt listener prompt package)))
      (when failed (%note-entry entry failed)))))

;;; A new entry holding TEXT, put in front of BEFORE, which keeps its place
;;; at the bottom.
(defun %new-entry-before (listener before text)
  (let* ((entry (%new-entry listener))
         (block (listener-entry-block entry)))
    ;; `%new-entry` added it last; it goes in front of BEFORE, and BEFORE
    ;; stays the entry waiting at the bottom.
    (remove-record block)
    (insert-record (%listener-transcript listener) block
                   (position (listener-entry-block before)
                             (%record-children (%listener-transcript listener))))
    (setf (%listener-entries listener)
          (cons before (cons entry (remove before (remove entry (%listener-entries listener))))))
    ;; BEFORE is still the entry at the bottom, and recalls.
    (%set-lisp-editor-keys (listener-entry-editor entry) %listener-keys)
    (%set-lisp-editor-keys (listener-entry-editor before) (append %listener-keys %history-keys))
    (set-editor-text (listener-entry-editor entry) text)
    entry))

;;; ------------------------------------------------------------------------
;;; Evaluation

;;; Run ENTRY's text in a thread of its own (#148): each form in it, in the
;;; listener's package, with the standard streams bound to the listener's
;;; stream, what it prints into its output block, and its values under it.
;;; The records are made here, in the command loop, which the thread then
;;; leaves alone (#149); THEN runs in the command loop when the form is done.
(defun %run-entry (listener entry then)
  (let* ((editor (listener-entry-editor entry))
         (text (copy-seq (editor-text editor)))
         ;; What a form prints and its values are read out as they come by
         ;; a screen reader: the page makes them live regions (#241).
         (output (make-block-record :bar t :live t :style (make-text-style :fixed nil nil)))
         (values-block (make-block-record :live t :style (make-text-style :fixed nil nil)))
         (stream (%listener-stream listener))
         (package (or (listener-entry-package entry) (listener-package listener))))
    (setf (listener-entry-ran entry) text)
    (add-record (listener-entry-block entry) output)
    (add-record (listener-entry-block entry) values-block)
    (setf (listener-entry-output entry) output
          (listener-entry-values entry) values-block)
    (setf (%listener-current-output stream) (make-record-stream output))
    (setf (%listener-busy listener) t)
    ;; The entry's number in the journals is taken now, as the form starts
    ;; (#219). A snapshot taken while it runs then counts it, and replay
    ;; after that snapshot does not run it again on top of what it had
    ;; already done; the form's thread is in the snapshot, and finishes.
    (let ((sequence (%reserve-journal-number)))
      (setf (%listener-thread listener)
            (make-thread (lambda () (%run-entry-thread listener entry text package then sequence))
                         :name (format nil "listener form ~D" (listener-entry-number entry)))))
    entry))

;;; The form's thread: evaluate, keeping the host's answers (#219), then
;;; tell the command loop it is done, however it ends, terminated by Stop
;;; included. A form Stop ended is journalled as stopped, and is not run
;;; again on replay; its entry comes back marked (#220).
(defun %run-entry-thread (listener entry text package then sequence)
  (let ((me (current-thread))
        ;; The entry's output stream, which the command loop set before it
        ;; made this thread: the last lines go there, even if Stop has
        ;; opened another entry by the time they are written (#233).
        (out (%listener-current-output (%listener-stream listener)))
        (*package* package)
        (answers (list :record))
        (ended :stopped))
    (unwind-protect
         (let ((%host-answers answers))
           (%listener-evaluate (%listener-stream listener) text (listener-entry-values entry))
           (setq ended :done))
      (let ((after *package*)
            (stream (%listener-stream listener))
            (kept (reverse (cdr answers))))
        (%flush-output stream out)
        (post-to-command-loop
         (lambda ()
           ;; A listener started again after Stop has forgotten this thread,
           ;; and the form is only journalled.
           (if (eq (%listener-thread listener) me)
               (%entry-finished listener entry after then sequence ended kept)
               (%journal-entry-safely listener entry package
                                      (if (listener-entry-package entry)
                                          (listener-package listener)
                                          after)
                                      sequence ended kept))))))))

;;; A package a form may be left in: a package, and not a deleted one.
(defun %usable-package-p (package)
  (and (packagep package) (package-name package) t))

;;; In the form's thread: if the form left `*package*` as something no
;;; form could be read in, put back BEFORE, the package it was read in, and
;;; say so on STREAM. SBCL resets `*package*` to CL-USER when it finds it
;;; unusable (`sane-package`) and says so in an error; the listener puts
;;; back the one the person was working in, which is what they were in, and
;;; says so in a line, since nothing went wrong in the form itself (#230).
;;; Then the other variables a reader needs, as the host loop puts them
;;; right before each read (`%repair-syntax`).
(defun %listener-sane-package (stream before)
  (let ((left *package*))
    (unless (%usable-package-p left)
      (setq *package* before)
      (format stream "~&; *PACKAGE* was ~S, not a package: it is ~A again.~%"
              left (package-name before))))
  (%repair-syntax))

;;; In the command loop, once the form's thread is done.
(defun %entry-finished (listener entry package then sequence ended answers)
  (let* ((stream (%listener-stream listener))
         (output (listener-entry-output entry))
         (pinned (listener-entry-package entry))
         (was (listener-package listener))
         (before (or pinned was))
         ;; What was half typed at the debugger's prompt when a button of
         ;; its tile ended the form (#331).
         (draft (%prompt-draft stream)))
    (if pinned
        ;; An entry read in a package of its own leaves the listener's.
        (setq package (listener-package listener))
        ;; The thread puts an unusable package right after each form; one
        ;; left by a form abandoned half-way is put right here.
        (unless (%usable-package-p package)
          (setq package (if (%usable-package-p before)
                            before
                            (find-package "COMMON-LISP-USER")))))
    (setf (listener-package listener) package)
    ;; The form at the bottom is read in the package this one left.
    (let ((input (%input-entry listener)))
      (when input
        (setf (editor-package (listener-entry-editor input)) package)
        ;; An entry run above the form at the bottom, as *New System*'s
        ;; is (#327), may have changed the package its prompt names.
        (unless (or (eq input entry) (eq package was))
          (let ((prompt (listener-entry-prompt input)))
            (clear-records prompt)
            (let ((failed (%draw-prompt listener prompt package)))
              (when failed (%note-entry input failed)))))))
    (setf (%listener-busy listener) nil
          (%listener-thread listener) nil
          (%listener-current-output stream) nil)
    (%debugging-over listener)
    ;; A form that ended while it read a line, as one Stop ended does. A
    ;; line with no thread to hand it to is the command loop's own, read
    ;; nested, and it still waits for it.
    (when (%reading-out stream)
      (%forget-reading-line stream))
    (%clear-line-buffer stream)
    ;; An output block nothing was written to says nothing.
    (when (and output (null (record-children output)))
      (remove-record output)
      (setf (listener-entry-output entry) nil))
    (%journal-entry-safely listener entry before package sequence ended answers)
    (when then (funcall then))
    (let ((input (%input-entry listener)))
      (when (and draft input (%blank-p (editor-text (listener-entry-editor input))))
        (set-editor-text (listener-entry-editor input) draft)))))

;;; Keeping the journal must never stop the listener.
(defun %journal-entry-safely (listener entry before after sequence ended answers)
  (handler-case
      (progn (%journal-transcript listener entry before after sequence ended answers)
             (when (eq ended :stopped) (%journal-repairs listener)))
    (error (condition)
      (format *error-output* "~&; the listener journal did not keep this entry: ~A~%"
              (%condition-text condition))))
  (setf (%listener-repairs (%listener-stream listener)) nil))

;;; An error in a command run on the listener, such as a key in its
;;; history (#232): a line under the entry waiting at the bottom, which
;;; moves up the transcript with it. Written at the listener's end, as a
;;; viewer never drawn again is told by default, it stayed under the input
;;; for good, and every later entry came above it.
(defmethod viewer-error ((listener listener) condition)
  (let ((entry (%input-entry listener)))
    (if entry
        (%note-entry entry (format nil "; ~A" (%condition-text condition)))
        (call-next-method))))

;;; ------------------------------------------------------------------------
;;; The listener journal (#210, #219)
;;;
;;; Reload the tab and the listener is as it was (phase 5's gate), and so
;;; is what its forms did. A snapshot keeps the world whole, but the page
;;; takes one only after the world has been idle a moment. So each entry a
;;; listener finishes goes to the listener journal, as text: the package it
;;; ran in and the one it left, its form, what it printed, its values as
;;; printed, how it ended, the host's answers to it, whether it was the
;;; environment's own listener, and whether it was read in a package of its
;;; own, as an install from the definition editor is (#324). Replay evaluates the form again, given the
;;; same answers, and shows nothing new: the environment's listener puts
;;; the entry back above the form waiting at the bottom, as it was shown.
;;; Its values come back as text, not presentations, since the objects are
;;; gone; the text is what the person saw.
;;;
;;; Until #219, an entry was only shown again, and a form was journalled to
;;; be evaluated again only when its operator was one of eighteen defining
;;; ones. A `defun` inside a `progn`, a person's own defining macro, and
;;; every `setq` and `push` were then shown as done after a reload when the
;;; world no longer held them (#220).

(defun %journal-transcript (listener entry before after sequence ended answers)
  (%journal-fields (list (and before (package-name before))
                         (and after (package-name after))
                         (listener-entry-ran entry)
                         (%records-text (listener-entry-output entry))
                         (%records-text (listener-entry-values entry))
                         ended
                         answers
                         (eq listener *listener*)
                         (and (listener-entry-package entry) t))
                   sequence))

(defun %journal-fields (fields &optional sequence)
  (%write-journal "listener"
                  (with-standard-io-syntax
                    (let ((*print-readably* nil)) (prin1-to-string fields)))
                  sequence))

;;; What the definition editor installed at the debugger is among the
;;; form's answers and comes back with the form (#331). But a form Stop
;;; ended is not run again (#220), and the editor had said *installed*. So
;;; each install is then journalled as the entry of its own it would have
;;; been with no form waiting, under the number it took when it was made: a
;;; definition made since, in another listener, comes after it on replay as
;;; it did then, and a snapshot taken since already has it.
(defun %journal-repairs (listener)
  (let ((after (package-name (listener-package listener))))
    (dolist (repair (reverse (%listener-repairs (%listener-stream listener))))
      (destructuring-bind (number package . text) repair
        (%journal-fields (list (package-name package) after text
                               nil nil :done nil (eq listener *listener*) t)
                         number)))))

;;; The characters a record and everything in it show, in order; nil for
;;; no record. A line typed at a reader (the debugger's `0] `) is an editor
;;; in the output, and counts as the line it holds.
(defun %records-text (record)
  (if record
      (with-output-to-string (out)
        (labels ((walk (r)
                   (cond ((typep r 'text-record) (write-string (record-text r) out))
                         ((typep r 'editor-record)
                          (write-string (editor-text r) out)
                          (terpri out))
                         ((typep r 'container-record)
                          (dolist (child (record-children r)) (walk child))))))
          (walk record)))
      nil))

;;; An entry the transcript journal kept, put back above the form waiting
;;; at the bottom as it was shown: the prompt in BEFORE, the form TEXT, what
;;; it printed, its values; and the listener left in AFTER, as it was.
(defun %restore-entry (listener before after text output values &optional not-run pinned)
  (let ((input (%input-entry listener))
        (style (make-text-style :fixed nil nil)))
    (setf (listener-package listener) (or (and before (find-package before))
                                          (listener-package listener)))
    (let ((entry (%new-entry-before listener input (or text ""))))
      (setf (listener-entry-ran entry) text)
      (when pinned
        (setf (listener-entry-package entry) (listener-package listener))
        (%note-entry entry "from the definition editor"))
      (when (and output (plusp (length output)))
        (let ((block (make-block-record :bar t :style style)))
          (write-string output (make-record-stream block))
          (add-record (listener-entry-block entry) block)
          (setf (listener-entry-output entry) block)))
      (when (and values (plusp (length values)))
        (let ((block (make-block-record :style style)))
          (write-string values (make-record-stream block))
          (add-record (listener-entry-block entry) block)
          (setf (listener-entry-values entry) block)))
      ;; A form a reload did not run again says so, and waits for Run Again
      ;; (#220): what it did is not in the world.
      (when not-run
        (%note-entry entry (format nil "not run again after the reload: ~A" not-run))
        (setf (%listener-not-run listener)
              (append (%listener-not-run listener) (list entry)))))
    ;; The form at the bottom is read, and prompted for, in the package the
    ;; last entry left.
    (let ((package (or (and after (find-package after)) (listener-package listener))))
      (setf (listener-package listener) package)
      (setf (editor-package (listener-entry-editor input)) package)
      (let ((prompt (listener-entry-prompt input)))
        (clear-records prompt)
        (let ((failed (%draw-prompt listener prompt package)))
          (when failed (%note-entry input failed)))))
    (focus-record (listener-entry-editor input))
    listener))

;;; The forms of TEXT, one after another, as SBCL's REPL takes a line. In
;;; the form's thread.
;;; The listener's stream is STREAM, or replay's (`%replay-stream`); with no
;;; VALUES-BLOCK, as in replay, the values are not shown.
(defun %listener-evaluate (stream text values-block)
  (let* ((%listener-evaluating t)
         (*standard-output* stream)
         (*standard-input* stream)
         (*terminal-io* stream)
         (*debug-io* stream)
         (*query-io* stream)
         (*error-output* stream)
         (in (make-string-input-stream text))
         (end (list :end)))
    (do ((before *package*)) (nil)
      ;; A form abandoned half-way may have left `*package*` unusable too.
      (%listener-sane-package stream before)
      (setq before *package*)
      (let ((form nil) (start (%stream-position in)))
        (restart-case
            (handler-bind ((serious-condition #'%listener-error))
              (setq form (read in nil end))
              (when (eq form end) (return))
              (setq - form)
              (let* ((package *package*)
                     (values (multiple-value-list (%eval-read-form form in start nil))))
                (%listener-sane-package stream package)
                (%note-repl-values form values)
                ;; What was printed first, then the values, in the command
                ;; loop and in that order.
                (when values-block
                  (%flush-output stream)
                  ;; Printed in the package the form left, as SBCL's REPL
                  ;; prints, not the command loop's.
                  (let ((package *package*))
                    (post-to-command-loop
                     (lambda ()
                       (let ((*package* package))
                         (%show-values values-block values)))
                     :redisplay nil)))))
          (abort ()
            :report "Return to the listener."
            (fresh-line stream)
            (return)))))
    ;; An entry is a unit: what it named and did not define is said under
    ;; it, on the listener's stream.
    (%warn-undefined)))

;;; An error in a form the listener runs: the debugger, if it is on, which
;;; reads its commands from the listener; otherwise the message, and back
;;; to the listener.
(defun %listener-error (condition)
  (if %debugger-enabled
      (invoke-debugger condition)
      (progn
        (with-ink (*standard-output* +error+)
          (format *standard-output* "~&; ~A~%" (%condition-text condition)))
        (invoke-restart 'abort))))

;;; ------------------------------------------------------------------------
;;; Replay (#219)

;;; What a replayed form reads and writes: it reads the lines the journal
;;; kept for it (`%host-answer`), and what it writes goes nowhere, since
;;; the listener shows the entry as it was the first time.
(defclass %replay-stream (fundamental-character-input-stream
                          fundamental-character-output-stream)
  ((buffer :initform "" :accessor %replay-buffer)
   (at :initform 0 :accessor %replay-at)
   (column :initform 0 :accessor %replay-column)))

(defmethod stream-write-char ((stream %replay-stream) char)
  (setf (%replay-column stream)
        (if (eql char #\Newline) 0 (+ (%replay-column stream) 1)))
  char)

(defmethod stream-line-column ((stream %replay-stream)) (%replay-column stream))

(defmethod stream-read-char ((stream %replay-stream))
  (when (>= (%replay-at stream) (length (%replay-buffer stream)))
    (setf (%replay-buffer stream) (%host-answer :line (lambda () ""))
          (%replay-at stream) 0))
  (if (>= (%replay-at stream) (length (%replay-buffer stream)))
      :eof
      (prog1 (char (%replay-buffer stream) (%replay-at stream))
        (setf (%replay-at stream) (+ (%replay-at stream) 1)))))

(defmethod stream-unread-char ((stream %replay-stream) char)
  (declare (ignore char))
  (setf (%replay-at stream) (max 0 (- (%replay-at stream) 1)))
  nil)

(defmethod stream-listen ((stream %replay-stream))
  (< (%replay-at stream) (length (%replay-buffer stream))))
(defmethod stream-read-char-no-hang ((stream %replay-stream))
  (if (stream-listen stream) (stream-read-char stream) nil))
(defmethod stream-clear-input ((stream %replay-stream))
  (setf (%replay-buffer stream) "" (%replay-at stream) 0)
  nil)

;;; How many of its own steps a replayed form may run before it is given up
;;; (#223). A form that does not end on replay, such as a `defparameter`
;;; whose loop ended the first time only because of something not
;;; journalled, once kept a world from opening, and Stop was the only way
;;; out. A hundred million steps is about five seconds in a browser and one
;;; natively: more than any form a person types needs to define something,
;;; and short enough that a world with such a form in its journal still
;;; opens. A form that needs more is not lost. It is shown marked, and
;;; Run Again runs it with no allowance. The count is the machine's, of the
;;; replaying thread's own steps (`process::ALLOWANCE`), so a form is given
;;; up at the same point on every machine, which a time limit would not do.
(defvar %replay-step-allowance 100000000)

;;; Evaluate TEXT again, read in the package named BEFORE, given ANSWERS:
;;; in a thread, as the listener ran it, under `%replay-step-allowance`.
;;; Nil if it ran as it did the first time; otherwise why it was given up,
;;; as the note the listener shows under it: it asked the host for
;;; something the journal does not hold next, or it ran out of steps.
;;;
;;; The process replaying is the main process, which is the command loop,
;;; and a form may call into the command loop and wait (`open-viewer`,
;;; `open-layout`, `call-in-command-loop`). Waiting in `join-thread` while
;;; the form waited for it was a deadlock, which ended the replay of the
;;; first such form and left the next to run before the first had done its
;;; work. So the main process runs what the form posts, as the command loop
;;; does, until the form has finished; it reads no events, which are not
;;; replayed (#219), and draws nothing, since the surface is shown after
;;; replay.
(defun %replay-listener-form (text before answers)
  (let* ((package (or (and before (find-package before)) (find-package "COMMON-LISP-USER")))
         (result (list :given-up))
         (finished (vector nil))
         (allowance %replay-step-allowance)
         ;; The thread gives itself its allowance, as its first act. Given
         ;; by this process after `make-thread`, it raced the scheduler: a
         ;; slice that ended between the two let the thread run up to a
         ;; slice uncounted, so where a form was given up depended on the
         ;; host's slice size, and a test that compared two counts failed
         ;; once a change elsewhere moved where its slices ended.
         (thread (make-thread (lambda ()
                                (%process-allow-steps (%current-process) allowance)
                                (unwind-protect
                                     (setf (car result) (%replay-form text package answers))
                                  (setf (svref finished 0) t)
                                  (%process-wake %posted-thunks)))
                              :name "replaying a listener form")))
    (do () ((svref finished 0))
      (%wait-until (lambda () (or (svref finished 0) (svref %posted-thunks 0)))
                   :on %posted-thunks)
      (dolist (entry (%take-posted)) (%run-command (car entry))))
    (join-thread thread :default nil)
    (cond ((eq (car result) :done) nil)
          ((%process-allowance-spent-p (thread-process thread))
           (format nil "it did not end within ~:D steps" allowance))
          ((eq (car result) :diverged)
           "it asked for something it did not ask for the first time")
          (t "it did not finish"))))

(defun %replay-form (text package answers)
  (let ((*package* package)
        (%host-answers (cons :replay answers)))
    (catch '%replay-diverged
      (handler-bind ((%replay-diverged
                       (lambda (condition)
                         (declare (ignore condition))
                         (throw '%replay-diverged :diverged))))
        (%listener-evaluate (make-instance '%replay-stream) text nil))
      :done)))

;;; Run Again: run the entries a reload did not run again, in order, each
;;; as a new entry, as Enter on an old entry runs it again (#220).
(define-command (run-entries-not-run :applies-to listener :label "Run Again"
                                     :when (%listener-not-run v))
    (v)
  "Run the forms a reload did not run again, in the order they first ran."
  (let ((entries (%listener-not-run v)))
    (setf (%listener-not-run v) nil)
    (%run-again-in-turn v entries)))

;;; Files between the image host and the person's own disk (#306): a world
;;; in the browser reaches the disk only through the page, which asks the
;;; person to choose a file and saves one where the person says. Download
;;; File takes the file's name, so it is not in the bar: the command line
;;; asks for the name.
(define-command (upload-file :applies-to listener :label "Upload File" :bar t) (v)
  "Choose a file on your computer and put a copy on the image host, where `open` finds it."
  (declare (ignore v))
  (%queue-message (lambda () (list :upload))))

(define-command (download-file :applies-to listener :label "Download File")
    (v (name 'string))
  "Save a file from the image host on your computer."
  (declare (ignore v))
  (let ((file (gethash name %image-files)))
    (unless file
      (error "There is no file ~S on the image host; (quokka-env:image-files) lists them." name))
    (let ((text (%image-file-text file)))
      (%queue-message (lambda () (list :download name text))))))

(defun %run-again-in-turn (listener entries)
  (when entries
    (let* ((old (car entries))
           (text (editor-text (listener-entry-editor old)))
           (input (%input-entry listener))
           (entry (%new-entry-before listener input text)))
      (when (listener-entry-package old)
        (%pin-entry listener entry (listener-entry-package old)))
      (%note-entry old "ran again below")
      (%run-entry listener entry
                  (lambda ()
                    (if (cdr entries)
                        (%run-again-in-turn listener (cdr entries))
                        (focus-record (listener-entry-editor input))))))))

;;; The debugger cuts its backtrace at the listener's evaluation, as it does
;;; at a form typed at an outer debugger, and does not show the handler that
;;; opened it, as it does not show `error`.
(pushnew '%listener-evaluate %debugger-evaluators)
(pushnew '%listener-error %signalling-functions)

;;; Each value is a presentation of itself (#205), so it can be inspected,
;;; or given to any command that wants an object of its type.
(defun %show-values (block values)
  (let ((stream (make-record-stream block)))
    (if values
        (dolist (v values)
          (present v (presentation-type-of v) :stream stream)
          (terpri stream))
        (with-ink (stream +dim+) (write-line "; No values" stream)))))

;;; ------------------------------------------------------------------------
;;; The listener's stream
;;;
;;; Both ways at once, as `*terminal-io*` is: what is written goes to the
;;; output block of the entry that is running, and what is read comes from
;;; lines typed into that entry. When a read finds nothing left, the stream
;;; shows the prompt a reader set (`%console-prompt`, the debugger's `0] `)
;;; and an editor for the line, and runs the command loop until the line is
;;; entered.

(defclass listener-stream (fundamental-character-input-stream
                           fundamental-character-output-stream)
  ((listener :initarg :listener :reader %stream-listener)
   ;; What a form's thread has written and the command loop has not yet
   ;; been handed (#149), and how many lines of it.
   (pending :initform (make-array 64 :element-type 'character :fill-pointer 0 :adjustable t)
            :accessor %pending-output)
   (pending-lines :initform 0 :accessor %pending-lines)
   (output :initform nil :accessor %listener-current-output)
   (buffer :initform "" :accessor %line-buffer)
   (at :initform 0 :accessor %line-at)
   (reading :initform nil :accessor %listener-reading-editor)
   ;; Where a thread's line is being read, until it is entered.
   (reading-out :initform nil :accessor %reading-out)
   (entered :initform nil :accessor %line-entered)
   ;; The debugger a form stopped in (`debug-session`): the innermost one
   ;; that has shown its prompt here, until the form ends; whether its
   ;; prompt is what waits for a line now; the *Debug* button under what it
   ;; said; and what to run when it next prompts, or the form ends (#331).
   (session :initform nil :accessor %listener-session)
   (prompting :initform nil :accessor %listener-prompting)
   (debug-button :initform nil :accessor %listener-debug-button)
   (when-prompted :initform nil :accessor %listener-when-prompted)
   ;; True while a line entered from another tile is carried out: the next
   ;; prompt leaves the focus where the person is working.
   (entered-elsewhere :initform nil :accessor %entered-elsewhere)
   ;; What was typed at the prompt and not entered when such a line went
   ;; in, put back at the next prompt.
   (prompt-draft :initform nil :accessor %prompt-draft)
   ;; The records showing restarts of the form being debugged, and what the
   ;; definition editor installed at its debugger, each as `(number package
   ;; . text)`, with the journal number it took then.
   (offers :initform nil :accessor %listener-offers)
   (repairs :initform nil :accessor %listener-repairs)
   ;; Lines written since the page was last told (`%note-lines`).
   (lines :initform 0 :accessor %lines-unsent)))

(defun %reading-editor (listener)
  (%listener-reading-editor (%listener-stream listener)))

;;; Output, to the running entry's block; with no entry running, to a block
;;; of its own above the entry waiting at the bottom, never under it: the
;;; transcript is a record of what ran, in the order it ran (#233).
(defun %listener-out (stream)
  (or (%listener-current-output stream)
      (setf (%listener-current-output stream)
            (make-record-stream (%output-above-input (%stream-listener stream))))))

(defun %output-above-input (listener)
  (let ((block (make-block-record :style (make-text-style :fixed nil nil)))
        (transcript (%listener-transcript listener))
        (input (%input-entry listener)))
    (if input
        (insert-record transcript block
                       (position (listener-entry-block input) (%record-children transcript)))
        (add-record transcript block))
    block))

;;; A form that prints is seen printing. Nothing was shown until a form
;;; returned, unless it called `finish-output` itself: a loop that printed
;;; a line a second showed nothing for a minute and then sixty lines. The
;;; page is told every `%lines-a-flush` lines; every line would be a
;;; message to the host for each, which a form printing ten thousand lines
;;; would pay ten thousand times (#166).
(defvar %lines-a-flush 20)

(defun %note-lines (stream newline)
  (when newline
    (setf (%lines-unsent stream) (+ (%lines-unsent stream) 1))
    (when (>= (%lines-unsent stream) %lines-a-flush)
      (setf (%lines-unsent stream) 0)
      (flush-display))))

(defmethod stream-write-char ((stream listener-stream) char)
  (stream-write-string stream (string char) 0 1)
  char)

;;; In the command loop a write goes straight into the entry's records; in
;;; a form's thread it is kept, and handed to the command loop every
;;; `%lines-a-flush` lines, or when the thread reads, shows values, flushes
;;; or ends (#149).
(defmethod stream-write-string ((stream listener-stream) string &optional (start 0) end)
  (let ((end (or end (length string))))
    (if (%process-main-p (%current-process))
        (progn (write-string string (%listener-out stream) :start start :end end)
               (%note-lines stream (position #\Newline string :start start :end end)))
        (let ((pending (%pending-output stream)))
          (do ((i start (+ i 1))) ((>= i end))
            (vector-push-extend (char string i) pending))
          (when (position #\Newline string :start start :end end)
            (setf (%pending-lines stream) (+ (%pending-lines stream) 1))
            (when (>= (%pending-lines stream) %lines-a-flush)
              (%flush-output stream)))))
    string))

;;; Hand what the thread wrote to the command loop, which writes it into the
;;; entry and shows it. Posted, not waited for: the thread goes on. The
;;; write goes to OUT, or where output was going when it was made: by the
;;; time the command loop runs it, Stop may have opened a new entry, and
;;; the last lines of a stopped form went under the new prompt (#233). OUT
;;; is a stream, not a record, so a thread may hold it; only the command
;;; loop writes through it.
(defun %flush-output (stream &optional out)
  (let ((pending (%pending-output stream)))
    (when (> (length pending) 0)
      (let ((text (coerce pending 'simple-string))
            (out (or out (%listener-current-output stream))))
        (%clear-pending stream)
        ;; Lines added to the transcript: no viewer needs drawing again.
        (post-to-command-loop
         (lambda () (write-string text (or out (%listener-out stream))))
         :redisplay nil)))))

(defun %clear-pending (stream)
  (setf (fill-pointer (%pending-output stream)) 0
        (%pending-lines stream) 0))

;;; The column: of the entry's records, moved on by what is still pending.
;;; Asked in a form's thread by `fresh-line` and `~&`, which must not make
;;; the block for output with no entry running: that is a record, made in
;;; the command loop when the output gets there (#233), and it starts at
;;; column 0.
(defmethod stream-line-column ((stream listener-stream))
  (let* ((pending (%pending-output stream))
         (newline (position #\Newline pending :from-end t)))
    (if newline
        (- (length pending) newline 1)
        (let* ((out (if (%process-main-p (%current-process))
                        (%listener-out stream)
                        (%listener-current-output stream)))
               (column (if out (stream-line-column out) 0)))
          (and column (+ column (length pending)))))))

;;; A drawing written to the listener goes into the running entry
;;; (`ui-drawing.lisp`), or, with none running, into the block above the
;;; entry at the bottom, which only the command loop makes.
(defmethod stream-record-stream ((stream listener-stream))
  (or (%listener-current-output stream)
      (call-in-command-loop (lambda () (%listener-out stream)))))

;;; Show what was written so far: a form that prints and then computes for a
;;; long time is seen printing.
(defmethod stream-force-output ((stream listener-stream))
  (if (%process-main-p (%current-process))
      (progn (setf (%lines-unsent stream) 0) (flush-display))
      (%flush-output stream))
  nil)
;;; From a form's thread, waits until the command loop has shown it.
(defmethod stream-finish-output ((stream listener-stream))
  (if (%process-main-p (%current-process))
      (progn (setf (%lines-unsent stream) 0) (flush-display))
      (progn (%flush-output stream)
             (call-in-command-loop (lambda () (flush-display)))))
  nil)

(defmethod stream-read-char ((stream listener-stream))
  (when (>= (%line-at stream) (length (%line-buffer stream)))
    (%await-line stream))
  (if (>= (%line-at stream) (length (%line-buffer stream)))
      :eof
      (prog1 (char (%line-buffer stream) (%line-at stream))
        (setf (%line-at stream) (+ (%line-at stream) 1)))))

(defmethod stream-unread-char ((stream listener-stream) char)
  (declare (ignore char))
  (setf (%line-at stream) (max 0 (- (%line-at stream) 1)))
  nil)

(defmethod stream-listen ((stream listener-stream))
  (< (%line-at stream) (length (%line-buffer stream))))
(defmethod stream-read-char-no-hang ((stream listener-stream))
  (if (stream-listen stream) (stream-read-char stream) nil))

(defmethod stream-clear-input ((stream listener-stream))
  (%clear-line-buffer stream))

(defun %clear-line-buffer (stream)
  (setf (%line-buffer stream) "" (%line-at stream) 0))

;;; Wait for a line: show the prompt and an editor to type it in, and wait
;;; until Enter is pressed in it. A form's thread asks the command loop to
;;; show them, and parks until `%enter-line` wakes it (#148); in the command
;;; loop itself, the command loop runs nested until the line is entered, as
;;; in phase 4, and at the end of the host's events the buffer stays empty,
;;; which the reader sees as end of file.
(defun %await-line (stream)
  (if (%process-main-p (%current-process))
      (%show-reading-line stream t)
      ;; The line is one of the host's answers to the form (#219), kept
      ;; with it for replay.
      (let ((line (%host-answer
                   :line
                   (lambda ()
                     (%flush-output stream)
                     (setf (%line-entered stream) nil)
                     (let ((prompt %console-prompt) (session %debug-session))
                       (setq %console-prompt "")
                       (call-in-command-loop
                        (lambda () (%show-reading-line stream nil prompt session))))
                     (%wait-until (lambda () (%line-entered stream)) :on stream)
                     (%line-buffer stream)))))
        (setf (%line-buffer stream) line
              (%line-at stream) 0))))

;;; The prompt and an editor for a line, in the command loop; with NESTED,
;;; run the command loop until it is entered.
;;;
;;; Only the debugger's first line has a prompt: a form continued on a
;;; second line, or a value a restart asks for, has none. So a line with a
;;; prompt is the one a debugger's command may be entered at.
(defun %show-reading-line (stream nested &optional (prompt %console-prompt)
                                                   (session %debug-session))
  (let* ((out (%listener-out stream))
         (line (make-block-record :layout :row))
         (editor (make-instance 'editor-record
                                :properties (list :keys '("Enter")))))
    (when nested (setq %console-prompt ""))
    (fresh-line out)
    (when (and session (not (equal prompt ""))) (%note-debugging stream out session))
    ;; The prompt and the line side by side, as at the bottom of the
    ;; transcript.
    (unless (equal prompt "")
      (let ((text (make-block-record :ink +accent+)))
        (%extend-text (let ((r (make-text-record))) (add-record text r) r) prompt 0 (length prompt))
        (add-record line text)))
    (add-record line editor)
    (add-record (stream-container out) line)
    (setf (%listener-reading-editor stream) editor)
    (when nested (setf (%line-entered stream) nil))
    ;; A line with no prompt is asked for, by a restart that wants a value
    ;; or by the program, and has to be typed here.
    (unless (and (%entered-elsewhere stream) (not (equal prompt "")))
      (focus-record editor))
    (setf (%entered-elsewhere stream) nil)
    (when (and (%prompt-draft stream) (%listener-prompting stream))
      (set-editor-text editor (%prompt-draft stream))
      (setf (%prompt-draft stream) nil))
    (flush-display)
    (if nested
        (unwind-protect (read-event-loop (lambda () (%line-entered stream)))
          (%after-reading-line stream out))
        (setf (%reading-out stream) out))))

;;; What follows the line is written after it.
(defun %after-reading-line (stream out)
  (setf (%listener-reading-editor stream) nil)
  (setf (%listener-current-output stream) (make-record-stream (stream-container out))))

;;; Enter in the line being read: the line, with its newline, is what the
;;; reader reads next, and its editor stays as a record of what was typed.
(defun %enter-line (listener editor)
  (let* ((stream (%listener-stream listener))
         (text (editor-text editor))
         (session (if (%listener-prompting stream) (%listener-session stream) nil)))
    (setf (%line-buffer stream)
          (concatenate 'string (subseq (%line-buffer stream) (%line-at stream))
                       (if session (%chosen-frame-command session text) "")
                       text (string #\Newline))
          (%line-at stream) 0
          (%listener-prompting stream) nil
          (%line-entered stream) t)
    (setf (record-property editor :readonly) t)
    (setf (record-property editor :keys) nil)
    ;; A form's thread waiting for this line goes on (#148).
    (let ((out (%reading-out stream)))
      (when out
        (setf (%reading-out stream) nil)
        (%after-reading-line stream out)))
    (%process-wake stream)))

;;; ------------------------------------------------------------------------
;;; The environment's surface
;;;
;;; Phase 4's surface is one listener (docs/display.md, decision 8); the
;;; window manager of phase 7 will make it a tree. The command loop shows
;;; whatever `*environment-surface*` makes, the first time it runs; the
;;; debugger is on, since the listener is a console that can answer it.

(defvar *listener* nil)

(defun %make-environment-surface ()
  (setq %debugger-enabled t)
  (setq *command-line* (make-instance 'command-line))
  (setq *desktop-strip* (make-instance 'desktop-strip))
  (setq *listener* (make-instance 'listener)))

(setq *environment-surface* #'%make-environment-surface)

;;; A tile split with *Split* gets a new listener in its other half.
(setq *split-viewer-class* 'listener)
