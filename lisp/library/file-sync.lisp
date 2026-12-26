;;;; file-sync.lisp — a system's home: its packages kept as files on the
;;;; disk (phase 7 step G, #330; docs/design.md, *The world is a database of
;;;; definitions*)
;;;;
;;;; A running world is the truth about a program, and files are where it is
;;;; written, for Git, for other tools and for other people. A system may
;;;; have a **home**, a directory; a commit writes the packages it changed
;;;; there, and `read-system-home` reads back what was changed in the files,
;;;; by a `git pull` or an editor, definition by definition.
;;;;
;;;; Both directions need to know who changed what, and two texts that
;;;; differ do not say. So the world keeps each file's text as it last wrote
;;;; or read it, the file's **base**. What differs from the base in the
;;;; world was changed in the world, and what differs from it on the disk
;;;; was changed on the disk; a definition changed in both, to different
;;;; texts, is a conflict. This is the three-way merge of `diff3` and Git,
;;;; done by definitions where those go by lines, so two people who changed
;;;; neighbouring functions never meet.
;;;;
;;;; A file is changed, and not printed again. It holds things the world
;;;; has no record of, a heading between two groups of functions or a
;;;; licence at the top, and a commit that lost them, or moved every line,
;;;; would be useless to Git.
;;;;
;;;; A home is a place on one person's disk, so it is the world's and not the
;;;; program's: `define-system` has no clause for it. The host decides where
;;;; a world may write (`quokka --allow-write DIR`), and a browser's nowhere.

;;; One file of a home: its NAME in the directory; the PACKAGE it holds, and
;;; what that is CALLED, or nil for `system.lisp` and `values.lisp`, which are
;;; made whole each time; its BASE, or nil before it was first written or
;;; read. The rest is worked out as the base is noted (`%note-base`), since
;;; read again later `base:unit` may not read, once BASE exports no UNIT:
;;; STRETCHES is the base cut into its forms (`%file-stretches`); ABSENT the
;;; keys of those the world had no definition for; and MADE what its other
;;; forms define, a `progn` or a macro of the person's, each `(key . said)`:
;;; SAID is the text the world's definition had when the two last agreed, T if
;;; it had none, and nil if the world had no such definition or had changed it.
(defstruct (%home-file (:constructor %make-home-file (name package called))
                       (:copier nil) (:predicate nil))
  name package called (base nil) (stretches nil) (absent nil) (made nil))

(define-condition home-changed (error)
  ((system :initarg :system :reader home-changed-system)
   (files :initarg :files :reader home-changed-files))
  (:report (lambda (condition stream)
             (format stream "Changed on the disk since the world last wrote or read it: ~{~A~^, ~}. Read the change first, with (read-system-home ~S)."
                     (home-changed-files condition)
                     (system-name (home-changed-system condition))))))

(define-condition home-conflict (error)
  ((system :initarg :system :reader home-conflict-system)
   ;; The labels of the definitions changed on both sides.
   (definitions :initarg :definitions :reader home-conflict-definitions))
  (:report (lambda (condition stream)
             (format stream "Changed both here and on the disk, differently: ~{~A~^, ~}. No other change was read. (read-system-home ~S :conflicts :file) takes the files' versions of these, and :conflicts :world keeps this world's."
                     (home-conflict-definitions condition)
                     (system-name (home-conflict-system condition))))))

;;; ------------------------------------------------------------------------
;;; The home

;;; The directory SYSTEM is kept in, ending in a slash, or nil.
(defun system-home (system)
  (%system-home (find-system system)))

