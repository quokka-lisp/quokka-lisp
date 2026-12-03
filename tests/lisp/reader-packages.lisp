;;;; A package marker the reader cannot follow (#243): a package that does
;;;; not exist, a symbol not in the package, and one that is there but not
;;;; external. Each is a reader-error and a package-error both, about the
;;;; package, or about its name when there is none, as SBCL signals them.
;;;; Tier 1: compiled and SBCL only.

(progn (defpackage "RPE-INSIDE" (:use) (:export "OUTSIDE")) t)
(intern "INSIDE" "RPE-INSIDE")

(defun read-package-error (text)
  (handler-case (progn (read-from-string text) :read)
    (error (c)
      (let ((about (package-error-package c)))
        (list (typep c 'reader-error) (typep c 'package-error)
              (if (packagep about) (package-name about) about))))))

(read-package-error "rpe-no-such-package:x")
(read-package-error "rpe-inside:no-such-symbol")
(read-package-error "rpe-inside:inside")
(read-package-error "rpe-inside:outside")
(read-package-error "rpe-inside::inside")
(read-package-error "keyword:new-keyword-zz")

;; The message names the symbol and the package.
(handler-case (read-from-string "rpe-inside:inside")
  (error (c)
    (let ((message (princ-to-string c)))
      (list (not (null (search "\"INSIDE\"" message)))
            (not (null (search "RPE-INSIDE" message)))))))
