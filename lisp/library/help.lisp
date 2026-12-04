;;;; help.lisp — every command and every key, on the screen (phase 7 step C2, #335)
;;;;
;;;; *Help*, F1 or the button beside the command line opens a viewer that
;;;; lists every command you can type on the command line and every key
;;;; that does something. The commands, and the keys bound to them, come
;;;; from the table of commands itself (`%commands`), as Genera's Help key
;;;; listed the command table in force and Emacs's `C-h b` lists the
;;;; bindings in force, so a person's own `define-command` is listed as soon
;;;; as it is defined and nothing has to be kept in step by hand. The keys
;;;; an editor handles while you type, and the few the page handles itself,
;;;; belong to no command: those are two written tables below, and a test
;;;; holds the first to the keys the editors ask the page for.

;;; ------------------------------------------------------------------------
;;; Keys no command names

;;; The keys an editor handles while you type: what the help shows, the
;;; page's names of the keys the row is about (for the test that every key
;;; an editor asks for is here), and what they do. The keys are the
;;; listener's (`%listener-keys`, `%history-keys`, `listener.lisp`), every
;;; Lisp editor's (`%lisp-editor-keys`, `ui-editing.lisp`), the definition
;;; editor's (`%definition-editor-keys`) and the command line's.
(defvar %typing-key-help
  '(("Enter" ("Enter")
     "At the listener's prompt, run the form; in a form not finished, a new line, indented.")
    ("Shift-Enter" ("Shift+Enter")
     "A new line, not indented.")
    ("Cmd-Enter, Ctrl-Enter" ("Meta+Enter" "Control+Enter")
     "Run an earlier form again at the bottom of the listener; install a definition editor's or a package text's changes.")
    ("Tab" ("Tab")
     "Indent the line, or every line selected; with the caret past the indentation, complete the name before it.")
    ("Up, Down" ("ArrowUp" "ArrowDown")
     "On the first or the last line of the form at the bottom of the listener, the form entered before or after it.")
    ("Alt-p, Alt-n" ("Alt+p" "Alt+n")
     "The form entered before or after, wherever the caret is.")
    ("Alt-." ("Alt+.")
     "Open the definition of the name at the caret.")
    ("Cmd-click, Ctrl-click" ()
     "Open the definition of the name clicked (Cmd on a Mac, Ctrl elsewhere).")
    ("Escape, then Tab" ("Escape")
     "Leave the editor, since Tab alone indents and completes; on the command line, Escape forgets a command waiting for a click.")))

;;; The keys the page handles itself, in `renderer.js` and `index.html`.
(defvar %page-key-help
  '(("Cmd-., Ctrl-." "Stop: abandon a form that will not end.")
    ("Tab, Shift-Tab" "Move between the things you can click in a tile.")
    ("Shift-F10, the menu key" "Open the menu of the thing with the focus, or of its tile.")
    ("Escape" "Close a menu, or answer a question with its last button.")))

;;; ------------------------------------------------------------------------
;;; Names as the help writes them

;;; A key in the page's names as the manual writes it: `Shift+F8` is
;;; Shift-F8, `Meta+Enter` Cmd-Enter, `ArrowLeft` Left.
(defun %key-help-text (name)
  (let ((text name))
    (dolist (pair '(("Control+" . "Ctrl-") ("Alt+" . "Alt-") ("Shift+" . "Shift-")
                    ("Meta+" . "Cmd-") ("Arrow" . "")))
      (let ((at (search (car pair) text)))
        (when at
          (setq text (concatenate 'string (subseq text 0 at) (cdr pair)
                                  (subseq text (+ at (length (car pair)))))))))
    (if (equal text " ") "Space" text)))

