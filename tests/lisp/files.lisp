;;; Files (phase 6 step H, #306): `open`, `with-open-file`, `probe-file`,
;;; `delete-file`, `rename-file`, character streams. Quokka keeps the files
;;; in the world (the image host); SBCL writes them to the directory it runs
;;; in, so every name starts quokka-test- and the file deletes each one.
;;; Tier 1: compiled and SBCL only. Nothing prints a pathname, which SBCL
;;; answers where Quokka, without pathnames yet, answers the name.

(defmacro try (form)
  `(handler-case ,form
     (file-error (c) (list :file-error (typep c 'error)))
     (error () :error)))

(defvar *a* "quokka-test-a.txt")
(defvar *b* "quokka-test-b.txt")

;; Nothing there yet, and a file that is not there is an error to open,
;; unless it is asked for with :if-does-not-exist nil.
(probe-file *a*)
(try (open *a*))
(multiple-value-list (open *a* :if-does-not-exist nil))
(try (file-write-date *a*))
(try (delete-file *a*))

;; Written and read back. Output makes the file; a file stream is one.
(with-open-file (out *a* :direction :output)
  (write-line "first line" out)
  (format out "~A and ~D~%" "second" 2)
  (list (typep out 'file-stream) (typep out 'stream) (output-stream-p out) (input-stream-p out)))
(not (null (probe-file *a*)))
(integerp (file-write-date *a*))
(with-open-file (in *a*)
  (list (read-line in) (read-line in) (read-line in nil :eof)
        (file-position in) (file-length in)))

;; A file there already is an error to open for output, by default; nil
;; with :if-exists nil.
(try (open *a* :direction :output))
(multiple-value-list (open *a* :direction :output :if-exists nil))

;; :append adds; :supersede replaces; :overwrite writes over the start.
(with-open-file (out *a* :direction :output :if-exists :append)
  (write-string "third" out)
  :ok)
(with-open-file (in *a*)
  (loop for line = (read-line in nil) while line collect line))
(with-open-file (out *a* :direction :output :if-exists :supersede)
  (write-string "hello" out)
  :ok)
(with-open-file (out *a* :direction :output :if-exists :overwrite)
  (write-char #\J out)
  :ok)
(with-open-file (in *a*) (read-line in nil :eof))

;; Characters, peeking and unreading, positions.
(with-open-file (in *a*)
  (list (read-char in) (peek-char nil in) (file-position in)
        (let ((c (read-char in))) (unread-char c in) (list c (read-char in)))
        (file-position in 3) (read-char in) (read-char in) (read-char in nil :end)))

;; :io reads and writes the same text.
(with-open-file (io *b* :direction :io :if-does-not-exist :create)
  (write-string "abcde" io)
  (file-position io 1)
  (list (read-char io) (progn (write-char #\X io) (file-position io)) (file-length io)))
(with-open-file (in *b*) (read-line in))

;; A file made by an open whose body fails is not kept.
(try (with-open-file (out "quokka-test-c.txt" :direction :output)
       (write-line "lost" out)
       (error "the body failed")))
(probe-file "quokka-test-c.txt")

;; Printed and read again, as Practical Common Lisp's save-db and load-db
;; do in its third chapter.
(defvar *db* (list (list :title "Home" :artist "Dixie Chicks" :rating 9 :ripped t)
                   (list :title "Fly" :artist "Dixie Chicks" :rating 8 :ripped t)))
(with-open-file (out *b* :direction :output :if-exists :supersede)
  (with-standard-io-syntax (print *db* out))
  :saved)
(with-open-file (in *b*)
  (with-standard-io-syntax (equal (read in) *db*)))

;; Renamed, then deleted; a closed stream stays closed.
(progn (rename-file *b* "quokka-test-d.txt")
       (list (probe-file *b*) (not (null (probe-file "quokka-test-d.txt")))))
(let ((in (open "quokka-test-d.txt")))
  (list (open-stream-p in) (close in) (open-stream-p in) (close in)))
(delete-file "quokka-test-d.txt")
(probe-file "quokka-test-d.txt")
(delete-file *a*)
(probe-file *a*)

;; A file opened only to see whether it is there.
(open *a* :direction :probe)
(try (open *a* :element-type 'character :direction :sideways))
