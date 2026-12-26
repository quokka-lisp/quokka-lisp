;;;; Stores (#209, phase 5 step G2; docs/design.md, *Platform, libraries and
;;;; applications* and *Saving and coming back*).
;;;;
;;;; The journalled core of the `quokka-stores` library. A **store** is a
;;;; collection of objects that knows how to keep them safe. A *journalled*
;;;; store writes every change to the world's data journal as it is made, as
;;;; a command (add this card, change that card's phone number), so that a
;;;; world opened again after a crash replays the commands written since its
;;;; last snapshot and has every change. This is *write-ahead logging*, and
;;;; the command journal of Prevayler and of bknr.datastore, Common Lisp's
;;;; prevalence library. A store is a library: it knows nothing of viewers
;;;; or commands; an application is where the two meet.
;;;;
;;;; A stored object is an instance of a class whose metaclass is
;;;; `stored-class`, which sees every write to its slots through the slot
;;;; protocol (#152, chapter 115). Inside `with-transaction` a write is
;;;; noted, and journalled with the others when the transaction ends; a
;;;; transaction that does not end normally is undone. Outside one, a write
;;;; to an object in a journalled store is an error with restarts, as
;;;; bknr.datastore makes it.

;;; ------------------------------------------------------------------------
;;; The metaclass

(defclass stored-class (standard-class) ())

;;; A stored class's superclasses are standard classes, `standard-object`
;;; among them, which AMOP's default `validate-superclass` refuses for a
;;; class of another metaclass, as SBCL's does.
(defmethod validate-superclass ((class stored-class) (superclass standard-class)) t)

;;; A promise that an object never leaves this world: an export
;;; (`export.lisp`) writes a private store empty and refuses a private
;;; object found anywhere else, through `object-for-export` below.
(defclass private-object () ())

;;; ------------------------------------------------------------------------
;;; Stores

(defstruct (store (:constructor %make-store) (:copier nil) (:predicate storep))
  ;; Its number in the world, which the journal names it by.
  id
  ;; What a person calls it, in messages, if it was given one.
  name
  journalled
  private
  ;; Its objects, newest first; each one's number in it, both ways.
  (contents nil)
  (numbers (make-hash-table :test 'eq))
  (objects (make-hash-table))
  (next-number 1)
  ;; The transaction open on it, or nil.
  transaction
  ;; The logs of its last transactions, newest first, which `store-undo`
  ;; reverses; at most UNDO-LIMIT of them (#305).
  (history nil)
  (undo-limit 100))

;;; Every store, by number; the store each stored object is in.
(defvar %stores (make-hash-table))
(defvar %store-count 0)
(defvar %object-stores (make-hash-table :test 'eq))

;;; True while the journal is being replayed: the writes are the journal's
;;; own, and are not journalled again.
(defvar %replaying nil)

;;; UNDO-LIMIT is how many of its last transactions the store can undo
;;; (`store-undo`); 0 keeps none.
;;; CONTENTS are the objects it starts with, oldest first. They are part of
;;; making the store, as a list's elements are of `list`: not a change, so
;;; neither journalled nor undone.
;;; NUMBERS are their numbers in it, rising, when those are not 1, 2 and so
;;; on: an export writes them, so that an object keeps its number when one
;;; before it was removed, and what the user of an exported page changed is
;;; still that object's in the next version (`kept-data.lisp`, #344).
(defun make-store (&key journalled private name (undo-limit 100) contents numbers)
  (unless (and (integerp undo-limit) (>= undo-limit 0))
    (error "make-store's :undo-limit is a count of transactions, not ~S" undo-limit))
  (let ((store (%make-store :id (setq %store-count (+ %store-count 1))
                            :journalled journalled :private private :name name
                            :undo-limit undo-limit)))
    (dolist (object contents)
      (%check-storable store object)
      (%remember-object store object (max (or (pop numbers) 0) (store-next-number store))))
    (setf (gethash (store-id store) %stores) store)
    store))

;;; Its objects, oldest first, in a fresh list the caller may take apart.
(defun store-items (store)
  (reverse (store-contents store)))

;;; The store OBJECT is in, or nil.
(defun object-store (object)
  (values (gethash object %object-stores)))

;;; A store's name for a message: the name it was given (`make-store
;;; :name`), or a description.
;;; The store as a sentence names it: "the journalled store *CARDS*" when
;;; it was given a name, "a journalled store" when not (#270: the second
;;; once read "in the journalled store a journalled store").
(defun %store-label (store)
  (let ((kind (if (store-journalled store) "journalled store" "store")))
    (if (store-name store)
        (format nil "the ~A ~A" kind (store-name store))
        (format nil "a ~A" kind))))

;;; ------------------------------------------------------------------------
;;; Transactions
;;;
;;; A transaction keeps one *log* of what it did, newest first, and both
;;; undoing it and journalling it read that one log (#216). An entry is one
;;; of
;;;
;;;   (:add object number)              OBJECT was put in the store
;;;   (:remove object number position)  OBJECT was taken out, from POSITION
;;;                                     in the store's contents
;;;   (:slot object name old)           a slot was written or unbound for
;;;                                     the first time in this transaction;
;;;                                     OLD is what it held before
;;;   (:class object wrapper slots initargs)
;;;                                     `change-class`; WRAPPER and SLOTS are
;;;                                     the object's layout and slot vector
;;;                                     before it (#300)
;;;
;;; A slot is logged only at its first write, so the log holds each slot's
;;; oldest value once however often the transaction writes it, which is
;;; all an undo needs, and the journal reads the slot's value when the
;;; transaction ends. A `change-class` starts the count again: a slot
;;; written before it and after it is logged once on each side. Two logs, one of writes and one of additions and
;;; removals, were what this replaced: the order between the two was lost,
;;; and an object added and removed in one transaction was journalled with
;;; no number and undone into the store (#216).
;;;
;;; A transaction is `:open` while its body runs and `:undoing` while it is
;;; undone. The store forgets it only when the undo has finished, so an undo
;;; cut short (by the step budget, by Stop) leaves the store saying so
;;; (#217).
;;;
;;; A transaction that ends normally leaves its log in the store's history,
;;; which `store-undo` reverses later by the same walk (#305). A store that
;;; is not journalled keeps one too, so its writes inside a transaction are
;;; logged as a journalled store's are; outside one, they are not, and
;;; cannot be undone.
(defstruct (transaction (:constructor %make-transaction (store)) (:copier nil))
  store (log nil) (state :open))

;;; A store prints as its number, its name and how many objects it has, and
;;; a transaction as its state and its store's number. The printer's way
;;; with a structure is to print every slot: a store's every object, and
;;; inside a transaction the store's transaction, whose store is the store,
;;; and so on without end (#228).
(defmethod print-object ((store store) stream)
  (print-unreadable-object (store stream :type t)
    (format stream "~D~@[ ~S~]~:[~;, journalled~], ~D object~:P"
            (store-id store) (store-name store) (store-journalled store)
            (hash-table-count (store-numbers store)))))

(defmethod print-object ((transaction transaction) stream)
  (print-unreadable-object (transaction stream :type t)
    (format stream "~(~A~) on store ~D" (transaction-state transaction)
            (store-id (transaction-store transaction)))))

(defmacro with-transaction ((store) &body body)
  `(%call-with-transaction ,store (lambda () ,@body)))

;;; Run THUNK in a transaction on STORE: inside one already, as part of it.
;;; When THUNK returns, the transaction's changes are journalled as one
;;; entry; when it does not (an error, a `throw`), they are undone, so the
;;; store has all of a change or none of it.
(defun %call-with-transaction (store thunk)
  (let ((open (store-transaction store)))
    (cond ((null open)
           (let ((transaction (%make-transaction store))
                 (done nil))
             (setf (store-transaction store) transaction)
             (unwind-protect
                  (multiple-value-prog1 (funcall thunk)
                    (%journal-transaction transaction)
                    (%remember-transaction store (transaction-log transaction))
                    (setq done t))
               (unless done
                 (setf (transaction-state transaction) :undoing)
                 (%undo-transaction transaction))
               (setf (store-transaction store) nil))))
          ((eq (transaction-state open) :open) (funcall thunk))
          (t (%store-damaged store)))))

;;; A store whose last undo did not finish: some of its objects may hold
;;; values that no journal entry describes, and a new transaction would
;;; journal changes on top of them.
(defun %store-damaged (store)
  (error "The undo of a transaction on ~A did not finish, so its objects may hold values~%that no journal entry describes. Open the world again to have the store as its~%journal has it."
         (%store-label store)))

;;; Put back what an unfinished transaction changed, newest first. A slot
;;; gets its oldest value back by the standard worker, once, without the
;;; store's method or a program's: an undo of a thousand writes to one slot
;;; is one write, and nothing that watches writes sees it. Each of the
;;; thousand once went back through the store's method, about 1,200 steps
;;; each, and a step budget could stop the undo half done (#217).
(defun %undo-transaction (transaction)
  (%undo-log (transaction-store transaction) (transaction-log transaction)))

(defun %undo-log (store log)
  (dolist (entry log)
    (case (car entry)
      (:slot (%restore-slot (second entry) (third entry) (fourth entry)))
      ;; The old layout and slot vector, exactly: `change-class` back
      ;; would lose the slots the change dropped and run initforms again.
      (:class (%set-instance-slots (second entry) (fourth entry))
              (%set-instance-wrapper (second entry) (third entry)))
      (:add (%forget-object store (second entry)))
      (:remove (%remember-object store (second entry) (third entry) (fourth entry))))))

;;; ------------------------------------------------------------------------
;;; Undo (#305)
;;;
;;; A store keeps the logs of its last transactions, and `store-undo`
;;; reverses the newest by the walk that undoes a transaction cut short.
;;; The undo is journalled as `(:undo store-number)`, and replay undoes
;;; too: replay rebuilds the history as it applies each entry, from the
;;; values the entry overwrites, which are the ones the live transaction
;;; overwrote, since replay starts from the same snapshot. So a world
;;; reloaded can undo exactly what it could before, and the journal holds
;;; no old values.

;;; Keep LOG, a transaction's that ended, as STORE's newest change, the
;;; history cut to the store's limit.
(defun %remember-transaction (store log)
  (when log
    (let ((limit (store-undo-limit store)))
      (if (= limit 0)
          (setf (store-history store) nil)
          (let ((history (cons log (store-history store))))
            (let ((last (nthcdr (- limit 1) history)))
              (when last (setf (cdr last) nil)))
            (setf (store-history store) history))))))

;;; Is there a change STORE can undo?
(defun store-can-undo-p (store)
  (if (store-history store) t nil))

;;; Reverse STORE's newest transaction not yet undone, as one change: an
;;; object added is taken out, one removed put back at its place under its
;;; number, a slot written back, a class changed back. True, or nil when
;;; there is nothing to undo. An undo is not undone by the next, which goes
;;; on to the change before; there is no redo.
(defun store-undo (store)
  (let ((open (store-transaction store)))
    (cond ((null open))
          ((eq (transaction-state open) :open)
           (error "store-undo is called inside a transaction on ~A: undo its changes by~%leaving the transaction with an error, or undo after it ends."
                  (%store-label store)))
          (t (%store-damaged store))))
  (when (store-history store)
    (%undo-newest store)
    t))

;;; Undo the newest log in STORE's history and journal that it was undone.
;;; The store says it is undoing until the end, so an undo cut short leaves
;;; it damaged, as a transaction's does (#217).
(defun %undo-newest (store)
  (let ((undoing (%make-transaction store))
        (log (car (store-history store))))
    (setf (transaction-state undoing) :undoing
          (store-transaction store) undoing)
    (%undo-log store log)
    (setf (store-history store) (cdr (store-history store)))
    (when (and (store-journalled store) (not %replaying))
      (funcall %journal-data (%journal-text (list :undo (store-id store))))
      (when %store-changed-function (funcall %store-changed-function store log)))
    (setf (store-transaction store) nil)))

(defun %restore-slot (object name old)
  (let ((slot (find name (class-slots (class-of object)) :key #'slot-definition-name)))
    (when slot
      (if (eq old %slot-unbound-marker)
          (%standard-slot-makunbound-using-slot object slot)
          (%standard-set-slot-value-using-slot old object slot)))))

;;; ------------------------------------------------------------------------
;;; Seeing writes

(define-condition changed-outside-transaction (error)
  ((store :initarg :store :reader changed-store)
   (object :initarg :object :reader changed-object))
  (:report (lambda (condition stream)
             (format stream "~A is in ~A,~%and was changed outside a transaction."
                     (changed-object condition) (%store-label (changed-store condition))))))

;;; A write to a slot, and unbinding one, are the two changes a slot sees,
;;; and the store treats them alike: each is WRITE, a function that makes
;;; the change (the next method).
;;;
;;; A write made while the object is brought up to date after its class
;;; was redefined (`%updating-instance`, `clos.lisp`) is the system's: the
;;; new slot's initform. It is not journalled, since replay makes the same
;;; object of the same class, and the update gives it the same value again
;;; (#212).
(defmethod (setf slot-value-using-class) :around (new (class stored-class) object slot)
  (%watch-write class object slot (lambda () (call-next-method)))
  new)

(defmethod slot-makunbound-using-class :around ((class stored-class) object slot)
  (%watch-write class object slot (lambda () (call-next-method)))
  object)

(defun %watch-write (class object slot write)
  (let ((store (and (not %replaying) (not (eq object %updating-instance))
                    (object-store object))))
    (cond ((null store) (funcall write))
          ((store-journalled store)
           (%journalled-change
            store object
            (lambda (transaction)
              (when transaction (%log-write transaction class object slot))
              (funcall write))))
          ;; Not journalled: a write inside a transaction is logged, for
          ;; its undo and the store's (#305); any other is simply made.
          (t (let ((transaction (store-transaction store)))
               (when (and transaction (eq (transaction-state transaction) :open))
                 (%log-write transaction class object slot))
               (funcall write))))))

;;; Note in TRANSACTION's log what OBJECT's SLOT held, at its first write.
(defun %log-write (transaction class object slot)
  (let ((name (slot-definition-name slot)))
    (unless (%slot-logged-p (transaction-log transaction) object name)
      (push (list :slot object name
                  (if (slot-boundp-using-class class object slot)
                      (slot-value-using-class class object slot)
                      %slot-unbound-marker))
            (transaction-log transaction)))))

;;; Make a change to OBJECT, in journalled STORE, by calling CHANGE with the
;;; open transaction, which CHANGE logs itself in; outside a transaction,
;;; signal, with a restart that makes the change a transaction of its own
;;; and one that calls CHANGE with nil, to change it unjournalled.
(defun %journalled-change (store object change)
  (let ((transaction (store-transaction store)))
    (cond ((null transaction)
           (restart-case (error 'changed-outside-transaction :store store :object object)
             (journal-change ()
               :report "Make this change through the store"
               (with-transaction (store)
                 (%journalled-change store object change)))
             (change-unjournalled ()
               :report "Change it anyway, unjournalled"
               (funcall change nil))))
          ((not (eq (transaction-state transaction) :open))
           (%store-damaged store))
          (t (funcall change transaction)))))

;;; Has the transaction whose log is LOG written OBJECT's slot NAME already,
;;; since OBJECT last changed class?
(defun %slot-logged-p (log object name)
  (cond ((null log) nil)
        ((let ((entry (car log)))
           (and (eq (second entry) object)
                (or (eq (car entry) :class)
                    (and (eq (car entry) :slot) (eq (third entry) name)))))
         (eq (car (car log)) :slot))
        (t (%slot-logged-p (cdr log) object name))))

;;; `change-class` of an object in a journalled store is a change like a
;;; `setf` (#300), and a stored object may become an instance only of
;;; another stored class, the one kind of object the store can go on
;;; watching (#218). The writes the change itself makes, the new slots'
;;; initforms and a program's `update-instance-for-different-class`, are
;;; let through (`%updating-instance`): replay makes them again by changing
;;; the class again.
(defmethod change-class :around ((instance standard-object) (new-class standard-class)
                                 &rest initargs)
  (let ((store (and (not %replaying) (object-store instance))))
    (if (or (null store) (not (store-journalled store)))
        ;; Not journalled: logged inside a transaction, for undo (#305).
        (let ((transaction (and store (store-transaction store))))
          (if (and transaction (eq (transaction-state transaction) :open))
              (progn
                (%ensure-current-instance instance)
                (let ((wrapper (%instance-wrapper instance))
                      (slots (%instance-slots instance)))
                  (multiple-value-prog1 (call-next-method)
                    (push (list :class instance wrapper slots initargs)
                          (transaction-log transaction)))))
              (call-next-method)))
        (progn
          (unless (typep new-class 'stored-class)
            (error "~A is in ~A, so it can become an instance only of a class whose~%metaclass is stored-class, which ~S is not."
                   instance (%store-label store) (class-name new-class)))
          (%ensure-current-instance instance)
          (%journalled-change
           store instance
           (lambda (transaction)
             (if transaction
                 (let ((wrapper (%instance-wrapper instance))
                       (slots (%instance-slots instance)))
                   (multiple-value-prog1 (call-next-method)
                     (push (list :class instance wrapper slots initargs)
                           (transaction-log transaction))))
                 (call-next-method))))))))

;;; ------------------------------------------------------------------------
;;; Adding, removing, updating

;;; Note OBJECT in STORE as number NUMBER, at POSITION in its contents
;;; (newest first) when it is put back where it was, and otherwise first.
(defun %remember-object (store object number &optional position)
  (setf (gethash object (store-numbers store)) number
        (gethash number (store-objects store)) object
        (gethash object %object-stores) store)
  (let ((contents (store-contents store)))
    (setf (store-contents store)
          (if (and position (> position 0))
              (append (subseq contents 0 position) (list object) (nthcdr position contents))
              (cons object contents))))
  (when (>= number (store-next-number store))
    (setf (store-next-number store) (+ number 1)))
  object)

(defun %forget-object (store object)
  (let ((number (gethash object (store-numbers store))))
    (remhash object (store-numbers store))
    (remhash number (store-objects store))
    (remhash object %object-stores)
    (setf (store-contents store) (remove object (store-contents store)))
    number))

;;; Put OBJECT in STORE. In a journalled store, its class and every slot are
;;; journalled, so that replay makes it again; and so a journalled store
;;; takes only an instance of a `stored-class`, the one kind of object
;;; whose later changes it sees and replay can make. A number, or an
;;; instance of a plain class, was once taken and its changes went
;;; unjournalled without a word (#218).
(defun %check-storable (store object)
  (when (object-store object)
    (error "~A is already in a store" object))
  (when (and (store-journalled store) (not (typep (class-of object) 'stored-class)))
    (error "~S cannot be kept in ~A: a journalled store keeps only instances of a class~%whose metaclass is stored-class, since only their changes are seen."
           object (%store-label store))))

(defun store-add (store object)
  (%check-storable store object)
  ;; A transaction in every store, so that it can be undone (#305).
  (with-transaction (store)
    (let ((number (store-next-number store)))
      (%remember-object store object number)
      (push (list :add object number) (transaction-log (store-transaction store)))))
  object)

(defun store-remove (store object)
  (unless (eq (object-store object) store)
    (error "~A is not in this store" object))
  (with-transaction (store)
    (let* ((position (position object (store-contents store)))
           (number (%forget-object store object)))
      (push (list :remove object number position)
            (transaction-log (store-transaction store)))))
  object)

;;; `(store-update store object :email "…")`: a transaction of OBJECT's
;;; `setf`s, one for each slot an initarg names, taking the keywords
;;; `make-instance` takes.
(defun store-update (store object &rest initargs)
  (with-transaction (store)
    (do ((rest initargs (cddr rest)))
        ((endp rest))
      (let ((slot (find-if (lambda (slot) (member (car rest) (slot-definition-initargs slot)))
                           (class-slots (class-of object)))))
        (unless slot (error "~S names no slot of ~A" (car rest) object))
        (setf (slot-value object (slot-definition-name slot)) (cadr rest)))))
  object)

;;; ------------------------------------------------------------------------
;;; Leaving the world (#329; docs/design.md, *Private data*)

;;; An export that cannot be made: the object it stopped at, the way to it
;;; from a variable, and why.
(define-condition export-error (error)
  ((object :initarg :object :reader export-error-object)
   (path :initarg :path :initform nil :reader export-error-path)
   (reason :initarg :reason :initform nil :reader export-error-reason))
  (:report (lambda (condition stream)
             (format stream "This cannot be exported:~%~A~%~A."
                     (%export-path-text (export-error-path condition)
                                        (export-error-object condition))
                     (export-error-reason condition)))))

;;; `*RECENT* → element 2 → #<CARD John McCarthy>`.
(defun %export-path-text (path object)
  (let ((*print-length* 4) (*print-level* 3) (*print-circle* t) (*print-readably* nil)
        (out (make-string-output-stream)))
    (dolist (step path)
      (cond ((not (consp step)) (format out "~S" step))
            ((eq (car step) :element) (format out "element ~D" (second step)))
            ((eq (car step) :key) (format out "the key ~S" (second step)))
            ((eq (car step) :value) (format out "the value of ~S" (second step)))
            (t (format out "~A" (%printed-or-type (second step)))
               (let ((slot (and (third step) (%slot-holding (second step) (third step)))))
                 (when slot (format out " → slot ~S" slot)))))
      (write-string " → " out))
    (write-string (%printed-or-type object) out)
    (get-output-stream-string out)))

;;; OBJECT as it prints, or its type when printing it fails: the text of
;;; an error must not be an error.
(defun %printed-or-type (object)
  (or (ignore-errors (prin1-to-string object))
      (format nil "#<~A>" (class-name (class-of object)))))

;;; The slot of OBJECT that holds PART, to name it in a path; nil if a
;;; `make-load-form` got PART some other way.
(defun %slot-holding (object part)
  (dolist (slot (ignore-errors (class-slots (class-of object))) nil)
    (let ((name (slot-definition-name slot)))
      (when (ignore-errors (and (slot-boundp object name) (eq (slot-value object name) part)))
        (return name)))))

(define-condition private-object-exported (export-error) ()
  (:default-initargs
   :reason "It is a private object, which never leaves its world; only a private store may hold one, and is exported empty"))

;;; What an export writes in place of OBJECT, which it asks of every
;;; instance and structure it comes to: the object, unless a method says
;;; otherwise. A private object says no; a private store says a store like
;;; it with nothing in it. A program's own method may answer a copy with
;;; its secrets left out.
(defgeneric object-for-export (object))
(defmethod object-for-export ((object t)) object)
(defmethod object-for-export ((object private-object))
  (error 'private-object-exported :object object))
(defmethod object-for-export ((store store))
  (if (store-private store)
      ;; Not made by `make-store`, which would enter it among the world's.
      (%make-store :name (store-name store) :journalled (store-journalled store) :private t
                   :undo-limit (store-undo-limit store))
      store))

;;; A store is made again with what is in it. Its undo history and its
;;; number are the world's.
(defmethod make-load-form ((store store) &optional environment)
  (declare (ignore environment))
  `(make-store ,@(and (store-name store) `(:name ',(store-name store)))
               ,@(and (store-journalled store) '(:journalled t))
               ,@(and (store-private store) '(:private t))
               ,@(and (/= (store-undo-limit store) 100) `(:undo-limit ,(store-undo-limit store)))
               ,@(and (store-contents store) `(:contents ',(store-items store)))
               ,@(%store-numbers-option store)))

;;; `(:numbers '(1 3))`, when they are not what `make-store` would give. The
;;; objects a person made in an open page have numbers of another range, and
;;; in a program made from that page they are the program's: they follow the
;;; others. (Opened in the browser they were made in, that program has them
;;; twice, once its own and once from what the browser kept.)
(defun %store-numbers-option (store)
  (let* ((last 0)
         (numbers (mapcar (lambda (object)
                            (let ((number (gethash object (store-numbers store))))
                              (setq last (if (and (> number last) (< number %first-kept-number))
                                             number
                                             (+ last 1)))))
                          (store-items store)))
         (next 0))
    (if (every (lambda (number) (= number (setq next (+ next 1)))) numbers)
        nil
        `(:numbers ',numbers))))

;;; ------------------------------------------------------------------------
;;; The data journal
;;;
;;; An entry is `(:undo store-number)`, the store's newest change undone
;;; (#305), or the text of one transaction, `(:transaction store-number
;;; change...)`, each change one of
;;;
;;;   (:add number class (slot value)...)   an object made; an `:add` names
;;;                                         every slot the object had, an
;;;                                         unbound one as `(slot)`
;;;   (:remove number)
;;;   (:set number slot value)
;;;   (:unset number slot)
;;;   (:class number class initarg...)       `change-class` (#300)
;;;
;;; in the order the transaction made them. A value is written readably: a
;;; number, character, string, symbol, or a list or vector of those, and a
;;; stored object of any store as `(:stored store number)`. A value that
;;; cannot be written so cannot be journalled, which is an error, and the
;;; transaction is undone.

;;; Where entries go: a function of the entry's text. `journals.lisp` makes
;;; it the host's data journal (phase 5 step G3); this one, a list in the
;;; world, is what it is before that file loads.
(defvar %data-journal nil)
(defvar %journal-data #'(lambda (text) (push text %data-journal)))

;;; Called with a journalled store and the log of a transaction on it that
;;; ended, or was undone; or nil. An exported application keeps its data by
;;; it (`kept-data.lisp`, #344).
(defvar %store-changed-function nil)

;;; How a stored object in a value names its store: by its number, which is
;;; this world's, or, while `%naming-by-key` is true, by its key in
;;; `%store-keys`, a string that another version of the program's world knows
;;; it by as well.
(defvar %store-keys nil)
(defvar %naming-by-key nil)

(defun %store-reference (store)
  (if %naming-by-key
      (or (car (rassoc store %store-keys :test #'eq))
          (error "~S is not a store that is kept" store))
      (store-id store)))

(defun %referred-store (reference)
  (if %naming-by-key
      (cdr (assoc reference %store-keys :test #'equal))
      (gethash reference %stores)))

;;; Among kept data, a **place** is `(key . number)`. The places whose object
;;; was removed, each with true, or with the reference to the place the
;;; object was moved to; the places whose row could not be read; and the place
;;; each object had in the store it left last. An object that is in no store is
;;; written as a reference to that place, or as `(:stored nil 0)`. A reference
;;; to a removed object is read as nil, and so is one to an object that the
;;; program's files no longer make (`%journal-object`).
(defvar %removed-objects (make-hash-table :test 'equal))
(defvar %unread-places (make-hash-table :test 'equal))
(defvar %left-places (make-hash-table :test 'eq))

;;; REFERENCE, or the one to where its object was moved. The places a row
;;; names come from the host's storage, so they may lead in a circle.
(defun %followed-reference (reference)
  (do ((at reference (gethash (cons (second at) (third at)) %removed-objects))
       (last reference at)
       (steps 0 (+ steps 1)))
      ((or (not (consp at)) (> steps (hash-table-count %removed-objects))) last)))

(defun %removed-reference-p (value)
  (and %naming-by-key (consp value) (eq (car value) :stored)
       (let* ((reference (%followed-reference value))
              (key (second reference))
              (number (third reference))
              (store (%referred-store key)))
         (or (null key)
             (gethash (cons key number) %removed-objects)
             (and store (< number %first-kept-number)
                  (null (gethash number (store-objects store)))
                  (null (gethash (cons key number) %unread-places)))))))

;;; Is VALUE a list of stored objects and of nothing else?
(defun %references-p (value)
  (and (consp value) (%proper-list-p value)
       (every (lambda (part) (and (consp part) (eq (car part) :stored))) value)))

(defun %journal-transaction (transaction)
  (let ((store (transaction-store transaction)))
    (when (and (store-journalled store) (not %replaying))
      (let ((changes (%transaction-changes store (reverse (transaction-log transaction)))))
        (when changes
          (funcall %journal-data
                   (%journal-text (list* :transaction (store-id store) changes)))
          (when %store-changed-function
            (funcall %store-changed-function store (transaction-log transaction))))))))

;;; The journal's changes for LOG, oldest first. A slot's change is written
;;; where it was first written, with the value it has now, or, when the
;;; object changed class after it, the value the change saw (#300), so that
;;; replay changes the class of the same object. An object added in the
;;; transaction has its class and slots in its `:add`, as they are now, and
;;; one no longer in the store needs neither slots nor class.
(defun %transaction-changes (store log)
  (let ((added (mapcan (lambda (entry) (if (eq (car entry) :add) (list (second entry)) nil)) log))
        (changes nil))
    (do ((rest log (cdr rest)))
        ((null rest) (nreverse changes))
      (let* ((entry (car rest))
             (object (second entry))
             (number (gethash object (store-numbers store))))
        (case (car entry)
          (:add (push (%add-change object (third entry)) changes))
          (:remove (push (list :remove (third entry)) changes))
          (:class (when (and number (not (member object added)))
                    (push (list* :class number (class-name (%class-of-change rest))
                                 (%journal-value (fifth entry)))
                          changes)))
          (:slot (when (and number (not (member object added)))
                   (let ((change (%slot-change number object (third entry) (cdr rest))))
                     (when change (push change changes))))))))))

;;; The class OBJECT changed to by the `:class` entry at the head of REST:
;;; the layout the next `:class` of the same object started from, or the
;;; object's class now.
(defun %class-of-change (rest)
  (let* ((object (second (car rest)))
         (next (%next-class-change object (cdr rest))))
    (if next
        (%wrapper-class (third next))
        (class-of object))))

(defun %next-class-change (object log)
  (cond ((null log) nil)
        ((and (eq (car (car log)) :class) (eq (second (car log)) object)) (car log))
        (t (%next-class-change object (cdr log)))))

;;; The `:set` or `:unset` for OBJECT's slot NAME, as it is at the next
;;; `:class` of OBJECT in LATER, or now; nil for a slot the object does not
;;; have there.
(defun %slot-change (number object name later)
  (let ((next (%next-class-change object later)))
    (if next
        (let* ((names (%wrapper-slot-names (third next)))
               (at (position name names)))
          (cond ((null at) nil)
                ((eq (aref (fourth next) at) %slot-unbound-marker) (list :unset number name))
                (t (list :set number name (%journal-value (aref (fourth next) at))))))
        (cond ((not (slot-exists-p object name)) nil)
              ((slot-boundp object name)
               (list :set number name (%journal-value (slot-value object name))))
              (t (list :unset number name))))))

(defun %add-change (object number)
  (list* :add number (class-name (class-of object))
         (mapcar (lambda (slot)
                   (let ((name (slot-definition-name slot)))
                     (if (slot-boundp object name)
                         (list name (%journal-value (slot-value object name)))
                         (list name))))
                 (class-slots (class-of object)))))

;;; VALUE as the journal writes it; an error if it cannot be (#228).
;;;
;;; A stored object is written as `(:stored store number)`, so a list a
;;; program stored that begins with `:stored` would be read back as a
;;; reference: a cons whose car is `:stored` or `:quote` is written as
;;; `(:quote car . rest)`, and only replay's reader takes the tag off. A
;;; string, a simple bit vector and a simple vector are written as the
;;; printer writes them, and are read back so; a vector of another element
;;; type, one with a fill pointer or adjustable, and an array of more than
;;; one dimension would come back a simple vector, or not at all, and are
;;; refused. So are a circular structure, which the printer would never
;;; finish, and an uninterned symbol, which would be read back as another.
;;; A structure shared by two places is written twice and comes back as
;;; two.
(defun %journal-value (value)
  (if (or (consp value) (simple-vector-p value))
      (%journal-structure value (make-hash-table :test 'eq))
      (%journal-atom value)))

(defun %journal-atom (value)
  (cond ((and (symbolp value) (null (symbol-package value)))
         (error "the uninterned symbol ~S cannot be written to the journal: it would be read back as another symbol"
                value))
        ((or (numberp value) (characterp value) (symbolp value) (stringp value)
             (simple-bit-vector-p value))
         value)
        ((object-store value)
         (list :stored (%store-reference (object-store value))
               (gethash value (store-numbers (object-store value)))))
        ;; Once in a store that is kept, and removed from it.
        ((and %naming-by-key (typep (class-of value) 'stored-class))
         (let ((place (gethash value %left-places)))
           (if place (list :stored (car place) (cdr place)) (list :stored nil 0))))
        ((arrayp value)
         (error "~S cannot be written to the journal: of arrays, only a string, a simple bit vector and a simple vector can"
                value))
        (t (error "~S cannot be written to the journal" value))))

;;; A cons or a simple vector, whose parts are written in turn. SEEN holds
;;; the conses and vectors VALUE is inside, to find one inside itself.
(defun %journal-structure (value seen)
  (cond ((not (or (consp value) (simple-vector-p value))) (%journal-atom value))
        ((gethash value seen)
         (error "a circular structure cannot be written to the journal"))
        (t
         (setf (gethash value seen) t)
         (prog1 (if (consp value)
                    (let ((rest (%journal-structure (cdr value) seen)))
                      (if (or (eq (car value) :stored) (eq (car value) :quote))
                          (list* :quote (car value) rest)
                          (cons (%journal-structure (car value) seen) rest)))
                    (map 'vector (lambda (v) (%journal-structure v seen)) value))
           (remhash value seen)))))

(defun %journal-text (entry)
  (with-standard-io-syntax
    (let ((*print-readably* t) (*package* (find-package "KEYWORD")))
      (prin1-to-string entry))))

;;; ------------------------------------------------------------------------
;;; Replay

;;; Apply the entries written since the last snapshot, oldest first.
(defun replay-data-journal (texts)
  (let ((%replaying t))
    (dolist (text texts)
      (%replay-entry (with-standard-io-syntax
                       (let ((*read-eval* nil) (*package* (find-package "KEYWORD")))
                         (read-from-string text)))))))

;;; Apply one entry, all of it or none: it is checked whole first (#218),
;;; then applied in two passes, the first making and numbering every object
;;; the entry adds and the second filling their slots and making the other
;;; changes, so that a slot may refer to an object added later in the same
;;; entry. With one pass, such a reference was found missing and became nil
;;; without a word (#214).
;;;
;;; As it applies a transaction, replay writes the log the live transaction
;;; wrote, each slot's value read before it is overwritten, and keeps it in
;;; the store's history, so that a later `(:undo n)`, and a `store-undo`
;;; after the reload, find what they would have found (#305).
(defun %replay-entry (entry)
  (if (and (consp entry) (eq (car entry) :undo))
      (%replay-undo entry)
      (%replay-transaction entry)))

(defun %replay-undo (entry)
  (unless (and (%proper-list-p entry) (= (length entry) 2))
    (error "not a journal entry: ~S" entry))
  (let ((store (gethash (second entry) %stores)))
    (unless store
      (error "the journal names a store this world does not have: ~S" (second entry)))
    (unless (store-history store)
      (error "the journal undoes a change of store ~S, which has none to undo" (second entry)))
    (when (store-transaction store) (%store-damaged store))
    (%undo-newest store)))

(defun %replay-transaction (entry)
  (let ((store (%check-entry entry))
        (made nil)
        (log nil))
    (dolist (change (cddr entry))
      (when (eq (car change) :add)
        (let ((object (allocate-instance (find-class (third change)))))
          (%remember-object store object (second change))
          (push (cons (second change) object) made))))
    (dolist (change (cddr entry))
      (let ((object (gethash (second change) (store-objects store))))
        (case (car change)
          (:add (let ((object (cdr (assoc (second change) made))))
                  (%fill-added object (cdddr change))
                  (push (list :add object (second change)) log)))
          (:remove (let ((position (position object (store-contents store))))
                     (%forget-object store object)
                     (push (list :remove object (second change) position) log)))
          (:set (push (%replay-old-value object (third change)) log)
                (setf (slot-value object (third change)) (%journal-object (fourth change))))
          (:unset (push (%replay-old-value object (third change)) log)
                  (slot-makunbound object (third change)))
          (:class (%ensure-current-instance object)
                  (let ((wrapper (%instance-wrapper object))
                        (slots (%instance-slots object))
                        (initargs (%journal-object (cdddr change))))
                    (apply #'change-class object (find-class (third change)) initargs)
                    (push (list :class object wrapper slots initargs) log))))))
    (%remember-transaction store log)))

;;; The log entry for a slot replay is about to write: what it holds now.
(defun %replay-old-value (object name)
  (list :slot object name
        (if (slot-boundp object name) (slot-value object name) %slot-unbound-marker)))

;;; Fill the slots of OBJECT, made by replay, from SLOTS, an `:add`'s list.
;;; A slot the entry does not name is one the class gained after the object
;;; was added: it gets its initform, as the object in the world got it when
;;; its class was redefined (#212). One the entry names without a value
;;; was unbound, and stays so.
(defun %fill-added (object slots)
  (dolist (slot slots)
    (when (cdr slot)
      (setf (slot-value object (first slot)) (%journal-object (second slot)))))
  (let ((gained (mapcan (lambda (slot)
                          (let ((name (slot-definition-name slot)))
                            (if (assoc name slots) nil (list name))))
                        (class-slots (class-of object)))))
    (when gained (shared-initialize object gained))))

;;; A journalled value as an object: a stored object found by its numbers,
;;; and a cons the journal tagged `:quote` with the tag taken off
;;; (`%journal-value`). `%check-entry` has made sure that every stored
;;; object is there. A journal written before #228 has no `:quote`.
;;; Among kept data a reference may be to an object that was removed. It is
;;; nil, except in a list of stored objects and nothing else, a hand of cards,
;;; which has one fewer. In any other list the object's position may mean
;;; something, `(:owner card :count 3)`, so it is kept.
(defun %journal-object (value)
  (cond ((%removed-reference-p value) nil)
        ((and (consp value) (eq (car value) :stored))
         (let ((reference (if %naming-by-key (%followed-reference value) value)))
           (gethash (third reference) (store-objects (%referred-store (second reference))))))
        ((and (consp value) (eq (car value) :quote) (consp (cdr value)))
         (cons (cadr value) (%journal-rest (cddr value))))
        ((and %naming-by-key (%references-p value))
         (mapcar #'%journal-object (remove-if #'%removed-reference-p value)))
        ((consp value) (cons (%journal-object (car value)) (%journal-rest (cdr value))))
        ((simple-vector-p value) (map 'vector #'%journal-object value))
        (t value)))

;;; What follows an element of a list: more of the same list, or, after a
;;; dot, a stored object, or the elements after a tag.
(defun %journal-rest (rest)
  (if (and (consp rest) (not (eq (car rest) :stored)) (not (eq (car rest) :quote)))
      (cons (%journal-object (car rest)) (%journal-rest (cdr rest)))
      (%journal-object rest)))

;;; Check ENTRY whole and answer its store, or signal an error before
;;; anything is changed: every change of a kind replay knows, every object
;;; it names there (in the store, or added by the entry), every class a
;;; stored class, every slot one its object has, and every stored object a
;;; value refers to one that will be there. A journal comes from the host's
;;; storage, so replay trusts none of it.
(defun %check-entry (entry)
  (unless (and (%proper-list-p entry) (eq (first entry) :transaction))
    (error "not a journal entry: ~S" entry))
  (let ((store (gethash (second entry) %stores))
        (added nil))
    (unless store
      (error "the journal names a store this world does not have: ~S" (second entry)))
    (dolist (change (cddr entry))
      (unless (and (%proper-list-p change) (integerp (second change)))
        (error "not a change: ~S" change))
      (when (eq (car change) :add)
        (let ((class (and (symbolp (third change)) (find-class (third change) nil))))
          (unless (typep class 'stored-class)
            (error "the journal adds an object of ~S, which is not a stored class here"
                   (third change)))
          (when (or (gethash (second change) (store-objects store))
                    (assoc (second change) added))
            (error "the journal adds object ~D twice" (second change)))
          (push (cons (second change) (%ensure-finalized class)) added))))
    ;; Each object's class as the entry goes, since a `:class` changes it.
    (dolist (change (cddr entry) store)
      (let ((class (let ((object (gethash (second change) (store-objects store))))
                     (cond ((assoc (second change) added) (cdr (assoc (second change) added)))
                           (object (class-of object))))))
        (unless class
          (error "the journal changes object ~D, which the store does not have" (second change)))
        (flet ((check-slot (name)
                 (unless (find name (class-slots class) :key #'slot-definition-name)
                   (error "the journal names a slot ~S that ~A does not have" name class))))
          (case (car change)
            (:add (dolist (slot (cdddr change))
                    (unless (and (consp slot) (null (cddr slot)))
                      (error "not a slot of an :add: ~S" slot))
                    (check-slot (first slot))
                    (when (cdr slot) (%check-journal-value (second slot) store added))))
            (:remove)
            (:set (check-slot (third change))
                  (%check-journal-value (fourth change) store added))
            (:unset (check-slot (third change)))
            (:class (let ((new (and (symbolp (third change)) (find-class (third change) nil))))
                      (unless (typep new 'stored-class)
                        (error "the journal changes an object to ~S, which is not a stored class here"
                               (third change)))
                      (%check-journal-value (cdddr change) store added)
                      (push (cons (second change) (%ensure-finalized new)) added)))
            (t (error "not a change: ~S" change))))))))

(defun %check-journal-value (value store added)
  (cond ((%removed-reference-p value) nil)
        ((and (consp value) (eq (car value) :stored))
         (let* ((reference (if %naming-by-key (%followed-reference value) value))
                (other (%referred-store (second reference))))
           (unless (or (and other (gethash (third reference) (store-objects other)))
                       (and (eq other store) (assoc (third value) added)))
             (error "the journal refers to object ~S of store ~S, which this world does not have"
                    (third value) (second value)))))
        ((and (consp value) (eq (car value) :quote) (consp (cdr value)))
         (%check-journal-value (cddr value) store added))
        ((consp value)
         (%check-journal-value (car value) store added)
         (%check-journal-value (cdr value) store added))
        ((simple-vector-p value)
         (map nil (lambda (v) (%check-journal-value v store added)) value))))
