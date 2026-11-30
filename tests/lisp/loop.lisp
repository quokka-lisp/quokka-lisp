;;; LOOP (#146), a port of MIT LOOP as SBCL has it. Tier 1: compiled and
;;; SBCL only. Every clause of CLHS 6.1 at least once; no float is printed
;;; and nothing depends on what CLHS leaves unspecified.

;; The simple loop.
(let ((n 0)) (loop (setq n (+ n 1)) (when (> n 4) (return n))))

;; Arithmetic.
(loop for i from 1 to 5 collect i)
(loop for i from 0 below 10 by 3 collect i)
(loop for i upfrom 2 to 4 collect i)
(loop for i from 10 downto 7 collect i)
(loop for i from 10 above 7 collect i)
(loop for i downfrom 3 to 1 collect i)
(loop for i below 3 collect i)
(loop repeat 4 collect :x)
(loop repeat 0 collect :x)

;; Lists and vectors.
(loop for x in '(a b c) collect (list x))
(loop for x in '(1 2 3 4 5) by #'cddr collect x)
(loop for x on '(1 2 3) collect x)
(loop for (a b) on '(1 2 3 4) by #'cddr collect (list b a))
(loop for (k . v) in '((a . 1) (b . 2)) collect k collect v)
(loop for (a (b c)) in '((1 (2 3)) (4 (5 6))) collect (+ a b c))
(loop for x across #(1 2 3) collect (* x 10))
(loop for ch across "abc" collect (char-upcase ch))

;; Equals and then, and parallel stepping with AND.
(loop for i below 4 for sq = (* i i) collect sq)
(loop for x = 1 then (* x 2) repeat 5 collect x)
(loop for x = 1 then y and y = 2 then (+ x y) repeat 5 collect x)

;; Accumulation.
(loop for x in '(1 2 3) sum x)
(loop for x in '(1 nil 2 nil) count x)
(loop for x in '(3 9 2) maximize x)
(loop for x in '(3 9 2) minimize x)
(loop for x in '((a) (b c)) append x)
(loop for x in '((a) (b c)) nconc (copy-list x))
(loop for x in '(1 2 3) collect x into l finally (return (reverse l)))
(loop for x in '(1 2 3) sum x into s count t into n finally (return (list s n)))
(loop for x in '(1 2 3) collecting x appending (list x x))

;; Termination.
(loop for x in '(1 2 3 4) while (< x 3) collect x)
(loop for x in '(1 2 3 4) until (= x 3) collect x)
(loop for x in '(2 4 6) always (evenp x))
(loop for x in '(2 4 5) always (evenp x))
(loop for x in '(1 3 5) never (evenp x))
(loop for x in '(1 4 5) thereis (and (evenp x) x))
(loop for i from 0 do (when (= i 3) (loop-finish)) finally (return i))

;; Conditionals.
(loop for x in '(1 2 3 4 5 6) when (evenp x) collect x)
(loop for x in '(1 2 3 4 5 6) unless (evenp x) collect x)
(loop for x in '(1 2 3) if (= x 2) collect :two else collect x end)
(loop for x in '(1 2 3 4) when (evenp x) collect x and sum x into s finally (return s))
(loop for x in '(1 nil 3) when x collect it)
(loop for x in '((1) nil (3)) thereis (car x))

;; WITH, NAMED, INITIALLY, FINALLY, RETURN.
(loop with a = 1 and b = 2 repeat 1 collect (+ a b))
(loop with acc = nil for x in '(1 2) do (push x acc) finally (return acc))
(loop named outer for i below 5 do (loop for j below 5 do (when (= (* i j) 6) (return-from outer (list i j)))))
(let ((seen nil)) (loop initially (push :start seen) for x in '(1 2) do (push x seen) finally (push :end seen)) (reverse seen))
(loop for x in '(1 2 3) do (when (= x 2) (return :early)))
(loop for x in '(1 2 3) return x)

;; Hash tables and packages.
(let ((h (make-hash-table)))
  (setf (gethash 1 h) :one (gethash 2 h) :two)
  (sort (loop for k being the hash-keys of h collect k) #'<))
(let ((h (make-hash-table)))
  (setf (gethash 1 h) 10 (gethash 2 h) 20)
  (loop for v being the hash-values of h using (hash-key k) sum (+ k v)))
(let ((p (make-package "LOOP-TEST-PKG" :use nil)))
  (intern "A" p) (intern "B" p)
  (sort (loop for s being the symbols of p collect (symbol-name s)) #'string<))

;; Types.
(loop for x of-type fixnum from 1 to 3 sum x)
(loop for x fixnum in '(1 2) collect x)
(loop for (a b) of-type (fixnum fixnum) in '((1 2) (3 4)) collect (+ a b))

;; Errors a LOOP must report.
(handler-case (macroexpand '(loop for x in '(1) foo)) (program-error () :program-error))
(handler-case (macroexpand '(loop for x in '(1) collect x for y in '(2))) (program-error () :program-error))
(handler-case (macroexpand '(loop with x = 1 with x = 2 return x)) (program-error () :program-error))
