;;;; The Tower of Hanoi tutorial's code (docs/tutorials/tower-of-hanoi.md),
;;;; form by form as a person types it into the listener. Phase 5's gate
;;;; types these forms through the renderer's model (#199); keep them as
;;;; the tutorial prints them.

(defpackage :hanoi
  (:use :common-lisp :quokka-ui)
  (:export #:hanoi-viewer #:solve))

(in-package :hanoi)

(defun solve (n &optional (from 0) (to 2) (via 1))
  "The moves that take N disks from peg FROM to peg TO, as (FROM . TO) pairs."
  (if (zerop n)
      '()
      (append (solve (1- n) from via to)
              (list (cons from to))
              (solve (1- n) via to from))))

(defun start-position (n)
  "All N disks on the first peg."
  (vector (loop for disk from 1 to n collect disk) '() '()))

(defun apply-move (pegs move)
  "The position after MOVE, a (FROM . TO) pair. PEGS is not changed."
  (let ((pegs (copy-seq pegs))
        (disk (first (aref pegs (car move)))))
    (setf (aref pegs (car move)) (rest (aref pegs (car move))))
    (push disk (aref pegs (cdr move)))
    pegs))

(defun positions (n)
  "Every position from the start to the end, one more than there are moves."
  (let ((pegs (start-position n)))
    (cons pegs
          (loop for move in (solve n)
                collect (setf pegs (apply-move pegs move))))))

(define-viewer hanoi-viewer ()
  ((disks :initarg :disks :initform 4 :reader disks)
   (step :initform 0 :accessor current-step)
   (all-positions :reader all-positions))
  (:minimum-size 320 220))

(defmethod initialize-instance :after ((v hanoi-viewer) &key)
  (setf (slot-value v 'all-positions)
        (coerce (positions (disks v)) 'vector)))

(defmethod viewer-title ((v hanoi-viewer))
  (format nil "Tower of Hanoi · move ~D of ~D"
          (current-step v) (1- (length (all-positions v)))))

(defparameter *disk-inks*
  (list +coral+ +amber+ +teal+ +blue+ +purple+ +pink+))

(defun peg-x (peg) (+ 55 (* peg 95)))

(defun draw-disk (stream disk n x level)
  (let ((half-width (+ 10 (* 34 (/ disk n))))
        (bottom (- 160 (* level 14))))
    (with-output-as-presentation (stream disk 'disk)
      (draw-rectangle* (- x half-width) (- bottom 12) (+ x half-width) bottom
                       :ink (nth (mod (1- disk) 6) *disk-inks*)
                       :corner-radius 3))))

(defmethod display-viewer ((v hanoi-viewer) stream)
  (let ((pegs (aref (all-positions v) (current-step v)))
        (n (disks v)))
    (with-drawing (stream :width 300 :height 180 :scale :fit)
      (draw-rectangle* 10 160 290 166 :ink +structure+)
      (dotimes (peg 3)
        (let ((x (peg-x peg)))
          (draw-rectangle* (- x 2) 50 (+ x 2) 160 :ink +structure+)
          (loop for disk in (reverse (aref pegs peg))
                for level from 0
                do (draw-disk stream disk n x level)))))))

(defun last-step (v) (1- (length (all-positions v))))

(define-command (step-back :applies-to hanoi-viewer
                                  :label "Back" :keys (:arrow-left) :bar t
                                  :when (plusp (current-step v)))
    (v)
  (decf (current-step v)))

(define-command (step-forward :applies-to hanoi-viewer
                                     :label "Forward" :keys (:arrow-right) :bar t
                                     :when (< (current-step v) (last-step v)))
    (v)
  (incf (current-step v)))
