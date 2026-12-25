;;; Names with no value, and the restarts that go on from one (#331): try
;;; the name again, use another value or function, and give a variable one.
;;; What was already worked out of the form around the name is kept.

(defmacro with-answer ((type restart &rest arguments) form)
  `(handler-bind ((,type (lambda (c)
                           (let ((r (find-restart ',restart c)))
                             (invoke-restart r ,@arguments)))))
     ,form))

(list 1 (with-answer (undefined-function use-value #'list) (missing-function 2 3)) 4)
(with-answer (undefined-function use-value 'vector) (missing-function 2 3))
(with-answer (undefined-function use-value #'+) (funcall #'missing-function 2 3))

;;; The function defined while the error waited.
(handler-bind ((undefined-function
                 (lambda (c)
                   (setf (fdefinition (cell-error-name c)) (lambda (x) (* x 10)))
                   (continue c))))
  (list :now (defined-late 7)))
(defined-late 8)

(list 1 (with-answer (unbound-variable use-value :used) missing-variable) 4)
(boundp 'missing-variable)
(list 1 (with-answer (unbound-variable store-value :stored) missing-variable) 4)
(symbol-value 'missing-variable)

(handler-bind ((unbound-variable
                 (lambda (c)
                   (set (cell-error-name c) :set-meanwhile)
                   (continue c))))
  (list :now set-late))

;;; Trying again before anything changed is the same error again.
(let ((tries 0))
  (handler-bind ((unbound-variable
                   (lambda (c)
                     (incf tries)
                     (when (= tries 3) (set (cell-error-name c) :third-time))
                     (continue c))))
    (list never-yet tries)))

;;; The restarts' functions.
(handler-bind ((unbound-variable (lambda (c) (use-value 5 c)))) (+ 1 no-such-number))
(handler-bind ((unbound-variable (lambda (c) (store-value 6 c)))) (+ 1 a-new-number))
(symbol-value 'a-new-number)

;;; Handled the ordinary way, as before.
(handler-case (missing-function 1) (undefined-function (c) (cell-error-name c)))
(handler-case (list missing-again) (unbound-variable (c) (cell-error-name c)))
(handler-case (funcall 'missing-function 1) (undefined-function (c) (cell-error-name c)))
(handler-case (missing-function 1) (error () :an-error))

;;; Inside a function, in tail position and not.
(defun in-tail (x) (missing-function x))
(defun not-in-tail (x) (list (missing-function x) (missing-function (+ x 1))))
(with-answer (undefined-function use-value #'1+) (in-tail 1))
(with-answer (undefined-function use-value #'1+) (not-in-tail 1))
