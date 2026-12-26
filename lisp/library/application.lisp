;;;; application.lisp — an exported application's world (phase 7 step F,
;;;; #329; docs/design.md, *Exporting an application*)
;;;;
;;;; `quokka build --application` makes a world from the library without the
;;;; environment's files (`boot::ENVIRONMENT`) and with this one. Nothing in
;;;; it was taken out of a world that had it: the files that make a listener
;;;; or an inspector were never loaded. The whole language is there, the
;;;; compiler and the reader too, since a program may use them.
;;;;
;;;; This file is what such a world has in the environment's place. A
;;;; person's world never loads it.

;;; What a person could do to the window, and to desktops the application
;;; does not have, is no part of the application. *Close* is, for a tile the
;;; application opened beside its first, and shown while there is one.
(dolist (name '(zoom-tile split-tile start-application show-desktop new-desktop
                close-desktop next-desktop previous-desktop))
  (%remove-command name))
(setq %shown-while-they-apply '(close-tile))

;;; Nothing here shows a definition's text, and the application's own is
;;; left out of what its user is given.
(setq %recording-definitions nil)

;;; There is no journal here to write a transaction to. Without this it
;;; would be put in a list, for ever.
(setq %journal-data (lambda (text) text nil))

;;; An error nobody handles stops the application. In the environment it is
;;; written in the viewer, for the programmer who is sitting there; here it
;;; would be a red line in a program that goes on in a state its author never
;;; saw. The page covers it with the message, *Restart*, which starts the
;;; world the file holds afresh, and *Save a report*. A program that wants
;;; something else has a method on `viewer-error` for its own viewers.
(defvar %application-stopped nil)

(defmethod viewer-error ((viewer viewer) condition)
  (%stop-application condition (mapcar #'frame-name (%debugger-frames))))

;;; An error that ends a thread stops the application too, as one ends an
;;; SBCL started with `--non-interactive`, whichever thread it is in. The
;;; stack has gone by then, and the thread's name stands for it.
(defun %stop-application-for-thread (thread condition)
  (post-to-command-loop
   (lambda ()
     (%stop-application condition (list (format nil "the thread ~A" (thread-name thread)))))))

(setq %thread-error-function '%stop-application-for-thread)

;;; A recursion without an end fills the heap with its stack, and there may be
;;; no room left to run a handler in: the program is dropped where it stood,
;;; and the host starts the command loop again. The second start of an
;;; application, or one that finds its surface half made, is therefore the
;;; end of it. What ended the first is known to
;;; the host only, and running out of memory is by far the likeliest.
(defvar %application-started nil)

(defun %note-application-start ()
  (if (or %application-started (not %application-made))
      (progn
        ;; The heap may have filled while an error was being reported. Had the
        ;; page been told, it would not run this world any more.
        (setq %application-stopped nil)
        ;; Posted, since the surface about to be shown clears what is queued.
        (post-to-command-loop
         (lambda ()
           (%stop-application
            (make-condition 'simple-error
                            :format-control "It could not finish what it was doing, probably because it ran out of memory.")
            nil))))
      (setq %application-started t)))

(setq %loop-start-function '%note-application-start)

;;; Two functions of Common Lisp's are the environment's, and a program that
;;; calls one must find it here (CLHS 25.1.4 and 25.2 leave open what they
;;; do). There is no inspector to open, so the object is described; there is
;;; no editor, and `ed` says so, as it does at a terminal.
(defun inspect (object)
  (describe object)
  (values))

(defun ed (&optional x)
  (declare (ignore x))
  (error "There is no editor here: ED needs the environment."))

;;; The first error is the one to report: another may only follow from it.
(defun %stop-application (condition running)
  (unless %application-stopped
    (setq %application-stopped t)
    (let ((message (list :application-stopped
                         (%condition-text condition)
                         (%application-report condition running))))
      (%queue-message (lambda () message)))))

;;; The text of *Save a report*, for the application's author: the error and
;;; the functions that were running, the innermost first. Their arguments are
;;; left out, since they may be the user's own data, and the report says so.
(defun %application-report (condition running)
  (format nil "~A stopped.~%~%~S: ~A~%~%Running, the innermost first (what they were called with is left out):~%~{  ~A~%~}"
          (if %application (system-name %application) "The application")
          (type-of condition) (%condition-text condition) running))
