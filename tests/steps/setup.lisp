;;;; What the step benchmark's forms are measured against (#169): a few
;;;; classes, generic functions and objects. Each form in `forms.txt` is
;;;; put into a function that evaluates it a thousand times; the steps
;;;; that takes, less the steps of an empty loop, is the form's cost.
;;;; A name bound here is read by those forms: change one and the counts
;;;; in `baseline.txt` change with it.

(defclass a () ((x :initform 1 :accessor ax)))
(defclass big ()
  ((s0 :initform 0) (s1 :initform 0) (s2 :initform 0) (s3 :initform 0) (s4 :initform 0)
   (s5 :initform 0) (s6 :initform 0) (s7 :initform 0) (s8 :initform 0)
   (s9 :initform 0 :accessor s9)))
(defstruct pt x)
;; A stored class's instance (#227): the store watches only writes, so its
;; reads should cost what a plain class's do.
(defclass card () ((name :initform "" :accessor card-name))
  (:metaclass quokka-stores:stored-class))

(defun plain (o) o)
(defgeneric g0 ())
(defmethod g0 () 1)
(defgeneric g1 (o))
(defmethod g1 ((o a)) 1)
(defmethod g1 ((o integer)) 2)
(defmethod g1 ((o pt)) 3)
(defgeneric g2 (o p))
(defmethod g2 ((o a) (p a)) 1)
(defgeneric ge (o))
(defmethod ge ((o (eql :k))) 1)
(defmethod ge ((o a)) 2)
(defgeneric around (o))
(defmethod around ((o a)) 1)
(defmethod around :around ((o a)) (call-next-method))
(defmethod around :before ((o a)) nil)
(defgeneric poly (o))
(defmethod poly ((o t)) 1)
(defclass c0 () ()) (defclass c1 () ()) (defclass c2 () ()) (defclass c3 () ())
(defclass c4 () ()) (defclass c5 () ()) (defclass c6 () ()) (defclass c7 () ())
(defclass c8 () ()) (defclass c9 () ())
(define-condition bench-error (error) ())

