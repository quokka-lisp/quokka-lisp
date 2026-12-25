;;;; The debugger as a viewer (#331, phase 7 step H; docs/design.md,
;;;; *Environment and UI*; docs/debugger.md, *In the environment*).
;;;;
;;;; A form that fails in the listener says so there, in the terminal
;;;; debugger's words (`debugger.lisp`), and waits at its `0]` prompt. For
;;;; most errors that is enough: read the message, take a restart. This
;;;; viewer is for the others. *Debug*, under the message, opens it: the
;;;; restarts as buttons, the calls that were going on as presentations, the
;;;; chosen one's variables under it, and the buttons that open its function
;;;; in an editor and run it again. Smalltalk arranges it so, a small notice
;;;; first and the debugger when asked for; SLIME opens its debugger for
;;;; every error, which here would move the tiles about for every typo.
;;;;
;;;; It is a window onto the debugger in the listener, not a second one. It
;;;; reads that debugger's session (`debug-session`), which the stopped
;;;; thread leaves alone while it waits for a line, and all it does goes in
;;;; at the prompt as a line (`%enter-at-debugger`). So the transcript shows
;;;; what was done, and a reload does it again.

(defclass debugger-viewer (viewer)
  ((listener :initarg :listener :reader %debugged-listener)
   ;; How many frames are listed; *More Frames* lists as many again.
   (limit :initform 20 :accessor %debugger-shown-limit)))

(defun %viewed-session (viewer)
  (%listener-session (%listener-stream (%debugged-listener viewer))))

(defmethod viewer-title ((viewer debugger-viewer))
  (let ((session (%viewed-session viewer)))
    (if session
        (format nil "Debugger · ~A" (%type-heading (type-of (debug-session-condition session))))
        "Debugger")))

;;; Names are printed as the form that failed would print them.
(defmethod viewer-package ((viewer debugger-viewer))
  (let ((session (%viewed-session viewer)))
    (if (and session (%usable-package-p (debug-session-package session)))
        (debug-session-package session)
        *package*)))

;;; The frame shown chosen: the one a click chose, or the prompt's.
(defun %chosen-frame (session)
  (or (debug-session-chosen session) (debug-session-frame session)))

;;; ------------------------------------------------------------------------
;;; Drawing

