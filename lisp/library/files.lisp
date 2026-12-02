;;;; Files on the image host (#306; decided in #257).
;;;;
;;;; *Practical Common Lisp* saves its first database with `with-open-file`
;;;; in its third chapter, and until this file Quokka had no files at all.
;;;; The design (docs/design.md, *Files and storage*) has four file hosts
;;;; behind one pathname protocol; this is the first and smallest of them,
;;;; the **image host**: files that are objects in the world's own heap, as
;;;; Interlisp kept files on its `{CORE}` device.
;;;;
;;;; A file here is a name, a string of text and the time it was last
;;;; written, in a table the world keeps (`%image-files`). It needs no storage
;;;; code of its own: the next snapshot of the world keeps it with everything
;;;; else, and when a reload replays the listener form that wrote it (#219),
;;;; the form writes it again.
;;;;
;;;; A string names a file, in the browser and in `quokka world.qi` alike
;;;; (#306): the same form does the same thing in both places. SBCL writes to
;;;; the disk, and a world in the terminal will reach the disk by the `local:`
;;;; host, when pathnames come. Until then there are no pathnames: where CLHS
;;;; answers a pathname (`probe-file`, `truename`, `rename-file`), Quokka
;;;; answers the name, a string.
;;;;
;;;; The streams are Gray streams (`gray-streams.lisp`), as a program's own
;;;; would be, and they are instances of the standard class `file-stream`.
;;;; Only characters: binary files come with phase 7's images and sound.

;;; Every file on the image host, by name.
(defvar %image-files (make-hash-table :test 'equal))

(defstruct (%image-file (:constructor %make-image-file (name text write-date))
                        (:copier nil) (:predicate nil))
  name text write-date)

;;; ------------------------------------------------------------------------
;;; Errors
;;;
;;; SBCL's two named file errors, under its names, so that a program written
;;; against SBCL handles the same conditions; anything else that goes wrong
;;; with a file is a `simple-file-error`, as SBCL's own (`SB-INT`) is.

(define-condition file-does-not-exist (file-error) ()
  (:report (lambda (condition stream)
             (format stream "There is no file ~S." (file-error-pathname condition)))))

(define-condition file-exists (file-error) ()
  (:report (lambda (condition stream)
             (format stream "The file ~S exists already.~%Open it with :if-exists :supersede to replace it, or :append to add to it."
                     (file-error-pathname condition)))))

(define-condition simple-file-error (file-error simple-condition) ()
  (:report (lambda (condition stream)
             (apply #'format stream (simple-condition-format-control condition)
                    (simple-condition-format-arguments condition)))))

(defun %file-error (name control &rest arguments)
  (error 'simple-file-error :pathname name
                            :format-control control :format-arguments arguments))

;;; ------------------------------------------------------------------------
;;; Names
;;;
;;; A filespec is a string, or a file stream, which names the file it was
;;; opened on (CLHS 19.1.2, a pathname designator). The name kept is a copy,
;;; so that changing the string a program passed does not rename the file.

(defun %file-name (filespec)
  (cond ((stringp filespec) filespec)
        ((typep filespec 'image-file-stream) (slot-value filespec 'name))
        (t (error 'type-error :datum filespec :expected-type '(or string file-stream)))))

(defun %find-image-file (filespec)
  (gethash (%file-name filespec) %image-files))

(defun %existing-image-file (filespec)
  (or (%find-image-file filespec)
      (error 'file-does-not-exist :pathname (%file-name filespec))))

(defun %put-image-file (name text)
  (let ((name (copy-seq name)))
    (setf (gethash name %image-files) (%make-image-file name text (get-universal-time)))))

;;; ------------------------------------------------------------------------
;;; The streams
;;;
;;; A stream holds the text it reads and writes, BUFFER, and where in it the
;;; next character is, POSITION. An input stream's buffer is the file's own
;;; string, which no one changes: a file written again gets a new string.
;;; An output stream's is a copy that can grow, and it becomes the file's
;;; text only when the stream is closed, so that a stream closed with
;;; `:abort` leaves the file as it was. That is what CLHS asks of `close`:
;;; "any previously existing file is not superseded" (SBCL, for
;;; `:supersede`, deletes it).

(defclass image-file-stream (fundamental-character-stream file-stream)
  ((name :initarg :name)
   (buffer :initarg :buffer)
   (position :initarg :position :initform 0)
   ;; True if `open` made the file, which an abort then takes away again.
   (created :initarg :created :initform nil)))

(defclass image-file-input-stream (image-file-stream fundamental-character-input-stream) ())
(defclass image-file-output-stream (image-file-stream fundamental-character-output-stream) ())
(defclass image-file-io-stream
    (image-file-stream fundamental-character-input-stream fundamental-character-output-stream)
  ())

(defmethod print-object ((stream image-file-stream) out)
  (print-unreadable-object (stream out :type t)
    (format out "~S" (slot-value stream 'name))))

(defun %check-open (stream)
  (unless (slot-value stream '%open-p)
    (error 'stream-error :stream stream)))

(defmethod stream-read-char ((stream image-file-stream))
  (%check-open stream)
  (let ((buffer (slot-value stream 'buffer))
        (at (slot-value stream 'position)))
    (if (< at (length buffer))
        (progn (setf (slot-value stream 'position) (+ at 1))
               (char buffer at))
        :eof)))

(defmethod stream-unread-char ((stream image-file-stream) character)
  (declare (ignore character))
  (setf (slot-value stream 'position) (- (slot-value stream 'position) 1))
  nil)

;;; A line at once, rather than a character at a time through the generic
;;; functions, since reading a file is mostly reading lines.
(defmethod stream-read-line ((stream image-file-stream))
  (%check-open stream)
  (let* ((buffer (slot-value stream 'buffer))
         (at (slot-value stream 'position))
         (end (length buffer))
         (newline (position #\Newline buffer :start at)))
    (setf (slot-value stream 'position) (if newline (+ newline 1) end))
    (values (subseq buffer at (or newline end)) (null newline))))

(defun %file-write-char (stream character)
  (let ((buffer (slot-value stream 'buffer))
        (at (slot-value stream 'position)))
    (if (< at (length buffer))
        (setf (char buffer at) character)
        (vector-push-extend character buffer))
    (setf (slot-value stream 'position) (+ at 1))))

(defmethod stream-write-char ((stream image-file-stream) character)
  (%check-open stream)
  (%file-write-char stream character)
  character)

(defmethod stream-write-string ((stream image-file-stream) string &optional (start 0) end)
  (%check-open stream)
  (let ((end (or end (length string))))
    (do ((i start (+ i 1)))
        ((>= i end) string)
      (%file-write-char stream (char string i)))))

;;; The column is counted from the last newline before the position, which
;;; is what `format`'s `~T` and `fresh-line` ask.
(defmethod stream-line-column ((stream image-file-stream))
  (let* ((at (slot-value stream 'position))
         (newline (position #\Newline (slot-value stream 'buffer) :end at :from-end t)))
    (if newline (- at newline 1) at)))

(defmethod stream-file-position ((stream image-file-stream) &optional position)
  (let ((end (length (slot-value stream 'buffer))))
    (cond ((null position) (slot-value stream 'position))
          ((eq position :start) (setf (slot-value stream 'position) 0) t)
          ((eq position :end) (setf (slot-value stream 'position) end) t)
          ((and (integerp position) (<= 0 position end))
           (setf (slot-value stream 'position) position) t)
          (t nil))))

;;; Closing an output stream writes its text into the file; with `:abort`,
;;; a file the stream made is taken away and any other left as it was.
(defmethod close ((stream image-file-stream) &key abort)
  (when (slot-value stream '%open-p)
    (let ((name (slot-value stream 'name)))
      (cond ((not (output-stream-p stream)))
            (abort
             (when (slot-value stream 'created) (remhash name %image-files)))
            (t (%put-image-file name (copy-seq (slot-value stream 'buffer)))))))
  (call-next-method))

;;; ------------------------------------------------------------------------
;;; `open` (CLHS 21.2)
;;;
;;; The defaults are CLHS's: `:if-exists` is `:new-version`, which on a host
;;; without versions is `:error`, as in SBCL; `:if-does-not-exist` is
;;; `:error` for input and for `:append` or `:overwrite`, `:create` for other
;;; output, and nil for `:probe`.

(defun open (filespec &key (direction :input) (element-type 'character)
                           (if-exists :new-version)
                           (if-does-not-exist nil if-does-not-exist-p)
                           (external-format :default))
  (let ((name (%file-name filespec)))
    (unless (member direction '(:input :output :io :probe))
      (error 'type-error :datum direction :expected-type '(member :input :output :io :probe)))
    (unless (member element-type '(character base-char :default))
      (%file-error name "The image host keeps text, so a file is opened only for characters,~%not for ~S." element-type))
    (unless (member external-format '(:default :utf-8))
      (%file-error name "The image host keeps text as characters; ~S is not an external format it knows." external-format))
    (let ((if-does-not-exist
            (if if-does-not-exist-p
                if-does-not-exist
                (cond ((eq direction :probe) nil)
                      ((or (eq direction :input) (member if-exists '(:append :overwrite))) :error)
                      (t :create))))
          (file (gethash name %image-files))
          (created nil))
      (when (and file (member direction '(:output :io)))
        (case if-exists
          ((:error :new-version) (error 'file-exists :pathname name))
          ((nil) (return-from open nil))
          (:rename (remhash name %image-files)
                   (setf (%image-file-name file) (concatenate 'string name ".bak"))
                   (setf (gethash (%image-file-name file) %image-files) file)
                   (setq file nil))
          ((:supersede :rename-and-delete :append :overwrite))
          (t (error 'type-error :datum if-exists
                                :expected-type '(member :error :new-version :rename :rename-and-delete
                                                 :overwrite :append :supersede nil)))))
      (unless file
        (case if-does-not-exist
          (:error (error 'file-does-not-exist :pathname name))
          ((nil) (return-from open nil))
          (:create (setq file (%put-image-file name "")
                         created t))
          (t (error 'type-error :datum if-does-not-exist
                                :expected-type '(member :error :create nil)))))
      (let ((text (%image-file-text file)))
        (case direction
          (:input (make-instance 'image-file-input-stream :name (%image-file-name file) :buffer text))
          (:probe (let ((stream (make-instance 'image-file-input-stream
                                               :name (%image-file-name file) :buffer text)))
                    (setf (slot-value stream '%open-p) nil)
                    stream))
          (t (let ((keep (and (not created) (member if-exists '(:append :overwrite)))))
               (make-instance (if (eq direction :io) 'image-file-io-stream 'image-file-output-stream)
                              :name (%image-file-name file)
                              :buffer (%growable-text (if keep text ""))
                              :position (if (eq if-exists :append) (length text) 0)
                              :created created))))))))

(defun %growable-text (text)
  (make-array (length text) :element-type 'character :adjustable t
                            :fill-pointer t :initial-contents text))

;;; `(with-open-file (stream filespec options...) body...)`: BODY with STREAM
;;; open on the file, which is closed however BODY is left, with `:abort`
;;; unless BODY returned normally (CLHS).
(defmacro with-open-file (binding &body body)
  (let ((var (car binding))
        (abort (gensym "ABORT")))
    `(let ((,var (open ,@(cdr binding)))
           (,abort t))
       ,@(%body-declarations body)
       (unwind-protect
            (multiple-value-prog1 (progn ,@(%body-forms body))
              (setq ,abort nil))
         (when ,var (close ,var :abort ,abort))))))

;;; ------------------------------------------------------------------------
;;; The other file functions (CLHS 20, 21)

(defun probe-file (filespec)
  (let ((file (%find-image-file filespec)))
    (and file (%image-file-name file))))

(defun truename (filespec)
  (%image-file-name (%existing-image-file filespec)))

(defun file-write-date (filespec)
  (let ((file (%find-image-file filespec)))
    (if file
        (%image-file-write-date file)
        (%file-error (%file-name filespec) "There is no file ~S, so it has no write date."
                     (%file-name filespec)))))

(defun delete-file (filespec)
  (let ((name (%file-name filespec)))
    (unless (remhash name %image-files)
      (%file-error name "There is no file ~S to delete." name))
    t))

;;; The file is renamed in place: an object that held it holds the same
;;; file. A file already called NEW-NAME is replaced, as `rename(2)` does,
;;; and SBCL with it.
(defun rename-file (filespec new-name)
  (let* ((file (%existing-image-file filespec))
         (old (%image-file-name file))
         (new (copy-seq (%file-name new-name))))
    (remhash old %image-files)
    (setf (%image-file-name file) new)
    (setf (gethash new %image-files) file)
    (values new old new)))

(defun file-length (stream)
  (unless (typep stream 'image-file-stream)
    (error 'type-error :datum stream :expected-type 'file-stream))
  (length (slot-value stream 'buffer)))

;;; A Gray stream answers by its method; the library's string streams have
;;; no position to give yet.
(defun file-position (stream &optional (position nil position-p))
  (unless (streamp stream) (%not-a-stream stream))
  (if (%gray-stream-p stream)
      (if position-p
          (stream-file-position stream position)
          (stream-file-position stream))
      nil))

;;; The files on the image host, for the environment's commands: their
;;; names, in order.
(defun image-files ()
  (let ((names nil))
    (maphash (lambda (name file) (declare (ignore file)) (push name names)) %image-files)
    (sort names #'string<)))
