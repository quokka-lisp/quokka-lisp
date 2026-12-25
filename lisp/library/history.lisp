;;;; history.lisp — commits, rolling back, save points and the history
;;;; viewer (phase 7 step E, #328; docs/design.md, *The world is a database
;;;; of definitions*)
;;;;
;;;; Installing a definition changes the world at once; a **commit** gives a
;;;; message and a number to the state a system's definitions are in, so
;;;; that there is something to come back to. It is Smalltalk's order, not
;;;; Git's: Git keeps changes as drafts until they are committed, and the
;;;; program that runs is the committed one, where here the world runs what
;;;; was installed and a commit only marks it. A commit is one system's, as
;;;; Monticello, Smalltalk's version control, keeps a version for each
;;;; package: it records the definition each of the system's packages had
;;;; then, which the world keeps anyway, since a definition replaced
;;;; becomes a version of the new one (`definitions.lisp`).
;;;;
;;;; Going back comes in two kinds, kept apart because they undo different
;;;; things. **Rolling back** a system to a commit puts its definitions back
;;;; as the commit has them and removes the ones made since; data is not
;;;; touched, so the Rolodex keeps its cards. **Restoring a save point**
;;;; brings back the whole world, data and all, from a snapshot the page
;;;; keeps; the world only asks, since a world cannot replace itself.
;;;;
;;;; A commit is made, and a system rolled back, by a form run in the
;;;; listener, `(quokka-ui:commit-system "hanoi" "First version")`, so both
;;;; are in the listener's journal and are made again when the world
;;;; reopens before a checkpoint has kept them (#219). Between checkpoints
;;;; the journal holds them; after one, the snapshot does, since a commit is
;;;; an object in the heap.

;;; ------------------------------------------------------------------------
;;; Commits

(defclass commit ()
  ((system :initarg :system :reader commit-system-name)
   (number :initarg :number :reader commit-number)
   (message :initarg :message :reader commit-message)
   ;; A universal time.
   (time :initarg :time :reader commit-time)
   ;; Every definition the system's packages had, in their packages'
   ;; order: the objects themselves, which stay as they were, since a
   ;; definition is replaced by a new one and never changed.
   (definitions :initarg :definitions :reader commit-definitions)))

;;; `#<COMMIT hanoi 2 "Shaded disks">`.
(defmethod print-object ((commit commit) stream)
  (print-unreadable-object (commit stream :type t)
    (format stream "~A ~D ~S" (commit-system-name commit) (commit-number commit)
            (commit-message commit))))

;;; SYSTEM's commits, the newest first.
(defun system-commits (system)
  (copy-list (%system-commits (find-system system))))

;;; The definitions of SYSTEM's packages now, in their packages' order:
;;; the person's only, since a system's packages are a person's, and every
;;; definition a person makes is in `%definitions`.
(defun %system-definitions-now (system)
  (let ((packages (system-packages system))
        (found nil))
    (maphash (lambda (key definition)
               (declare (ignore key))
               (when (member (%definition-home definition) packages)
                 (push definition found)))
             %definitions)
    (sort found #'< :key #'%definition-order)))

;;; Are A and B the same definition? The same object, or made from the
;;; same text: a form evaluated again as it was is a new object (a file
;;; loaded twice, a rollback putting a definition back) and the same
;;; definition. With no text, as for a form given to `eval`, by the forms.
(defun %same-definition-p (a b)
  (or (eq a b)
      (and (equal (definition-text a) (definition-text b))
           (or (definition-text a)
               (equal (definition-form a) (definition-form b))))))

(defun %committed-definition (key definitions)
  (cond ((null definitions) nil)
        ((equal (definition-key (car definitions)) key) (car definitions))
        (t (%committed-definition key (cdr definitions)))))

;;; What changed in SYSTEM since its last commit, as a list of
;;; `(status definition)`, in the packages' order: `:new` for a definition
;;; the commit does not have, `:changed` for one it has another version
;;; of, and `:removed`, with the committed definition, for one the world no
;;; longer has. With no commit yet, every definition is new.
(defun system-changes (system)
  (let* ((system (find-system system))
         (commit (car (%system-commits system)))
         (committed (and commit (commit-definitions commit)))
         (now (%system-definitions-now system))
         (changes nil))
    (dolist (definition now)
      (let ((old (%committed-definition (definition-key definition) committed)))
        (cond ((null old) (push (list :new definition) changes))
              ((not (%same-definition-p old definition))
               (push (list :changed definition) changes)))))
    (dolist (old committed)
      (unless (%committed-definition (definition-key old) now)
        (push (list :removed old) changes)))
    (nreverse changes)))

;;; Commit SYSTEM: its definitions as they are now, under MESSAGE, with the
;;; next number. An error if nothing changed since the last commit, as Git
;;; refuses an empty commit: a commit that marks nothing new only makes the
;;; history longer to read.
(defvar %commit-function nil)

(defun commit-system (system message)
  (let ((system (find-system system)))
    (unless (and (stringp message) (string/= (string-trim '(#\Space #\Tab #\Newline) message) ""))
      (error "A commit needs a message, which says what it keeps: ~S is none." message))
    (let ((last (car (%system-commits system))))
      (when (null (system-changes system))
        (if last
            (error "Nothing in ~A has changed since commit ~D, so there is nothing to commit."
                   (system-name system) (commit-number last))
            (error "~A has no definitions to commit." (system-name system))))
      ;; Its files first, if it has a home (`file-sync.lisp`, #330): a
      ;; commit that could not be written is not made.
      (when %commit-function (funcall %commit-function system))
      (let ((commit (make-instance 'commit
                                   :system (system-name system)
                                   :number (if last (+ (commit-number last) 1) 1)
                                   :message message
                                   :time (get-universal-time)
                                   :definitions (%system-definitions-now system))))
        (push commit (%system-commits system))
        (setq %commits-epoch (list :commits))
        commit))))

;;; ------------------------------------------------------------------------
;;; Rolling back

;;; SYSTEM's commit numbered NUMBER, or an error.
(defun %find-commit (system number)
  (or (find number (%system-commits system) :key #'commit-number)
      (error "The system ~A has no commit ~S." (system-name system) number)))

;;; What rolling SYSTEM back to COMMIT does, as three lists of definitions:
;;; those put back, the committed version of each one the world has
;;; another of, or no longer has; those removed, made since; and those
;;; kept, made since but of a kind that stays. A variable stays, since it
;;; holds data and rolling back leaves data alone; so does a kind Common
;;; Lisp cannot undefine, a constant, a type or a structure
;;; (`remove-definition`).
(defun %roll-back-plan (system commit)
  (let ((committed (commit-definitions commit))
        (restore nil) (remove nil) (keep nil))
    (dolist (old committed)
      (let ((current (gethash (definition-key old) %definitions)))
        ;; Put back too when another kind of definition has taken its name
        ;; since the commit, a command where the commit has a function.
        (unless (and current (%same-definition-p old current)
                     (or (not (%superseded-p (definition-kind old) (definition-name old)))
                         (%committed-function old committed)))
          (push old restore))))
    (dolist (definition (%system-definitions-now system))
      (unless (%committed-definition (definition-key definition) committed)
        (if (and (%removable-kind-p (definition-kind definition))
                 (not (eq (definition-kind definition) :variable)))
            (push definition remove)
            (push definition keep))))
    (values (%function-last (nreverse restore) committed) remove (nreverse keep))))

;;; The definition among COMMITTED that had taken the function of
;;; DEFINITION's name over from it by then, if any: a function made a
;;; command leaves both records, and the later one is what the name does.
(defun %committed-function (definition committed)
  (let ((latest definition))
    (when (member (definition-kind definition) %function-kinds)
      (dolist (other committed)
        (when (and (member (definition-kind other) %function-kinds)
                   (equal (definition-name other) (definition-name definition))
                   (> (definition-number other) (definition-number latest)))
          (setq latest other))))
    (if (eq latest definition) nil latest)))

;;; RESTORE in an order that leaves each name the function COMMITTED has:
;;; the records taken over by another come first, and that other is put
;;; back after them, though it may not have changed itself.
(defun %function-last (restore committed)
  (let* ((older (remove-if-not (lambda (old) (%committed-function old committed)) restore))
         (functions (mapcar (lambda (old) (%committed-function old committed)) older)))
    (if (null older)
        restore
        (append older
                (remove-if-not (lambda (old)
                                 (and (not (member old older))
                                      (or (member old restore) (member old functions))))
                               committed)))))

;;; Roll SYSTEM back to its commit numbered NUMBER: each definition the
;;; commit has is put back as it was, by loading its text again as a file
;;; is loaded, so that it is a definition with its text; then each made
;;; since is removed, the newest first, so that a method goes before the
;;; class it is on; then the definitions take the commit's order. The
;;; definitions replaced stay as versions, so nothing is lost. Answers the
;;; commit.
(defun roll-back-system (system number)
  (let* ((system (find-system system))
         (commit (%find-commit system number)))
    (multiple-value-bind (restore remove keep) (%roll-back-plan system commit)
      ;; Refused before anything changes, not half way through: a
      ;; definition whose package was deleted has nowhere to be put back.
      (let ((lost (remove-if #'%definition-package-live-p restore)))
        (when lost
          (error "~A cannot be rolled back to commit ~D: the package of ~A is gone. Make the package again, then roll back."
                 (system-name system) (commit-number commit) (%history-labels lost))))
      (dolist (definition restore) (%restore-definition definition))
      (dolist (definition remove)
        (remove-definition (definition-name definition) (definition-kind definition)))
      (%restore-order commit)
      (setq %commits-epoch (list :commits))
      (format t "~&~A is as it was at commit ~D: ~D definition~:P put back, ~D removed.~%"
              (system-name system) (commit-number commit) (length restore) (length remove))
      (when keep
        (format t "~&Kept, made since: ~A. Rolling back leaves a variable alone, since it holds data, and Common Lisp cannot undefine a constant, type or structure.~%"
                (%history-labels keep)))
      commit)))

;;; Is DEFINITION's package still in the world? A deleted package has no
;;; name.
(defun %definition-package-live-p (definition)
  (let ((package (definition-package definition)))
    (and package (package-name package) t)))

;;; Load DEFINITION's text again in its package, with the standard syntax,
;;; as the system's files are read (#267); a definition with no text is its
;;; form evaluated. A variable keeps its value: loading a `defparameter`
;;; sets it, and rolling back leaves data alone, so the value it had is put
;;; back after the definition is.
(defun %restore-definition (definition)
  (let* ((package (definition-package definition))
         (name (definition-name definition))
         (variable (and (eq (definition-kind definition) :variable)
                        (symbolp name) (boundp name)))
         (value (and variable (symbol-value name))))
    (let ((*package* package)
          (*readtable* (copy-readtable %standard-readtable))
          (*read-base* 10))
      (if (definition-text definition)
          (load (make-string-input-stream (definition-text definition)))
          (eval (definition-form definition))))
    (when variable (setf (symbol-value name) value))))

(defun %restore-order (commit)
  (let ((keys nil))
    (dolist (old (commit-definitions commit))
      (when (gethash (definition-key old) %definitions)
        (push (list (definition-kind old) (definition-name old)) keys)))
    (when keys (order-definitions (nreverse keys)))))

;;; A definition as the history writes it: `draw-disk`, `(setf fill)`, a
;;; method with its specializers; a package or a system by its name.
(defun %history-definition-label (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      ((:package :system) (format nil "~A" name))
      (:method (format nil "~(~S~)~{ ~(~S~)~} ~(~S~)" (first name) (second name) (third name)))
      (:presentation-method (format nil "~(~S~) ~(~S~)" (first name) (second name)))
      (t (if (symbolp name) (string-downcase (symbol-name name)) (format nil "~(~S~)" name))))))

;;; What the page's start page says of a world beside its name: how many
;;; definitions of its systems changed since their last commits. Sent as
;;; `(:uncommitted n)` when it changes, after an event or a listener form
;;; (`%after-event`), and worked out again only when a definition, a commit
;;; or a system has changed since it last was: `system-changes` walks every
;;; definition of a person's. What was seen is `(count commits systems n)`.
(defvar %uncommitted-seen nil)

;;; AFRESH, when the environment starts, tells the page again whatever was
;;; seen before: a world reopened, or restored from a save point, keeps
;;; what it saw in its heap, and the page's note may be another world's.
(defun %note-uncommitted (&optional afresh)
  (let ((seen (and (not afresh) %uncommitted-seen)))
    (unless (and seen (eql (first seen) %definition-count)
                 (eq (second seen) %commits-epoch) (eq (third seen) %systems-epoch))
      (let ((count 0))
        (dolist (system %systems)
          (setq count (+ count (length (system-changes system)))))
        (unless (and seen (eql (fourth seen) count))
          (%queue-message (lambda () (list :uncommitted count))))
        (setq %uncommitted-seen (list %definition-count %commits-epoch %systems-epoch count))))))

(setq %uncommitted-function '%note-uncommitted)

;;; ------------------------------------------------------------------------
;;; Save points
;;;
;;; The page keeps them, beside the world's snapshots (`worlds.js`), and
;;; tells the world which there are when it opens the world and after each
;;; change, as a `(:save-points :kept t :points ((id name time)...))`
;;; event. A world the page keeps nowhere, or a host with no page, has
;;; none.

(defclass save-point ()
  ((id :initarg :id :reader %save-point-id)
   (name :initarg :name :reader save-point-name)
   ;; A universal time.
   (time :initarg :time :reader save-point-time)))

(defmethod print-object ((point save-point) stream)
  (print-unreadable-object (point stream :type t)
    (format stream "~S" (save-point-name point))))

;;; The save points the page last said it keeps, the newest first; whether
;;; it keeps any for this world; and a fresh cons whenever it says so.
(defvar %save-points nil)
(defvar %save-points-kept nil)
(defvar %save-points-epoch (list :save-points))

(defun save-points () (copy-list %save-points))

;;; The page's list, from its event: each `(id name time)`, the time in
;;; milliseconds since 1970, as the page counts. An entry not of that
;;; shape is left out.
(defmethod %host-event ((event %save-points-event))
  (setq %save-points-kept (%event-save-points-kept event)
        %save-points
        (let ((points nil))
          (dolist (entry (%event-save-points event) (nreverse points))
            (when (and (%short-proper-list-p entry) (= (length entry) 3)
                       (stringp (first entry)) (stringp (second entry))
                       (integerp (third entry)) (>= (third entry) 0))
              (push (make-instance 'save-point
                                   :id (first entry) :name (second entry)
                                   :time (+ (%quotient (third entry) 1000) %unix-epoch))
                    points))))
        %save-points-epoch (list :save-points)))

(defun %save-points-kept-p ()
  (or %save-points-kept
      (progn (setq %unmet-reason "this world is kept nowhere, so nothing could keep a save point.")
             nil)))

(define-command (make-save-point :applies-to viewer :label "Save Point"
                                 :when (%save-points-kept-p))
    (v (name 'string))
  "Keep the whole world as it is now, data and all, under a name, to come back to."
  (declare (ignore v))
  (when (string= (string-trim '(#\Space #\Tab) name) "")
    (error "A save point needs a name."))
  (%queue-message (lambda () (list :save-point name)))
  (values))

(define-command (restore-save-point :applies-to save-point :label "Restore Save Point"
                                    :confirm (%restore-question p))
    (p)
  "Bring back the whole world as it was at this save point, data and all."
  (let ((id (%save-point-id p)))
    (%queue-message (lambda () (list :restore-save-point id))))
  (values))

(defun %restore-question (point)
  (format nil "Bring back the whole world as it was at ~S, ~A? Everything done since, definitions and data, is gone, unless a save point keeps it."
          (save-point-name point) (%history-time-text (save-point-time point))))

(define-command (forget-save-point :applies-to save-point :label "Forget Save Point"
                                   :confirm (format nil "Forget the save point ~S? It cannot be brought back."
                                                    (save-point-name p)))
    (p)
  "Delete this save point, which cannot be brought back."
  (let ((id (%save-point-id p)))
    (%queue-message (lambda () (list :forget-save-point id))))
  (values))

;;; ------------------------------------------------------------------------
;;; The history viewer

(defclass history-viewer (viewer)
  ;; The system whose commits it shows, or nil until one is chosen.
  ((system :initarg :system :initform nil :accessor %history-system))
  (:default-initargs :title "History"))

(defmethod viewer-preferred-slot ((viewer history-viewer)) :tools)

(defmethod viewer-title ((viewer history-viewer))
  (let ((system (%history-system viewer)))
    (if system (format nil "History of ~A" (system-name system)) "History")))

;;; Drawn again only when what it shows may have changed: another system
;;; chosen, a definition made, a commit or a rollback, the save points, or
;;; the listener's being free, which the buttons turn on.
(defmethod display-viewer ((viewer history-viewer) stream)
  (updating-output (stream :unique-id :history
                           :cache-value (list (%history-system viewer) %systems-epoch %commits-epoch
                                              %save-points-epoch %commands-epoch
                                              (and *listener* (not (%listener-busy *listener*)))
                                              %definition-count)
                           :cache-test #'%same-history-p)
    (let ((system (%history-system viewer)))
      (when (and system (not (member system %systems)))
        (setf system nil (%history-system viewer) nil))
      (if system
          (%draw-system-history system stream)
          (%draw-history-choice stream))
      (terpri stream)
      (%draw-save-points stream))))

;;; The same cache values: each object the same, and the count equal.
(defun %same-history-p (a b)
  (and (eq (first a) (first b)) (eq (second a) (second b)) (eq (third a) (third b))
       (eq (fourth a) (fourth b)) (eq (fifth a) (fifth b)) (eq (sixth a) (sixth b))
       (eql (seventh a) (seventh b))))

(defun %history-heading (stream text)
  (with-ink (stream +accent+) (write-line text stream)))

(defun %history-note (stream text)
  (with-ink (stream +dim+) (write-line text stream)))

(defun %draw-history-choice (stream)
  (%history-heading stream "Systems")
  (if %systems
      (progn
        (%history-note stream "Choose the system whose history to show.")
        (dolist (system %systems)
          (with-output-as-presentation (stream system 'system)
            (write-string (system-name system) stream))
          (terpri stream)))
      (%history-note stream "There are no systems yet: New System makes one, and its history starts with its first commit.")))

(defun %draw-system-history (system stream)
  (let ((commits (%system-commits system))
        (changes (system-changes system)))
    (%history-heading stream (if commits
                                 (format nil "Changed since commit ~D" (commit-number (car commits)))
                                 "Not committed yet"))
    (if changes
        (formatting-table (stream :x-spacing 16)
          (dolist (change changes)
            (formatting-row (stream)
              (formatting-cell (stream)
                (with-ink (stream (if (eq (first change) :removed) +dim+ +warning+))
                  (write-string (string-downcase (symbol-name (first change))) stream)))
              (formatting-cell (stream)
                (with-output-as-presentation (stream (second change) 'definition)
                  (write-string (%history-definition-label (second change)) stream)))
              (formatting-cell (stream)
                (with-ink (stream +dim+)
                  (write-string (string-downcase (%kind-name (definition-kind (second change))))
                                stream))))))
        (%history-note stream "Nothing has changed since the last commit."))
    (terpri stream)
    (command-button stream 'commit-changes)
    (terpri stream)
    (terpri stream)
    (%history-heading stream "Commits")
    (if commits
        (formatting-table (stream :x-spacing 16)
          (dolist (commit commits)
            (formatting-row (stream)
              (formatting-cell (stream :align-x :right)
                (write-string (princ-to-string (commit-number commit)) stream))
              (formatting-cell (stream)
                (with-output-as-presentation (stream commit 'commit)
                  (write-string (commit-message commit) stream)))
              (formatting-cell (stream)
                (with-ink (stream +dim+)
                  (write-string (%history-time-text (commit-time commit)) stream)))
              (formatting-cell (stream)
                (with-ink (stream +dim+)
                  (format stream "~D definition~:P" (length (commit-definitions commit))))))))
        (%history-note stream "None yet. Commit keeps the definitions as they are now, under a message, to roll back to."))))

;;; Save points are the whole world's, not one system's, and are drawn
;;; apart from the commits and differently, a diamond before each, since
;;; restoring one undoes far more than rolling back does.
(defun %draw-save-points (stream)
  (%history-heading stream "Save points")
  (cond ((not %save-points-kept)
         (%history-note stream "None: this world is kept nowhere, so nothing could keep a save point."))
        ((null %save-points)
         (%history-note stream "None yet. Save Point keeps the whole world, data and all, to come back to."))
        (t
         (formatting-table (stream :x-spacing 16)
           (dolist (point %save-points)
             (formatting-row (stream)
               (formatting-cell (stream)
                 (with-ink (stream +teal+)
                   (write-string "◆ " stream)
                   (with-output-as-presentation (stream point 'save-point)
                     (write-string (save-point-name point) stream))))
               (formatting-cell (stream)
                 (with-ink (stream +dim+)
                   (write-string (%history-time-text (save-point-time point)) stream))))))))
  (terpri stream)
  (command-button stream 'make-save-point))

;;; A universal time as the history writes it: "20 Dec 2026, 14:02 UTC".
;;; Greenwich time, said so, since the host does not tell the world which
;;; zone it is in (`time.lisp`).
(defun %history-time-text (time)
  (multiple-value-bind (second minute hour date month year) (decode-universal-time time 0)
    (declare (ignore second))
    (format nil "~D ~A ~D, ~2,'0D:~2,'0D UTC" date
            (nth (- month 1) '("Jan" "Feb" "Mar" "Apr" "May" "Jun"
                               "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))
            year hour minute)))

;;; A press on a system, while none is chosen, chooses it.
(defmethod viewer-input ((viewer history-viewer) (event pointer-press))
  (let* ((presentation (and (eql (event-button event) 0) (event-presentation event)))
         (object (and presentation (presentation-object presentation))))
    (when (typep object 'system)
      (setf (%history-system viewer) object)
      t)))

;;; ------------------------------------------------------------------------
;;; Its commands

;;; *Commit*, with the message asked for on the command line: one listener
;;; entry, so that the commit is journalled (#219) and shows as text a
;;; person could have typed.
(define-command (commit-changes :applies-to history-viewer :label "Commit"
                                :when (%committable-p v))
    (v (message 'string))
  "Commit the system's definitions as they are now, under a message."
  (let ((name (system-name (%history-system v))))
    (%in-command-loop
     (lambda ()
       (%run-text-in-listener *listener*
                              (format nil "(quokka-ui:commit-system ~S ~S)" name message)
                              nil "from Commit" nil))))
  (values))

(defun %committable-p (viewer)
  (let ((system (%history-system viewer)))
    (cond ((null system) (setq %unmet-reason "no system is chosen.") nil)
          ((null (system-changes system))
           (setq %unmet-reason "nothing has changed since the last commit.")
           nil)
          (t (%listener-free-p)))))

;;; *Roll Back* on a commit clicked: asks first, saying what it changes,
;;; then one listener entry, as *Commit* is.
(define-command (roll-back :applies-to commit :label "Roll Back"
                           :when (%roll-back-useful-p c)
                           :confirm (%roll-back-question c))
    (c)
  "Put the system's definitions back as this commit has them, and remove those made since; data is left alone."
  (let ((name (commit-system-name c))
        (number (commit-number c)))
    (%in-command-loop
     (lambda ()
       (%run-text-in-listener *listener*
                              (format nil "(quokka-ui:roll-back-system ~S ~D)" name number)
                              nil "from Roll Back" nil))))
  (values))

(defun %roll-back-useful-p (commit)
  (let ((system (find-system (commit-system-name commit) nil)))
    (cond ((null system) (setq %unmet-reason "its system is gone.") nil)
          ((multiple-value-bind (restore remove) (%roll-back-plan system commit)
             (or restore remove))
           (%listener-free-p))
          (t (setq %unmet-reason "the system is as this commit has it.") nil))))

(defun %roll-back-question (commit)
  (let ((system (find-system (commit-system-name commit))))
    (multiple-value-bind (restore remove keep) (%roll-back-plan system commit)
      (with-output-to-string (out)
        (format out "Roll ~A back to commit ~D, ~S?" (system-name system)
                (commit-number commit) (commit-message commit))
        (when restore
          (format out " Put back as the commit has ~:[it~;them~]: ~A."
                  (cdr restore) (%history-labels restore)))
        (when remove
          (format out " Removed, made since: ~A." (%history-labels remove)))
        (when keep
          (format out " Kept, made since: ~A." (%history-labels keep)))
        (write-string " Your data stays as it is, and every definition replaced is kept as a version."
                      out)))))

;;; Definitions' labels, separated by commas.
(defun %history-labels (definitions)
  (format nil "~{~A~^, ~}" (mapcar #'%history-definition-label definitions)))

;;; *History* on any tile: the history of the system the tile is about, the
;;; browser's chosen system, the listener's package's or the edited
;;; definition's package's; with none, a list to choose from.
(define-command (show-history :applies-to viewer :label "History") (v)
  "Show the commits of a system, what changed since the last, and the world's save points."
  (let ((system (%history-system-for v)))
    (%in-command-loop (lambda () (%show-history system))))
  (values))

(defun %history-system-for (viewer)
  (typecase viewer
    (history-viewer (%history-system viewer))
    (system-browser (let ((group (%browser-group viewer)))
                      (if (typep group 'system)
                          group
                          (let ((package (%browser-package viewer)))
                            (and package (package-system package))))))
    ;; The package the definition belongs to, which for a `defpackage`
    ;; is the package it makes, not the one its text is read in.
    (definition-editor (let* ((definition (%edited-definition viewer))
                              (package (if definition
                                           (%definition-home definition)
                                           (%edited-package viewer))))
                         (and package (package-system package))))
    (listener (package-system (listener-package viewer)))
    (t (and *listener* (package-system (listener-package *listener*))))))

;;; Show the history viewer on the surface, or a new one, with SYSTEM
;;; chosen if one is given. In the command loop.
(defun %show-history (&optional system)
  (let ((viewer (or (find-if (lambda (v) (typep v 'history-viewer)) (visible-viewers))
                    (open-viewer 'history-viewer))))
    (when system (setf (%history-system viewer) system))
    (%focus-viewer viewer)
    viewer))

;;; `(history)` at the listener, or `(history :hanoi)`.
(defun history (&optional system)
  (unless *surface*
    (error "There is no history viewer here: HISTORY needs the environment."))
  (let ((system (if system
                    (find-system system)
                    (and *listener* (package-system (listener-package *listener*))))))
    (call-in-command-loop (lambda () (%show-history system)))
    (values)))