(defvar *a* (make-instance 'a))
(defvar *big* (make-instance 'big))
(defvar *p* (make-pt :x 1))
(defvar *card* (make-instance 'card))
(defvar *v* (vector (make-instance 'c0) (make-instance 'c1) (make-instance 'c2)
                    (make-instance 'c3) (make-instance 'c4) (make-instance 'c5)
                    (make-instance 'c6) (make-instance 'c7) (make-instance 'c8)
                    (make-instance 'c9)))
(defvar *list* (list 1 2 3 4 5 6 7 8 9 10))
(defvar *string* "0123456789012345678901234567890123456789")
(defvar *text* (make-instance 'quokka-ui:text-record))

;;; A picture like the Tower of Hanoi's: a base, three pegs and four disks,
;;; each disk a presentation, at a fractional width (#169, step E's
;;; measurements).
(defclass pegs (quokka-ui:viewer) ())
(defmethod quokka-ui:display-viewer ((v pegs) stream)
  (quokka-ui:with-drawing (stream :width 300 :height 180 :scale :fit)
    (quokka-ui:draw-rectangle* 10 160 290 166 :ink quokka-ui:+structure+)
    (dotimes (peg 3)
      (quokka-ui:draw-rectangle* (+ 53 (* peg 95)) 50 (+ 57 (* peg 95)) 160
                                 :ink quokka-ui:+structure+))
    (dotimes (disk 4)
      (quokka-ui:with-output-as-presentation (stream (+ disk 1) 'disk)
        (let ((half (+ 10 (* 34 (/ (+ disk 1) 4)))))
          (quokka-ui:draw-rectangle* (- 55 half) (- 148 (* disk 14)) (+ 55 half) (- 160 (* disk 14))
                                     :ink quokka-ui:+coral+ :corner-radius 3))))))
(defvar *pegs* (make-instance 'pegs))
(defvar *drawing* (make-instance 'quokka-ui:drawing-record))

;;; A list of a hundred rows, each a presentation of its number, with a
;;; marker on one; and the same with a button on every row, as the
;;; Rolodex's rows have Edit and Delete. Phase 6's speed target is an event
;;; at such a list in under 50 ms (#231); an event at a viewer is a
;;; redisplay of its contents.
(defclass rows (quokka-ui:viewer) ((marked :initform 0 :accessor marked)
                                   (buttons :initarg :buttons :initform nil :reader buttons)))
(quokka-ui:define-command (bench-row :applies-to rows :label "Row") (v) v)
(defmethod quokka-ui:display-viewer ((v rows) stream)
  (dotimes (row 100)
    (quokka-ui:present row 'integer :stream stream)
    (write-string (if (eql row (marked v)) " <" "  ") stream)
    (when (buttons v) (quokka-ui:command-button stream 'bench-row))
    (terpri stream)))
(defvar *rows* (make-instance 'rows))
(defvar *button-rows* (make-instance 'rows :buttons t))
;;; The same rows with a button, each in `updating-output` keyed by its
;;; number and cached on whether it has the marker (#299): a move draws two.
(defclass updating-rows (rows) ())
(defmethod quokka-ui:display-viewer ((v updating-rows) stream)
  (dotimes (row 100)
    (quokka-ui:updating-output (stream :unique-id row :cache-value (eql row (marked v)))
      (quokka-ui:present row 'integer :stream stream)
      (write-string (if (eql row (marked v)) " <" "  ") stream)
      (quokka-ui:command-button stream 'bench-row)
      (terpri stream))))
(defvar *updating-rows* (make-instance 'updating-rows :buttons t))
;;; The browser (#325): drawn again with nothing changed, as after every
;;; event while it is on the screen, and with a package chosen, alternately
;;; the 978-name `COMMON-LISP` and the smaller `QUOKKA-UI`.
(defvar *browser* (make-instance 'quokka-env:system-browser))
(setf (quokka::%browser-package *browser*) (find-package "QUOKKA-UI"))
(quokka::%redisplay-contents *browser*)

;;; What the page sends as a person types (#236): an `:edit` carries the
;;; editor's whole text, here a thousand characters of definitions, and in
;;; the second a documentation string in each, whose escaped quotes take
;;; the event reader off its plain path. Tab asks for the token at the
;;; caret, at the end of the text.
(defun bench-text (line length)
  (let ((text ""))
    (do () ((>= (length text) length) (subseq text 0 length))
      (setq text (concatenate 'string text line (string #\Newline))))))
(defun bench-edit (text)
  (format nil "(:edit :target 1 :text ~S :start ~D :end ~D)" text (length text) (length text)))
(defvar *edit-text*
  (bench-text "(defun next-state (state) (list (car state) (cdr state)))" 1000))
(defvar *edit-1000* (bench-edit *edit-text*))
(defvar *edit-escaped-1000*
  (bench-edit (bench-text "(defun next-state (state) \"Answer the \\\"next\\\" state.\" state)" 1000)))
;;; What it sends for each key after the first (#309), and putting that into
;;; the thousand characters.
(defvar *edit-change*
  "(:edit :target 1 :change (1 2 500 500 \"x\") :start 501 :end 501)")
(defvar *edit-package* (find-package "COMMON-LISP-USER"))
;;; Enter or Tab asks where a line goes (#322), reading the text from its
;;; start: after five lines of a definition, and on the last line of the
;;; thousand characters above.
(defvar *indent-text*
  (format nil "(defun area (shape)~%  (let ((w (width shape))~%        (h (height shape)))~%    (if (circle-p shape)~%        (* pi w w)~%"))
(defvar *edit-last-line* (quokka::%line-start *edit-text* 1000))
;; A package of a fixed 2,300 names that begin with `%`, about as many as
;; QUOKKA sees, for Tab after `(bench-names::%` (#238): QUOKKA's own grow with
;; every helper the library gains, and would move the count with them.
(defpackage "BENCH-NAMES" (:use))
(dotimes (i 2300) (intern (format nil "%NAME-~D" i) "BENCH-NAMES"))