;;; Keep SYSTEM in DIRECTORY, a string, or nowhere for nil. Nothing is
;;; written until the next commit, or `write-system-home`.
(defun set-system-home (system directory)
  (let ((system (find-system system))
        (home (and directory
                   (progn
                     (unless (and (stringp directory) (string/= directory "")
                                  (not (find #\Newline directory)))
                       (error "~S is not the name of a directory." directory))
                     (if (eql (char directory (- (length directory) 1)) #\/)
                         directory
                         (concatenate 'string directory "/"))))))
    (unless (equal home (%system-home system))
      (setf (%system-home system) home
            (%system-home-files system) nil))
    home))

(defun %home-of (system)
  (or (%system-home system)
      (error "~A has no home: (set-system-home ~S \"directory/\") gives it one."
             (system-name system) (system-name system))))

(defun %home-path (system file)
  (concatenate 'string (%home-of system) (%home-file-name file)))

;;; The text of FILE on the disk, or nil if it is not there. The host says
;;; which of the two went wrong at the start of its message.
(defun %disk-text (system file)
  (let ((path (%home-path system file)))
    (handler-case (%host-answer :source (lambda () (%read-source path)))
      (file-error (condition)
        (if (eql (search "not found:" (princ-to-string condition)) 0)
            nil
            (error condition))))))

;;; SYSTEM's files, in the order they are loaded, `system.lisp` last: those
;;; it had, and a new one for each package it has no file for yet.
(defun %home-files (system)
  (let* ((old (%system-home-files system))
         (names (list* "system.lisp" "values.lisp" (mapcar #'%home-file-name old)))
         (files nil))
    (dolist (package (%packages-in-load-order (system-packages system)))
      ;; By its name too: a package deleted and made again has its old file.
      (let ((file (or (find package old :key #'%home-file-package)
                      (find (package-name package) old :key #'%home-file-called :test #'equal)
                      (%make-home-file (%export-file-name package names) package nil))))
        (setf (%home-file-package file) package
              (%home-file-called file) (package-name package))
        (push (%home-file-name file) names)
        (push file files)))
    (dolist (name '("values.lisp" "system.lisp"))
      (push (or (find name old :key #'%home-file-name :test #'string=)
                (%make-home-file name nil nil))
            files))
    (setf (%system-home-files system) (nreverse files))))

;;; ------------------------------------------------------------------------
;;; A file's stretches

;;; A file is read with the standard syntax, but what `#.` would evaluate is
;;; left as it is written: this reading is only to find the definitions, is
;;; done more than once, and may end in a conflict with nothing installed.
(defun %home-readtable ()
  (let ((table (copy-readtable %standard-readtable)))
    (set-dispatch-macro-character #\# #\.
                                  (lambda (stream char argument)
                                    (declare (ignore char argument))
                                    (list '%read-time-value (read stream t nil t)))
                                  table)
    table))

(defun %cut-home-text (text package &optional last)
  (let ((*readtable* (%home-readtable)) (*read-base* 10))
    (%cut-package-text text package last)))

;;; The key of FORM, read from PACKAGE's file. A method on `(eql #.+limit+)`
;;; is named by the value in the world, so there, and only there, what `#.`
;;; stands for is evaluated, if it can be yet.
(defun %stretch-key (form package)
  (multiple-value-bind (kind name) (%definition-key form)
    (labels ((value (part)
               (cond ((atom part) part)
                     ((eq (car part) '%read-time-value) (eval (second part)))
                     (t (cons (value (car part)) (value (cdr part)))))))
      (cond (kind (cons kind (handler-case (value name) (error () name))))
            ((%own-in-package-p form package) :in-package)))))

;;; The forms in TEXT, the text of PACKAGE's file, in its order: a list of
;;; (key text start end form). The key of a definition is its (kind . name),
;;; of the file's own `in-package` it is `:in-package`, and of a form that
;;; defines nothing by name, a `push` or a `progn`, nil. LAST is as for
;;; `%cut-package-text`.
(defun %file-stretches (text package path &optional last)
  (let ((stretches nil)
        (seen (make-hash-table :test 'equal)))
    (dolist (stretch (handler-case (%cut-home-text text package last)
                       (error (condition) (error "~A does not read: ~A" path condition)))
                     (nreverse stretches))
      (let ((key (%stretch-key (first stretch) package)))
        (when (consp key)
          (when (gethash key seen)
            (error "~A defines ~A twice." path (%first-line (second stretch))))
          (setf (gethash key seen) t))
        (push (list key (second stretch) (third stretch)
                    (+ (third stretch) (length (second stretch))) (first stretch))
              stretches)))))

;;; The definitions among STRETCHES, by their keys.
(defun %stretch-table (stretches)
  (let ((table (make-hash-table :test 'equal)))
    (dolist (stretch stretches table)
      (when (consp (first stretch)) (setf (gethash (first stretch) table) stretch)))))

(defun %package-form-p (form)
  (eq (%definition-key form) :package))

;;; What FORM defines when it is run, as far as its text shows it, each
;;; `(key . form)`: a `progn` is looked into and a macro expanded.
(defun %made-definitions (form)
  (cond ((or (atom form) (eq (car form) 'quote)) nil)
        ((%definition-key form)
         (multiple-value-bind (kind name) (%definition-key form)
           (list (cons (cons kind name) form))))
        ((and (symbolp (car form)) (macro-function (car form)))
         (%made-definitions (macroexpand-1 form)))
        (t (let ((made nil))
             (do ((rest form (cdr rest))) ((atom rest) made)
               (setq made (append (%made-definitions (car rest)) made)))))))

;;; The texts of those of STRETCHES that define nothing by name and that
;;; OLD, the stretches before, did not have.
(defun %new-other-forms (stretches old)
  (flet ((others (stretches)
           (mapcar #'second (remove-if #'first stretches))))
    (set-difference (others stretches) (others old) :test #'equal)))

;;; DEFINITION's text for PACKAGE's file. Its own is no good there if it no
;;; longer reads: `base:unit`, once BASE does not export UNIT. Its form then
;;; says `base::unit`. Reading is slow, so it is tried only if CAREFUL.
(defun %world-text (definition package careful)
  (let ((own (%own-text-in-package definition package)))
    (if (and own (or (not careful) (ignore-errors (%cut-home-text own package) t)))
        own
        (with-standard-io-syntax
          (let ((*package* package) (*print-case* :downcase) (*print-circle* t))
            (prin1-to-string (definition-form definition)))))))

;;; Is DEFINITION as TEXT, of PACKAGE's file, has it?
(defun %says-p (definition package text)
  (or (equal text (%world-text definition package nil))
      (equal text (%world-text definition package t))))

;;; DEFINITION's text, to be written: one printed from its form is looked
;;; through first for what may not leave the world.
(defun %home-text (definition package careful)
  (let ((text (%world-text definition package careful)))
    (unless (equal text (definition-text definition))
      (let ((%export-path (list (definition-name definition))))
        (%check-form-data (definition-form definition))))
    text))

;;; What those of STRETCHES, of PACKAGE's file, define that define nothing
;;; by name; and as a second value, whether one could not be looked into, its
;;; macro having signalled.
(defun %all-made-definitions (stretches package)
  (let ((*package* (or package *package*)) (made nil) (failed nil))
    (dolist (stretch stretches (values made failed))
      (unless (first stretch)
        (handler-case (setq made (append (%made-definitions (fifth stretch)) made))
          (error () (setq failed t)))))))

;;; What the other forms of all FILES made as their bases were noted, as a
;;; table from a key to a list of what the world said (`%home-file`).
(defun %made-table (files)
  (let ((table (make-hash-table :test 'equal)))
    (dolist (file files table)
      (dolist (one (%home-file-made file)) (push (cdr one) (gethash (car one) table))))))

;;; Is DEFINITION the one a form of the files makes, by the table MADE? It is
;;; if it has no text of its own, or has the text it had when somebody put
;;; `(eval-when ...)` around it in the file. One given another text since is
;;; the world's. The form itself is not compared with: a vector in it is
;;; never `equal` to another, nor `#.` to what it stands for.
(defun %in-form-p (definition made)
  (let ((said (gethash (definition-key definition) made)))
    (and said
         (or (null (definition-text definition))
             (and (member (definition-text definition) said :test #'equal) t)))))

;;; The keys of those of THEIRS, the (key . form)s the files on the disk make
;;; now, that the world has not changed since it last agreed with FILES, as a
;;; table; with CONFLICTS `:file`, also of those it has. BEFORE is from
;;; `%made-table`. Asked before any base is noted.
(defun %agreed-forms (theirs files before conflicts)
  (let ((table (make-hash-table :test 'equal)))
    (dolist (one theirs table)
      (let* ((key (car one)) (definition (gethash key %definitions)))
        (when (and definition
                   (or (%in-form-p definition before)
                       (some (lambda (file)
                               (let ((held (find key (%home-file-stretches file)
                                                 :key #'first :test #'equal)))
                                 (and held (or (eq conflicts :file)
                                               (not (%changed-here-p key (second held) file))))))
                             files)))
          (setf (gethash key table) t))))))

;;; The keys of what FILES had when their bases were noted, and the world
;;; too, and the world has no more, as a table: they were removed here.
(defun %removed-here (files)
  (let ((table (make-hash-table :test 'equal)))
    (dolist (file files table)
      (dolist (stretch (%home-file-stretches file))
        (let ((key (first stretch)))
          (unless (or (atom key) (gethash key %definitions)
                      (member key (%home-file-absent file) :test #'equal))
            (setf (gethash key table) t)))))))

;;; FILE's text on the disk is TEXT, and STRETCHES are its forms.
;;;
;;; A definition the world does not have is ABSENT, but not if it is one of
;;; REMOVED, a table from `%removed-here`: noting it so would forget the
;;; removal, and the next write would leave it in the file, this one or the
;;; one it was moved to on the disk. AGREED is from `%agreed-forms`; as the
;;; file is written, what agreed before still does.
(defun %note-base (file text stretches &optional removed agreed)
  (let* ((package (%home-file-package file))
         (before (%made-table (list file)))
         (undone nil)
         (stretches (mapcar (lambda (stretch)
                              (list (%stretch-key (fifth stretch) package)
                                    (%constant-string (second stretch))
                                    (third stretch) (fourth stretch) (fifth stretch)))
                            stretches)))
    (setf (%home-file-base file) (%constant-string text)
          (%home-file-absent file)
          (remove-if (lambda (key)
                       (or (atom key) (gethash key %definitions)
                           (and removed (gethash key removed))))
                     (mapcar #'first stretches))
          (%home-file-made file)
          (mapcar (lambda (key)
                    (let ((definition (gethash key %definitions)))
                      (cons key
                            (cond ((null definition)
                                   (when (some #'identity (gethash key before))
                                     (push (%key-label key) undone))
                                   nil)
                                  ((null (definition-text definition)) t)
                                  ((if agreed
                                       (gethash key agreed)
                                       (%in-form-p definition before))
                                   (definition-text definition))
                                  (t nil)))))
                  (remove-duplicates
                   (mapcar #'car (values (%all-made-definitions stretches package)))
                   :test #'equal))
          (%home-file-stretches file) (mapcar #'butlast stretches))
    (when undone
      (format t "~&Removed here, but a form in ~A, which is not changed, still makes: ~{~A~^, ~}.~%"
              (%home-file-name file) undone))))

(defun %key-label (key)
  (string-downcase (princ-to-string (cdr key))))

;;; ------------------------------------------------------------------------
;;; Whose is a definition?

;;; Which of FILES each of the world's definitions is written in, as a table
;;; from a file to its definitions, in the world's order. It is the file that
;;; holds it, or each that does, and for one that no file does, its home
;;; package's. These may differ: a function named by another library's symbol
;;; belongs to that library, and is in the file somebody wrote it in. One that
;;; a form of a file makes, a `progn` or a macro of the person's, is in that
;;; form and is left out; changed here since, it goes to the file with the
;;; form, the last of them.
(defun %definitions-by-file (files)
  (let ((by-file (make-hash-table :test 'eq))
        (holders (make-hash-table :test 'equal))
        (makers (make-hash-table :test 'equal))
        (made (%made-table files)))
    (dolist (file files)
      (dolist (one (%home-file-made file)) (setf (gethash (car one) makers) file))
      (dolist (stretch (%home-file-stretches file))
        (when (consp (first stretch)) (push file (gethash (first stretch) holders)))))
    (maphash (lambda (key definition)
               (unless (and (not (gethash key holders)) (%in-form-p definition made))
                 (let* ((package (%definition-home definition))
                        (home (or (gethash key makers)
                                  (and package (find package files :key #'%home-file-package)))))
                   (dolist (file (or (gethash key holders) (and home (list home))))
                     (push definition (gethash file by-file))))))
             %definitions)
    (dolist (file files by-file)
      (setf (gethash file by-file)
            (sort (gethash file by-file) #'<
                  :key (lambda (definition)
                         (if (%own-package-key-p (definition-key definition)
                                                 (%home-file-package file))
                             -1
                             (%definition-order definition))))))))

(defun %own-package-key-p (key package)
  (and (consp key) (eq (car key) :package) (eq (find-package (cdr key)) package)))

;;; Has the world changed, or removed, the definition KEY since FILE's base
;;; was noted? One it did not have then, such as the `defpackage` an export
;;; writes for a package made without one, it has not removed.
(defun %changed-here-p (key text file)
  (let ((definition (gethash key %definitions)))
    (if definition
        (not (%says-p definition (%home-file-package file) text))
        (not (member key (%home-file-absent file) :test #'equal)))))

;;; ------------------------------------------------------------------------
;;; File out

;;; What FILE, of a package, should hold: its base with those of
;;; DEFINITIONS, its own, that the world has changed put in place of the old.
;;;
;;; The definitions in the file are slots with fixed text between them. The
;;; slots of definitions the world still has are filled in the world's
;;; order, so one that has not changed fills its own again; the slot of one
;;; it no longer has is cut out; and a new one goes after the definition it
;;; follows in the world. Two kinds keep to their place whatever the order:
;;; the package's own definition, and one that another form of the file makes
;;; too, which goes to the end, since what is loaded last is what counts.
(defun %patched-text (file definitions careful)
  (let* ((package (%home-file-package file))
         (base (%home-file-base file))
         (stretches (%home-file-stretches file))
         (held (%stretch-table stretches))
         (here (make-hash-table :test 'equal))
         (own nil) (free nil) (after nil) (edits nil))
    (flet ((made-p (key) (assoc key (%home-file-made file) :test #'equal)))
      (dolist (definition definitions)
        (setf (gethash (definition-key definition) here) definition))
      (dolist (stretch stretches)
        (let ((key (first stretch)))
          (cond ((atom key))
                ((gethash key here)
                 (cond ((%own-package-key-p key package) (setq own stretch))
                       ((not (made-p key)) (push stretch free))))
                ((%changed-here-p key (second stretch) file)
                 (multiple-value-bind (start end) (%cut-out base (third stretch) (fourth stretch))
                   (push (list start end "") edits))))))
      (setq free (nreverse free))
      ;; Until a definition of the file is met, new ones go after its
      ;; `in-package`.
      (setq after (fourth (or (find :in-package stretches :key #'first) own)))
      (dolist (definition definitions)
        (let* ((key (definition-key definition))
               (text (%home-text definition package careful))
               (fixed (or (%own-package-key-p key package) (made-p key)))
               (slot (cond ((not (gethash key held)) nil)
                           (fixed (gethash key held))
                           (t (pop free)))))
          (cond (slot
                 (unless (equal text (second slot))
                   (push (list (third slot) (fourth slot) text) edits))
                 (unless fixed (setq after (fourth slot))))
                (t (let ((at (or (if (made-p key) (fourth (car (last stretches))) after)
                                 (length base))))
                     (push (list at at (format nil "~%~%~A" text)) edits)))))))
    (%apply-edits base (nreverse edits))))

;;; Where to cut so that TEXT loses what lies from START to END and the
;;; blank lines after it, or before it when it is the last thing there.
(defun %cut-out (text start end)
  (flet ((blank (c) (or (eql c #\Newline) (member c %blank-characters))))
    (let ((next (position-if-not #'blank text :start end)))
      (if next
          (values start next)
          (let ((last (position-if-not #'blank text :end start :from-end t)))
            (values (if last (+ last 1) 0) end))))))

;;; TEXT with each of EDITS, a (start end new), made. They do not overlap;
;;; two at one place are made in the order given.
(defun %apply-edits (text edits)
  (let ((out (make-string-output-stream)) (at 0))
    (dolist (edit (stable-sort (copy-list edits) #'< :key #'first))
      (write-string (subseq text at (max at (first edit))) out)
      (write-string (third edit) out)
      (setq at (max at (second edit))))
    (write-string (subseq text at) out)
    (get-output-stream-string out)))

;;; The names of SYSTEM's packages that are no packages here.
(defun %missing-packages (system)
  (remove-if #'find-package (%system-package-names system)))

;;; What each of FILES should hold, as a list of (file text); one whose
;;; package has nothing to save is left out. CAREFUL is as for `%world-text`.
(defun %home-texts (system files careful)
  (let* ((packages (remove nil (mapcar #'%home-file-package files)))
         (texts nil)
         (missing (%missing-packages system))
         (by-file (%definitions-by-file files))
         (values-text (%values-text (%saved-variables packages) (car (last packages)) packages)))
    (unless packages
      (error "The system ~A has no packages to write." (system-name system)))
    ;; `system.lisp` would leave them out, and their files with them.
    (when missing
      (error "The system ~A names packages this world does not have: ~{~A~^, ~}. Load their files, or take them out of its define-system."
             (system-name system) missing))
    (dolist (file files (nreverse texts))
      (let ((text (cond ((and (%home-file-package file)
                              (some #'first (%home-file-stretches file)))
                         (%patched-text file (gethash file by-file) careful))
                        ;; New, or emptied by somebody but for comments.
                        ((%home-file-package file)
                         (let ((base (string-trim '(#\Newline #\Space #\Tab)
                                                  (or (%home-file-base file) ""))))
                           (format nil "~:[~A~%~%~;~*~]~A" (string= base "") base
                                   (%package-file-text (%home-file-package file)
                                                       (gethash file by-file)))))
                        ((string= (%home-file-name file) "values.lisp") values-text)
                        (t (%loader-text system packages
                                         (append (mapcar #'%home-file-name
                                                         (remove nil files :key #'%home-file-package))
                                                 (and values-text (list "values.lisp"))))))))
        (when text (push (list file text) texts))))))

;;; The same, as a list of (file text stretches). A text that does not read
;;; back is an error, but first a definition that no longer reads is looked
;;; for and printed.
(defun %cut-home-texts (system)
  (let ((files (%home-files system)))
    (flet ((cut (careful)
             (mapcar (lambda (entry)
                       (let* ((file (first entry)) (package (%home-file-package file)))
                         (list file (second entry)
                               (and package
                                    (%file-stretches (second entry) package
                                                     (%home-path system file))))))
                     (%home-texts system files careful))))
      (handler-case (cut nil)
        (error () (cut t))))))

;;; Write SYSTEM's files, those that are not what they should be, and answer
;;; their names. Nothing is written unless all can be: a text that would not
;;; read back is an error, and so is a file changed on the disk since it
;;; was last written or read, `home-changed`. One that is gone is written
;;; again, which loses nothing. The base of each file is noted as it is
;;; written, so that one the host then refuses can be tried again.
(defun write-system-home (system)
  (let* ((system (find-system system))
         (texts (progn (%home-of system) (%cut-home-texts system)))
         (changed nil)
         (stale nil))
    (dolist (entry texts)
      (let ((disk (%disk-text system (first entry))))
        (cond ((equal disk (second entry)) (apply #'%note-base entry))
              ((or (null disk) (equal disk (%home-file-base (first entry))))
               (push entry stale))
              (t (push (%home-path system (first entry)) changed)))))
    (when changed
      (error 'home-changed :system system :files (nreverse changed)))
    (dolist (entry (setq stale (nreverse stale)))
      (%write-source (format nil "~A~%~A" (%home-path system (first entry)) (second entry)))
      (apply #'%note-base entry))
    (mapcar (lambda (entry) (%home-path system (first entry))) stale)))

;;; Called by `commit-system`, before it makes the commit: a commit that
;;; could not be written is not made.
(defun %write-committed-home (system)
  (when (%system-home system)
    (let ((written (write-system-home system)))
      (when written (format t "~&Written: ~{~A~^, ~}.~%" written)))))

(setq %commit-function '%write-committed-home)

;;; ------------------------------------------------------------------------
;;; File in

;;; What reading THEIRS, the stretches of FILE on the disk, would do, as four
;;; lists: the texts to run; the definitions to remove; the conflicts, each
;;; (label text-to-run definition-to-remove), one of the two nil; and the
;;; labels of definitions taken out of the file that Common Lisp cannot
;;; undefine. FILES are all of the system's, and NOW is a table of the keys
;;; each holds on the disk: what moved from one to another is not removed. So
;;; with what their other forms make, in the tables BEFORE, by the bases, and
;;; MADE, on the disk. FAILED is true if a form there could not be looked into.
(defun %file-in-plan (file theirs files now before made failed)
  (let ((package (%home-file-package file))
        (base (%stretch-table (%home-file-stretches file)))
        (there (%stretch-table theirs))
        (run nil) (remove nil) (conflicts nil) (stay nil))
    (dolist (stretch theirs)
      (let ((key (first stretch)) (their (second stretch)))
        (when (consp key)
          (let* ((definition (gethash key %definitions))
                 (old (gethash key base))
                 ;; The file it was in before, and its text there.
                 (from (if old
                           file
                           (find-if (lambda (other)
                                      (find key (%home-file-stretches other)
                                            :key #'first :test #'equal))
                                    files)))
                 (had (or old (and from (find key (%home-file-stretches from)
                                              :key #'first :test #'equal)))))
            (cond ((and old (equal their (second old))))
                  ((and definition (%says-p definition package their)))
                  ((cond (had (not (%changed-here-p key (second had) from)))
                         ((null definition) t)
                         ;; Made by a form of a file until now, and written
                         ;; out there instead.
                         (t (%in-form-p definition before)))
                   (push their run))
                  (t (push (list (%first-line their) their nil) conflicts)))))))
    (dolist (stretch (%home-file-stretches file))
      (let* ((key (first stretch))
             (definition (and (consp key) (not (gethash key there)) (not (gethash key now))
                              (gethash key %definitions))))
        (when definition
          (cond ((gethash key made)
                 ;; It is in a form now. If both changed it, taking the
                 ;; file's side removes nothing: the form is not run.
                 (when (%changed-here-p key (second stretch) file)
                   (push (list (%first-line (second stretch)) nil nil) conflicts)))
                ((not (%removable-kind-p (car key))) (push (%first-line (second stretch)) stay))
                ((%changed-here-p key (second stretch) file)
                 (push (list (%first-line (second stretch)) nil definition) conflicts))
                (t (push definition remove))))))
    ;; What a `progn` or a macro here made, and nothing in the files makes
    ;; any more.
    (unless failed
      (dolist (key (mapcar #'car (%home-file-made file)))
        (let ((definition (gethash key %definitions)))
          (when (and definition (%in-form-p definition before)
                     (not (gethash key now)) (not (gethash key made)))
            (if (%removable-kind-p (car key))
                (pushnew definition remove)
                (pushnew (%key-label key) stay :test #'equal))))))
    (list (nreverse run) (nreverse remove) (nreverse conflicts) (nreverse stay))))

;;; DEFINITIONS as they are to be removed: the methods first, since one is
;;; found by its class, and the rest from the last in the world's order. Not
;;; by their numbers: a class defined again has a later one than its methods.
(defun %in-removal-order (definitions)
  (flet ((methodp (definition)
           (member (definition-kind definition) '(:method :presentation-method))))
    (append (remove-if-not #'methodp definitions)
            (sort (remove-if #'methodp definitions) #'> :key #'%definition-order))))

;;; Load TEXT in PACKAGE with the standard syntax, as a file is.
(defun %run-file-text (text package)
  (let ((*package* package)
        (*readtable* (copy-readtable %standard-readtable))
        (*read-base* 10))
    (load (make-string-input-stream text))))

;;; The conflicts PLANS found are an error, unless CONFLICTS settles them.
(defun %check-conflicts (system plans conflicts)
  (let ((met (mapcan (lambda (plan) (mapcar #'first (third plan))) plans)))
    (when (and met (null conflicts))
      (error 'home-conflict :system system :definitions met))))

;;; Install the changed `defpackage`s of CHANGED, a list of (file text), and
;;; answer how many. Of each file only what comes up to its first
;;; `defpackage` is read. One that fails is tried again after the others: it
;;; may import what another is about to export.
(defun %read-home-packages (system changed conflicts)
  (let ((plans nil) (left nil) (names nil))
    (dolist (entry changed)
      (let* ((file (first entry))
             (stretch (find-if (lambda (stretch) (and (consp (first stretch))
                                                      (eq (car (first stretch)) :package)))
                               (%file-stretches (second entry) (%home-file-package file)
                                                (%home-path system file) #'%package-form-p))))
        (when stretch
          (destructuring-bind (run remove met stay)
              (%file-in-plan file (list stretch) (list file) (make-hash-table :test 'equal)
                             (make-hash-table :test 'equal) (make-hash-table :test 'equal) t)
            (declare (ignore remove stay))
            ;; Without a text to run, a conflict is over a definition not
            ;; among the stretches given, as all but one are not.
            (push (list run nil (remove nil met :key #'second) file) plans)))))
    (setq plans (nreverse plans))
    (%check-conflicts system plans conflicts)
    (dolist (plan plans)
      (dolist (text (append (first plan)
                            (and (eq conflicts :file) (mapcar #'second (third plan)))))
        (push (list text (%home-file-package (fourth plan))) left)))
    (setq left (nreverse left))
    (do () ((null left))
      (let ((failed nil) (failure nil))
        (dolist (entry left)
          (handler-case (progn (%run-file-text (first entry) (second entry))
                               (push (package-name (second entry)) names))
            (error (condition)
              (setq failure condition)
              (push entry failed))))
        (when (= (length failed) (length left)) (error failure))
        (setq left (nreverse failed))))
    (when names
      (format t "~&Read first, since the rest is read by them: the definition~P of ~{~A~^, ~}.~%"
              (length names) (reverse names)))
    (length names)))

;;; Put FILE's definitions in the world in THEIRS' order, if the order in
;;; the file was changed. If it was not, the world's stays, which may have
;;; been changed here, and a definition new in the file goes after the one it
;;; follows there. Asked before the new base is noted.
(defun %order-as-file (file theirs)
  (let* ((base (%stretch-table (%home-file-stretches file)))
         (there (%stretch-table theirs))
         (package (%home-file-package file))
         (keys nil) (order nil) (before nil))
    (flet ((placed (stretches table)
             (remove-if-not (lambda (key)
                              (and (consp key) (not (%own-package-key-p key package))
                                   (gethash key %definitions) (gethash key table)))
                            (mapcar #'first stretches))))
      (setq keys (placed theirs there)
            order (placed (%home-file-stretches file) there))
      (cond ((not (equal order (placed theirs base))) (setq order keys))
            (t (setq order (sort order #'< :key (lambda (key)
                                                  (%definition-order (gethash key %definitions)))))
               (dolist (key keys)
                 (unless (gethash key base)
                   (let ((tail (and before (member before order :test #'equal))))
                     (if tail (push key (cdr tail)) (push key order))))
                 (setq before key))))
      (when order
        (order-definitions (mapcar (lambda (key) (list (car key) (cdr key))) order))))))

;;; What FILE, `system.lisp` or `values.lisp`, would be written as now, or
;;; nil if it would not be or cannot.
(defun %written-text (system file)
  (second (assoc file (ignore-errors (%home-texts system (%home-files system) nil)))))

;;; The names in the list of files TEXT, a loader's as `%loader-text` writes
;;; one, goes through.
(defun %file-names-in (text)
  (let* ((names nil)
         (start (search "(file '(" text))
         (end (and start (position #\) text :start start))))
    (do () (nil)
      (let* ((open (and end (position #\" text :start start :end end)))
             (close (and open (position #\" text :start (+ open 1) :end end))))
        (unless close (return (nreverse names)))
        (push (subseq text (+ open 1) close) names)
        (setq start (+ close 1))))))

;;; FILE, `system.lisp` or `values.lisp`, was changed on the disk to TEXT.
;;; They are written from the packages, and there is nothing in them to read
;;; back, which is said. But a `system.lisp` that names a file no package
;;; here has came with a new package, and is not to be written without it, so
;;; its change stays unread until the package is here.
(defun %read-made-file (system file text conflicts)
  (let* ((path (%home-path system file))
         ;; One the last base named was taken out of the system here.
         (known (append (mapcar #'%home-file-name (%home-files system))
                        (%file-names-in (or (%home-file-base file) ""))))
         (new (and (string= (%home-file-name file) "system.lisp")
                   (not (eq conflicts :world))
                   (remove-if (lambda (name) (member name known :test #'string=))
                              (%file-names-in text))))
         (written (%written-text system file)))
    (cond (new
           (format t "~&~A loads what is no package of ~A here: ~{~A~^, ~}. Load it, put its package in the system and read again; or leave it out, with :conflicts :world.~%"
                   path (system-name system) new))
          (t (unless (equal text written)
               (format t "~&~A is written by Quokka from the rest: its changes were not read~:[~;, and the next commit replaces them~].~%"
                       path written))
             (setf (%home-file-base file) (%constant-string text))))))

;;; Say which definitions FILES had are now, on the disk, in a form that is
;;; not run and that is not known to say the same: THEIRS are what the forms
;;; make, and NOW a table of the keys that are still written by themselves.
(defun %say-put-in-forms (theirs files now)
  (let ((labels nil))
    (dolist (one theirs)
      (let ((definition (gethash (car one) %definitions)))
        (when (and definition (not (gethash (car one) now))
                   (some (lambda (file)
                           (find (car one) (%home-file-stretches file) :key #'first :test #'equal))
                         files)
                   (not (equal (cdr one) (definition-form definition))))
          (pushnew (%key-label (car one)) labels :test #'equal))))
    (when labels
      (format t "~&Put into another form in the files, and left here as it was, since the form is not run: ~{~A~^, ~}. Load the file if the form changed it.~%"
              labels))))

;;; Read what was changed in SYSTEM's files since the world last wrote or
;;; read them, and only that. CONFLICTS says what to do with a definition
;;; changed on both sides: `:file` takes the file's, `:world` keeps this
;;; world's, and with neither it is an error, `home-conflict`, and nothing
;;; is read. Answers how many definitions were installed and how many
;;; removed.
;;;
;;; The packages' own definitions are read before anything else, since how
;;; the rest reads depends on them: `base:unit` is an error until BASE exports
;;; UNIT, and that may be the change in the next file. So a conflict in the
;;; rest leaves them read, which is said, and reading again finds them done.
(defun read-system-home (system &key conflicts)
  (unless (member conflicts '(nil :file :world))
    (error 'type-error :datum conflicts :expected-type '(member nil :file :world)))
  (let* ((system (find-system system))
         (files (progn (%home-of system) (%home-files system)))
         (now (make-hash-table :test 'equal))
         (before (%made-table files))
         (made (make-hash-table :test 'equal))
         (theirs nil) (failed nil) (agreed nil)
         (changed nil) (plans nil) (unread nil) (gone nil) (remove nil)
         (installed 0) (removed 0))
    (dolist (file files)
      (let ((text (%disk-text system file)))
        (cond ((null text) (when (%home-file-base file) (push (%home-path system file) gone)))
              ((equal text (%home-file-base file)))
              ((%home-file-package file) (push (list file text) changed))
              (t (push (list file text) unread)))))
    (setq changed (nreverse changed))
    (setq installed (%read-home-packages system changed conflicts))
    ;; In the order they are loaded, which may be another now.
    (setq files (%home-files system)
          changed (remove nil (mapcar (lambda (file) (assoc file changed)) files)))
    ;; Each entry of CHANGED becomes (file text stretches).
    (setq changed (mapcar (lambda (entry)
                            (list (first entry) (second entry)
                                  (%file-stretches (second entry) (%home-file-package (first entry))
                                                   (%home-path system (first entry)))))
                          changed))
    (dolist (file files)
      (let ((entry (assoc file changed)))
        (dolist (stretch (if entry (third entry) (%home-file-stretches file)))
          (when (consp (first stretch)) (setf (gethash (first stretch) now) t)))
        (dolist (one (if entry
                         (multiple-value-bind (forms unknown)
                             (%all-made-definitions (third entry) (%home-file-package file))
                           (setq theirs (append forms theirs)
                                 failed (or failed unknown))
                           forms)
                         (%home-file-made file)))
          (setf (gethash (car one) made) t))))
    (setq plans (mapcar (lambda (entry)
                          (%file-in-plan (first entry) (third entry) files now before made failed))
                        changed))
    (%check-conflicts system plans conflicts)
    (setq agreed (%agreed-forms theirs files before conflicts))
    (%say-put-in-forms theirs files now)
    (dolist (plan plans)
      (dolist (definition (append (second plan)
                                  (and (eq conflicts :file)
                                       (remove nil (mapcar #'third (third plan))))))
        (pushnew definition remove)))
    (dolist (definition (%in-removal-order remove))
      (remove-definition (definition-name definition) (definition-kind definition))
      (setq removed (+ removed 1)))
    (mapc (lambda (entry plan)
            (destructuring-bind (file text theirs) entry
              (let ((run (append (first plan)
                                 (and (eq conflicts :file)
                                      (remove nil (mapcar #'second (third plan)))))))
                ;; In the file's order, the conflicts among the rest.
                (dolist (stretch theirs)
                  (when (member (second stretch) run :test #'eq)
                    (%run-file-text (second stretch) (%home-file-package file))
                    (setq installed (+ installed 1)))))
              (when (fourth plan)
                (format t "~&Common Lisp cannot undefine these, so they are still in the world, and the next commit writes them again: ~{~A~^, ~}.~%"
                        (fourth plan)))
              ;; Not run: what a form that defines nothing does, done a
              ;; second time, may be done twice.
              (let ((others (and (%home-file-base file)
                                 (%new-other-forms theirs (%home-file-stretches file)))))
                (when others
                  (format t "~&New in ~A and not run, since they are not definitions: ~{~A~^, ~}.~%"
                          (%home-path system file) (mapcar #'%first-line others))))))
          changed plans)
    ;; Noted only when all have run, or after an error in one file the next
    ;; reading would not know what had moved there from another.
    (let ((gone-here (%removed-here files)))
      (dolist (entry changed)
        (%order-as-file (first entry) (third entry))
        (%note-base (first entry) (second entry) (third entry) gone-here agreed)))
    (dolist (entry (nreverse unread))
      (%read-made-file system (first entry) (second entry) conflicts))
    (when gone
      (format t "~&Not on the disk: ~{~A~^, ~}. The next commit writes what is missing again.~%"
              (nreverse gone)))
    (let ((missing (%missing-packages system)))
      (when missing
        (format t "~&~A names packages this world does not have: ~{~A~^, ~}. Load their files, then read again.~%"
                (system-name system) missing)))
    (format t "~&~A: ~D definition~:P read, ~D removed.~%" (system-name system) installed removed)
    (values installed removed)))
