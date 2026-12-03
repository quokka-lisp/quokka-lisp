;;;; Help while you type (#201, #202, #203; phase 5 step H; docs/design.md,
;;;; *Help while you type*).
;;;;
;;;; An editor that holds Lisp, one made with `make-lisp-editor`, helps in
;;;; three ways a beginner following a book wants from the first page. Tab
;;;; completes the name before the caret. Alt-. (Option-. on a Mac), or a
;;;; Cmd-click (Ctrl-click elsewhere), opens the name under it. And the page
;;;; marks a delimiter with no partner, and the partner of the one at the
;;;; caret. The listener's history (#200) is the fourth, and is the
;;;; listener's own (`listener.lisp`).
;;;;
;;;; The rules stay in Lisp in each case, and the page keeps only the
;;;; mechanism. Completion and names ask the world, since only it knows its
;;;; symbols; the round trip happens once a Tab. Delimiters cannot ask: the
;;;; caret moves on every arrow key, and a mark that trails the caret by a
;;;; round trip is worse than none. So the editor announces its syntax, worked
;;;; out here from the readtable (`editor-syntax`), and the page runs a small
;;;; scanner with those rules (`delimiters.js`) after every change and move.

;;; ------------------------------------------------------------------------
;;; Lisp editors

;;; The keys every Lisp editor gives the world rather than the browser. Tab
;;; leaves the editor otherwise, which a person typing code never wants.
;;; The Meta of Emacs is Alt here: the browser's own Meta is Cmd on a Mac,
;;; and Chrome never gives the page Cmd-N or Cmd-W, so Meta-n could not be
;;; had at all. The page names a key held with Alt by its place on the
;;; keyboard, since Option on a Mac turns `.` and `p` into other characters
;;; (`keyName` in `renderer.js`).
(defvar %lisp-editor-keys '("Tab" "Alt+."))

;;; An editor whose text is Lisp read in PACKAGE: it completes names, opens
;;; them, and has its delimiters marked. KEYS are the editor's own, to which
;;; the Lisp editor's are added.
(defun make-lisp-editor (&key (package *package*) keys (text ""))
  (make-instance 'editor-record :package package :text text
                                :properties (list :keys (append keys %lisp-editor-keys)
                                                  :syntax (editor-syntax))))

;;; Give a Lisp editor a new key table, keeping the Lisp editor's keys in it.
(defun %set-lisp-editor-keys (editor keys)
  (setf (record-property editor :keys) (append keys %lisp-editor-keys)))

;;; ------------------------------------------------------------------------
;;; The syntax a page marks delimiters by (#202)
;;;
;;; A property list of strings, from READTABLE: which characters open and
;;; close a list (`:pairs`, an opening and its closing character after
;;; each other), which begin a string, which escape one character and which
;;; a run of them, which begin a comment to the end of the line, the two
;;; strings around a block comment, the prefix of a character, and every
;;; terminating macro character, which ends a name. A character counts as
;;; an opening when its reader macro is the standard `(`'s, and so on, so a
;;; readtable that makes `[` read a list as `(` does is marked as one. A
;;; reader macro the page cannot know the meaning of, one a program wrote,
;;; is only a terminator to it.

;;; The readtable, the readtable changes and the syntax last worked out.
(defvar %editor-syntax-kept nil)

(defun editor-syntax (&optional (readtable *readtable*))
  (let ((readtable (%the-readtable readtable))
        (kept %editor-syntax-kept))
    ;; Every new listener entry asks; the answer changes only with the
    ;; readtable (#169: working it out was a twentieth of a listener round
    ;; trip). The list returned is shared: it is not to be changed.
    ;; The changes are read before the syntax is worked out (#254).
    (if (and (eq (first kept) readtable) (eq (second kept) %readtable-changes))
        (third kept)
        (let* ((changes %readtable-changes)
               (syntax (%editor-syntax readtable)))
          (setq %editor-syntax-kept (list readtable changes syntax))
          syntax))))

(defun %editor-syntax (readtable)
  (let ((readtable readtable)
        (opens nil) (closes nil) (quotes nil) (escapes nil) (bars nil)
        (comments nil) (terminators nil) (block nil) (character nil))
    ;; Downwards, so that each list, built by pushing, is in code order.
    (do ((code 126 (- code 1))) ((< code 33))
      (let* ((char (code-char code))
             (entry (gethash char (%readtable-macros readtable))))
        (if entry
            (let ((function (car entry)))
              (unless (cdr entry) (push char terminators))
              (cond ((eq function #'%read-list) (push char opens))
                    ((eq function #'%read-close) (push char closes))
                    ((eq function #'%read-string) (push char quotes))
                    ((eq function #'%read-comment) (push char comments))
                    ((eq function #'%read-dispatch)
                     (let ((table (gethash char (%readtable-dispatch readtable))))
                       (when table
                         (maphash (lambda (sub function)
                                    (cond ((and (null block) (eq function #'%read-block-comment))
                                           (setq block (list (%chars-string (list sub char) 2)
                                                             (%chars-string (list char sub) 2))))
                                          ((and (null character)
                                                (eq function #'%read-sharp-backslash))
                                           (setq character (%chars-string (list sub char) 2)))))
                                  table))))))
            (let ((type (%table-syntax readtable char)))
              (cond ((eq type :single-escape) (push char escapes))
                    ((eq type :multiple-escape) (push char bars)))))))
    (list :pairs (%syntax-pairs opens closes)
          :quotes (%chars-string (reverse quotes) (length quotes))
          :escapes (%chars-string (reverse escapes) (length escapes))
          :bars (%chars-string (reverse bars) (length bars))
          :comments (%chars-string (reverse comments) (length comments))
          :block block
          :character character
          :terminators (%chars-string (reverse terminators) (length terminators)))))

;;; Each opening with the closing the page should match it with: the one
;;; that conventionally belongs to it, `(` with `)`, `[` with `]`, `{` with
;;; `}`, `<` with `>`, when that one closes; otherwise the first closing,
;;; since for the reader any closing ends any list. A closing left over is
;;; only a terminator. They were paired in code order until #238, which
;;; paired `{` with `]` in a readtable where `]` closed and `[` did not open.
(defun %syntax-pairs (opens closes)
  (let ((out (make-string-output-stream)))
    (when closes
      (dolist (open opens)
        (let ((partner (%closing-partner open)))
          (write-char open out)
          (write-char (if (and partner (member partner closes)) partner (car closes)) out))))
    (get-output-stream-string out)))

(defun %closing-partner (open)
  (let ((at (%position-of-char open "([{<" 0 4)))
    (and at (char ")]}>" at))))

;;; ------------------------------------------------------------------------
;;; Names in an editor's text
;;;
;;; Where the tokens are: what the reader would read as a symbol or a
;;; number. Strings, comments, block comments and characters are skipped as
;;; the reader skips them, so that `"car"`, `; car` and `#\c` hold no name.
;;; The current readtable decides, through `%char-syntax`, as the reader's
;;; own loop does.

;;; The tokens of TEXT, each `(start . end)`, in order, up to the first that
;;; starts after UPTO: help while you type asks about the token at the
;;; caret, and what follows it cannot change where that token is (#236).
;;; Where a token or a string goes on, the string primitive jumps to the
;;; next character that could end it (`%token-stops`).
(defun %editor-tokens (text upto)
  (let* ((n (length text)) (spans nil) (i 0)
         (tables (%editor-scan-tables))
         (stops (car tables)) (classes (cdr tables)) (readtable *readtable*))
    (do () ((if (< i n) (> i upto) t) (nreverse spans))
      (let* ((char (aref text i))
             (code (char-code char))
             (entry (if (< code 128)
                        (aref classes code)
                        (%editor-char-class readtable char)))
             (kind (cond ((eq entry :whitespace) :whitespace)
                         ((eq entry :token) :token)
                         ((null (cdr entry)) :terminating)
                         ((and (eq (car entry) #'%read-dispatch) (< (+ i 1) n)) :dispatch)
                         (t :token))))
        (cond ((eq kind :whitespace) (setq i (+ i 1)))
              ((eq kind :terminating)
               (let ((function (car entry)))
                 (setq i (cond ((eq function #'%read-string)
                                (%editor-string-end text (+ i 1) n char stops))
                               ((eq function #'%read-comment) (%editor-line-end text i n))
                               (t (+ i 1))))))
              ((eq kind :dispatch)
               (let* ((sub (aref text (+ i 1)))
                      (function (get-dispatch-macro-character char sub)))
                 (setq i (cond ((eq function #'%read-block-comment)
                                (%editor-block-end text (+ i 2) n char sub 1))
                               ;; `#\(`: the character after `#\` is the
                               ;; character's, whatever it is, and a name
                               ;; such as `Space` may follow it.
                               ((eq function #'%read-sharp-backslash)
                                (%editor-token-end text (min n (+ i 3)) n stops))
                               (t (+ i 2))))))
              (t (let ((end (%editor-token-end text i n stops)))
                   (push (cons i end) spans)
                   (setq i (if (> end i) end (+ i 1))))))))))

;;; Two tables the tokens are found with, worked out from the current
;;; readtable and kept until it changes, as `editor-syntax` is: in the car,
;;; the characters a token or a string may end at (`%find-token-stops`), and
;;; in the cdr what each of the 128 ASCII characters is to the tokenizer
;;; (`%editor-char-class`), so that a character costs one `aref` and not a
;;; look in the readtable's hash tables. A table indexed by the character's
;;; code is how most lexers classify characters; ours stops at ASCII, and a
;;; character beyond it is asked each time.
(defvar %editor-scan-kept nil)

(defun %editor-scan-tables ()
  (let ((readtable *readtable*)
        (kept %editor-scan-kept))
    (if (and (eq (first kept) readtable) (eq (second kept) %readtable-changes))
        (third kept)
        (let* ((changes %readtable-changes)
               (classes (make-array 128))
               (tables (cons (%find-token-stops readtable) classes)))
          (dotimes (code 128)
            (setf (svref classes code) (%editor-char-class readtable (code-char code))))
          (setq %editor-scan-kept (list readtable changes tables))
          tables))))

;;; A macro character's entry in READTABLE, its function and whether it is
;;; non-terminating; or `:whitespace`; or `:token` for anything a token may
;;; start with.
(defun %editor-char-class (readtable char)
  (let ((entry (gethash char (%readtable-macros readtable))))
    (cond (entry entry)
          ((eq (%table-syntax readtable char) :whitespace) :whitespace)
          (t :token))))

;;; Every character that may end a token or a string, or escape in one, as
;;; a string for `%string-find-chars`; or nil when there are too many for
;;; it, and each character is asked. A character in it is still asked its
;;; syntax, so it may hold more than it must, and it does: the standard
;;; whitespace and escapes, and every character the readtable has a macro
;;; or a syntax type for, whatever they are now. It must never hold fewer.

;;; Page is `(code-char 12)`: the Rust printer, which the system's source
;;; is checked against, has no name for it.
(defun %find-token-stops (readtable)
  (let ((chars (list #\Space #\Newline #\Tab #\Return (code-char 12) #\\ #\|)))
    (flet ((note (char value)
             (declare (ignore value))
             (unless (member char chars) (push char chars))))
      (maphash #'note (%readtable-macros readtable))
      (when (%readtable-syntax readtable)
        (maphash #'note (%readtable-syntax readtable))))
    ;; `%string-find-chars` takes at most 64.
    (if (> (length chars) 64)
        nil
        (coerce chars 'simple-string))))

;;; Where a token from I ends: STOPS, when there are, take it to the next
;;; character that may end it, a chunk at a time; a character the
;;; primitive stopped at for the chunk's end is a constituent, and the walk
;;; goes on after it.
(defun %editor-token-end (text i n stops)
  (let ((i (if (and stops (< i n)) (or (%string-find-chars stops text i n) i) i)))
    (if (< i n)
        (let ((syntax (%char-syntax (aref text i))))
          (cond ((eq syntax :single-escape) (%editor-token-end text (+ i 2) n stops))
                ((eq syntax :multiple-escape)
                 (%editor-token-end text (%editor-bar-end text (+ i 1) n) n stops))
                ((or (eq syntax :whitespace) (eq syntax :terminating)) i)
                (t (%editor-token-end text (+ i 1) n stops))))
        n)))

;;; After the bar that ends a run of escaped characters.
(defun %editor-bar-end (text i n)
  (if (not (< i n))
      n
      (let ((syntax (%char-syntax (aref text i))))
        (cond ((eq syntax :multiple-escape) (+ i 1))
              ((eq syntax :single-escape) (%editor-bar-end text (+ i 2) n))
              (t (%editor-bar-end text (+ i 1) n))))))

;;; After the quote that ends a string. QUOTE is a macro character, so it is
;;; one of STOPS, and so is every escape.
(defun %editor-string-end (text i n quote stops)
  (let ((i (if (and stops (< i n)) (or (%string-find-chars stops text i n) i) i)))
    (cond ((not (< i n)) n)
          ((eq (aref text i) quote) (+ i 1))
          ((eq (%char-syntax (aref text i)) :single-escape)
           (%editor-string-end text (+ i 2) n quote stops))
          (t (%editor-string-end text (+ i 1) n quote stops)))))

(defun %editor-line-end (text i n)
  (or (%position-of-char #\Newline text i n) n))

;;; After the `|#` that closes a block comment opened DEPTH deep: they nest.
(defun %editor-block-end (text i n open sub depth)
  (cond ((not (< (+ i 1) n)) n)
        ((and (eq (aref text i) sub) (eq (aref text (+ i 1)) open))
         (if (eq depth 1)
             (+ i 2)
             (%editor-block-end text (+ i 2) n open sub (- depth 1))))
        ((and (eq (aref text i) open) (eq (aref text (+ i 1)) sub))
         (%editor-block-end text (+ i 2) n open sub (+ depth 1)))
        (t (%editor-block-end text (+ i 1) n open sub depth))))

;;; The token PLACE is in or just after, or nil.
(defun %editor-token-at (text place)
  (dolist (span (%editor-tokens text place) nil)
    (if (> (car span) place)
        (return nil)
        (unless (> place (cdr span)) (return span)))))

;;; The symbol a token names, as two values, the symbol and whether there is
;;; one. It is found, never made: asking about a name must not intern it,
;;; or every name a person hovered over would stay in the package. The
;;; token is collected by the reader's own token loop, so escapes, bars and
;;; the readtable's case are as `read` would have them.
(defun %token-symbol (token package)
  (let ((parts (ignore-errors
                (let ((in (make-string-input-stream token)))
                  (multiple-value-list (%start-token in (read-char in)))))))
    (if (null parts)
        (values nil nil)
        (let* ((text (first parts))
               (colons (third parts))
               (end (length text)))
          (multiple-value-bind (package name)
              (cond ((null colons) (values package text))
                    ;; `:name` and `::name`, keywords.
                    ((eq (car (last colons)) 0)
                     (values (find-package "KEYWORD") (subseq text (length colons) end)))
                    ((null (cdr colons))
                     (values (find-package (subseq text 0 (car colons)))
                             (subseq text (+ (car colons) 1) end)))
                    ((and (null (cddr colons)) (eq (car colons) (+ (cadr colons) 1)))
                     (values (find-package (subseq text 0 (cadr colons)))
                             (subseq text (+ (car colons) 1) end)))
                    (t (values nil nil)))
            (if (and package name)
                (multiple-value-bind (symbol status) (find-symbol name package)
                  (values symbol (if status t nil)))
                (values nil nil)))))))

;;; ------------------------------------------------------------------------
;;; Opening a name (#203)

;;; What opening a name does, a function of the symbol, its definitions
;;; (`definitions-named`), the editor and the place its token starts. The
;;; platform only finds the name; the environment decides what opening it
;;; means, and sets this to show it in the inspector (`inspector.lisp`).
(defvar *name-opener* nil)

;;; Open the name at PLACE in EDITOR, if there is one there and it names a
;;; symbol that exists. Whether it did.
(defun %open-name-at (editor place)
  (let* ((text (editor-text editor))
         (span (%editor-token-at text (min place (length text)))))
    (when (and span *name-opener*)
      (multiple-value-bind (symbol found)
          (%token-symbol (subseq text (car span) (cdr span)) (editor-package editor))
        (when found
          (funcall *name-opener* symbol (definitions-named symbol) editor (car span))
          t)))))

;;; A menu of CHOICES, each `(label . thunk)`, put under the name at PLACE in
;;; EDITOR: a name with several definitions offers them.
(defun %open-choice-menu (editor place heading choices)
  (%close-menu)
  (let* ((%record-drawer nil)
         (viewer (record-viewer-of editor))
         (menu (make-instance 'menu-record
                              :properties (list :anchor (list (record-id editor) place)))))
    (when viewer
      (let ((title (make-instance 'text-record :properties (list :title t))))
        (%extend-text title heading 0 (length heading))
        (add-record menu title))
      (dolist (choice choices)
        (let ((thunk (cdr choice)))
          (add-record menu (%make-button (car choice) t (lambda () (%close-menu) (funcall thunk))))))
      (add-record (viewer-tile viewer) menu)
      (setq %open-menu menu))))

;;; ------------------------------------------------------------------------
;;; Completion (#201)
;;;
;;; Tab with the caret at the end of a name asks the world. One candidate is
;;; inserted; several that share a longer beginning have it inserted, as
;;; readline does; otherwise a list opens under the name. A name matches by
;;; its beginning and also by its hyphenated parts: `m-v-b` finds
;;; `multiple-value-bind`, as Zmacs completed and SLIME's
;;; `slime-complete-symbol*` after it. Names are found with `find-symbol`'s
;;; relatives (`do-symbols`), so asking makes no symbols.

;;; How many candidates the list shows; the rest are counted.
(defvar %completion-limit 40)

;;; The list that is open, if one is: there is at most one.
(defstruct (completion-state (:constructor %make-completion-state))
  editor record candidates (total 0) (selected 0) name-start token-start keys)

(defvar %open-completion nil)

;;; The list, a record placed by the page under a place in an editor's text
;;; (its `:anchor`, the editor's number and the place), its rows
;;; presentations of the symbols.
(defclass completion-record (block-record) ())
(defmethod record-kind ((record completion-record)) :completions)

;;; Does each hyphenated part of PATTERN begin the matching part of NAME?
;;; `mul` and `m-v-b` both match `MULTIPLE-VALUE-BIND`; a plain beginning is
;;; the case of one part. Parts of NAME past the last of PATTERN's are free.
(defun %compound-match-p (pattern name)
  (%compound-from pattern 0 (length pattern) name 0 (length name)))

(defun %compound-from (pattern i pn name j nn)
  (cond ((>= i pn) t)
        ((eq (char pattern i) #\-)
         (let ((hyphen (%hyphen-from name j nn)))
           (and hyphen (%compound-from pattern (+ i 1) pn name (+ hyphen 1) nn))))
        ((and (< j nn) (eq (char pattern i) (char name j)))
         (%compound-from pattern (+ i 1) pn name (+ j 1) nn))
        (t nil)))

(defun %hyphen-from (name j nn)
  (cond ((>= j nn) nil)
        ((eq (char name j) #\-) j)
        (t (%hyphen-from name (+ j 1) nn))))

;;; Typed text as the reader would fold it into a symbol's name.
(defun %case-fold (text)
  (case (readtable-case *readtable*)
    (:upcase (string-upcase text))
    (:downcase (string-downcase text))
    (:invert (%invert-token (copy-seq text) nil))
    (t text)))

;;; What a symbol names, as keywords, for the list and its order.
(defun %symbol-kinds (symbol)
  (let ((kinds nil))
    (when (find-class symbol nil) (push :class kinds))
    (cond ((keywordp symbol) (push :keyword kinds))
          ((constantp symbol) (push :constant kinds))
          ((boundp symbol) (push :variable kinds)))
    (cond ((special-operator-p symbol) (push :special-operator kinds))
          ((macro-function symbol) (push :macro kinds))
          ((fboundp symbol)
           (push (if (typep (fdefinition symbol) 'generic-function) :generic-function :function)
                 kinds)))
    kinds))

(defun %operator-kind-p (kinds)
  (or (member :function kinds) (member :generic-function kinds) (member :macro kinds)
      (member :special-operator kinds)))

(defun %variable-kind-p (kinds)
  (or (member :variable kinds) (member :constant kinds)))

;;; A name as it would be typed in PACKAGE: in lower case under the standard
;;; readtable, with bars only where the name needs them, and no package
;;; prefix, which the person typed already.
(defun %completion-text (symbol package)
  (let ((name (symbol-name symbol)))
    (if (and (eq (readtable-case *readtable*) :upcase) (%plain-name-p name 0 (length name)))
        (string-downcase name)
        (%printed-completion-text symbol package))))

;;; A name the printer would write as it is, but in lower case: upper-case
;;; letters, digits after the first character, and the usual punctuation of
;;; Lisp names. Most names are; the printer, which decides the rest, costs
;;; far more than this.
(defun %plain-name-p (name i n)
  (cond ((>= i n) (> n 0))
        ((let ((c (char name i)))
           (or (and (char<= #\A c) (char<= c #\Z))
               (and (> i 0) (char<= #\0 c) (char<= c #\9))
               (%position-of-char c "-*+/<>=!?%&$^~_" 0 15)))
         (%plain-name-p name (+ i 1) n))
        (t nil)))

(defun %printed-completion-text (symbol package)
  (let* ((*print-case* :downcase) (*print-escape* t) (*print-readably* nil)
         (*package* package)
         (printed (prin1-to-string symbol))
         (colon (%last-package-marker printed)))
    (if colon (subseq printed (+ colon 1)) printed)))

;;; The place of the last colon outside bars in a printed symbol, or nil.
(defun %last-package-marker (printed)
  (let ((in-bars nil) (found nil))
    (dotimes (i (length printed) found)
      (let ((c (char printed i)))
        (cond ((eq c #\|) (setq in-bars (not in-bars)))
              ((and (eq c #\:) (not in-bars)) (setq found i)))))))

;;; How many of the names that match are ranked. Past this many, the
;;; shortest are kept and the rest only counted: asking what every one of
;;; the 2,277 `%` names QUOKKA sees is, and sorting them, cost 28 million
;;; steps for a list that shows forty (#238). The exact name is always among
;;; the shortest, and one more character typed narrows the list.
(defvar %completion-rank-limit 200)

;;; The candidates for the token from TOKEN-START to CARET in TEXT, best
;;; first, each `(symbol text kinds)`, as four values: the candidates, where
;;; the name part of the token starts, after any package prefix, the longest
;;; beginning the texts of every name that matched share, and how many
;;; matched. Nil when the token is not a name that can be completed: one
;;; with an escape in it, or a package that is not there.
(defun %completions (text token-start caret package)
  (let ((token (subseq text token-start caret)))
    (when (and (> (length token) 0)
               (not (find-if (lambda (c) (member (%char-syntax c) '(:single-escape :multiple-escape)))
                             token)))
      (multiple-value-bind (scope where offset) (%completion-scope token package)
        (when (and scope (not (find #\: token :start offset)))
          (let* ((pattern (%case-fold (subseq token offset)))
                 (operator (and (> token-start 0)
                                (eq (get-macro-character (char text (- token-start 1))) #'%read-list)))
                 (matches (%matching-symbols scope where pattern))
                 (total (length matches))
                 (kept (if (> total %completion-rank-limit)
                           (%shortest-names matches %completion-rank-limit)
                           matches))
                 (candidates nil))
            (dolist (symbol kept)
              (let ((kinds (%symbol-kinds symbol)))
                (push (list symbol (%completion-text symbol where) kinds
                            (%completion-rank symbol kinds pattern operator))
                      candidates)))
            (setq candidates (sort candidates #'%completion-before-p))
            (values (mapcar (lambda (c) (subseq c 0 3)) candidates)
                    (+ token-start offset)
                    (%prefix-of-all (%common-prefix (mapcar #'second candidates))
                                    (if (eq kept matches) nil matches)
                                    (length pattern))
                    total)))))))

;;; The LIMIT names of SYMBOLS that are shortest, in one pass: each goes in
;;; a list by the length of its name, and the lists are taken shortest
;;; first. Sorting them all would cost what the cap saves.
(defun %shortest-names (symbols limit)
  (let ((by-length (make-array 64 :initial-element nil)) (longer nil) (kept nil) (count 0))
    (dolist (symbol symbols)
      (let ((n (length (symbol-name symbol))))
        (if (< n 64)
            (setf (svref by-length n) (cons symbol (aref by-length n)))
            (push symbol longer))))
    (dotimes (n 64)
      (dolist (symbol (aref by-length n))
        (when (>= count limit) (return-from %shortest-names kept))
        (push symbol kept)
        (setq count (+ count 1))))
    (dolist (symbol longer kept)
      (when (>= count limit) (return kept))
      (push symbol kept)
      (setq count (+ count 1)))))

;;; PREFIX, the beginning the ranked candidates' texts share, cut to what
;;; every one of OTHERS, the names that matched and were not ranked, shares
;;; too: the part of it that reads as the beginning of each name. Typing it
;;; must leave every name that matched still matching. Once it is no longer
;;; than what was typed, TYPED, it can insert nothing, and the rest need not
;;; be asked.
(defun %prefix-of-all (prefix others typed)
  (let ((read (%case-fold prefix)) (end (length prefix)))
    (dolist (symbol others (subseq prefix 0 end))
      (when (<= end typed) (return (subseq prefix 0 end)))
      (let ((name (symbol-name symbol)))
        (setq end (min end (or (mismatch read name :end1 end) end)))))))

;;; Where to look for TOKEN's name, as three values: `:accessible`,
;;; `:external` or `:present`, the package, and where the name starts.
(defun %completion-scope (token package)
  (let ((colon (position #\: token)))
    (cond ((null colon) (values :accessible package 0))
          ((eq colon 0)
           (values :external (find-package "KEYWORD")
                   (if (and (> (length token) 1) (eq (char token 1) #\:)) 2 1)))
          (t (let ((home (find-package (%case-fold (subseq token 0 colon)))))
               (cond ((null home) nil)
                     ((and (< (+ colon 1) (length token)) (eq (char token (+ colon 1)) #\:))
                      (values :accessible home (+ colon 2)))
                     (t (values :external home (+ colon 1)))))))))

;;; Each symbol is listed once: a package's present and inherited symbols
;;; are apart, as its externals and internals are.
(defun %matching-symbols (scope package pattern)
  (let ((found nil))
    ;; What `do-external-symbols` and `do-symbols` expand into: both are
    ;; defined in `packages.lisp`, the library's last file, after this one.
    (dolist (symbol (if (eq scope :external)
                        (%external-symbols (%the-package package))
                        (%accessible-symbols package)))
      (when (%compound-match-p pattern (symbol-name symbol))
        (push symbol found)))
    found))

;;; The exact name first; then, right after an open parenthesis, functions,
;;; macros and special operators, and elsewhere variables and constants;
;;; then the rest. Nothing is left out because of where the caret is, since
;;; one name may be both (Common Lisp is a Lisp-2): position only orders.
(defun %completion-rank (symbol kinds pattern operator)
  (cond ((string= (symbol-name symbol) pattern) 0)
        ((if operator (%operator-kind-p kinds) (%variable-kind-p kinds)) 1)
        (kinds 2)
        (t 3)))

;;; By rank, then the shorter name, then alphabetically.
(defun %completion-before-p (a b)
  (let ((ra (fourth a)) (rb (fourth b)))
    (cond ((< ra rb) t)
          ((> ra rb) nil)
          (t (let ((la (length (second a))) (lb (length (second b))))
               (cond ((< la lb) t)
                     ((> la lb) nil)
                     (t (string< (second a) (second b)))))))))

;;; The longest beginning all of STRINGS share.
(defun %common-prefix (strings)
  (let ((first (car strings)))
    (if (null first)
        ""
        (let ((end (length first)))
          (dolist (s (cdr strings))
            (setq end (min end (or (mismatch first s :end1 end) end))))
          (subseq first 0 end)))))

;;; The token that ends at CARET, or nil.
(defun %editor-token-before (text caret)
  (let ((span (%editor-token-at text caret)))
    (and span (< (car span) caret) span)))

;;; Tab in EDITOR: complete the name before the caret. Whether there was a
;;; name to complete.
(defun %complete-name (editor)
  (let* ((text (editor-text editor))
         (caret (min (editor-start editor) (length text)))
         (span (and (eql (editor-start editor) (editor-end editor))
                    (%editor-token-before text caret))))
    (when span
      (multiple-value-bind (candidates name-start prefix total)
          (%completions text (car span) caret (editor-package editor))
        (when candidates
          (let ((typed (subseq text name-start caret)))
            (cond ((eql total 1)
                   (%insert-completion editor name-start caret (second (car candidates))))
                  ((and (> (length prefix) (length typed))
                        (string-equal typed prefix :end2 (length typed)))
                   (%insert-completion editor name-start caret prefix))
                  (t (%show-completions editor candidates name-start (car span) 0 total)))))
        t))))

(defun %insert-completion (editor name-start caret text)
  (replace-editor-text editor name-start caret text))

;;; Show CANDIDATES under the name in EDITOR, SELECTED chosen, of TOTAL
;;; names that matched. The list is made again on every change: it is a few
;;; dozen rows, and one way of drawing it is simpler than two.
(defun %show-completions (editor candidates name-start token-start selected total)
  (let ((viewer (record-viewer-of editor))
        (state %open-completion))
    (when viewer
      (if (and state (eq (completion-state-editor state) editor))
          (remove-record (completion-state-record state))
          (progn
            (%close-completion)
            (setq state (%make-completion-state :editor editor
                                                :keys (record-property editor :keys)))
            (setq %open-completion state)
            ;; While the list is open, its keys are the editor's: Up and
            ;; Down choose, Enter or Tab accept, Escape closes.
            (setf (record-property editor :keys)
                  (append '("ArrowUp" "ArrowDown" "Escape" "Enter") (completion-state-keys state)))))
      (setf (completion-state-candidates state) candidates
            (completion-state-total state) total
            (completion-state-selected state) selected
            (completion-state-name-start state) name-start
            (completion-state-token-start state) token-start)
      (let ((record (%completion-list editor candidates name-start selected total)))
        (setf (completion-state-record state) record)
        (add-record (viewer-tile viewer) record)))))

(defun %completion-list (editor candidates name-start selected total)
  (let ((%record-drawer nil)
        (record (make-instance 'completion-record
                               :properties (list :anchor (list (record-id editor) name-start))))
        (i 0))
    (dolist (candidate candidates)
      (when (>= i %completion-limit)
        (add-record record (%dim-line (format nil "… ~D more" (- total i))))
        (return))
      (let ((row (make-instance 'presentation-record
                                :object (first candidate) :type 'symbol
                                :properties (if (eq i selected) (list :selected t) nil)))
            (name (make-text-record)))
        (%extend-text name (second candidate) 0 (length (second candidate)))
        (add-record row name)
        (when (third candidate)
          (let ((kinds (make-text-record :ink +dim+))
                (text (format nil "  ~(~{~A~^, ~}~)" (mapcar #'%kind-name (third candidate)))))
            (%extend-text kinds text 0 (length text))
            (add-record row kinds)))
        (add-record record row))
      (setq i (+ i 1)))
    (let ((lambda-list (%name-lambda-list (first (nth selected candidates)))))
      (when lambda-list
        (add-record record (%dim-line lambda-list))))
    record))

(defun %kind-name (kind)
  (substitute #\Space #\- (symbol-name kind)))

(defun %dim-line (text)
  (let ((block (make-block-record :ink +dim+ :style (make-text-style :fixed nil :small)))
        (run (make-text-record)))
    (%extend-text run text 0 (length text))
    (add-record block run)
    block))

;;; A function's or macro's lambda list as text, `(member item list &key key
;;; test test-not)`, or nil: from a generic function itself, or from the
;;; definition's form, which the system's own definitions keep as text
;;; since #151. A primitive has no definition and shows none.
(defun %name-lambda-list (symbol)
  (let ((list (ignore-errors (%lambda-list-of symbol))))
    (and (consp list)
         (let ((out (make-string-output-stream)))
           (write-char #\( out)
           (write-string (string-downcase (symbol-name symbol)) out)
           (dolist (part (car list))
             (write-char #\Space out)
             (%write-lambda-list-part part out 0))
           (write-char #\) out)
           (get-output-stream-string out)))))

;;; A lambda list's names without their packages: `&key key test`, never
;;; `quokka::key`. A default form is printed as it is, shortened.
(defun %write-lambda-list-part (part out depth)
  (cond ((symbolp part) (write-string (string-downcase (symbol-name part)) out))
        ((and (consp part) (< depth 2))
         (write-char #\( out)
         (do ((rest part (cdr rest)) (first t nil))
             ((atom rest)
              (when rest (write-string " . " out) (%write-lambda-list-part rest out (+ depth 1))))
           (unless first (write-char #\Space out))
           (%write-lambda-list-part (car rest) out (+ depth 1)))
         (write-char #\) out))
        (t (let ((*print-length* 3) (*print-level* 2) (*print-case* :downcase))
             (prin1 part out)))))

(defun %lambda-list-of (symbol)
  (cond ((and (fboundp symbol) (not (macro-function symbol)) (not (special-operator-p symbol))
              (typep (fdefinition symbol) 'generic-function))
         (list (%gf-lambda-list (fdefinition symbol))))
        ((or (macro-function symbol) (fboundp symbol))
         (let* ((definition (or (find-definition symbol (if (macro-function symbol) :macro :function))
                                (find-definition symbol :function)
                                (find-definition symbol :macro)))
                (form (and definition (definition-form definition))))
           (and (consp form) (consp (cdr form)) (consp (cddr form)) (listp (third form))
                (list (third form)))))
        (t nil)))

;;; Choose the next or the previous candidate.
(defun %move-completion (state step)
  (let* ((count (min (length (completion-state-candidates state)) %completion-limit))
         (selected (mod (+ (completion-state-selected state) step) count)))
    (%show-completions (completion-state-editor state) (completion-state-candidates state)
                       (completion-state-name-start state) (completion-state-token-start state)
                       selected (completion-state-total state))))

;;; Put the chosen candidate in place of what was typed, and close the list.
(defun %accept-completion (state &optional (index (completion-state-selected state)))
  (let* ((editor (completion-state-editor state))
         (candidate (nth index (completion-state-candidates state)))
         (caret (min (editor-start editor) (length (editor-text editor)))))
    (%close-completion)
    (when candidate
      (%insert-completion editor (completion-state-name-start state)
                          (max caret (completion-state-name-start state))
                          (second candidate)))))

(defun %close-completion ()
  (let ((state %open-completion))
    (when state
      (setq %open-completion nil)
      (remove-record (completion-state-record state))
      (setf (record-property (completion-state-editor state) :keys)
            (completion-state-keys state)))))

;;; The person typed on with the list open: it narrows to what still
;;; matches, and closes once nothing does or the caret has left the name.
(defun %completion-edited (editor)
  (let ((state %open-completion))
    (when (and state (eq (completion-state-editor state) editor))
      (let* ((text (editor-text editor))
             (caret (min (editor-start editor) (length text)))
             (span (%editor-token-before text caret)))
        (if (and span (eql (car span) (completion-state-token-start state)))
            (multiple-value-bind (candidates name-start prefix total)
                (%completions text (car span) caret (editor-package editor))
              (declare (ignore prefix))
              (if candidates
                  (%show-completions editor candidates name-start (car span) 0 total)
                  (%close-completion)))
            (%close-completion))))))

;;; ------------------------------------------------------------------------
;;; Events
;;;
;;; An open list takes its keys before the viewer (`%dispatch-event`), the
;;; one exception to the rule that the viewer is asked first (#242). Tab,
;;; Alt-. and a Cmd-click are the platform's in every Lisp editor, when the
;;; viewer does not use them.

;;; A key-press in EDITOR while its completion list is open. Whether the
;;; list used it; any key it does not use closes it.
(defun %completion-key (editor event)
  (let ((state %open-completion))
    (when (and state (eq (completion-state-editor state) editor))
      (let ((key (event-key event)))
        (cond ((equal key "ArrowDown") (%move-completion state 1) t)
              ((equal key "ArrowUp") (%move-completion state -1) t)
              ((and (or (equal key "Enter") (equal key "Tab")) (null (event-modifiers event)))
               (%accept-completion state) t)
              ((equal key "Escape") (%close-completion) t)
              (t (%close-completion) nil))))))

;;; A key-press or a point in an editor. Whether it was used.
(defun %editing-event (editor event)
  (cond ((null (editor-package editor)) nil)
        ((typep event 'editor-point) (%open-name-at editor (or (event-start event) 0)) t)
        ((not (typep event 'key-press)) nil)
        ((and (equal (event-key event) "Tab") (null (event-modifiers event)))
         (%complete-name editor)
         t)
        ;; By its place on the keyboard (Option-. on a Mac is `≥`), or by
        ;; the key, when the page could not say the place.
        ((and (equal (event-modifiers event) '(:alt))
              (or (eq (event-position event) :period) (equal (event-key event) ".")))
         (%open-name-at editor (editor-start editor))
         t)
        (t nil)))

;;; A press on a row of the open list accepts it. Whether it was one.
(defun %completion-pointer (event)
  (let ((state %open-completion))
    (when (and state (eql (event-button event) 0))
      (let ((row (do ((r (event-target event) (record-parent r)))
                     ((null r) nil)
                   (when (typep r 'presentation-record) (return r))
                   (when (eq r (completion-state-record state)) (return nil)))))
        (when (and row (eq (record-parent row) (completion-state-record state)))
          (%accept-completion state (position (presentation-object row)
                                              (completion-state-candidates state)
                                              :key #'first))
          t)))))

;;; Any press, click or key outside the list and its editor closes it.
(defun %close-completion-unless-in (target)
  (let ((state %open-completion))
    (when (and state
               (not (eq target (completion-state-editor state)))
               (not (do ((r target (record-parent r)))
                        ((null r) nil)
                      (when (eq r (completion-state-record state)) (return t)))))
      (%close-completion))))

;;; ------------------------------------------------------------------------
;;; A presentation dragged into an editor (#210)
;;;
;;; The tutorial's `(solve 3)` prints a list, and the list is a
;;; presentation: dragged into an editor, it is written into the text where
;;; it is dropped, as `prin1` writes it in the editor's package, so that it
;;; reads back as the same list. The page sends `(:drop :target editor
;;; :source record :start place)`, the place in characters. An object that
;;; has no readable printing comes out as `#<...>`, which the person sees
;;; and the reader would refuse; refusing the drop would hide why. CLIM
;;; finds what a drop does through drag-and-drop translators, one for each
;;; pair of presentation types; here an editor is the only target, and this
;;; is its rule. A presentation inside a drawing cannot be dragged yet: the
;;; browser drags only HTML elements, and a drawing is SVG.

(defun %drop (editor event)
  (let ((presentation (and (event-source event) (%presentation-around (event-source event)))))
    (if (and presentation (typep editor 'editor-record))
        (let* ((text (editor-text editor))
               (at (min (or (event-start event) (editor-start editor) (length text))
                        (length text)))
               (printed (let ((*package* (or (editor-package editor) *package*)))
                          (prin1-to-string (presentation-object presentation)))))
          (replace-editor-text editor at at (%spaced printed text at))
          (focus-record editor)
          t)
        nil)))

;;; PRINTED, to go into TEXT at AT, with a space on either side where it
;;; would otherwise run into a token: `(length` and `)` around a dropped
;;; list give `(length (1 2))`.
(defun %spaced (printed text at)
  (flet ((joins (c) (not (or (member c '(#\Space #\Tab #\Newline #\( #\) #\' #\`))))))
    (concatenate 'string
                 (if (and (> at 0) (joins (char text (- at 1)))) " " "")
                 printed
                 (if (and (< at (length text)) (joins (char text at))) " " ""))))
