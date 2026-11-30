;;; Packed arrays (#153): vectors of (unsigned-byte 8) and of double-float,
;;; specialised as SBCL specialises them. Tier 1: compiled and SBCL only.
;;; Only the element types both upgrade the same way are asked about: SBCL
;;; has more specialised arrays than Quokka, and an upgrade only has to be
;;; a supertype (CLHS 15.1.2.1).

(setq *read-default-float-format* 'double-float)

;; Bytes: made, read, written, and refused out of range.
(defvar *bytes* (make-array 5 :element-type '(unsigned-byte 8) :initial-element 7))
*bytes*
(array-element-type *bytes*)
(type-of *bytes*)
(upgraded-array-element-type '(unsigned-byte 8))
(upgraded-array-element-type '(integer 0 255))
(upgraded-array-element-type '(mod 256))
(setf (aref *bytes* 2) 255)
*bytes*
(setf (aref *bytes* 1) 256)
(setf (aref *bytes* 1) -1)
(setf (aref *bytes* 1) 'x)
(length (make-array 1000 :element-type '(unsigned-byte 8)))
(every #'zerop (make-array 20 :element-type '(unsigned-byte 8)))

;; Types.
(typep *bytes* '(simple-array (unsigned-byte 8) (*)))
(typep *bytes* '(vector (unsigned-byte 8) 5))
(typep *bytes* '(vector t))
(typep *bytes* 'simple-vector)
(vectorp *bytes*)
(simple-vector-p *bytes*)
(subtypep '(vector (unsigned-byte 8)) '(vector t))
(subtypep '(simple-array (unsigned-byte 8) (*)) 'vector)
(subtypep '(vector (unsigned-byte 8)) '(vector (integer 0 255)))

;; Sequence functions keep the element type.
(subseq *bytes* 1 3)
(array-element-type (subseq *bytes* 1 3))
(reverse *bytes*)
(array-element-type (reverse *bytes*))
(array-element-type (remove 7 *bytes*))
(coerce '(1 2 3) '(vector (unsigned-byte 8)))
(array-element-type (coerce '(1 2 3) '(vector (unsigned-byte 8))))
(map '(vector (unsigned-byte 8)) #'1+ '(1 2 3))
(concatenate '(vector (unsigned-byte 8)) #(1 2) '(3))
(make-sequence '(vector (unsigned-byte 8)) 3)
(position 255 *bytes*)
(reduce #'+ *bytes*)
(sort (coerce '(3 1 2) '(vector (unsigned-byte 8))) #'<)
(fill (make-array 3 :element-type '(unsigned-byte 8)) 9)

;; Arrays of bytes that are not simple.
(let ((v (make-array 2 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
  (dotimes (i 10) (vector-push-extend (* i 3) v))
  (list v (array-element-type v) (length v)))
(make-array '(2 2) :element-type '(unsigned-byte 8) :initial-contents '((1 2) (3 4)))

;; Doubles.
(defvar *doubles* (make-array 3 :element-type 'double-float :initial-element 0d0))
*doubles*
(array-element-type *doubles*)
(type-of *doubles*)
(upgraded-array-element-type 'double-float)
(setf (aref *doubles* 0) 1.5d0)
(setf (aref *doubles* 1) 2)
(setf (aref *doubles* 1) 1/2)
*doubles*
(eql (aref *doubles* 0) (aref *doubles* 0))
(typep *doubles* '(simple-array double-float (3)))
(map '(vector double-float) #'sqrt '(1d0 4d0 9d0))
(array-element-type (map '(vector double-float) #'sqrt '(1d0 4d0 9d0)))
(make-array '(2 2) :element-type 'double-float :initial-contents '((1d0 2d0) (3d0 4d0)))
(reduce #'+ (make-array 4 :element-type 'double-float :initial-element 0.25d0))

;; Equality and hashing see the elements, as for any vector.
(equalp *bytes* #(7 7 255 7 7))
(equalp (coerce #(1 2) '(vector double-float)) #(1 2))
(equal *bytes* *bytes*)
(equal *bytes* (copy-seq *bytes*))
(let ((h (make-hash-table :test 'equalp)))
  (setf (gethash #(1 2) h) :found)
  (list (gethash (coerce #(1 2) '(vector (unsigned-byte 8))) h)
        (gethash (coerce #(1d0 2d0) '(vector double-float)) h)))