;;; A command's keys as the help writes them, or nil: separated by ", ", or
;;; one to a line when ONE-PER-LINE.
(defun %command-keys-text (command &optional one-per-line)
  (let ((names (remove-if-not #'stringp (command-page-keys command))))
    (and names
         (format nil (if one-per-line "~{~A~^~%~}" "~{~A~^, ~}")
                 (mapcar #'%key-help-text names)))))

;;; What COMMAND does: its documentation, which `define-command` takes from
;;; its body's string when it has no `:documentation`, on one line.
(defun %command-help-text (command)
  (let ((text (or (command-documentation command)
                  (documentation (command-name command) 'function))))
    (if text (%single-spaced (substitute #\Space #\Newline text)) "")))

;;; What a command that takes more than its first argument asks for on the
;;; command line, as "then click a card", or nil.
(defun %command-asks-text (command)
  (let ((more (cdr (command-arguments command))))
    (and more
         (format nil "Then click ~{~A~^, then ~}."
                 (mapcar (lambda (argument) (%thing-text (cadr argument))) more)))))

;;; ------------------------------------------------------------------------
;;; The commands, grouped by what they apply to

;;; The groups of the commands, each `(heading command...)`: those on every
;;; tile first, then those on one kind of viewer, by its name, then those
;;; on something you click, by its name. Within a group, by title.
(defun %command-groups ()
  (let ((groups nil))
    (dolist (command %commands)
      (let* ((heading (%command-group-heading command))
             (group (assoc heading groups :test #'string=)))
        (if group
            (push command (cdr group))
            (push (list heading command) groups))))
    (mapcar (lambda (group)
              (cons (car group)
                    (sort (copy-list (cdr group)) #'string<
                          :key (lambda (command) (%command-title (command-name command))))))
            (sort groups #'%command-group-before-p :key #'car))))

(defun %command-group-heading (command)
  (let ((type (command-applies-to command)))
    (cond ((eq type 'viewer) "On every tile")
          ((%viewer-command-p command) (format nil "In ~A" (%thing-text type)))
          ((or (eq type t) (null type)) "On anything you click")
          (t (format nil "On ~A you click" (%thing-text type))))))

;;; Every tile's group first, then the viewers', then the rest.
(defun %command-group-before-p (a b)
  (flet ((rank (heading)
           (cond ((string= heading "On every tile") 0)
                 ((eql (search "In " heading) 0) 1)
                 (t 2))))
    (let ((ra (rank a)) (rb (rank b)))
      (if (= ra rb) (string< a b) (< ra rb)))))

;;; ------------------------------------------------------------------------
;;; The viewer

(defclass help-viewer (viewer) ()
  (:default-initargs :title "Help"))

;;; On a desktop with a `:tools` slot, help opens there, as the inspector
;;; does (#326).
(defmethod viewer-preferred-slot ((viewer help-viewer)) :tools)

;;; Everything is drawn again only when a command is defined: the tables
;;; are one `updating-output` cached on `%commands-epoch`, the fresh cons a
;;; definition makes, so a help viewer left open costs a few hundred steps
;;; after each event and not the whole list.
(defmethod display-viewer ((viewer help-viewer) stream)
  (updating-output (stream :unique-id :help :cache-value %commands-epoch :cache-test #'eq)
    (%draw-command-help stream)
    (%draw-key-help stream)))

;;; The width, in logical pixels with the space after it, of the first
;;; column of every table in the help: the longest of the system's command
;;; names, Edit Inspected Definition, and of its keys fit in it, so every
;;; table's second column starts at the same place.
(defvar %help-names-width 190)

(defun %help-heading (stream text)
  (with-text-style (stream (make-text-style nil :bold nil))
    (write-line text stream)))

(defun %help-note (stream text)
  (with-ink (stream +dim+)
    (write-line text stream)))

(defun %draw-command-help (stream)
  (%help-heading stream "Commands")
  (%help-note stream (concatenate 'string
                                  "Type a command's name on the command line at the bottom, "
                                  "or enough of it to tell it from the others, and press Enter. "
                                  "It runs on the tile you used last; a command on something "
                                  "you click asks you to click one."))
  ;; A table for each group, under its heading: the name, with its keys
  ;; under it a key to a line, and what it does. Each table sizes its
  ;; columns to its own cells, so the names' column is given a width the
  ;; system's names fit in, `%help-names-width`, and the groups line up. (One table with the
  ;; headings as rows lined up as well, but a heading then set the width
  ;; of the names' column, and the names wrapped.)
  (dolist (group (%command-groups))
    (terpri stream)
    (with-ink (stream +accent+) (write-line (car group) stream))
    (formatting-table (stream :x-spacing 24)
      (dolist (command (cdr group))
        (formatting-row (stream)
          (formatting-cell (stream :min-width %help-names-width)
            (write-string (%command-title (command-name command)) stream)
            (let ((keys (%command-keys-text command t)))
              (when keys
                (terpri stream)
                (with-ink (stream +dim+) (write-string keys stream)))))
          (formatting-cell (stream)
            (write-string (%command-help-text command) stream)
            (let ((asks (%command-asks-text command)))
              (when asks
                (with-ink (stream +dim+)
                  (write-string " " stream)
                  (write-string asks stream))))))))))

(defun %draw-key-help (stream)
  (terpri stream)
  (%help-heading stream "Keys")
  (terpri stream)
  (with-ink (stream +accent+) (write-line "Keys for commands" stream))
  (formatting-table (stream :x-spacing 24)
    (dolist (group (%command-groups))
      (dolist (command (cdr group))
        (let ((keys (%command-keys-text command)))
          (when keys
            (formatting-row (stream)
              (formatting-cell (stream :min-width %help-names-width)
                (write-string keys stream))
              (formatting-cell (stream)
                (write-string (%command-title (command-name command)) stream)
                (with-ink (stream +dim+)
                  (write-string " (" stream)
                  (write-string (string-downcase (car group)) stream)
                  (write-string ")" stream)))))))))
  (terpri stream)
  (with-ink (stream +accent+) (write-line "While typing" stream))
  (formatting-table (stream :x-spacing 24)
    (dolist (row %typing-key-help)
      (formatting-row (stream)
        (formatting-cell (stream :min-width %help-names-width)
          (write-string (first row) stream))
        (formatting-cell (stream) (write-string (third row) stream)))))
  (terpri stream)
  (with-ink (stream +accent+) (write-line "Anywhere" stream))
  (formatting-table (stream :x-spacing 24)
    (dolist (row %page-key-help)
      (formatting-row (stream)
        (formatting-cell (stream :min-width %help-names-width)
          (write-string (first row) stream))
        (formatting-cell (stream) (write-string (second row) stream))))))

;;; ------------------------------------------------------------------------
;;; Opening it

;;; Show the help: the one on the surface, given the focus, or a new one.
(defun %show-help ()
  (let ((open (find-if (lambda (viewer) (typep viewer 'help-viewer)) (visible-viewers))))
    (if open
        (%focus-viewer open)
        (open-viewer 'help-viewer))))

(define-command (help :applies-to viewer :label "Help" :keys (:f1)) (v)
  "List every command and every key."
  (declare (ignore v))
  (%in-command-loop #'%show-help)
  (values))
