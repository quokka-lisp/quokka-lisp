;;;; debugger.lisp — the terminal debugger (phase 3, step F, #131; the
;;;; design is `docs/debugger.md`)
;;;;
;;;; An error nobody handles reaches `invoke-debugger`. With the debugger
;;;; enabled, it stops there and talks to the person at the console: it says
;;;; what went wrong, lists the restarts, and reads commands until one of them
;;;; leaves, by a restart, by retrying a frame or by returning from one. The
;;;; failed computation stays on the stack underneath the whole time, which is
;;;; what makes it possible to redefine a function and run its frame again.
;;;;
;;;; It looks and answers like SBCL's debugger, so that what a Lisp
;;;; programmer already knows works here: the same banner, the same `0] `
;;;; prompt, the same command names. Commands are symbols, read from the
;;;; console stream; a number invokes a restart; anything else is evaluated
;;;; where the error happened, and an error in that opens a debugger one
;;;; level deeper.

;;; SBCL's names for the switch, `%debugger-enabled` (`conditions.lisp`),
;;; from `sb-ext`.
(defun enable-debugger () (setq %debugger-enabled t) (values))
(defun disable-debugger () (setq %debugger-enabled nil) (values))

;;; The same switch, for a host, which calls a function of one argument:
;;; the terminal host turns the debugger on when its input is a terminal,
;;; and off when it is not, every time it starts a world, since a world
;;; saved from a terminal may next run a script.
(defun %host-debugger (on) (setq %debugger-enabled (if on t nil)))

;;; How many debuggers are open, one inside another; the prompt shows it,
;;; from 0, as SBCL's does.
(defvar %debug-level 0)

;;; What one debugger is looking at: the condition, the restarts that were
;;; available when it was entered and what each says it does, the frames it
;;; shows (a list, innermost first) and which of them is current, how many
;;; debuggers are around it, the package it prints in, and the name of the
;;; thread that stopped, nil for the main one.
;;;
;;; An object, and not a variable for each, so that something other than the
;;; stopped thread can look at it: the debugger's tile in the environment
;;; does, from the command loop (`debugger-viewer.lisp`, #331). CHOSEN is
;;; the frame chosen there, nil for none, which becomes the current one with
;;; the next line entered (`%chosen-frame-command`). OFFERS are the records
;;; that show its restarts, for the listener to empty when they are over.
(defstruct (debug-session (:constructor %make-debug-session)
                          (:copier nil))
  condition restarts reports frames (frame 0) (chosen nil) level package thread
  (offers nil))

;;; The innermost debugger's, in the thread it stopped.
(defvar %debug-session nil)

;;; Proclaimed here, since `%debugger` binds it; `ui-drawing.lisp` gives it
;;; its value.
(defvar *drawing*)

;;; The functions that signal and enter the debugger, whose frames are not
;;; the program's: the debugger shows the stack from the frame that called
;;; the innermost of them.
(defvar %signalling-functions
  '(%debugger %debugger-session invoke-debugger error cerror signal %signal break
    %signal-machine-error %signal-missing-name %signal-undefined-function
    %signal-unbound-variable %signalled))

