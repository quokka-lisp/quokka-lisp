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
;;;; protocol (#152, chapter 112). Inside `with-transaction` a write is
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

;;; A promise that an object never leaves this world: an export (phase 8)
;;; writes a private store empty and refuses a private object found
;;; anywhere else. Here it is only a class.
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
  transaction)

;;; Every store, by number; the store each stored object is in.
(defvar %stores (make-hash-table))
(defvar %store-count 0)
(defvar %object-stores (make-hash-table :test 'eq))

;;; True while the journal is being replayed: the writes are the journal's
;;; own, and are not journalled again.
(defvar %replaying nil)

(defun make-store (&key journalled private name)
  (let ((store (%make-store :id (setq %store-count (+ %store-count 1))
                            :journalled journalled :private private :name name)))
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
(defun %store-label (store)
  (or (store-name store) "a journalled store"))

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
(defstruct (transaction (:constructor %make-transaction (store)) (:copier nil))
  store (log nil) (state :open))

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
  (let ((store (transaction-store transaction)))
    (dolist (entry (transaction-log transaction))
      (case (car entry)
        (:slot (%restore-slot (second entry) (third entry) (fourth entry)))
        ;; The old layout and slot vector, exactly: `change-class` back
        ;; would lose the slots the change dropped and run initforms again.
        (:class (%set-instance-slots (second entry) (fourth entry))
                (%set-instance-wrapper (second entry) (third entry)))
        (:add (%forget-object store (second entry)))
        (:remove (%remember-object store (second entry) (third entry) (fourth entry)))))))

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
             (format stream "~A is in the journalled store ~A,~%and was changed outside a transaction."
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
    (if (or (null store) (not (store-journalled store)))
        (funcall write)
        (%journalled-change
         store object
         (lambda (transaction)
           (when transaction
             (let ((name (slot-definition-name slot)))
               (unless (%slot-logged-p (transaction-log transaction) object name)
                 (push (list :slot object name
                             (if (slot-boundp-using-class class object slot)
                                 (slot-value-using-class class object slot)
                                 %slot-unbound-marker))
                       (transaction-log transaction)))))
           (funcall write))))))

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
        (call-next-method)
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
(defun store-add (store object)
  (when (object-store object)
    (error "~A is already in a store" object))
  (if (store-journalled store)
      (progn
        (unless (typep (class-of object) 'stored-class)
          (error "~S cannot be kept in ~A: a journalled store keeps only instances of a class~%whose metaclass is stored-class, since only their changes are seen."
                 object (%store-label store)))
        (with-transaction (store)
          (let ((number (store-next-number store)))
            (%remember-object store object number)
            (push (list :add object number) (transaction-log (store-transaction store))))))
      (%remember-object store object (store-next-number store)))
  object)

(defun store-remove (store object)
  (unless (eq (object-store object) store)
    (error "~A is not in this store" object))
  (if (store-journalled store)
      (with-transaction (store)
        (let* ((position (position object (store-contents store)))
               (number (%forget-object store object)))
          (push (list :remove object number position)
                (transaction-log (store-transaction store)))))
      (%forget-object store object))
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
;;; The data journal
;;;
;;; An entry is the text of one transaction, `(:transaction store-number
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

;;; Where entries go: a function of the entry's text. G3 makes it the host's
;;; journal; until then, and in tests, a list in the world.
(defvar %data-journal nil)
(defvar %journal-data #'(lambda (text) (push text %data-journal)))

(defun %journal-transaction (transaction)
  (let ((store (transaction-store transaction)))
    (when (and (store-journalled store) (not %replaying))
      (let ((changes (%transaction-changes store (reverse (transaction-log transaction)))))
        (when changes
          (funcall %journal-data
                   (%journal-text (list* :transaction (store-id store) changes))))))))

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

;;; VALUE as the journal writes it; an error if it cannot be.
(defun %journal-value (value)
  (cond ((or (numberp value) (characterp value) (stringp value) (symbolp value)) value)
        ((object-store value)
         (list :stored (store-id (object-store value))
               (gethash value (store-numbers (object-store value)))))
        ((consp value) (cons (%journal-value (car value)) (%journal-value (cdr value))))
        ((vectorp value) (map 'vector #'%journal-value value))
        (t (error "~S cannot be written to the journal" value))))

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
(defun %replay-entry (entry)
  (let ((store (%check-entry entry))
        (made nil))
    (dolist (change (cddr entry))
      (when (eq (car change) :add)
        (let ((object (allocate-instance (find-class (third change)))))
          (%remember-object store object (second change))
          (push (cons (second change) object) made))))
    (dolist (change (cddr entry))
      (let ((object (gethash (second change) (store-objects store))))
        (case (car change)
          (:add (%fill-added (cdr (assoc (second change) made)) (cdddr change)))
          (:remove (%forget-object store object))
          (:set (setf (slot-value object (third change)) (%journal-object (fourth change))))
          (:unset (slot-makunbound object (third change)))
          (:class (apply #'change-class object (find-class (third change))
                         (%journal-object (cdddr change)))))))))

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

;;; A journalled value as an object: a stored object found by its numbers.
;;; `%check-entry` has made sure that every one is there.
(defun %journal-object (value)
  (cond ((and (consp value) (eq (car value) :stored))
         (gethash (third value) (store-objects (gethash (second value) %stores))))
        ((consp value) (cons (%journal-object (car value)) (%journal-object (cdr value))))
        ((and (vectorp value) (not (stringp value))) (map 'vector #'%journal-object value))
        (t value)))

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
  (cond ((and (consp value) (eq (car value) :stored))
         (let ((other (gethash (second value) %stores)))
           (unless (or (and other (gethash (third value) (store-objects other)))
                       (and (eq other store) (assoc (third value) added)))
             (error "the journal refers to object ~S of store ~S, which this world does not have"
                    (third value) (second value)))))
        ((consp value)
         (%check-journal-value (car value) store added)
         (%check-journal-value (cdr value) store added))
        ((and (vectorp value) (not (stringp value)))
         (map nil (lambda (v) (%check-journal-value v store added)) value))))
