;;;; The Rolodex tutorial's code (docs/tutorials/rolodex.md), form by form
;;;; as a person types it into the listener. Phase 6's gate types these
;;;; forms through the renderer's model (#297); keep them as the tutorial
;;;; prints them, one blank line between forms and none inside one.

(defpackage :rolodex
  (:use :common-lisp :quokka-ui :quokka-stores)
  (:export #:card #:card-list #:rolodex-layout))

(in-package :rolodex)

(defclass card (private-object)
  ((name  :initarg :name  :accessor name)
   (phone :initarg :phone :initform "" :accessor phone)
   (email :initarg :email :initform "" :accessor email)
   (notes :initarg :notes :initform "" :accessor notes))
  (:metaclass stored-class))

(defmethod print-object ((card card) stream)
  (print-unreadable-object (card stream :type t)
    (princ (name card) stream)))

(defvar *cards* (make-store :private t :journalled t :name '*cards*)
  "Every card in the Rolodex.")

(defun matching-cards (text)
  "The cards whose name contains TEXT, in alphabetical order."
  (sort (remove-if-not (lambda (card)
                         (search text (name card) :test #'char-equal))
                       (store-items *cards*))
        #'string-lessp :key #'name))

(define-viewer card-list ()
  ((search-text :initform "" :accessor search-text))
  (:title "Rolodex")
  (:minimum-size 360 240))

(define-presentation-method present (card (type card) stream view)
  (write-string (name card) stream))

(defmethod display-viewer ((v card-list) stream)
  (text-field stream (search-text v) :placeholder "Search names")
  (let ((cards (matching-cards (search-text v))))
    (if (null cards)
        (format stream "~&No card matches ~S." (search-text v))
        (formatting-table (stream)
          (dolist (card cards)
            (formatting-row (stream)
              (formatting-cell (stream) (present card 'card :stream stream))
              (formatting-cell (stream) (princ (phone card) stream))
              (formatting-cell (stream)
                (command-button stream 'edit-card card)
                (command-button stream 'delete-card card))))))))

(define-command (new-card :applies-to card-list
                          :label "New card" :bar t :keys (#\n)
                          :when (not (editing-p)))
    (v)
  (open-editor nil))

(define-command (edit-card :applies-to card-list :label "Edit"
                           :when (not (editing-p)))
    (v (card 'card))
  (open-editor card))

(define-command (delete-card :applies-to card-list :label "Delete"
                             :confirm (format nil "Delete ~A?" (name card)))
    (v (card 'card))
  (store-remove *cards* card))

(define-viewer card-editor ()
  ((card :initarg :card :initform nil :reader edited-card)
   (draft :accessor draft))
  (:minimum-size 300 220))

(defmethod initialize-instance :after ((e card-editor) &key)
  (let ((card (edited-card e)))
    (setf (draft e)
          (if card
              (list :name (name card) :phone (phone card)
                    :email (email card) :notes (notes card))
              (list :name "" :phone "" :email "" :notes "")))))

(defmethod viewer-title ((e card-editor))
  (if (edited-card e)
      (format nil "Edit ~A" (name (edited-card e)))
      "New card"))

(defmethod display-viewer ((e card-editor) stream)
  (accepting-values (stream)
    (text-field stream (getf (draft e) :name)  :label "Name"  :type 'name-text
                :check (lambda (name) (name-free-p name (edited-card e))))
    (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number)
    (text-field stream (getf (draft e) :email) :label "Email" :type 'email-address)
    (text-field stream (getf (draft e) :notes) :label "Notes" :type 'paragraph)))

(defun editing-p ()
  "True while the editor slot holds a card being edited."
  (viewer-in-slot :detail))

(define-presentation-type name-text () :inherit-from 'string)

(define-presentation-method parse-input ((type name-text) text)
  (let ((name (string-trim " " text)))
    (if (plusp (length name))
        name
        (error 'input-not-of-required-type :string text :type type
               :format-control "A card needs a name."))))

(define-presentation-type email-address () :inherit-from 'string)

(define-presentation-method parse-input ((type email-address) text)
  (if (or (string= text "") (find #\@ text))
      text
      (error 'input-not-of-required-type :string text :type type
             :format-control "An email address has an @ in it.")))

(define-presentation-type phone-number () :inherit-from 'string)

(define-presentation-method parse-input ((type phone-number) text)
  (if (every (lambda (c) (or (digit-char-p c) (find c " +-()"))) text)
      text
      (error 'input-not-of-required-type :string text :type type
             :format-control "A phone number is digits, spaces and + - ( ).")))

(defun name-free-p (name editing)
  (or (notany (lambda (card)
                (and (not (eq card editing)) (string-equal (name card) name)))
              (store-items *cards*))
      "There is already a card with that name."))

(define-command (save-card :applies-to card-editor
                           :label "Save" :bar t :keys (#\Return)
                           :when (viewer-fields-valid-p e))
    (e)
  (let ((card (edited-card e)))
    (if card
        (apply #'store-update *cards* card (draft e))
        (store-add *cards* (apply #'make-instance 'card (draft e)))))
  (close-viewer e))

(define-command (cancel-edit :applies-to card-editor
                             :label "Cancel" :bar t :keys (#\Escape))
    (e)
  (close-viewer e))

(define-layout rolodex-layout ()
  (:side-by-side (:slot :main :weight 3)
                 (:slot :detail :weight 2)))

(defun open-editor (card)
  (open-viewer 'card-editor :card card :slot :detail))
