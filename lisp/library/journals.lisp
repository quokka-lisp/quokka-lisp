;;;; The world's journals (#209, phase 5 step G3; docs/design.md, *Saving and
;;;; coming back*).
;;;;
;;;; A world has no Save button. The host takes a snapshot of the whole world
;;;; from time to time, and between snapshots the world writes two journals
;;;; in the host's storage: the **definitions journal**, every definition
;;;; the person installs at the listener, and the **data journal**, every
;;;; transaction of a journalled store (`stores.lisp`). A third, the
;;;; **listener journal**, keeps what the listener showed, as text, and is
;;;; only ever shown again (`%journal-transcript` in `listener.lisp`, #210).
;;;; Opening a world loads its last snapshot and replays all three, so a
;;;; crash loses at most the form being typed. This is *system prevalence*, Prevayler's name for it, and
;;;; Smalltalk's changes file is the same idea for source.
;;;;
;;;; Each entry carries a sequence number, one counter for both journals,
;;;; kept in the world and so in every snapshot. Replay merges the two by it,
;;;; which keeps the order the entries were written in, and skips every
;;;; entry the snapshot already holds: the host trims its journals only
;;;; after a new snapshot is safely in place (a *checkpoint*), so after a
;;;; failure between the two the journals may still hold entries the
;;;; snapshot has.

;;; The number of the last entry this world wrote or replayed.
(defvar %journal-sequence 0)

;;; `%journalling-definitions` is in `definitions.lisp`, which loads before
;;; the listener binds it.

;;; The forms a person installs whose effect lasts, and so are journalled:
;;; the standard definers, the platform's, `in-package`. Any other form is
;;; not replayed: evaluating it again could do twice what a store has
;;; journalled once.
(defvar %journalled-operators
  (append (mapcar #'car %definition-kinds)
          '(in-package define-viewer define-command define-presentation-type define-ink)))

;;; True while `%replay-journals` runs.
(defvar %replaying-journals nil)

;;; Write PAYLOAD to the journal of KIND, `"definitions"` or `"data"`, as
;;; the next entry, and answer its number. A host with no journal keeps
;;; nothing.
;;;
;;; During replay nothing is written, and nil is the answer: the entry being
;;; replayed is in the journal already, and whatever it does again is its
;;; own effect, which the next replay makes again too. A write here once got
;;; the number of the entry being replayed, and each reload before a
;;; checkpoint added another (#213).
(defun %write-journal (kind payload)
  (when %replaying-journals
    (return-from %write-journal nil))
  (setq %journal-sequence (+ %journal-sequence 1))
  (%journal (%string-append kind
                            (%string-append (string #\Newline)
                                            (%string-append (%fixnum-text %journal-sequence)
                                                            (%string-append " " payload)))))
  %journal-sequence)

;;; The data journal goes to the host from now on (`stores.lisp` kept it in
;;; a list until there was a host to keep it).
(setq %journal-data (lambda (text) (%write-journal "data" text)))

;;; After the listener evaluated FORM, whose text is TEXT, in PACKAGE.
(defun %journal-definition (form text package)
  (when (and %journalling-definitions (consp form) (member (car form) %journalled-operators))
    (%write-journal "definitions"
                    (%string-append (package-name package) (%string-append (string #\Newline) text)))))

;;; ------------------------------------------------------------------------
;;; Replay

;;; The entries of the journal of KIND, as `(sequence . payload)`.
(defun %journal-entries-of (kind)
  (let ((text (%journal-entries kind))
        (entries nil))
    (do ((at 0)) ((>= at (length text)) (nreverse entries))
      (let* ((colon (position #\: text :start at))
             (count (and colon (parse-integer text :start at :end colon :junk-allowed t))))
        (unless (and count (<= (+ colon 1 count) (length text))) (return (nreverse entries)))
        (let* ((entry (subseq text (+ colon 1) (+ colon 1 count)))
               (space (position #\Space entry))
               (sequence (and space (parse-integer entry :end space :junk-allowed t))))
          (when sequence
            (push (cons sequence (subseq entry (+ space 1))) entries)))
        (setq at (+ colon 1 count))))))

;;; Replay both journals in the order their entries were written, skipping
;;; what this world already holds. Called when the environment starts. An
;;; entry that fails is reported and skipped: the rest may still apply.
(defun %replay-journals ()
  (let ((entries (sort (append (mapcar (lambda (e) (cons :definition e))
                                       (%journal-entries-of "definitions"))
                               (mapcar (lambda (e) (cons :data e))
                                       (%journal-entries-of "data"))
                               (mapcar (lambda (e) (cons :transcript e))
                                       (%journal-entries-of "listener")))
                       #'< :key #'cadr))
        (replayed 0)
        (%replaying-journals t))
    (dolist (entry entries replayed)
      (let ((sequence (cadr entry))
            (payload (cddr entry)))
        (when (> sequence %journal-sequence)
          (handler-case
              (progn
                (case (car entry)
                  (:definition (%replay-definition payload))
                  (:transcript (%replay-transcript payload))
                  (t (replay-data-journal (list payload))))
                (setq replayed (+ replayed 1)))
            (error (condition)
              (format *error-output* "~&; the journal's entry ~D was not replayed: ~A~%"
                      sequence (%condition-text condition))))
          (setq %journal-sequence sequence))))))

;;; A definition from its journal entry: the package, a line, and the text,
;;; loaded as a file is, so that the definition has its text again.
(defun %replay-definition (payload)
  (let* ((newline (position #\Newline payload))
         (package (find-package (subseq payload 0 newline))))
    (let ((*package* (or package *package*))
          (%journalling-definitions nil))
      (load (make-string-input-stream (subseq payload (+ newline 1)))))))

;;; A listener entry from the listener journal, shown again in the
;;; environment's listener: five strings, or nil where there was nothing,
;;; read with the standard syntax and no `#.`.
(defun %replay-transcript (payload)
  (let ((fields (with-standard-io-syntax
                  (let ((*read-eval* nil)) (read-from-string payload)))))
    (unless (and (%proper-list-p fields) (= (length fields) 5)
                 (every (lambda (f) (or (null f) (stringp f))) fields))
      (error "not a listener entry: ~S" payload))
    (when *listener*
      (apply #'%restore-entry *listener* fields))))