;;; Drawn again only when what it shows may have changed: another debugger,
;;; its waiting or not, which the buttons turn on, the frame chosen, how
;;; many are listed, and a definition made, which *Edit* turns on.
(defmethod display-viewer ((viewer debugger-viewer) stream)
  (let ((session (%viewed-session viewer)))
    (if (null session)
        (%history-note stream "Nothing is being debugged.")
        (updating-output (stream :unique-id :debugger
                                 :cache-value (list session
                                                    (%debugger-waits-p (%debugged-listener viewer))
                                                    (%reads-a-line-p (%debugged-listener viewer))
                                                    (%chosen-frame session)
                                                    (%debugger-shown-limit viewer)
                                                    %definition-count %commands-epoch)
                                 :cache-test (lambda (a b) (every #'eql a b)))
          (%draw-debug-session viewer session stream)))))

(defun %draw-debug-session (viewer session stream)
  (let ((condition (debug-session-condition session)))
    (with-output-as-presentation (stream condition (presentation-type-of condition))
      (with-ink (stream +error+)
        (write-string (%condition-text condition) stream)))
    (terpri stream)
    (%history-note stream
                   (format nil "~@[In ~A. ~]~A~@[ Inside ~D other debugger~:P.~]"
                           (debug-session-thread session)
                           (cond ((%debugger-waits-p (%debugged-listener viewer))
                                  "The form waits in the listener.")
                                 ((%reads-a-line-p (%debugged-listener viewer))
                                  "The form asks for a line in the listener.")
                                 (t "The form is running."))
                           (if (> (debug-session-level session) 0)
                               (debug-session-level session)
                               nil)))
    (terpri stream)
    (%history-heading stream "Ways to go on")
    (let ((n 0))
      (dolist (restart (debug-session-restarts session))
        (command-button stream
                        (list 'choose-restart
                              :label (format nil "~D: ~A" n
                                             (nth n (debug-session-reports session))))
                        restart)
        (terpri stream)
        (setq n (+ n 1))))
    (terpri stream)
    (%history-heading stream "Calls, innermost first")
    (%draw-frames viewer session stream)))

(defun %draw-frames (viewer session stream)
  (let ((frames (debug-session-frames session))
        (chosen (%chosen-frame session))
        (n 0))
    (unless frames
      (%history-note stream "None: the form itself failed, before it called a function."))
    (dolist (frame frames)
      (when (>= n (%debugger-shown-limit viewer))
        (%history-note stream (format nil "and ~D more" (- (length frames) n)))
        (command-button stream 'more-frames)
        (return))
      (%draw-frame frame n (eql n chosen) stream)
      (setq n (+ n 1)))))

;;; A frame's call; for the chosen one, its variables, each value a
;;; presentation, and what can be done with it.
(defun %draw-frame (frame n chosen stream)
  (with-text-style (stream (make-text-style :fixed nil nil))
    (with-output-as-presentation (stream frame 'frame)
      (with-ink (stream (if chosen +accent+ +ink+))
        (format stream "~:[  ~;▸ ~]~D: ~A" chosen n (%frame-text frame))))
    (terpri stream)
    (when chosen
      (let ((locals (frame-locals frame)))
        (dolist (pair locals)
          (with-ink (stream +dim+) (format stream "      ~A = " (car pair)))
          (with-output-as-presentation (stream (cdr pair) (presentation-type-of (cdr pair)))
            (let ((*print-level* 3) (*print-length* 10))
              (write-string (%printed-or-type (cdr pair)) stream)))
          (terpri stream))
        (unless locals
          (with-ink (stream +dim+) (write-line "      no variables" stream))))
      (write-string "      " stream)
      (command-button stream 'edit-frame frame)
      (write-string " " stream)
      (command-button stream 'retry-frame frame)
      (terpri stream))))

;;; A click chooses a frame; on a value, or the condition, it looks inside
;;; it, as a click in the browser does.
(defmethod viewer-input ((viewer debugger-viewer) (event pointer-press))
  (let* ((presentation (and (eql (event-button event) 0) (event-presentation event)))
         (session (%viewed-session viewer)))
    (cond ((or (null presentation) (null session)) nil)
          ((typep (presentation-object presentation) 'frame)
           (let ((n (position (presentation-object presentation)
                              (debug-session-frames session))))
             (when n (setf (debug-session-chosen session) n))
             t))
          (t (%show-in-inspector (presentation-object presentation))
             t))))

;;; ------------------------------------------------------------------------
;;; Its commands

;;; Under what the debugger said in the transcript, and typed by its name.
(define-command (open-debugger :applies-to listener :label "Debug"
                               :when (%listener-session (%listener-stream v)))
    (v)
  "Show the failed form's calls, their variables and the ways to go on in a tile."
  (%show-debugger v))

(defun %show-debugger (listener)
  (let ((open (find-if (lambda (viewer)
                         (and (typep viewer 'debugger-viewer)
                              (eq (%debugged-listener viewer) listener)))
                       (%layout-viewers *surface*))))
    (if open
        (%focus-viewer open)
        (open-viewer 'debugger-viewer :listener listener))))

;;; When LISTENER's form has ended. The tile stays open while the form goes
;;; on, so that a frame retried that fails again is seen where it was. The
;;; last tile of a desktop stays, as *Close* leaves it, and says that
;;; nothing is being debugged.
(defun %close-debugger-tiles (listener)
  (flet ((its-tile-p (viewer)
           (and (typep viewer 'debugger-viewer) (eq (%debugged-listener viewer) listener))))
    (dolist (viewer (remove-if-not #'its-tile-p (%layout-viewers *surface*)))
      (when (%closable-p viewer) (close-viewer viewer)))
    (dolist (viewer (remove-if-not #'its-tile-p (%other-desktops-viewers)))
      (%take-off-hidden-desktop viewer))))

;;; The listener whose innermost debugger satisfies TEST, a function of its
;;; session, and is waiting for a line; or nil, with the reason said.
(defun %waiting-listener (test)
  (let ((listener (find-if (lambda (listener)
                             (let ((session (%listener-session (%listener-stream listener))))
                               (and session (funcall test session))))
                           %debugging-listeners)))
    (cond ((null listener)
           (setq %unmet-reason "the debugger it belongs to is not the one that waits.")
           nil)
          ((not (%debugger-waits-p listener))
           (setq %unmet-reason "the form is running.")
           nil)
          (t listener))))

(defun %restart-listener (restart)
  (%waiting-listener (lambda (session) (member restart (debug-session-restarts session)))))

(defun %frame-listener (frame)
  (%waiting-listener (lambda (session) (member frame (debug-session-frames session)))))

(define-command (choose-restart :applies-to restart :label "Choose"
                                :when (%restart-listener restart))
    (restart)
  "Go on from the error in this way."
  (let* ((listener (%restart-listener restart))
         (session (%listener-session (%listener-stream listener))))
    (%enter-at-debugger listener
                        (princ-to-string (position restart (debug-session-restarts session))))))

(define-command (edit-frame :applies-to frame :label "Edit"
                            :when (%editable-frame-p frame))
    (frame)
  "Open the function this call is running in an editor, to change and install."
  ;; What is installed there is a repair for this call's form.
  (let ((listener (%listener-of-frame frame))
        (editor (%show-definition-editor (%function-definition (frame-name frame)))))
    (when listener
      (setf (%edited-mending editor) (cons listener (%listener-thread listener))))
    editor))

;;; The listener whose innermost debugger shows FRAME, waiting or not.
(defun %listener-of-frame (frame)
  (find-if (lambda (listener)
             (let ((session (%listener-session (%listener-stream listener))))
               (and session (member frame (debug-session-frames session)))))
           %debugging-listeners))

(defun %editable-frame-p (frame)
  (let ((definition (and frame (%function-definition (frame-name frame)))))
    (cond ((and definition (definition-text definition)) t)
          (t (setq %unmet-reason "no source is kept for this function.")
             nil))))

;;; The frame is chosen first, so that the line entered carries it.
(define-command (retry-frame :applies-to frame :label "Retry"
                             :when (%frame-listener frame))
    (frame)
  "Make this call again, with its function as it is defined now."
  (let* ((listener (%frame-listener frame))
         (session (%listener-session (%listener-stream listener))))
    (setf (debug-session-chosen session) (position frame (debug-session-frames session)))
    (%enter-at-debugger listener "restart-frame")))

(define-command (more-frames :applies-to debugger-viewer :label "More Frames"
                             :when (%more-frames-p v))
    (v)
  "List as many calls again."
  (setf (%debugger-shown-limit v) (* 2 (%debugger-shown-limit v))))

(defun %more-frames-p (viewer)
  (let ((session (%viewed-session viewer)))
    (and session (> (length (debug-session-frames session)) (%debugger-shown-limit viewer)))))

;;; The keys walk the calls as they are listed: down is towards the caller,
;;; which the terminal's debugger, counting the other way, calls `up`.
(define-command (next-frame :applies-to debugger-viewer :keys (:arrow-down)
                            :when (%frame-after v 1))
    (v)
  "Choose the call below, which made this one."
  (%choose-frame-after v 1))

(define-command (previous-frame :applies-to debugger-viewer :keys (:arrow-up)
                                :when (%frame-after v -1))
    (v)
  "Choose the call above, which this one made."
  (%choose-frame-after v -1))

(defun %frame-after (viewer step)
  (let ((session (%viewed-session viewer)))
    (and session
         (let ((n (+ (%chosen-frame session) step)))
           (and (>= n 0) (< n (length (debug-session-frames session))) n)))))

(defun %choose-frame-after (viewer step)
  (let ((n (%frame-after viewer step)))
    (setf (debug-session-chosen (%viewed-session viewer)) n)
    ;; A frame past the last one listed lists more.
    (when (>= n (%debugger-shown-limit viewer))
      (setf (%debugger-shown-limit viewer) (* 2 (%debugger-shown-limit viewer))))))
