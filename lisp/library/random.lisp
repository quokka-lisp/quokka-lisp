;;;; random.lisp — random numbers (CLHS 12.2, `random`; phase 5 step C, #146)
;;;;
;;;; `random`, `make-random-state`, `random-state-p` and `*random-state*`.
;;;; The generator is xoshiro128** (Blackman and Vigna, "Scrambled Linear
;;;; Pseudorandom Number Generators", 2018): four 32-bit words of state, and
;;;; each number made by shifts, rotations, exclusive ors and two small
;;;; multiplications. We chose it over the Mersenne Twister, which SBCL uses,
;;;; because its whole state is four words a person can print and its step
;;;; fits in a few lines; and because every product in it stays well inside a
;;;; fixnum, where the Twister's seeding multiplies two 32-bit numbers into a
;;;; bignum. No program can depend on SBCL's numbers anyway: CLHS leaves the
;;;; sequence to the implementation.
;;;;
;;;; A world starts with the same `*random-state*` every time, as SBCL's
;;;; does, so a program that does not ask for a fresh one is repeatable.
;;;; `(make-random-state t)` seeds one from the host's clock: the machine has
;;;; no clock and no source of chance of its own (`docs/processes.md`).

;;; A state: its four words, in a simple vector. Printed as a structure, so
;;; that `#S(random-state ...)` reads back the same state (CLHS asks that a
;;; random state print readably).
(defstruct (random-state (:constructor %make-random-state)
                         (:constructor %random-state-of-words (words))
                         (:copier nil))
  words)

(defun %copy-random-state (state)
  (%random-state-of-words (copy-seq (random-state-words state))))

;;; Written in decimal: the reader that builds the world reads no radix
;;; syntax.
(defconstant %word-mask 4294967295)        ; 2^32 - 1
(defconstant %word-limit 4294967296)       ; 2^32

;;; `#S(random-state :words ...)` calls the keyword constructor, so it is
;;; the one place a state can be made from words nobody checked (#265). The
;;; generator's step trusts its words: an `:words foo` failed deep inside it
;;; with "%FIXNUM-LOGXOR wants a number", and four zeros, the one state the
;;; generator cannot leave, made `random` answer 0 for ever. SBCL checks its
;;; state's type in the constructor too, and refuses with a `type-error`.
;;; So the keyword constructor `defstruct` made is replaced here by one that
;;; checks, and makes the state with the other.
(defun %random-words-p (words)
  (and (simple-vector-p words) (= (length words) 4)
       (every (lambda (w) (and (integerp w) (<= 0 w %word-mask))) words)
       (notevery #'zerop words)))

(defun %make-random-state (&key words)
  (unless (%random-words-p words)
    (error 'type-error :datum words
                       :expected-type '(and (simple-vector 4) (satisfies %random-words-p))))
  (%random-state-of-words words))

;;; The generator's step runs on every `random`, so it uses the fixnum
;;; primitives directly: `logand` and `logxor` take any number of integers
;;; of any size, and the general path cost over a thousand steps a number.
;;; Every value here is a fixnum: a word is below 2^32, and the largest
;;; product, a word rotated by 11 bits, is below 2^43. A shift left is a
;;; product and a shift right a quotient, by a power of two named in the
;;; call.

;;; X, below 2^32, rotated left by K bits within 32: SHIFT is 2^K and BACK
;;; is 2^(32-K).
(defun %rotl32 (x shift back)
  (%fixnum-logior (%fixnum-logand (* x shift) %word-mask) (%quotient x back)))

;;; The next 32 random bits of STATE, which it advances. The words are read
;;; and written with the `aref` primitives: `svref` checks its argument in
;;; Lisp first, and this runs for every number.
(defun %next-word (state)
  (let* ((s (random-state-words state))
         (s0 (aref s 0)) (s1 (aref s 1)) (s2 (aref s 2)) (s3 (aref s 3))
         ;; rotl(s1 * 5, 7) * 9
         (result (%fixnum-logand
                  (* (%rotl32 (%fixnum-logand (* s1 5) %word-mask) 128 33554432) 9)
                  %word-mask))
         ;; s1 << 9
         (shifted (%fixnum-logand (* s1 512) %word-mask)))
    (setq s2 (%fixnum-logxor s2 s0)
          s3 (%fixnum-logxor s3 s1)
          s1 (%fixnum-logxor s1 s2)
          s0 (%fixnum-logxor s0 s3)
          s2 (%fixnum-logxor s2 shifted)
          ;; rotl(s3, 11)
          s3 (%rotl32 s3 2048 2097152))
    (%set-aref s 0 s0)
    (%set-aref s 1 s1)
    (%set-aref s 2 s2)
    (%set-aref s 3 s3)
    result))

;;; A state made from SEED, any integer, by SplitMix32, the usual way to
;;; spread one number over a generator's words so that close seeds give
;;; unrelated states. Its products are bignums for a moment; it runs once.
(defun %seeded-random-state (seed)
  (let ((z (logand seed %word-mask))
        (words (make-array 4)))
    (dotimes (i 4)
      (setq z (logand (+ z 2654435769) %word-mask))   ; 9E3779B9 in hex
      (let ((x z))
        (setq x (logand (* (logxor x (ash x -16)) 2246822507) %word-mask)) ; 85EBCA6B
        (setq x (logand (* (logxor x (ash x -13)) 3266489909) %word-mask)) ; C2B2AE35
        (setf (svref words i) (logxor x (ash x -16)))))
    ;; All zeros is the one state the generator cannot leave.
    (when (every #'zerop words) (setf (svref words 0) 1))
    (%random-state-of-words words)))

(defvar *random-state* (%seeded-random-state 0))

;;; CLHS: a copy of STATE, of `*random-state*` if STATE is nil, or a fresh
;;; state if it is t.
(defun make-random-state (&optional state)
  (cond ((null state) (%copy-random-state *random-state*))
        ((eq state t) (%seeded-random-state (%now)))
        ((random-state-p state) (%copy-random-state state))
        (t (error 'type-error :datum state :expected-type '(or random-state boolean)))))

;;; A random integer below LIMIT, which is above 2^61: as many random bits
;;; as LIMIT has, made a bignum limb (30 bits) at a time with the
;;; primitives that build one, drawn again when they reach LIMIT, which
;;; happens less than half the time. Putting the bits together with `*`
;;; and `+` cost tens of thousands of steps, every one in bignum
;;; arithmetic written in Lisp.
(defun %random-large (limit state)
  (let* ((bits (integer-length limit))
         (limbs (ceiling bits 30))
         (top-mask (- (expt 2 (- bits (* 30 (- limbs 1)))) 1))
         (b (%make-bignum nil limbs)))
    (dotimes (i limbs)
      (%set-bignum-limb b i (%fixnum-logand (%next-word state)
                                            (if (= i (- limbs 1)) top-mask 1073741823))))
    (let ((r (%bignum-normalize b)))
      (if (< r limit) r (%random-large limit state)))))

;;; 61 and 53 random bits, put together inside a fixnum.
(defconstant %two-to-61 2305843009213693952)
(defun %random-61 (state)
  (+ (* (%fixnum-logand (%next-word state) 536870911) %word-limit) (%next-word state)))
(defun %random-53 (state)
  (+ (* (%fixnum-logand (%next-word state) 2097151) %word-limit) (%next-word state)))

;;; 2^-53, so that 53 random bits times it is a double in [0, 1), exactly.
(defvar %two-to-minus-53 (/ (float 1) (float 9007199254740992)))

;;; A number below LIMIT from WORDS, a function of STATE making random
;;; numbers below RANGE: one is thrown away when it falls in the short last
;;; stretch BOUND to RANGE that would make some answers likelier than
;;; others (rejection sampling). A function that calls itself in tail
;;; position, which costs less than a `do` to enter.
(defun %random-below (limit bound words state)
  (let ((r (funcall words state)))
    (if (< r bound) (rem r limit) (%random-below limit bound words state))))

;;; CLHS: a number of LIMIT's type, at least 0 and less than LIMIT.
;;;
;;; An integer below 2^32 takes one word, one below 2^61 two, and a larger
;;; one as many bits as it has (`%random-large`), each with rejection, so
;;; every answer is as likely as every other. A float is 53 random bits scaled into the
;;; interval, drawn again in the rare case that rounding reaches LIMIT.
(defun random (limit &optional (state *random-state*))
  (unless (random-state-p state)
    (error 'type-error :datum state :expected-type 'random-state))
  (cond ((and (%fixnump limit) (> limit 0))
         (cond ((<= limit %word-limit)
                (%random-below limit (- %word-limit (rem %word-limit limit)) #'%next-word state))
               ((<= limit %two-to-61)
                (%random-below limit (- %two-to-61 (rem %two-to-61 limit)) #'%random-61 state))
               (t (%random-large limit state))))
        ((and (integerp limit) (> limit 0))
         (%random-large limit state))
        ((and (floatp limit) (> limit 0))
         (%random-float limit state))
        (t (error 'type-error :datum limit
                              :expected-type '(or (integer (0)) (float (0)))))))

(defun %random-float (limit state)
  (let ((x (* limit (* (float (%random-53 state)) %two-to-minus-53))))
    (if (< x limit) x (%random-float limit state))))
