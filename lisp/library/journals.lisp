;;;; The world's journals (#209, phase 5 step G3; #219, phase 6 step B2;
;;;; docs/design.md, *Saving and coming back*).
;;;;
;;;; A world has no Save button. The host takes a snapshot of the whole world
;;;; from time to time, and between snapshots the world writes journals in
;;;; the host's storage: the **listener journal**, every form a listener
;;;; finishes, with what the host answered it and what the listener showed
;;;; (`%journal-transcript` in `listener.lisp`), and the **data journal**,
;;;; every transaction of a journalled store (`stores.lisp`) that a command
;;;; made, outside any listener form. Opening a world loads its last snapshot
;;;; and replays both: each listener form is evaluated again, given the same
;;;; answers, and each transaction is made again. What a form that was
;;;; running, or a command that was handling an event, had done since the
;;;; last snapshot is lost; so is what a thread a form started did, which
;;;; nothing journals (`docs/design.md` says why).
;;;;
;;;; This is *system prevalence*, Prevayler's name for it, and Smalltalk's
;;;; changes file is the same idea for source. A third journal, the
;;;; **definitions journal**, held the definitions a person installed until
;;;; every listener form was journalled (#219); one still found in a world's
;;;; storage is replayed.
;;;;
;;;; Each entry carries a sequence number, one counter for every journal,
;;;; kept in the world and so in every snapshot. Replay merges the journals
;;;; by it, which keeps the order the entries were made in, and skips every
;;;; entry the snapshot already holds: the host trims its journals only
;;;; after a new snapshot is safely in place (a *checkpoint*), so after a
;;;; failure between the two the journals may still hold entries the
;;;; snapshot has.

;;; The number of the last entry this world wrote, reserved or replayed,
;;; until #228: a world rebuilt from one that has it goes on counting.
(defvar %journal-sequence 0)

;;; The number of the last entry this world wrote, reserved or replayed, in
;;; a vector of one so that it is taken with `%compare-and-swap-svref`, as a
;;; record's identity is (`%next-record-id`). The listener's form, the
;;; command loop and a thread in a transaction all take numbers, and a read
;;; and a write of a variable could be interleaved: two entries got one
;;; number, and replay skipped the second (#228).
(defvar %journal-counter (vector %journal-sequence))

;;; Take the next journal number.
(defun %next-journal-number ()
  (let* ((old (aref %journal-counter 0))
         (new (+ old 1)))
    (if (eq old (%compare-and-swap-svref %journal-counter 0 old new))
        new
        (%next-journal-number))))

;;; Raise the last journal number to NUMBER, if it is lower: replay's, as it
;;; goes past each entry. A form's thread that a snapshot kept running
;;; (#224) may take a number meanwhile.
(defun %advance-journal-number (number)
  (let ((old (aref %journal-counter 0)))
    (when (and (< old number)
               (not (eq old (%compare-and-swap-svref %journal-counter 0 old number))))
      (%advance-journal-number number))))

;;; True while `%replay-journals` runs.
(defvar %replaying-journals nil)

;;; The entry being replayed, as `(sequence kind . payload)`, while it runs:
;;; one still here when the environment starts again was given up by Stop
;;; (#223).
(defvar %entry-being-replayed nil)

;;; The next entry's number, taken now for an entry written later: a
;;; listener form's, as it starts (`%run-entry`). Nil during replay, which
;;; writes nothing.
(defun %reserve-journal-number ()
  (if %replaying-journals
      nil
      (%next-journal-number)))

;;; Write PAYLOAD to the journal of KIND as the next entry, or as entry
;;; SEQUENCE when one was reserved, and answer its number. A host with no
;;; journal keeps nothing.
;;;
;;; During replay nothing is written, and nil is the answer: the entry being
;;; replayed is in the journal already, and whatever it does again is its
;;; own effect, which the next replay makes again too. A write here once got
;;; the number of the entry being replayed, and each reload before a
;;; checkpoint added another (#213).
(defun %write-journal (kind payload &optional sequence)
  ;; Replay runs each listener form in a thread of its own, which sees the
  ;; form's answers being given back, and not the main process's binding.
  (when (or %replaying-journals (%replaying-answers-p))
    (return-from %write-journal nil))
  (let ((number (or sequence (%next-journal-number))))
    (%journal (%string-append kind
                              (%string-append (string #\Newline)
                                              (%string-append (%fixnum-text number)
                                                              (%string-append " " payload)))))
    number))

;;; The data journal goes to the host from now on (`stores.lisp` kept it in
;;; a list until there was a host to keep it). A transaction made while a
;;; listener form runs is the form's, and replaying the form makes it again:
;;; written here as well, it was made twice after a reload (#213).
(setq %journal-data
      (lambda (text)
        (unless %host-answers
          (%write-journal "data" text))))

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

;;; Replay the journals in the order their entries were made, skipping what
;;; this world already holds. Called when the environment starts. An entry
;;; that fails is reported and skipped: the rest may still apply.
;;;
;;; The world counts an entry as replayed before it runs it, so that Stop,
;;; which starts the environment again, gives up the entry and goes on with
;;; the next: a form that does not end on replay once made the world
;;; impossible to open, since each start replayed it again (#223).
(defun %replay-journals ()
  (let ((given-up %entry-being-replayed))
    (when given-up
      (setq %entry-being-replayed nil)
      (format *error-output* "~&; the journal's entry ~D was given up: Stop was pressed while it was replayed.~%"
              (car given-up))
      (when (eq (cadr given-up) :transcript)
        (handler-case (%replay-transcript (cddr given-up) "Stop was pressed while it was replayed")
          (error () nil)))))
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
        (when (> sequence (aref %journal-counter 0))
          (%advance-journal-number sequence)
          (setq %entry-being-replayed (list* sequence (car entry) payload))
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
          (setq %entry-being-replayed nil))))))

(setq %loop-start-function '%replay-journals)

;;; A definition from the definitions journal a world kept before #219: the
;;; package, a line, and the text, loaded as a file is, so that the
;;; definition has its text again. With the standard readtable and base
;;; (#267), not whichever are in force when the journal is replayed: a
;;; copy, since what is loaded could change the readtable it is read with.
;;; A package the world no longer has is an error for that entry: read in
;;; whichever package was current, the definition went silently to another
;;; symbol (#228).
(defun %replay-definition (payload)
  (let* ((newline (position #\Newline payload))
         (name (subseq payload 0 newline))
         (package (find-package name)))
    (unless package
      (error "the definition is in package ~A, which this world does not have" name))
    (let ((*package* package)
          (*readtable* (copy-readtable nil))
          (*read-base* 10))
      (load (make-string-input-stream (subseq payload (+ newline 1)))))))

;;; A listener entry from the listener journal: nine fields (eight before
;;; #324), read with the standard syntax and no `#.`
;;; (`%journal-transcript`). Its form is
;;; evaluated again if it finished the first time, and the environment's
;;; listener shows it again; one that was not run again (Stop ended it,
;;; replay asked the host for an answer the journal does not hold, or it ran
;;; out of its step allowance, #223) is shown marked, with NOT-RUN saying
;;; why if the caller knows. An entry of five fields, from before #219, is
;;; only shown.
(defun %replay-transcript (payload &optional not-run)
  (let ((fields (with-standard-io-syntax
                  (let ((*read-eval* nil)) (read-from-string payload)))))
    (unless (and (%proper-list-p fields) (member (length fields) '(5 8 9))
                 (every (lambda (f) (or (null f) (stringp f))) (subseq fields 0 5)))
      (error "not a listener entry: ~S" payload))
    (destructuring-bind (before after text output values
                         &optional ended answers (main t) pinned)
        fields
      (let ((why (cond (not-run)
                       ((= (length fields) 5) nil)
                       ((not (eq ended :done)) "Stop ended it")
                       (t (%replay-listener-form text before answers)))))
        (when (and main *listener*)
          (%restore-entry *listener* before after text output values why pinned))))))