;;; The host loop's own frames, at the bottom of every stack a person's
;;; form makes, and those `eval` makes for a form typed at the debugger.
(defvar %host-loop-functions
  '(%host-step %host-step-reading %eval-read-form eval compiled-form %thread-run))

;;; Where a form typed at a debugger is evaluated: a debugger opened by an
;;; error in it shows the frames above this, the typed form's own, and not
;;; the stack of the debugger before it, which that one still shows.
(defvar %debugger-evaluators '(%debugger-evaluate %run-debugger-command))

;;; How many frames a debugger gathers, counted from the innermost. Making
;;; a frame object for every frame of a runaway recursion cost more than the
;;; step budget from about twelve thousand frames, and the error was never
;;; shown at all (#177); it is the innermost frames a person reads.
(defvar %debugger-frame-limit 500)

;;; The frames a debugger shows: those below the innermost signalling
;;; function, above the host loop, and above a debugger's evaluation.
(defun %debugger-frames ()
  (let ((all (frames %debugger-frame-limit)))
    (let ((signalled (member-if (lambda (frame)
                                  (member (frame-name frame) %signalling-functions))
                                all)))
      (when signalled
        (setq all (member-if-not (lambda (frame)
                                   (member (frame-name frame) %signalling-functions))
                                 signalled))))
    (let ((typed (position-if (lambda (frame) (member (frame-name frame) %debugger-evaluators))
                              all)))
      (when typed (setq all (subseq all 0 typed))))
    (let ((shown (reverse all)))
      (do () ((not (and shown (member (frame-name (car shown)) %host-loop-functions))))
        (pop shown))
      (nreverse shown))))

(defun %debug-out () *debug-io*)

;;; Write a frame as SBCL does, `3: (FOO 1 2)`, its arguments printed
;;; shallowly.
;;;
;;; A frame holds whatever the program passed, and printing that can fail:
;;; an argument whose `print-object` method signals. An error here would
;;; open a debugger from inside the debugger, for each frame; the frame is
;;; named instead, as a condition whose report fails is (#181).
(defun %print-frame (index frame)
  (format (%debug-out) "~&~D: ~A~%" index (%frame-text frame)))

(defun %frame-text (frame)
  (let ((*print-level* 4) (*print-length* 10))
    (or (handler-case (prin1-to-string (frame-call frame))
          (error () nil))
        (handler-case (format nil "(~S #<error printing its arguments>)" (frame-name frame))
          (error () "#<error printing this frame>")))))

;;; What RESTART says it does. A report is a person's code, and one that
;;; signals must not stop the debugger from being entered.
(defun %restart-text (restart)
  (handler-case (princ-to-string restart)
    (error () "#<error printing this restart>")))

;;; The restarts, one a line, each line a presentation of its restart where
;;; the stream keeps presentations: the listener does, and a click there
;;; takes the restart (#331). A terminal is written to plainly. Answers the
;;; presentations.
(defun %print-restarts (restarts reports)
  (format (%debug-out) "~&restarts (invokable by number or by name):~%")
  (let ((width (reduce #'max
                       (mapcar (lambda (r) (length (princ-to-string (or (restart-name r) ""))))
                               restarts)
                       :initial-value 0))
        (n 0)
        (offers nil))
    (dolist (restart restarts offers)
      (let* ((name (if (restart-name restart) (princ-to-string (restart-name restart)) nil))
             (line (format nil "~D: ~A ~A" n
                           (if name
                               (concatenate 'string "[" name
                                            (make-string (- width (length name))
                                                         :initial-element #\Space)
                                            "]")
                               (make-string (+ width 2) :initial-element #\Space))
                           (pop reports))))
        (write-string "  " (%debug-out))
        (let ((offer (%call-with-presentation (%debug-out) restart 'restart
                                              (lambda (stream) (write-string line stream)))))
          (when offer (push offer offers)))
        (terpri (%debug-out)))
      (setq n (+ n 1)))))

;;; What a person sees on entering: the condition, the restarts, and the
;;; frame the debugger starts at.
(defun %debugger-banner (session)
  (let ((condition (debug-session-condition session)))
    (format (%debug-out) "~&~%debugger invoked on ~A ~S~@[ in thread ~S~]: ~A~%~%"
            (if (find (char (symbol-name (type-of condition)) 0) "AEIOU") "an" "a")
            (type-of condition)
            ;; Which thread stopped, when it is not the main one (#34).
            (debug-session-thread session)
            (%condition-text condition))
    (format (%debug-out) "Type HELP for debugger help.~%~%")
    (setf (debug-session-offers session)
          (%print-restarts (debug-session-restarts session) (debug-session-reports session)))
    (when (debug-session-frames session)
      (format (%debug-out) "~%")
      (%print-frame (debug-session-frame session) (%current-frame)))))

(defun %new-debug-session (condition level)
  (let ((restarts (compute-restarts condition))
        (process (%current-process)))
    (%make-debug-session :condition condition :level level :package *package*
                         :restarts restarts :reports (mapcar #'%restart-text restarts)
                         :frames (%debugger-frames)
                         :thread (if (%process-main-p process)
                                     nil
                                     (thread-name (%process-thread process))))))

;;; Enter the debugger for CONDITION: the loop that reads commands. It
;;; returns only by a non-local exit: a restart, a retried frame, a frame
;;; returned from. At the end of the console's input it does what an
;;; unhandled error did without a debugger.
(defun %debugger (condition)
  (%repair-syntax)
  (let* ((level %debug-level)
         ;; The debugger's own printing starts afresh: it is not part of
         ;; whatever printout the error interrupted.
         (%print-nesting nil)
         ;; Nor is it part of a picture the program was drawing (#331): the
         ;; restarts, being presentations, would go into it.
         (*drawing* nil)
         (%debug-level (+ level 1))
         (*print-readably* nil))
    ;; A debugger reads from `*debug-io*`; one a program has bound to a
    ;; stream that cannot be read would fail on every read, each failure
    ;; opening another debugger.
    (unless (input-stream-p *debug-io*)
      (return-from %debugger (%without-a-debugger condition)))
    ;; In a background thread, the console is held for the whole session,
    ;; and waited for first (#34): the banner is shown only when the person
    ;; can answer it. Only the console: a debugger that talks through
    ;; another stream, a listener form's (#148), has nothing to wait for.
    (if (and %threads-made (%console-io-p *debug-io*))
        (progn
          (%say-waiting-for-console condition)
          (%await-console)
          (let ((%holding-console t))
            (unwind-protect (%debugger-session condition level)
              (let ((%holding-console nil))
                (%release-console)))))
        (%debugger-session condition level))))

;;; Does STREAM read the console?
(defun %console-io-p (stream)
  (or (eq stream %console-io) (eq stream %console-input) (%console-stream-p stream)))

;;; The session itself: the banner, then commands until one leaves.
(defun %debugger-session (condition level)
  (let* ((%restart-clusters (%clusters-with-suggestions condition))
         (%debug-session (%new-debug-session condition level)))
    ;; What was typed before the error is not an answer to it.
    (clear-input *debug-io*)
    (%debugger-banner %debug-session)
    ;; The end of the input is acted on outside the level's `abort`
    ;; restart: inside it, that restart would be the innermost, and
    ;; aborting would come straight back here to read the end again.
    (do () (nil)
      (unless (restart-case (%debugger-command level)
                (abort ()
                  :report (lambda (stream) (format stream "Return to debug level ~D." level))
                  t))
        (return-from %debugger-session (%without-a-debugger condition))))))

;;; What a read at the end of the console's input returns.
(defvar %debugger-end (list :end))

;;; Read one command at LEVEL and do it; nil at the end of the input. A
;;; command's arguments are the rest of its line, as in SBCL: `frame 3`,
;;; `return (+ 1 2)`. Reading the command preserves the whitespace after it,
;;; or a newline ending it would be gone and the rest of the line with it.
(defun %debugger-command (level)
  (let ((in *debug-io*))
    (setq %console-prompt (format nil "~D] " level))
    (multiple-value-bind (form text) (%read-with-text in)
      (setq %console-prompt "")
      ;; The rest of a line that held a form or a number is nothing but its
      ;; newline, which would otherwise wait to be read by whatever reads
      ;; the console next, after the debugger has gone (a command reads the
      ;; rest of its line itself).
      (unless (and (symbolp form) form (%debugger-command-p form))
        (%skip-blank-line in))
      (cond ((eq form %debugger-end) nil)
            ((and (symbolp form) form (%debugger-command-p form))
             (%run-debugger-command form (%rest-of-line in))
             t)
            ((integerp form)
             (%invoke-numbered-restart form)
             t)
            ((and (symbolp form) form (%named-restart form))
             (invoke-restart-interactively (%named-restart form))
             t)
            (t (%debugger-evaluate form text) t)))))

;;; A stream that reads another and remembers what it read: an echo stream,
;;; as CLHS calls it, which Quokka lacks, for this one use.
(defclass %remembering-stream (fundamental-character-input-stream)
  ((in :initarg :in :reader %remembered-input)
   (text :initform (make-array 64 :element-type 'character :fill-pointer 0 :adjustable t)
         :reader %remembered-text)))

(defmethod stream-read-char ((stream %remembering-stream))
  (let ((char (read-char (%remembered-input stream) nil nil)))
    (cond (char (vector-push-extend char (%remembered-text stream)) char)
          (t :eof))))

(defmethod stream-unread-char ((stream %remembering-stream) char)
  (unread-char char (%remembered-input stream))
  (let ((text (%remembered-text stream)))
    (setf (fill-pointer text) (- (fill-pointer text) 1)))
  nil)

;;; The next form at IN, and the text it was read from, or `%debugger-end`.
;;; A definition is kept with its text (`definitions.lisp`), and one typed
;;; here is as likely as any to be the one worth keeping: it is the repair
;;; (#331). Until then it was kept as a form, and lost its comments.
(defun %read-with-text (in)
  (let* ((remembering (make-instance '%remembering-stream :in in))
         (form (read-preserving-whitespace remembering nil %debugger-end)))
    (values form (coerce (%remembered-text remembering) 'simple-string))))

;;; Consume the rest of the console's current line if there is nothing on
;;; it but blanks, without asking for another line.
(defun %skip-blank-line (in)
  (let ((stream (%input-stream in)))
    (when (eq stream %console-input)
      (let ((string (%string-input-stream-string stream))
            (end (%string-input-stream-end stream)))
        (do ((at (%string-input-stream-position stream) (+ at 1)))
            ((or (>= at end) (not (member (char string at) '(#\Space #\Tab #\Return #\Newline))))
             (when (>= at end)
               (setf (%string-input-stream-position stream) end))))))))

;;; The forms on the rest of the current line.
(defun %rest-of-line (in)
  (let ((line (read-line in nil "")))
    (with-input-from-string (s line)
      (let ((forms nil))
        (do ((form (read s nil %debugger-end) (read s nil %debugger-end)))
            ((eq form %debugger-end) (nreverse forms))
          (push form forms))))))

(defun %debugger-evaluate (form text)
  (let ((values (multiple-value-list
                 (let ((%definition-place (list text 0 (length text) (length text))))
                   (eval form)))))
    (dolist (v values)
      (format (%debug-out) "~&~S~%" v))
    (unless values (format (%debug-out) "~&; No values~%"))))

(defun %invoke-numbered-restart (n)
  (let ((restart (and (>= n 0) (nth n (debug-session-restarts %debug-session)))))
    (if restart
        (invoke-restart-interactively restart)
        (format (%debug-out) "~&There is no restart ~D.~%" n))))

;;; The innermost restart available on entry whose name is NAME's, whatever
;;; the package: `continue`, `store-value`, `use-value`.
(defun %named-restart (name)
  (find-if (lambda (r) (and (restart-name r)
                            (string= (symbol-name (restart-name r)) (symbol-name name))))
           (debug-session-restarts %debug-session)))

;;; ------------------------------------------------------------------------
;;; The commands

;;; Each command: its names, what it does, a line of help, and how many
;;; arguments it takes, at least and at most; in the order they were
;;; defined, which `help` lists them in.
(defvar %debugger-commands nil)

;;; Defining a command again replaces it in its place: a warm rebuild loads
;;; this file into a world that has them all, and a list that grew each time
;;; would make every rebuilt world differ from the last.
(defmacro %define-debugger-command (names lambda-list help &body body)
  (let ((required (or (position '&optional lambda-list) (length lambda-list))))
    `(%add-debugger-command
      (list ',names (lambda ,lambda-list ,@body) ,help ,required ,(length (remove '&optional lambda-list))))))

(defun %add-debugger-command (command)
  (let ((old (find (car (first command)) %debugger-commands
                   :key (lambda (c) (car (first c))) :test #'string=)))
    (if old
        (setq %debugger-commands (substitute command old %debugger-commands))
        (setq %debugger-commands (append %debugger-commands (list command))))))

(defun %find-debugger-command (symbol)
  (find-if (lambda (command)
             (member (symbol-name symbol) (first command) :test #'string=))
           %debugger-commands))

(defun %debugger-command-p (symbol)
  (and (%find-debugger-command symbol) t))

;;; Run a command, its arguments counted first: the count is checked here
;;; and not by catching the `program-error` a wrong count signals, which
;;; would also catch one from a form the command evaluates.
(defun %run-debugger-command (symbol arguments)
  (let* ((command (%find-debugger-command symbol))
         (n (length arguments)))
    (if (and (>= n (fourth command)) (<= n (fifth command)))
        (apply (second command) arguments)
        (format (%debug-out) "~&~A takes ~D to ~D arguments.~%"
                (string-downcase (car (first command))) (fourth command) (fifth command)))))

(defun %current-frame ()
  (nth (debug-session-frame %debug-session) (debug-session-frames %debug-session)))

;;; Make frame N current and show it.
(defun %select-frame (n)
  (cond ((null (debug-session-frames %debug-session))
         (format (%debug-out) "~&There are no frames.~%"))
        ((and (integerp n) (>= n 0) (< n (length (debug-session-frames %debug-session))))
         (setf (debug-session-frame %debug-session) n)
         (%print-frame n (%current-frame)))
        (t (format (%debug-out) "~&There is no frame ~S.~%" n))))

(%define-debugger-command ("HELP" "?") ()
    "Show this list."
  (format (%debug-out) "~&A number invokes that restart, and a restart's name invokes it.~%")
  (format (%debug-out) "Anything that is not a command is evaluated, and its values printed.~%")
  (format (%debug-out) "The commands:~%")
  (dolist (command %debugger-commands)
    (let ((names (format nil "~{~A~^, ~}" (mapcar #'string-downcase (first command)))))
      (format (%debug-out) "  ~A~A~A~%" names
              (make-string (max 1 (- 26 (length names))) :initial-element #\Space)
              (third command)))))

(%define-debugger-command ("BACKTRACE" "BT") (&optional count)
    "backtrace [n]: show the frames, or the first N."
  (let ((n 0))
    (dolist (frame (debug-session-frames %debug-session))
      (when (and count (>= n count)) (return))
      (%print-frame n frame)
      (setq n (+ n 1)))))

(%define-debugger-command ("FRAME") (&optional (n (debug-session-frame %debug-session)))
    "frame n: make frame N current, and show it."
  (%select-frame n))

(%define-debugger-command ("UP" "U") ()
    "Move to the caller of the current frame."
  (if (< (+ (debug-session-frame %debug-session) 1)
         (length (debug-session-frames %debug-session)))
      (%select-frame (+ (debug-session-frame %debug-session) 1))
      (format (%debug-out) "~&This is the bottom frame.~%")))

(%define-debugger-command ("DOWN" "D") ()
    "Move to the frame the current one called."
  (if (> (debug-session-frame %debug-session) 0)
      (%select-frame (- (debug-session-frame %debug-session) 1))
      (format (%debug-out) "~&This is the top frame.~%")))

(%define-debugger-command ("TOP") ()
    "Move to the frame that signalled."
  (%select-frame 0))

(%define-debugger-command ("BOTTOM") ()
    "Move to the outermost frame."
  (%select-frame (max 0 (- (length (debug-session-frames %debug-session)) 1))))

(%define-debugger-command ("PRINT" "P") ()
    "Show the current frame."
  (%select-frame (debug-session-frame %debug-session)))

(%define-debugger-command ("LIST-LOCALS" "L") ()
    "Show the current frame's variables."
  (let ((frame (%current-frame)))
    (cond ((null frame) (format (%debug-out) "~&There are no frames.~%"))
          ((null (frame-locals frame)) (format (%debug-out) "~&No variables.~%"))
          (t (let ((*print-level* 4) (*print-length* 10))
               (dolist (pair (frame-locals frame))
                 (format (%debug-out) "~&  ~S = ~S~%" (car pair) (cdr pair))))))))

(%define-debugger-command ("SOURCE") ()
    "Show the definition of the current frame's function, as it was written."
  (let* ((frame (%current-frame))
         (definition (and frame (%function-definition (frame-name frame)))))
    (cond ((null frame) (format (%debug-out) "~&There are no frames.~%"))
          ((and definition (definition-text definition))
           (format (%debug-out) "~&~A~%" (definition-text definition)))
          (t (format (%debug-out) "~&No source is kept for ~S.~%" (frame-name frame))))))

(%define-debugger-command ("ERROR") ()
    "Show the condition again."
  (format (%debug-out) "~&~A~%" (%condition-text (debug-session-condition %debug-session))))

(%define-debugger-command ("RESTART-FRAME") ()
    "Run the current frame's call again, with its function's current definition."
  (if (%current-frame)
      (restart-frame (%current-frame))
      (format (%debug-out) "~&There are no frames.~%")))

(%define-debugger-command ("RETURN") (&optional (form nil supplied))
    "return form: return FORM's values from the current frame."
  (cond ((null (%current-frame)) (format (%debug-out) "~&There are no frames.~%"))
        ((not supplied) (format (%debug-out) "~&RETURN needs a form: return 42.~%"))
        (t (apply #'return-from-frame (%current-frame) (multiple-value-list (eval form))))))

(%define-debugger-command ("ABORT" "A") ()
    "Leave this debugger: return to the level before, or to the top level."
  (let ((abort (find 'abort (debug-session-restarts %debug-session) :key #'restart-name)))
    (if abort (invoke-restart abort) (format (%debug-out) "~&There is no abort restart.~%"))))

(%define-debugger-command ("TOPLEVEL" "TOP-LEVEL" "Q") ()
    "Return to the top level, leaving every debugger."
  (let ((abort (find 'abort (reverse (debug-session-restarts %debug-session))
                     :key #'restart-name)))
    (if abort (invoke-restart abort) (format (%debug-out) "~&There is no abort restart.~%"))))

(%define-debugger-command ("CONTINUE" "C") ()
    "Invoke the innermost continue restart."
  (let ((continue (find 'continue (debug-session-restarts %debug-session) :key #'restart-name)))
    (if continue
        (invoke-restart-interactively continue)
        (format (%debug-out) "~&There is no continue restart.~%"))))

;;; What the definition editor's *Install* enters while the listener waits
;;; here (#331): the text could not be typed as it is, since it is read in
;;; its definition's package, which may not be the debugger's, and it may
;;; hold several forms. The lines are taken before anything can fail, so
;;; that none is left to be read as commands.
(%define-debugger-command ("INSTALL") (package count)
    "install package n: evaluate the next N lines, read in PACKAGE."
  (let ((text (%next-lines count)))
    (let ((*package* (or (find-package package) (error "There is no package ~S." package))))
      (%install-lines text))))

(defun %next-lines (count)
  (let ((out (make-string-output-stream)))
    (dotimes (i count (get-output-stream-string out))
      (write-line (read-line *debug-io* nil "") out))))

(defun %install-lines (text)
  (let ((in (make-string-input-stream text)))
    (do () (nil)
      (let* ((start (%stream-position in))
             (form (read in nil %debugger-end)))
        (when (eq form %debugger-end) (return))
        (dolist (value (multiple-value-list (%eval-read-form form in start nil)))
          (format (%debug-out) "~&~S~%" value))))))

;;; ------------------------------------------------------------------------
;;; The nearest names (#331)
;;;
;;; A name with no value is most often a slip of the fingers, so the
;;; debugger offers the defined names that are nearly it, each a restart in
;;; front of the others: *Use ADD-RECORD instead*. They are worked out here,
;;; when a person is about to read them, and not where the error is
;;; signalled: a program that expects the error and handles it should not
;;; wait for a search of every name it can see.

;;; How many are offered.
(defvar %suggestion-limit 3)

;;; The restarts in force, with one more cluster when CONDITION is about a
;;; name that has near ones and there is a `use-value` to hand them to.
(defun %clusters-with-suggestions (condition)
  (let ((names (if (and (or (typep condition 'undefined-function)
                            (typep condition 'unbound-variable))
                        (find-restart 'use-value condition))
                   (%nearest-names (cell-error-name condition)
                                   (typep condition 'undefined-function))
                   nil)))
    (if names
        (cons (mapcar (lambda (name) (%suggestion name condition)) names) %restart-clusters)
        %restart-clusters)))

;;; A restart with no name, since what it does is in its report, that uses
;;; NAME's value or function in place of the missing one.
(defun %suggestion (name condition)
  (%make-restart :name nil
                 :function (lambda ()
                             (use-value (if (typep condition 'undefined-function)
                                            (symbol-function name)
                                            (symbol-value name))
                                        condition))
                 :report-function (lambda (stream) (format stream "Use ~S instead." name))))

;;; The names nearest to NAME that name a function, or with FUNCTION false
;;; a variable with a value: those `*package*` sees whose spelling is a slip
;;; or two away, and those with the very same spelling that another package
;;; exports, for a package a person forgot to use. Nearest first, then in
;;; alphabetical order, so that a replayed form is offered the same ones
;;; under the same numbers.
(defun %nearest-names (name function)
  (let ((found nil))
    (when (and name (symbolp name) (%usable-suggestion-package-p))
      (let* ((spelling (symbol-name name))
             (limit (%slips-allowed (length spelling))))
        (flet ((consider (symbol distance)
                 (when (and distance (not (eq symbol name))
                            (if function (%names-function-p symbol) (%names-variable-p symbol)))
                   (pushnew (cons distance symbol) found :key #'cdr))))
          (dolist (package (list-all-packages))
            (multiple-value-bind (symbol status) (find-symbol spelling package)
              (when (eq status :external) (consider symbol 0))))
          (when (> limit 0)
            (dolist (symbol (%accessible-symbols *package*))
              ;; Asked first, since most names have no function or value and
              ;; the distance is the dear part.
              (when (if function (%fboundp symbol) (boundp symbol))
                (consider symbol (%spelling-distance spelling (symbol-name symbol) limit))))))))
    (let ((sorted (sort found (lambda (a b)
                                (or (< (car a) (car b))
                                    (and (= (car a) (car b))
                                         (string< (symbol-name (cdr a)) (symbol-name (cdr b)))))))))
      (mapcar #'cdr (if (> (length sorted) %suggestion-limit)
                        (subseq sorted 0 %suggestion-limit)
                        sorted)))))

(defun %usable-suggestion-package-p ()
  (and (packagep *package*) (package-name *package*) t))

(defun %names-function-p (symbol)
  (and (%fboundp symbol) (not (macro-function symbol)) (not (special-operator-p symbol))))

(defun %names-variable-p (symbol)
  (and symbol (not (eq symbol t)) (not (keywordp symbol)) (boundp symbol)))

;;; How many slips a name of LENGTH characters may be from the one meant: in
;;; a short name one letter is a different word.
(defun %slips-allowed (length)
  (cond ((< length 4) 0) ((< length 7) 1) (t 2)))

;;; How many slips turn A into B, or nil for more than LIMIT: a letter
;;; dropped, added or mistyped, or two neighbours swapped. This is the
;;; optimal string alignment distance, Levenshtein's with the swap, which
;;; Levenshtein's counts as two and a typist makes as one. The table is
;;; filled a row at a time and only the last three rows are kept; a row
;;; with nothing within LIMIT ends it, since no later row is better.
(defun %spelling-distance (a b limit)
  (let ((m (length a)) (n (length b)))
    (if (> (if (< m n) (- n m) (- m n)) limit)
        nil
        (let ((before nil) (above (make-array (+ n 1))) (row (make-array (+ n 1))))
          (dotimes (j (+ n 1)) (setf (svref above j) j))
          (do ((i 1 (+ i 1)))
              ((> i m) (if (<= (svref above n) limit) (svref above n) nil))
            (let ((best i) (c (char a (- i 1))))
              (setf (svref row 0) i)
              (do ((j 1 (+ j 1)))
                  ((> j n))
                (let* ((d (char b (- j 1)))
                       (value (min (+ (svref above j) 1)
                                   (+ (svref row (- j 1)) 1)
                                   (if (eq c d)
                                       (svref above (- j 1))
                                       (+ (svref above (- j 1)) 1)))))
                  (when (and before (> j 1)
                             (eq c (char b (- j 2)))
                             (eq d (char a (- i 2))))
                    (setq value (min value (+ (svref before (- j 2)) 1))))
                  (when (< value best) (setq best value))
                  (setf (svref row j) value)))
              (when (> best limit) (return nil))
              (let ((spare (or before (make-array (+ n 1)))))
                (setq before above above row row spare))))))))
