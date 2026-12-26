;;;; kept-data.lisp — what an exported application keeps (phase 7 step F3,
;;;; #344; docs/design.md, *Exporting an application*)
;;;;
;;;; An exported page starts from the world in its file each time it is
;;;; opened. What its user does is kept beside it, in the browser's storage,
;;;; and it is data only: the objects in the application's journalled stores.
;;;; The page may be replaced by a newer version of the application, and the
;;;; data must then be read by a world that did not write it.
;;;;
;;;; That is why the journal of `stores.lisp` is not used. Its entries say
;;;; what was done, "set this slot of object 7 of store 2", "undo the last
;;;; change", and can only be done again in the world they were done in.
;;;; Here the page is given, at the end of each transaction, every object the
;;;; transaction touched as it is now: a **row**, its class and its slots.
;;;; The last row of each object is all there is to keep. A database's log
;;;; calls such a row an *after-image*.
;;;;
;;;; A row is found again by the store's name, or that of the variable that
;;;; holds the store, and by the object's number in it. The objects the
;;;; program's own files put in a store are numbered from 1, and those its
;;;; user makes from `%first-kept-number`, so that a newer version's third
;;;; level is never taken for the user's third card. An object of the files
;;;; has a row only if the user changed it, or removed it: the others are
;;;; the program's, and a newer version brings its own.
;;;;
;;;; A row this version cannot read, because its class is gone or it refers
;;;; to an object that is, is left where it is and counted. The next version
;;;; may read it. An object that was removed leaves an empty row, which says so
;;;; and keeps its number from being given again: a reference to it is not one
;;;; that cannot be read, it is nil, or gone from a list of such objects. One
;;;; that was moved, out of a store and back or into another, leaves the place
;;;; it has now, as a copying collector leaves a forwarding pointer.

;;; The number of the first object that is not from the program's files.
(defvar %first-kept-number 1000001)

;;; True while the page keeps what the stores hold; whether the rows were
;;; taken up, which happens once in a world, `:begun` until it is done; and
;;; whether the page was told that something is not kept.
(defvar %keeping nil)
(defvar %kept-taken-up nil)
(defvar %said-not-all nil)

;;; The slots an object's row has and its class has not, as the row has them:
;;; another version's, which this one gives back whenever it writes the row.
(defvar %kept-extras (make-hash-table :test 'eq))

;;; ------------------------------------------------------------------------
;;; What the host has

;;; The entries of KIND the host was given to hand out, each a string: the
;;; journals (`journals.lisp`), and `kept`. They come as one text, each
;;; entry its length, a colon and itself.
(defun %host-entries (kind)
  (let ((text (%journal-entries kind))
        (entries nil))
    (do ((at 0)) ((>= at (length text)) (nreverse entries))
      (let* ((colon (position #\: text :start at))
             (count (and colon (parse-integer text :start at :end colon :junk-allowed t))))
        (unless (and count (<= (+ colon 1 count) (length text))) (return (nreverse entries)))
        (push (subseq text (+ colon 1) (+ colon 1 count)) entries)
        (setq at (+ colon 1 count))))))

;;; As the command loop starts, before there is a surface: a main view may
;;; look into a store as it is made. The first entry is whether the page can
;;; keep anything, `yes` or `no`; a page that is not an application's gives
;;; none. The others are the rows.
(defun %take-up-kept-data ()
  (let ((entries (%host-entries "kept")))
    (setq %keeping (and entries (string= (first entries) "yes")))
    (when (and entries %application)
      (case %kept-taken-up
        ((nil)
         (setq %kept-taken-up :begun)
         (setq %store-keys (%keys-of-stores))
         (cond ((null %store-keys) nil)
               (%keeping (%restore-kept (rest entries)))
               (t (%tell-of-kept :nothing)))
         (setq %kept-taken-up t))
        ;; The command loop ended while the rows were taken up, by Stop or a
        ;; full heap. Some objects are there and empty, and a change to one
        ;; would be written over the row it did not get.
        (:begun
         (setq %keeping nil)
         (%tell-of-kept :interrupted))))))

(setq %before-surface-function '%take-up-kept-data)

;;; Tell the page that nothing is kept (`:nothing`), that something is not
;;; (`:not-all`), that COUNT rows could not be read (`:unread`), or that they
;;; were not read to the end (`:interrupted`), and the application must not go
;;; on. Posted, since the surface about to be shown clears what is queued.
(defun %tell-of-kept (what &optional (count 0))
  (post-to-command-loop
   (lambda () (%queue-message (lambda () (list :kept what count))))))

;;; ------------------------------------------------------------------------
;;; Naming a store

;;; The application's journalled stores, as `(key . store)`. One with
;;; neither a name nor a variable has no key, since no other world could tell
;;; which it is; of two with one name, the first made has it.
(defun %keys-of-stores ()
  (let ((variables (%store-variables))
        (stores nil)
        (keys nil))
    (maphash (lambda (id store) (push (cons id store) stores)) %stores)
    (dolist (entry (sort stores #'< :key #'car) (nreverse keys))
      (let* ((store (cdr entry))
             (name (or (store-name store) (cdr (assoc store variables :test #'eq))))
             (key (and name (ignore-errors (%journal-text name)))))
        (when (and key (store-journalled store) (not (assoc key keys :test #'string=)))
          (push (cons key store) keys))))))

;;; `(store . variable)` for every variable of the application's own packages
;;; that holds a store, by the variables' names, so that a store held by two
;;; has the same one in every world.
(defun %store-variables ()
  (let ((found nil))
    (dolist (package (system-packages %application))
      (dolist (symbol (%present-symbols package))
        (when (and (eq (symbol-package symbol) package) (boundp symbol)
                   (storep (symbol-value symbol)))
          (push (cons (symbol-value symbol) symbol) found))))
    (sort found #'string< :key (lambda (entry) (%journal-text (cdr entry))))))

;;; ------------------------------------------------------------------------
;;; Giving the page what changed

;;; LOG is what a transaction on STORE did, or what an undo of one reversed.
;;; It is gone through by the numbers in it and not by the objects: one that
;;; was taken out and put back has two, and the rows of both have changed.
(defun %keep-changes (store log)
  (when %keeping
    (let ((key (car (rassoc store %store-keys :test #'eq)))
          (numbers (make-hash-table))
          (rows nil))
      (flet ((note (number object)
               (when (and number (not (gethash number numbers)))
                 (setf (gethash number numbers) t)
                 (setq rows (append (%changed-rows store key number object) rows)))))
        (if (null key)
            (%say-not-all-kept)
            (dolist (entry log)
              (when (member (car entry) '(:add :remove)) (note (third entry) (second entry)))
              (note (gethash (second entry) (store-numbers store)) (second entry)))))
      ;; As the page reads what the display sends it: it looks at the keys and
      ;; the numbers, and not into a row.
      (when rows
        (%journal (concatenate 'string "kept" (string #\Newline) (%wire-text rows)))))))

;;; The rows to write since OBJECT came to STORE's NUMBER, was changed there
;;; or left it. A place it has left keeps an empty row: the next start would
;;; otherwise bring back one of the program's files, and give the number of
;;; one the user made to another, while objects that were not touched may
;;; still refer to it. Such a row is a *tombstone*. If the object has another
;;; place now, the row says which. A place whose row this version could not
;;; read is not written to: another version may read it.
(defun %changed-rows (store key number object)
  (let ((place (cons key number))
        (old (gethash object %left-places)))
    (cond ((gethash place %unread-places) (%say-not-all-kept) nil)
          ((eq (gethash number (store-objects store)) object)
           (remhash object %left-places)
           (cons (list key number (%kept-row object))
                 (if (or (null old) (equal old place))
                     nil
                     (list (list (car old) (cdr old) (%left-row-text object))))))
          (t (setf (gethash object %left-places) place)
             (list (list key number (%left-row-text object)))))))

;;; An empty row, or for an object that is in a store that is kept, its place
;;; there, `(:stored key number)`.
(defun %left-row-text (object)
  (let* ((store (object-store object))
         (key (car (rassoc store %store-keys :test #'eq))))
    (%journal-text (if key (list :stored key (gethash object (store-numbers store))) nil))))

(setq %store-changed-function '%keep-changes)

(defun %say-not-all-kept ()
  (unless %said-not-all
    (setq %said-not-all t)
    (%tell-of-kept :not-all)))

;;; OBJECT's row, `(class (slot value)...)`, an unbound slot as `(slot)`. The
;;; transaction has made sure of the values it wrote. A slot it did not write
;;; may still hold what no other world could be given, whatever the program's
;;; files put there; it is left out, and will have what the files give it, or
;;; its initform. (A card in it that was removed is written as one, by
;;; `%journal-atom`.)
(defun %kept-row (object)
  (let ((%naming-by-key t))
    (%journal-text
     (list* (class-name (class-of object))
            (append
             (remove-if (lambda (slot) (%has-slot-p (class-of object) (first slot)))
                        (gethash object %kept-extras))
             (mapcan (lambda (slot)
                       (let ((name (slot-definition-name slot)))
                         (if (slot-boundp object name)
                             (handler-case
                                 (list (list name (%journal-value (slot-value object name))))
                               (error () (%say-not-all-kept) nil))
                             (list (list name)))))
                     (class-slots (class-of object))))))))

;;; ------------------------------------------------------------------------
;;; Taking the rows up

;;; A row being taken up: the object it is for, whether that was made for
;;; it, and the object's class and slots as the row has them. PLACE is
;;; `(key . number)`. BEFORE is the
;;; layout and the slots of an object of the program's own, before its row.
(defstruct (%kept (:constructor %make-kept (store place number class slots extras)) (:copier nil)
                  (:predicate nil))
  store place number class slots extras (object nil) (made nil) (before nil))

;;; Put into the stores what ENTRIES hold. The changes the program's files
;;; made as they loaded cannot be undone after this: their old values are not
;;; what the objects hold now.
(defun %restore-kept (entries)
  (let ((%replaying t)
        (%naming-by-key t)
        (kept nil)
        (unread 0))
    (clrhash %removed-objects)
    (clrhash %unread-places)
    (dolist (named %store-keys)
      (let ((store (cdr named)))
        (setf (store-history store) nil
              (store-next-number store) (max (store-next-number store) %first-kept-number))))
    (dolist (entry entries)
      (let ((read (handler-case (%read-kept entry) (error () :unread))))
        (cond ((eq read :unread) (setq unread (+ unread 1)))
              (read (push read kept)))))
    (setq kept (sort kept #'< :key #'%kept-number))
    ;; Again without those that failed, until none does: an object that was
    ;; filled may refer to one that then could not be.
    (do ((bad (%place-kept kept) (%place-kept kept)))
        ((null bad))
      (dolist (one kept) (%drop-kept one))
      (setq unread (+ unread (length bad))
            kept (%without-kept bad kept)))
    (dolist (one kept)
      (remhash (%kept-place one) %unread-places)
      (when (%kept-extras one)
        (setf (gethash (%kept-object one) %kept-extras) (%kept-extras one))))
    (when (> unread 0) (%tell-of-kept :unread unread))))

(defun %without-kept (bad kept)
  (let ((table (make-hash-table :test 'eq)))
    (dolist (one bad) (setf (gethash one table) t))
    (remove-if (lambda (one) (gethash one table)) kept)))

;;; Give each of KEPT its object, and the object its slots; answer those that
;;; failed. Every object is made before any is filled, since two may refer to
;;; each other; and none is filled before all are known that can be, since
;;; one that refers to an object that cannot be read cannot be read either.
(defun %place-kept (kept)
  (let ((failed nil))
    (dolist (one kept)
      (handler-case (%make-kept-object one)
        (error () (push one failed))))
    (unless failed
      (do ((bad (remove-if #'%kept-fits-p kept) (remove-if #'%kept-fits-p kept)))
          ((null bad))
        (dolist (one bad) (%drop-kept one) (push one failed))
        (setq kept (%without-kept bad kept)))
      (dolist (one kept)
        ;; An initform of the program's, or a method, may signal.
        (handler-case (%fill-kept one)
          (error () (push one failed)))))
    failed))

;;; One entry, `(key number row)`, as a `%kept`; nil when it says that the
;;; object was removed, which is done here to one of the program's files, and
;;; an error when it cannot be read. Its number is taken in any case, so that
;;; no object gets it while the page has a row under it, and it counts as
;;; unread until its object is there and filled.
(defun %read-kept (entry)
  (destructuring-bind (key number text) (%read-kept-text entry)
    (check-type number (integer 1))
    (let ((store (or (cdr (assoc key %store-keys :test #'equal))
                     (error "there is no store ~S here" key))))
      (when (>= number (store-next-number store))
        (setf (store-next-number store) (+ number 1)))
      (setf (gethash (cons key number) %unread-places) t)
      (let ((row (%read-kept-text text)))
        (if (or (null row) (and (consp row) (eq (car row) :stored)))
            (let ((object (gethash number (store-objects store))))
              (when object (%forget-object store object))
              (remhash (cons key number) %unread-places)
              (setf (gethash (cons key number) %removed-objects) (or row t))
              nil)
            (let ((class (and (consp row) (symbolp (car row)) (find-class (car row) nil))))
              (unless (and (typep class 'stored-class) (%proper-list-p row)
                           (every #'%kept-slot-p (cdr row)))
                (error "not a row this program can read: ~S" row))
              (%ensure-finalized class)
              (flet ((here (slot) (%has-slot-p class (first slot))))
                (%make-kept store (cons key number) number class (remove-if-not #'here (cdr row))
                            (remove-if #'here (cdr row))))))))))

(defun %read-kept-text (text)
  (with-standard-io-syntax
    (let ((*read-eval* nil) (*package* (find-package "KEYWORD")))
      (values (read-from-string text)))))

(defun %kept-slot-p (slot)
  (and (consp slot) (symbolp (car slot)) (%proper-list-p slot) (null (cddr slot))))

(defun %has-slot-p (class name)
  (find name (class-slots class) :key #'slot-definition-name))

(defun %make-kept-object (kept)
  (let* ((store (%kept-store kept))
         (object (gethash (%kept-number kept) (store-objects store))))
    (setf (%kept-made kept) (null object)
          (%kept-before kept) (and object
                                   (progn (%ensure-current-instance object) t)
                                   (cons (%instance-wrapper object)
                                         (copy-seq (%instance-slots object))))
          (%kept-object kept)
          (or object
              (%remember-object store (allocate-instance (%kept-class kept))
                                (%kept-number kept))))))

;;; Leave the store as it was before KEPT's object was made or filled, which
;;; may not have happened, or have been taken back already.
(defun %drop-kept (kept)
  (let ((object (%kept-object kept))
        (before (%kept-before kept)))
    (cond ((null object) nil)
          ((%kept-made kept) (%forget-object (%kept-store kept) object))
          (t (%set-instance-slots object (cdr before))
             (%set-instance-wrapper object (car before))))
    (setf (%kept-object kept) nil)))

(defun %kept-fits-p (kept)
  (handler-case
      (dolist (slot (%kept-slots kept) t)
        (when (cdr slot) (%check-journal-value (second slot) (%kept-store kept) nil)))
    (error () nil)))

;;; Give the object its slots. One of the program's files stays the object it
;;; is, since a variable may hold it, and what the row does not name is as
;;; the files have it.
(defun %fill-kept (kept)
  (let ((object (%kept-object kept))
        (slots (%kept-slots kept)))
    (if (%kept-made kept)
        (%fill-added object slots)
        (progn
          (unless (eq (class-of object) (%kept-class kept))
            (change-class object (%kept-class kept)))
          (dolist (slot slots)
            (if (cdr slot)
                (setf (slot-value object (first slot)) (%journal-object (second slot)))
                (slot-makunbound object (first slot))))))))
