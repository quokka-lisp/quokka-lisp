;;;; Output records (#138, phase 4 step D; docs/display.md, decisions 3 and 7).
;;;;
;;;; What a program writes to a viewer becomes **output records**: objects in
;;;; the world, in a tree for each viewer, each with a number that names it
;;;; to the page. The page never sees a record; it sees **messages** that
;;;; describe records and what changed in them, printed as S-expressions and
;;;; handed to the host with `%display` (`docs/display.md`, decision 1). This
;;;; file has the records, their styles and inks, the queue of messages and
;;;; the stream that turns what `format` writes into text records. It is the
;;;; lower half of the platform package `QUOKKA-UI`; `ui-viewers.lisp` is the
;;;; upper half.
;;;;
;;;; This is CLIM's design, the Common Lisp Interface Manager of 1991 and
;;;; McCLIM today: output recording streams that keep a history of records,
;;;; and a backend that draws records on whatever screen there is. CLIM's
;;;; backends are in Lisp and draw with X; ours is in the page and draws with
;;;; the DOM, so the records cross a boundary CLIM's never did, and each one
;;;; needs a name: its **identity**, a number never given to another record.

;;; ------------------------------------------------------------------------
;;; Records

(defvar %record-count 0)

;;; The next identity, taken atomically (#149): a listener form's process
;;; builds a drawing's records while the command loop makes its own, and a
;;; read and a write of `%record-count` could be interleaved. Begun at the
;;; old count, so a rebuilt world goes on counting.
(defvar %record-counter (vector %record-count))

(defun %next-record-id ()
  (let* ((old (aref %record-counter 0))
         (new (+ old 1)))
    (if (eq old (%compare-and-swap-svref %record-counter 0 old new))
        new
        (%next-record-id))))

;;; Every record has an identity, a parent once it is in a tree, properties
;;; the renderer is told (its style and ink, an editor's keys), an optional
;;; key that redisplay matches records by (`ui-viewers.lisp`), and the
;;; function that drew it (decision 7). `%shown` says what the page knows of
;;; it: nil, nothing; `:pending`, a message that will show it is queued; t,
;;; it is on the page.
;;; Who draws the records being made: `:find`, look on the stack
;;; (`%drawing-function`), or the answer itself. The platform binds it to
;;; nil while it draws a tile's frame or a menu, whose records no program
;;; drew: with no program's function on the stack, the walk looked at all
;;; sixty-four frames for each of their records (#169).
(defvar %record-drawer :find)

;;; The identity and the drawing function are initforms rather than an
;;; `:after` method on `initialize-instance`, which they were until #206:
;;; a class with no methods of its own on the initialization protocol is
;;; *plain*, and `make-instance` of a plain class skips three generic
;;; dispatches (#163). A viewer makes a few dozen records at every
;;; redisplay, and the method made each one cost three times as much.
(defclass output-record ()
  ((id :initform (%next-record-id))
   (parent :initform nil)
   (properties :initform nil :initarg :properties)
   (key :initform nil :initarg :key)
   (drawn-by :initform (if (eq %record-drawer :find) (%drawing-function) %record-drawer)
             :initarg :drawn-by :accessor record-drawn-by)
   (%shown :initform nil)
   ;; True while a change to its text is queued, so that it is queued once.
   (%noted :initform nil)))

;;; The slots the platform reads on every record, in every redraw, are read
;;; by their place in the slot vector, after checking that the instance's
;;; wrapper names that slot there; a record class that lays its slots out
;;; otherwise, as one listing a mixin after a record class could, takes
;;; `slot-value`. These were accessors, generic functions, and a redraw
;;; calls them a thousand times on a dozen record classes in turn, which
;;; missed the inline cache nearly every time and was the largest part of
;;; what a key at the Tower of Hanoi cost (#169).
(defmacro %record-slot (record place name)
  (let ((r (gensym "RECORD")))
    `(let ((,r ,record))
       (if (eq (aref (%wrapper-slot-names (%instance-wrapper ,r)) ,place) ',name)
           (aref (%instance-slots ,r) ,place)
           (slot-value ,r ',name)))))

(defmacro %set-record-slot (record place name value)
  (let ((r (gensym "RECORD")) (v (gensym "VALUE")))
    `(let ((,r ,record) (,v ,value))
       (if (eq (aref (%wrapper-slot-names (%instance-wrapper ,r)) ,place) ',name)
           (setf (aref (%instance-slots ,r) ,place) ,v)
           (setf (slot-value ,r ',name) ,v)))))

(defun record-id (record) (%record-slot record 0 id))
(defun record-parent (record) (%record-slot record 1 parent))
(defun %set-record-parent (record value) (%set-record-slot record 1 parent value))
(defsetf record-parent %set-record-parent)
(defun record-properties (record) (%record-slot record 2 properties))
(defun %set-record-properties (record value) (%set-record-slot record 2 properties value))
(defsetf record-properties %set-record-properties)
(defun record-key (record) (%record-slot record 3 key))
(defun %record-shown (record) (%record-slot record 5 %shown))
(defun %set-record-shown (record value) (%set-record-slot record 5 %shown value))
(defsetf %record-shown %set-record-shown)
(defun %record-noted (record) (%record-slot record 6 %noted))
(defun %set-record-noted (record value) (%set-record-slot record 6 %noted value))
(defsetf %record-noted %set-record-noted)

;;; The kind of node the renderer draws for a record (decision 3).
(defgeneric record-kind (record))

;;; A run of text in one style. Its text grows as a stream writes to it.
(defclass text-record (output-record)
  ((text :initform (%make-growable-vector 16 t) :reader record-text)
   ;; How many characters of the text the page has, or nil when that is
   ;; not known and the whole text must be sent: a flush sends what was
   ;; written since the last one, not everything again (#166).
   (%sent :initform nil :accessor %text-sent)))
(defmethod record-kind ((record text-record)) :text)

;;; A record with children, kept in order in an adjustable vector.
(defclass container-record (output-record)
  ((children :initform (%make-growable-vector 4))))

(defun %record-children (record) (%record-slot record 7 children))

(defun record-children (record)
  (let ((children (%record-children record))
        (list nil))
    (do ((i (- (length children) 1) (- i 1)))
        ((< i 0) list)
      (push (aref children i) list))))

;;; Children stacked downwards; text inside keeps its line breaks.
(defclass block-record (container-record) ())
(defmethod record-kind ((record block-record)) :block)

;;; Text the person edits in place (decision 5). The browser edits it and
;;; reports every change as an `:edit` event; the record keeps what the
;;; browser shows, and the selection. Its key table is in its properties.
(defclass editor-record (output-record)
  ((text :initform "" :initarg :text :accessor editor-text)
   (start :initform 0 :accessor editor-start)
   (end :initform 0 :accessor editor-end)
   ;; What the page last reported, `(number . text)`, which its next report
   ;; says the change from (`%reported-text`); nil before the first.
   (reported :initform nil :accessor %editor-reported)
   ;; The package its names are read in, for an editor that holds Lisp; nil
   ;; for one that holds anything else. A Lisp editor completes names, opens
   ;; them, and has its delimiters marked (`ui-editing.lisp`, step H).
   (package :initform nil :initarg :package :accessor editor-package)))
(defmethod record-kind ((record editor-record)) :editor)

;;; A viewer's area in the layout, holding its contents.
(defclass viewer-record (container-record) ())
(defmethod record-kind ((record viewer-record)) :viewer)

(defun make-text-record (&rest properties)
  (make-instance 'text-record :properties properties))
(defun make-block-record (&rest properties)
  (make-instance 'block-record :properties properties))

;;; A record's property, and changing one: the page is told.
(defun record-property (record name)
  (getf (record-properties record) name))

;;; A record on the page is changed in the command loop, and a form's
;;; thread that changes one is taken there (#234); one not on the page,
;;; being built, is the builder's to change where it is.
(defun %set-record-property (record name value)
  (if (and (%record-shown record) (not (%process-main-p (%current-process))))
      (call-in-command-loop (lambda () (%set-record-property record name value)))
      (progn (setf (getf (record-properties record) name) value)
             (%note-change record (list :set name))
             value)))

(defsetf record-property %set-record-property)

;;; ------------------------------------------------------------------------
;;; The code that drew it (decision 7)
;;;
;;; Phase 5 offers "Show the code that drew this" on any output, so each
;;; record keeps the function that made it: the innermost function on the
;;; stack that is not part of the output machinery. A function belongs to
;;; the machinery when its name is in the standard's package or one of
;;; Quokka's own system packages; the environment's `QUOKKA-ENV`, and every
;;; program's package, are not machinery, so the listener's prompt names
;;; `listener-prompt` and a line `dump-db` printed names `dump-db`. Frames
;;; are read one at a time by `%frame-callee`, which conses nothing; a
;;; record is made per run of text, not per character, and the first
;;; outside function is usually a few frames out.

(defvar %machinery-package-names
  '("COMMON-LISP" "KEYWORD" "QUOKKA" "QUOKKA-GRAY" "QUOKKA-UI" "QUOKKA-MOP"
    "QUOKKA-DEBUG" "QUOKKA-THREAD"))
(defvar %machinery-packages nil)

;;; Asked for every record made, so written lean: a function that calls
;;; itself, not a `do` (fifty steps to enter, #161), and `%member-eq`, not
;;; `member`, whose keywords cost more than the search (#169).
(defun %drawing-function () (%drawing-function-from 1))

(defun %drawing-function-from (i)
  (if (> i 64)
      nil
      (let ((callee (%frame-callee i)))
        (cond ((null callee) nil)
              ((%drawing-function-p callee) callee)
              (t (%drawing-function-from (+ i 1)))))))

;;; Is CALLEE a function a person wrote or can browse: one named by a symbol
;;; outside the machinery? A generic function itself does not count, since
;;; the method below it on the stack is the code that drew. Local and
;;; anonymous functions do not: the function they are inside is the
;;; definition to show.
(defun %drawing-function-p (callee)
  (and (not (%funcallable-instance-p callee))
       (let ((name (%function-name callee)))
         ;; Most names are symbols, and the walk asks for every frame: the
         ;; table is read here, with no call for those.
         (if (symbolp name)
             (and name
                  (multiple-value-bind (answer found) (gethash name %drawing-names)
                    (if found answer (%drawing-symbol-p name))))
             (%drawing-compound-name-p name)))))

(defun %drawing-symbol-p (symbol)
  (multiple-value-bind (answer found) (gethash symbol %drawing-names)
    (if found
        answer
        (setf (gethash symbol %drawing-names) (%names-drawing-function-p symbol)))))

;;; A `(setf name)` function counts by its name. A method counts when its
;;; generic function does, and also when it is a method on one of the
;;; system's generic functions specialised on one of the program's
;;; classes: the Tower of Hanoi's `display-viewer` method on `hanoi-viewer`
;;; is the code that drew the puzzle, and counting it by `display-viewer`
;;; alone made every record it drew name nothing (#243). The exception is a
;;; Gray stream's method, which is how text arrives on a stream, not what
;;; the text says (decision 7 in `docs/display.md`).
(defun %drawing-compound-name-p (name)
  (cond ((not (consp name)) nil)
        ((eq (car name) 'setf)
         (and (consp (cdr name)) (symbolp (cadr name)) (cadr name) (%drawing-symbol-p (cadr name))))
        ((and (eq (car name) :method) (consp (cdr name)))
         (let ((symbol (%drawing-name-symbol (cadr name))))
           (and symbol
                (let ((how (%drawing-method-kind symbol)))
                  (if (eq how :specializers)
                      (%program-specializer-p (%method-name-specializers (cddr name)))
                      how)))))
        (t nil)))

;;; How a method of the generic function named SYMBOL counts, kept for each
;;; name as `%drawing-names` keeps a function's: t, the program's; nil,
;;; never (a Gray stream's); or `:specializers`, by its specializers. Asked
;;; for every method on the stack of every record's walk, so the package's
;;; name is compared once (#243).
(defvar %drawing-method-kinds (make-hash-table :test 'eq))

(defun %drawing-method-kind (symbol)
  (multiple-value-bind (answer found) (gethash symbol %drawing-method-kinds)
    (if found
        answer
        (setf (gethash symbol %drawing-method-kinds)
              (cond ((%drawing-symbol-p symbol) t)
                    ((and (symbol-package symbol)
                          (string= (package-name (symbol-package symbol)) "QUOKKA-GRAY"))
                     nil)
                    (t :specializers))))))

;;; The specializers in a method's name, its last element: REST is what
;;; follows the generic function's name. Not `last`, a library function
;;; that parses its optional count, on a path that runs for every method on
;;; the stack.
(defun %method-name-specializers (rest)
  (if (consp (cdr rest)) (%method-name-specializers (cdr rest)) (car rest)))

;;; Does a method's list of specializers name one of the program's
;;; classes? An `(eql object)` specializer names none.
(defun %program-specializer-p (specializers)
  (and (consp specializers)
       (or (and (car specializers) (symbolp (car specializers))
                (%drawing-symbol-p (car specializers)))
           (%program-specializer-p (cdr specializers)))))

;;; Whether a function named SYMBOL can be the one that drew, kept for each
;;; name: it is asked for every frame of every record's walk, and depends
;;; only on the name's package (#169).
(defvar %drawing-names (make-hash-table :test 'eq))

(defun %names-drawing-function-p (symbol)
  (let ((package (symbol-package symbol)))
    (and package
         (not (%member-eq package
                          (or %machinery-packages
                              (setq %machinery-packages
                                    (remove nil (mapcar #'find-package
                                                        %machinery-package-names)))))))))

(defun %drawing-name-symbol (name)
  (cond ((null name) nil)
        ((symbolp name) name)
        ((and (consp name) (eq (car name) 'setf) (consp (cdr name))) (cadr name))
        ((and (consp name) (eq (car name) :method) (consp (cdr name)))
         (%drawing-name-symbol (cadr name)))
        (t nil)))

;;; ------------------------------------------------------------------------
;;; Text styles and inks (design, *Styles, not CSS*)
;;;
;;; A text style is CLIM's: a family (`:fixed`, `:sans`, `:serif`), a face
;;; (`:roman`, `:bold`, `:italic`, `:bold-italic`) and a size (`:small`,
;;; `:normal`, `:large`, `:huge`), any of them nil for "as around it". An
;;; ink is a name the theme gives a colour to (`:ink`, `:dim`, `:accent`,
;;; `:error`, `:success`, `:warning`, and the palette's `:coral`, `:amber`,
;;; `:teal`, `:blue`, `:purple`, `:pink`), so that a dark theme can make
;;; it darker. Neither is ever CSS: the renderer turns both into classes.

(defun make-text-style (family face size) (list family face size))
(defun text-style-family (style) (first style))
(defun text-style-face (style) (second style))
(defun text-style-size (style) (third style))

(defvar *default-text-style* (make-text-style nil nil nil))

(defconstant +ink+ :ink)
(defconstant +dim+ :dim)
(defconstant +accent+ :accent)
;;; What stands behind a picture's subject and is not it: a base, a peg, an
;;; axis, a grid. Quieter than `+ink+`, and not a colour with a name.
(defconstant +structure+ :structure)
(defconstant +error+ :error)
;;; How a Lisp editor marks delimiters (#202, `ui-editing.lisp`).
(defconstant +unmatched+ :unmatched)
(defconstant +matched+ :matched)
(defconstant +success+ :success)
(defconstant +warning+ :warning)
(defconstant +coral+ :coral)
(defconstant +amber+ :amber)
(defconstant +teal+ :teal)
(defconstant +blue+ :blue)
(defconstant +purple+ :purple)
(defconstant +pink+ :pink)

;;; ------------------------------------------------------------------------
;;; Trees, and the messages that follow them
;;;
;;; Changing a record that is on the page queues a note of the change; the
;;; notes become messages when the queue is flushed, and each message is
;;; written from the record as it is *then*. So a text record appended and
;;; then written to a hundred times before the flush is sent once, with all
;;; its text, and a record whose text changed many times is sent once, as
;;; it ends up. The queue is the world's, not a viewer's, so that one
;;; `%display` carries everything one command changed.

(defvar %display-queue nil)

;;; Only the command loop changes what is on the page (docs/display.md,
;;; decision 6). A change from another process was queued all the same:
;;; a form adding 4,000 text records to a viewer on the page from its
;;; thread, while keys were pressed, left 3,995 on the page, and the
;;; page's tree and the world's disagreed from the 3,138th on (#234). So it
;;; is refused, saying how to do it, before anything is changed: every
;;; function that changes a record asks first, when the record is on the
;;; page or on its way there. The functions a person calls take themselves
;;; to the command loop; this is what a forgotten one meets.
(defun %check-command-loop (what)
  (unless (%process-main-p (%current-process))
    (error "~A changes the page from a process that is not the command loop: do it in a function given to ~S or ~S."
           what 'post-to-command-loop 'call-in-command-loop)))

(defun %check-shown (record what)
  (when (%record-shown record) (%check-command-loop what)))

(defun %note-change (record note)
  (when (eq (%record-shown record) t)
    (cond ((eq (car note) :text)
           ;; One note per record per flush, however often it changes.
           (unless (%record-noted record)
             (setf (%record-noted record) t)
             (push (list :text record) %display-queue)))
          (t (push (cons (car note) (cons record (cdr note))) %display-queue)))))

;;; Records the page knows, by number, so that an event can name one
;;; (`find-record`). A record enters when it is sent (`record-node`) and
;;; leaves when it is taken away, as in the renderer's own map.
(defvar %shown-records (make-hash-table))

(defun find-record (id) (gethash id %shown-records))

;;; Mark RECORD and everything in it as on its way to the page, or, with
;;; nil, as gone from it.
(defun %mark-shown (record state)
  (setf (%record-shown record) state)
  (unless state (remhash (record-id record) %shown-records))
  (when (typep record 'container-record)
    (let ((children (%record-children record)))
      (dotimes (i (length children))
        (%mark-shown (aref children i) state)))))

;;; A child added to a parent on its way to the page is noted as `:add`;
;;; where it goes among the children the page already has is worked out
;;; when the queue is flushed (`%message`), from the tree as it is then, so
;;; that a record added and taken away again before the flush cannot throw
;;; the places of the others out.
(defun add-record (parent child)
  (%check-shown parent "Adding a record")
  (setf (record-parent child) parent)
  (vector-push-extend child (%record-children parent))
  (%note-added parent child)
  child)

(defun insert-record (parent child index)
  (%check-shown parent "Adding a record")
  (let* ((children (%record-children parent))
         (count (length children)))
    (setf (record-parent child) parent)
    (vector-push-extend child children)
    (do ((i count (- i 1)))
        ((<= i index))
      (setf (aref children i) (aref children (- i 1))))
    (setf (aref children index) child)
    (%note-added parent child)
    child))

(defun %note-added (parent child)
  (when (%record-shown parent)
    (%mark-shown child :pending)
    (push (list :add parent child) %display-queue)))

;;; Is RECORD ANCESTOR, or inside it? What closes a menu, a question or
;;; a list of names asks of a press: one inside it leaves it open.
(defun %record-within-p (record ancestor)
  (cond ((null record) nil)
        ((eq record ancestor) t)
        (t (%record-within-p (record-parent record) ancestor))))

(defun remove-record (record)
  (%check-shown record "Removing a record")
  (let ((parent (record-parent record)))
    (when parent
      (let* ((children (%record-children parent))
             (at (position record children)))
        (when at
          (do ((i at (+ i 1)))
              ((>= i (- (length children) 1)))
            (setf (aref children i) (aref children (+ i 1))))
          (decf (fill-pointer children))))
      (setf (record-parent record) nil)
      (case (%record-shown record)
        ((t) (push (list :remove record) %display-queue))
        ;; Not on the page yet, but perhaps queued to replace one that is:
        ;; that one is to be taken away instead (review of #138).
        (:pending
         (setq %display-queue
               (mapcar (lambda (note)
                         (if (and (eq (car note) :replace) (eq (caddr note) record))
                             (list :remove (cadr note))
                             note))
                       %display-queue))))
      (%mark-shown record nil)))
  record)

;;; Put NEW where OLD is, in OLD's parent.
(defun replace-record (old new)
  (%check-shown old "Replacing a record")
  (let ((parent (record-parent old)))
    (when parent
      (let* ((children (%record-children parent))
             (at (position old children)))
        (setf (aref children at) new)
        (setf (record-parent new) parent)
        (setf (record-parent old) nil)
        (case (%record-shown old)
          ((t) (%mark-shown new :pending)
           (push (list :replace old new) %display-queue))
          ;; Not on the page yet: the note that would have shown OLD shows
          ;; NEW instead. Only that note: one about OLD, or adding a record
          ;; into it, goes with it, since NEW is another record. A `subst`
          ;; over the whole queue moved children added to OLD into NEW
          ;; (#157).
          (:pending (%mark-shown new :pending)
           (setq %display-queue
                 (remove nil
                         (mapcar (lambda (note)
                                   (cond ((and (member (car note) '(:add :replace))
                                               (eq (third note) old))
                                          (list (car note) (second note) new))
                                         ((member old (cdr note)) nil)
                                         (t note)))
                                 %display-queue)))))
        (%mark-shown old nil)))
    new))

(defun clear-records (container)
  (dolist (child (record-children container))
    (remove-record child))
  container)

;;; Text added to a text record. The run is made long enough once and the
;;; characters stored: `vector-push-extend` for each one cost 3,300 steps a
;;; character (#166).
(defun %extend-text (record string start end)
  (%check-shown record "Writing text")
  (let* ((text (record-text record))
         (fill (fill-pointer text))
         (needed (+ fill (- end start)))
         (size (array-dimension text 0)))
    (when (> needed size)
      (adjust-array text (max needed (* 2 size))))
    (%set-fill text needed)
    (do ((i start (+ i 1))
         (j fill (+ j 1)))
        ((>= i end))
      (setf (aref text j) (char string i))))
  (%note-change record '(:text)))

;;; Give a text record other text: what redisplay does to a record it
;;; keeps. The page is sent all of it, since what it has is no beginning of
;;; this.
(defun %replace-text (record string)
  (%set-fill (record-text record) 0)
  (setf (%text-sent record) nil)
  (%extend-text record string 0 (length string)))

;;; A new text record holding TEXT, with PROPERTIES: what the platform
;;; makes for a title, a heading or a line of its own.
(defun %text-record (text &rest properties)
  (let ((record (apply #'make-text-record properties)))
    (%extend-text record text 0 (length text))
    record))

;;; The message for a text record whose text changed: the characters the
;;; page lacks, or all of them when what it has is not known.
(defun %text-message (record)
  (let* ((text (record-text record))
         (sent (%text-sent record))
         (count (length text)))
    (setf (%text-sent record) count)
    (cond ((null sent)
           (list :set (record-id record) :text (coerce text 'simple-string)))
          ((< sent count)
           (list :append-text (record-id record)
                 (coerce (subseq text sent count) 'simple-string)))
          (t nil))))

;;; Replace an editor's text, as the world sees it: the page is told only
;;; when NOTIFY, since an edit the page reported is already on it.
(defun set-editor-text (editor text &key (start (length text)) (end start) (notify t))
  (%check-shown editor "Changing an editor's text")
  (setf (editor-text editor) text
        (editor-start editor) start
        (editor-end editor) end)
  (when notify (%note-change editor (list :set :text text :start start :end end)))
  text)

;;; TEXT, a string, with STRING in place of the characters from START to END.
;;; `concatenate` is for any sequence and goes by elements: on a text of a
;;; hundred thousand characters it took half a second for each key (#309).
(defun %spliced-text (text start end string)
  (let* ((count (length text))
         (after (+ start (length string)))
         (new (%make-string (+ after (- count end)) #\Space)))
    (%copy-chars text 0 start new 0)
    (%copy-chars string 0 (length string) new start)
    (%copy-chars text end count new after)))

;;; Replace the characters from START to END of an editor's text with
;;; STRING, the caret after it, and tell the page as a change to that range
;;; rather than a whole new text. The page may have taken more typing since
;;; the event that caused this, a Tab or an Enter: a whole text would wipe
;;; that typing out, a change to a range applies on top of it. The message
;;; carries what the range held, so the page applies it only if the range
;;; still holds that, and it then sends the text it ends with as an edit,
;;; which brings the world's copy up to date (step H).
(defun replace-editor-text (editor start end string)
  (let ((text (editor-text editor)))
    (set-editor-text editor (%spliced-text text start end string)
                     :start (+ start (length string)) :notify nil)
    (%note-change editor (list :set :edit (list start end string (subseq text start end))))
    string))

;;; The record the caret is in, remembered so that a page shown afresh
;;; (`show-surface`) is told again.
(defvar %focused-record nil)

(defun focus-record (record)
  (if (and (%record-shown record) (not (%process-main-p (%current-process))))
      (call-in-command-loop (lambda () (focus-record record)))
      (progn (setq %focused-record record)
             (when (%record-shown record)
               (push (list :focus record) %display-queue))
             record)))

;;; ------------------------------------------------------------------------
;;; Nodes and messages, as the renderer reads them (docs/display.md,
;;; *Message reference*)

;;; RECORD as a node, `(kind id properties child...)`, and everything in it
;;; now on the page.
(defgeneric record-node (record))

;;; A record's properties as they cross to the page: only what the
;;; protocol carries (`docs/display.md`, decision 1), integers, floats,
;;; strings, keywords, nil and t, and proper lists of them; a ratio as a
;;; float, anything else, a circular list included, as its printed text.
(defun %public-properties (record)
  (mapcar #'%wire-value (record-properties record)))

(defun %wire-value (value)
  (%wire-value-at value 0))

;;; A value as the page can read it: numbers, strings, plain keywords, t and
;;; nil as they are, a ratio as a double, a proper list element by element,
;;; and anything else as the text it prints as. Nothing here may signal or
;;; run for ever, whatever a program put in a property: this runs inside a
;;; flush, which has emptied its queue by then (#192).
(defun %wire-value-at (value depth)
  (cond ((or (integerp value) (floatp value) (stringp value) (eq value t) (null value))
         value)
        ((keywordp value) (if (%plain-keyword-p value) value (symbol-name value)))
        ((realp value) (float value))
        ((and (consp value) (< depth 8) (%short-proper-list-p value))
         (let ((out nil))
           (dolist (item value (nreverse out))
             (push (%wire-value-at item (+ depth 1)) out))))
        (t (let ((*print-circle* t) (*print-level* 4) (*print-length* 16))
             (princ-to-string value)))))

;;; Does LIST end in nil within a thousand conses? Not `list-length`, which
;;; signals for a dotted list. For what the page sends and is sent, which
;;; must never run for ever; `specials.lisp`'s `%proper-list-p` takes a list
;;; of any length. This one had that name too, and since both are in
;;; `QUOKKA` it replaced the other for every caller, so `proclaim` refused
;;; a specifier of more than a thousand names (#255).
(defun %short-proper-list-p (list)
  (do ((rest list (cdr rest))
       (n 0 (+ n 1)))
      ((or (atom rest) (> n 1000)) (null rest))))

;;; Is KEYWORD's name one the page's reader takes as a single token? Its
;;; reader knows no `|...|`, so a name with a parenthesis, a quote or a
;;; space in it broke a whole batch of messages and left the page waiting
;;; for ever (#191). Such a keyword is sent as a string.
;;; Asked of every keyword in every message, and a keyword's name never
;;; changes, so each answer is kept (#169).
(defvar %plain-keywords (make-hash-table :test 'eq))

(defun %plain-keyword-p (keyword)
  (multiple-value-bind (answer found) (gethash keyword %plain-keywords)
    (if found
        answer
        (setf (gethash keyword %plain-keywords) (%compute-plain-keyword-p keyword)))))

(defun %compute-plain-keyword-p (keyword)
  (let* ((name (symbol-name keyword))
         (count (length name)))
    (and (> count 0)
         (do ((i 0 (+ i 1)))
             ((or (= i count)
                  (not (let ((c (char name i)))
                         (or (alphanumericp c) (eql c #\-) (eql c #\_) (eql c #\.)))))
              (= i count))))))

;;; The record is on the page from now on.
(defun %now-shown (record)
  (setf (%record-shown record) t)
  (setf (%record-noted record) nil)
  (setf (gethash (record-id record) %shown-records) record))

(defmethod record-node ((record output-record))
  (%now-shown record)
  (list (record-kind record) (record-id record) (%public-properties record)))

(defmethod record-node ((record text-record))
  (%now-shown record)
  (setf (%text-sent record) (length (record-text record)))
  (list :text (record-id record) (%public-properties record)
        (coerce (record-text record) 'simple-string)))

(defmethod record-node ((record container-record))
  (%now-shown record)
  (list* (record-kind record) (record-id record) (%public-properties record)
         (mapcar #'record-node (record-children record))))

(defmethod record-node ((record editor-record))
  (%now-shown record)
  ;; The page starts a new editor from this, and its first report is whole.
  (setf (%editor-reported record) nil)
  (list :editor (record-id record)
        (list* :text (editor-text record) :start (editor-start record)
               :end (editor-end record) (%public-properties record))))

;;; A queued note as a message, or nil if there is nothing left to say:
;;; a record taken away before the page saw it, say.
(defun %message (note)
  (let ((record (cadr note)))
    (case (car note)
      (:add (let ((child (caddr note)))
              (if (and (eq (%record-shown child) :pending) (eq (record-parent child) record))
                  (let ((before (%shown-sibling-after child)))
                    (if before
                        (list :insert (record-id record) (record-id before) (record-node child))
                        (list :append (record-id record) (record-node child))))
                  nil)))
      ;; A replacement puts a record on the page at a place no memo was
      ;; told of, so what the memos know is dropped.
      (:replace (setq %flush-memos nil)
       (if (eq (%record-shown (caddr note)) :pending)
           (list :replace (record-id record) (record-node (caddr note)))
           nil))
      (:remove (list :remove (record-id record)))
      (:text (setf (%record-noted record) nil)
       (if (eq (%record-shown record) t) (%text-message record) nil))
      (:set (if (eq (%record-shown record) t)
                (if (cddr note)
                    (if (cdddr note)
                        (list* :set (record-id record) (mapcar #'%wire-value (cddr note)))
                        (list :set (record-id record) (caddr note)
                              (%wire-value (record-property record (caddr note)))))
                    nil)
                nil))
      (:focus (if (%record-shown record) (list :focus (record-id record)) nil))
      (:thunk (setq %flush-memos nil) (funcall (caddr note)))
      (t nil))))

;;; The first sibling after CHILD that the page has: what it goes before.
;;;
;;; A program that writes a hundred lines adds a hundred children to one
;;; parent, and each is still waiting when the one before it is sent. Looked
;;; at one at a time, each would walk every sibling after it and find
;;; nothing: 400 new records took 327 million steps (#165). So a flush keeps
;;; a *memo* for each parent it sends children of, `(parent tail last)`:
;;; no child from index TAIL on is on the page (nil while nothing is known),
;;; and LAST is where the child before this one was, since the next is
;;; nearly always the one after it. A run of new children at the end of a
;;; parent is then walked once.
(defvar %flush-memos nil)

(defun %flush-memo (parent)
  (or (%assoc-eq parent %flush-memos)
      (let ((memo (list parent nil -1)))
        (push memo %flush-memos)
        memo)))

;;; Where CHILD is among CHILDREN, looking from place I towards the front.
;;; From the end, since a record is most often added at or near it: the
;;; listener puts each new entry just above its input, and `position` from
;;; the front made every round trip cost more than the one before (#169).
(defun %child-place (child children i)
  (cond ((< i 0) nil)
        ((eq (aref children i) child) i)
        (t (%child-place child children (- i 1)))))

(defun %shown-sibling-after (child)
  (let* ((parent (record-parent child))
         (children (%record-children parent))
         (memo (%flush-memo parent))
         (next (+ (caddr memo) 1))
         (at (if (and (< next (length children)) (eq (aref children next) child))
                 next
                 (%child-place child children (- (length children) 1))))
         (tail (or (cadr memo) (length children)))
         (found nil))
    (do ((i (+ at 1) (+ i 1)))
        ((or found (>= i tail)))
      (when (eq (%record-shown (aref children i)) t)
        (setq found (aref children i))))
    (setf (caddr memo) at)
    ;; Nothing after CHILD is on the page; CHILD itself is about to be.
    (unless found (setf (cadr memo) (+ at 1)))
    found))

;;; Queue a message that is not about one record, such as a layout, as a
;;; function that makes it when the queue is flushed.
(defun %queue-message (thunk)
  (push (list :thunk nil thunk) %display-queue))

;;; The messages queued since the last flush, in order.
(defun %take-messages ()
  (let ((notes (reverse %display-queue))
        (%flush-memos nil))
    (setq %display-queue nil)
    (remove nil (mapcar #'%message notes))))

;;; Send everything queued to the page, as one `%display`, written by
;;; `%wire-text`, so a binding of `*print-base*` or `*package*` in the
;;; program cannot change what the renderer reads.
(defun flush-display ()
  (when %display-queue (%check-command-loop "Sending what changed"))
  (let ((messages (%take-messages)))
    (when messages
      (%display (%wire-text messages)))
    messages))

;;; ------------------------------------------------------------------------
;;; Writing messages
;;;
;;; A message holds only what the protocol carries (`%wire-value`): integers,
;;; doubles, strings, plain keywords, t and nil, and lists of them. The
;;; printer wrote them, under `with-standard-io-syntax`, and three small
;;; messages cost three milliseconds, as much as everything else a key at
;;; the Hanoi viewer did but the redrawing (#169). This writes just those
;;; kinds, the way the printer did, into pieces that are joined once at the
;;; end; anything else is left to the printer.

(defun %wire-text (value)
  (let ((pieces (%wire-pieces value nil)))
    (%join-pieces pieces t)))

;;; VALUE's text as strings consed onto PIECES, last first.
(defun %wire-pieces (value pieces)
  (cond ((null value) (cons "NIL" pieces))
        ((eq value t) (cons "T" pieces))
        ((consp value) (cons ")" (%wire-list-pieces value (cons "(" pieces) t)))
        ((%fixnump value) (cons (%fixnum-text value) pieces))
        ((stringp value) (%wire-string-pieces value pieces))
        ((and (keywordp value) (%plain-keyword-p value))
         (cons (symbol-name value) (cons ":" pieces)))
        ((floatp value) (cons (%double-text value) pieces))
        (t (cons (with-standard-io-syntax
                   (let ((*print-readably* nil)) (prin1-to-string value)))
                 pieces))))

(defun %wire-list-pieces (list pieces first)
  (cond ((null list) pieces)
        ((atom list) (%wire-pieces list (cons " . " pieces)))
        (t (%wire-list-pieces (cdr list)
                              (%wire-pieces (car list) (if first pieces (cons " " pieces)))
                              nil))))

;;; A string between double quotes, a backslash before each `"` and `\`.
(defun %wire-string-pieces (string pieces)
  (let ((count (length string)))
    (if (or (%position-of-char #\" string 0 count) (%position-of-char #\\ string 0 count))
        (let ((out (make-string-output-stream)))
          (dotimes (i count)
            (let ((c (char string i)))
              (when (or (eq c #\") (eq c #\\)) (write-char #\\ out))
              (write-char c out)))
          (cons "\"" (cons (get-output-stream-string out) (cons "\"" pieces))))
        (cons "\"" (cons string (cons "\"" pieces))))))

;;; A fixnum in decimal.
(defun %fixnum-text (n)
  (if (eq n 0)
      "0"
      (let* ((negative (< n 0))
             (magnitude (if negative (- n) n))
             (count (+ (%decimal-digits magnitude 0) (if negative 1 0)))
             (text (%make-string count #\0)))
        (%fill-decimal text magnitude (- count 1))
        (when negative (setf (char text 0) #\-))
        text)))

(defun %decimal-digits (n count)
  (if (eq n 0) count (%decimal-digits (%quotient n 10) (+ count 1))))

(defun %fill-decimal (text n at)
  (unless (eq n 0)
    (setf (char text at) (code-char (+ 48 (rem n 10))))
    (%fill-decimal text (%quotient n 10) (- at 1))))

;;; A double as the printer writes one under the standard syntax for
;;; ordinary sizes, `19.5`, `0.25`, `88.0`, from its shortest digits;
;;; very large or small ones in the page's exponent form, `1.5e30`.
(defun %double-text (double)
  (multiple-value-bind (digits exponent) (%float-digits double)
    (let ((sign (if (minusp (float-sign double)) "-" ""))
          (count (length digits)))
      (cond ((or (> exponent 20) (< exponent -7))
             (concatenate 'string sign (subseq digits 0 1) "."
                          (if (> count 1) (subseq digits 1) "0")
                          "e" (%fixnum-text exponent)))
            ((>= exponent (- count 1))
             (concatenate 'string sign digits
                          (make-string (- exponent (- count 1)) :initial-element #\0) ".0"))
            ((>= exponent 0)
             (concatenate 'string sign (subseq digits 0 (+ exponent 1)) "."
                          (subseq digits (+ exponent 1))))
            (t (concatenate 'string sign "0."
                            (make-string (- (- exponent) 1) :initial-element #\0) digits))))))

;;; The pieces joined into one string, two at a time and then those two by
;;; two, so that each character is copied about log2(n) times and not n.
;;; REVERSED says the pieces are last first. A pass conses each pair onto
;;; the front of what it has joined, so it leaves the pieces in the other
;;; order, and the next pass joins them the other way round: reversing the
;;; list after each pass was a twelfth of a listener round trip (#169).
(defun %join-pieces (pieces reversed)
  (cond ((null pieces) "")
        ((null (cdr pieces)) (car pieces))
        (t (%join-pieces (%join-pairs pieces nil reversed) (not reversed)))))

(defun %join-pairs (pieces joined reversed)
  (cond ((null pieces) joined)
        ((null (cdr pieces)) (cons (car pieces) joined))
        (t (%join-pairs (cddr pieces)
                        (cons (if reversed
                                  (%string-append (cadr pieces) (car pieces))
                                  (%string-append (car pieces) (cadr pieces)))
                              joined)
                        reversed))))

;;; ------------------------------------------------------------------------
;;; The recording stream
;;;
;;; A Gray stream (chapter 95) that turns what is written to it into text
;;; records at the end of a block. Writing in the same style as the last run
;;; extends it, so `(format stream "~D cards" 3)` is one record and not
;;; seven. Its style and ink are what `with-text-style` and `with-ink` bind.

(defclass record-stream (fundamental-character-output-stream)
  ((container :initarg :container :accessor stream-container)
   (current :initform nil :accessor %stream-current)
   (style :initform nil :accessor stream-text-style)
   (ink :initform nil :accessor stream-ink)
   (column :initform 0 :accessor %stream-column)))

(defun make-record-stream (container)
  (make-instance 'record-stream :container container))

;;; The text record to write to now: the last one, if it is still the
;;; container's last child and in the stream's style and ink; else a new one.
(defun %stream-run (stream)
  (let* ((current (%stream-current stream))
         (container (stream-container stream))
         (children (%record-children container))
         (count (length children)))
    (if (and current
             (> count 0)
             (eq (aref children (- count 1)) current)
             (%run-open-p current)
             (equal (record-property current :style) (stream-text-style stream))
             (eq (record-property current :ink) (stream-ink stream)))
        current
        (let ((run (make-instance 'text-record
                                  :properties (%style-properties stream))))
          (add-record container run)
          (setf (%stream-current stream) run)))))

;;; May more be written to RUN? Not once it holds `%run-limit` characters
;;; and ends at the end of a line: the next line starts a run of its own.
;;; A transcript of a hundred thousand lines is then some hundreds of text
;;; nodes on the page and not one, and each is a message of bounded size.
(defvar %run-limit 4000)

(defun %run-open-p (run)
  (let* ((text (record-text run))
         (count (length text)))
    (or (< count %run-limit)
        (not (eql (char text (- count 1)) #\Newline)))))

(defun %style-properties (stream)
  (let ((style (stream-text-style stream))
        (ink (stream-ink stream)))
    (append (if style (list :style style) nil)
            (if ink (list :ink ink) nil))))

(defmethod stream-write-char ((stream record-stream) char)
  (let ((string (make-string 1 :initial-element char)))
    (stream-write-string stream string 0 1))
  char)

(defmethod stream-write-string ((stream record-stream) string &optional (start 0) end)
  (let ((end (or end (length string))))
    (when (< start end)
      (%extend-text (%stream-run stream) string start end)
      (let ((newline (position #\Newline string :start start :end end :from-end t)))
        (setf (%stream-column stream)
              (if newline (- end newline 1) (+ (%stream-column stream) (- end start)))))))
  string)

(defmethod stream-line-column ((stream record-stream)) (%stream-column stream))

;;; Text written in BODY to STREAM (t or nil: `*standard-output*`) is in
;;; STYLE, a list `(family face size)`, CLIM's `with-text-style`; and with
;;; `with-ink`, in a theme's ink. Outside a record stream they do nothing.
(defmacro with-text-style ((stream style) &body body)
  `(%call-with-stream-option ,stream 'style ,style (lambda () ,@body)))

(defmacro with-ink ((stream ink) &body body)
  `(%call-with-stream-option ,stream 'ink ,ink (lambda () ,@body)))

(defun %call-with-stream-option (stream slot value thunk)
  (let ((stream (if (member stream '(t nil)) *standard-output* stream)))
    (if (typep stream 'record-stream)
        (let ((old (slot-value stream slot)))
          (setf (slot-value stream slot) value)
          (unwind-protect (funcall thunk)
            (setf (slot-value stream slot) old)))
        (funcall thunk))))
