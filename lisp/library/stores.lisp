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

;;; True while the journal is being replayed, or a transaction undone: the
;;; writes are the journal's own, and are not journalled again.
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

;;; A transaction: the store, and every write made in it, newest first, as
;;; `(object slot-name old new)`; and the objects added and removed, for
;;; the journal and for undoing.
(defstruct (transaction (:constructor %make-transaction (store)) (:copier nil))
  store (writes nil) (added nil) (removed nil))

(defmacro with-transaction ((store) &body body)
  `(%call-with-transaction ,store (lambda () ,@body)))

;;; Run THUNK in a transaction on STORE: inside one already, as part of it.
;;; When THUNK returns, the transaction's changes are journalled as one
;;; entry; when it does not (an error, a `throw`), they are undone, so the
;;; store has all of a change or none of it.
(defun %call-with-transaction (store thunk)
  (if (store-transaction store)
      (funcall thunk)
      (let ((transaction (%make-transaction store))
            (done nil))
        (setf (store-transaction store) transaction)
        (unwind-protect
             (multiple-value-prog1 (funcall thunk)
               (%journal-transaction transaction)
               (setq done t))
          (setf (store-transaction store) nil)
          (unless done (%undo-transaction transaction))))))

;;; Put back what an unfinished transaction changed, newest first.
(defun %undo-transaction (transaction)
  (let ((%replaying t)
        (store (transaction-store transaction)))
    (dolist (write (transaction-writes transaction))
      (destructuring-bind (object name old new) write
        (declare (ignore new))
        (if (eq old '%unbound)
            (slot-makunbound object name)
            (setf (slot-value object name) old))))
    (dolist (object (transaction-added transaction))
      (%forget-object store object))
    (dolist (entry (transaction-removed transaction))
      (%remember-object store (first entry) (second entry)))))

;;; ------------------------------------------------------------------------
;;; Seeing writes

(define-condition changed-outside-transaction (error)
  ((store :initarg :store :reader changed-store)
   (object :initarg :object :reader changed-object))
  (:report (lambda (condition stream)
             (format stream "~A is in the journalled store ~A,~%and was changed outside a transaction."
                     (changed-object condition) (%store-label (changed-store condition))))))

(defmethod (setf slot-value-using-class) :around (new (class stored-class) object slot)
  (let ((store (and (not %replaying) (object-store object))))
    (cond ((or (null store) (not (store-journalled store)))
           (call-next-method))
          ((store-transaction store)
           (let ((name (slot-definition-name slot)))
             (push (list object name
                         (if (slot-boundp-using-class class object slot)
                             (slot-value-using-class class object slot)
                             '%unbound)
                         new)
                   (transaction-writes (store-transaction store))))
           (call-next-method))
          (t
           (restart-case (error 'changed-outside-transaction :store store :object object)
             (journal-change ()
               :report "Make this change through the store"
               (with-transaction (store)
                 (setf (slot-value-using-class class object slot) new)))
             (change-unjournalled ()
               :report "Change it anyway, unjournalled"
               (let ((%replaying t))
                 (setf (slot-value-using-class class object slot) new))))))))

;;; ------------------------------------------------------------------------
;;; Adding, removing, updating

(defun %remember-object (store object number)
  (setf (gethash object (store-numbers store)) number
        (gethash number (store-objects store)) object
        (gethash object %object-stores) store)
  (push object (store-contents store))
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

;;; Put OBJECT in STORE. In a journalled store, its class and every bound
;;; slot are journalled, so that replay makes it again.
(defun store-add (store object)
  (when (object-store object)
    (error "~A is already in a store" object))
  (if (store-journalled store)
      (with-transaction (store)
        (%remember-object store object (store-next-number store))
        (push object (transaction-added (store-transaction store))))
      (%remember-object store object (store-next-number store)))
  object)

(defun store-remove (store object)
  (unless (eq (object-store object) store)
    (error "~A is not in this store" object))
  (if (store-journalled store)
      (with-transaction (store)
        (let ((number (%forget-object store object)))
          (push (list object number) (transaction-removed (store-transaction store)))))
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
;;; change...)`, each change one of `(:add number class (slot value)...)`,
;;; `(:remove number)` and `(:set number slot value)`. A value is written
;;; readably: a number, character, string, symbol, or a list or vector of
;;; those, and a stored object of any store as `(:stored store number)`. A
;;; value that cannot be written so cannot be journalled, which is an error
;;; before anything is changed.

;;; Where entries go: a function of the entry's text. G3 makes it the host's
;;; journal; until then, and in tests, a list in the world.
(defvar %data-journal nil)
(defvar %journal-data #'(lambda (text) (push text %data-journal)))

(defun %journal-transaction (transaction)
  (let ((store (transaction-store transaction)))
    (when (and (store-journalled store) (not %replaying))
      (let ((changes nil))
        (dolist (object (reverse (transaction-added transaction)))
          (push (%add-change store object) changes))
        (dolist (entry (reverse (transaction-removed transaction)))
          (push (list :remove (second entry)) changes))
        ;; Each slot's last value, once, oldest write first.
        (let ((seen nil))
          (dolist (write (transaction-writes transaction))
            (destructuring-bind (object name old new) write
              (declare (ignore old))
              (let ((number (gethash object (store-numbers store))))
                (when (and number
                           (not (member object (transaction-added transaction)))
                           (not (member (cons object name) seen :test #'equal)))
                  (push (cons object name) seen)
                  (push (list :set number name (%journal-value new)) changes))))))
        (when changes
          (funcall %journal-data
                   (%journal-text (list* :transaction (store-id store) (nreverse changes)))))))))

(defun %add-change (store object)
  (list* :add (gethash object (store-numbers store)) (class-name (class-of object))
         (mapcan (lambda (slot)
                   (let ((name (slot-definition-name slot)))
                     (if (slot-boundp object name)
                         (list (list name (%journal-value (slot-value object name))))
                         nil)))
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

;;; Apply the entries written since the last snapshot, oldest first.
(defun replay-data-journal (texts)
  (let ((%replaying t))
    (dolist (text texts)
      (%replay-entry (with-standard-io-syntax
                       (let ((*read-eval* nil) (*package* (find-package "KEYWORD")))
                         (read-from-string text)))))))

(defun %replay-entry (entry)
  (let ((store (gethash (second entry) %stores)))
    (unless store (error "the journal names a store this world does not have: ~S" (second entry)))
    (dolist (change (cddr entry))
      (case (car change)
        (:add (destructuring-bind (number class &rest slots) (cdr change)
                (let ((object (allocate-instance (find-class class))))
                  (dolist (slot slots)
                    (setf (slot-value object (first slot)) (%journal-object (second slot))))
                  (%remember-object store object number))))
        (:remove (let ((object (gethash (second change) (store-objects store))))
                   (when object (%forget-object store object))))
        (:set (let ((object (gethash (second change) (store-objects store))))
                (when object
                  (setf (slot-value object (third change)) (%journal-object (fourth change))))))))))

;;; A journalled value as an object: a stored object found by its numbers.
(defun %journal-object (value)
  (cond ((and (consp value) (eq (car value) :stored))
         (let ((store (gethash (second value) %stores)))
           (and store (gethash (third value) (store-objects store)))))
        ((consp value) (cons (%journal-object (car value)) (%journal-object (cdr value))))
        ((and (vectorp value) (not (stringp value))) (map 'vector #'%journal-object value))
        (t value)))
