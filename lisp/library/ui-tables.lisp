;;;; Tables (#301, phase 6 step C; docs/display.md, decision 3).
;;;;
;;;; CLIM's table formatting (CLIM II, chapter 17): what a program writes
;;;; inside `formatting-cell` is one cell, the cells of a `formatting-row`
;;;; are one row, and the rows of a `formatting-table` line up in columns.
;;;;
;;;;   (formatting-table (stream)
;;;;     (dolist (card cards)
;;;;       (formatting-row (stream)
;;;;         (formatting-cell (stream) (present card 'card :stream stream))
;;;;         (formatting-cell (stream) (princ (phone card) stream)))))
;;;;
;;;; In CLIM the Lisp side measures every cell and places it. Here the world
;;;; has no fonts to measure with, and decision 3 already gives layout to
;;;; the page: the world makes a table record holding row records holding
;;;; cell records, each cell an ordinary container, and the page draws them
;;;; as an HTML table, whose columns the browser sizes from what is in them.
;;;; Measuring in the world would have needed a host request for every
;;;; cell, or a table of character widths for every text style, and a
;;;; measurement again at every redisplay (#301 sets out the three ways).
;;;; Redisplay compares a table as it compares any container.
;;;;
;;;; Spacing and minimum sizes are numbers of logical pixels, since a
;;;; record's properties are names and numbers, never CSS. On a stream that
;;;; keeps no records (a string stream, the console) a table is written as
;;;; text, its columns padded to the widest cell.

(defclass table-record (container-record) ())
(defmethod record-kind ((record table-record)) :table)

(defclass row-record (container-record) ())
(defmethod record-kind ((record row-record)) :row)

(defclass cell-record (container-record) ())
(defmethod record-kind ((record cell-record)) :cell)

;;; The stream a table's body, or a row's, writes to. It is a record stream,
;;; so that `with-text-style` and `with-ink` around a row reach its cells,
;;; but text written to it has no place in a table: only a cell holds text.
;;; CLIM II does not say what happens to such output; here it is an error,
;;; so that the mistake is seen and not drawn somewhere odd. Its container
;;; is the table or row record, or nil for a table written as text, whose
;;; rows, or a row's cells, it collects in PARTS, newest first.
(defclass %table-part-stream (record-stream)
  ((kind :initarg :kind :reader %table-part-kind)
   (parts :initform nil :accessor %table-part-parts)))

(defun %make-table-part (kind container outer)
  (let ((stream (make-instance '%table-part-stream :kind kind :container container)))
    (%inherit-stream-style stream outer)
    stream))

;;; A stream made for a part of a table writes in the style and ink of the
;;; one it was made from.
(defun %inherit-stream-style (stream outer)
  (when (typep outer 'record-stream)
    (setf (stream-text-style stream) (stream-text-style outer)
          (stream-ink stream) (stream-ink outer)))
  stream)

(defun %outside-cell (stream)
  (error "Output inside formatting-~(~A~) belongs in a formatting-cell."
         (%table-part-kind stream)))

(defmethod stream-write-char ((stream %table-part-stream) char)
  (declare (ignore char))
  (%outside-cell stream))

(defmethod stream-write-string ((stream %table-part-stream) string &optional start end)
  (declare (ignore string start end))
  (%outside-cell stream))

;;; At the start of a line, so that `fresh-line` writes nothing.
(defmethod stream-line-column ((stream %table-part-stream)) 0)

;;; A presentation, a drawing or a button put straight into a table or a
;;; row is output outside a cell too.
(defmethod stream-record-stream ((stream %table-part-stream))
  (%outside-cell stream))

;;; An option CLIM has that nothing here needs yet is refused by name,
;;; rather than ignored, so that a program written for CLIM says what it
;;; is missing.
(defun %unsupported-table-option (macro option)
  (error "~(~A~)'s ~S is not supported." macro option))

(defun %table-length (value)
  (if (realp value)
      (%coordinate value)
      (error 'type-error :datum value :expected-type 'real)))

;;; `(formatting-table (stream &key x-spacing y-spacing
;;; equalize-column-widths) body...)`. STREAM, t or nil meaning
;;; `*standard-output*`, is bound in BODY to the table, to which only
;;; `formatting-row` may write. Answers the table record, or nil for a
;;; table written as text.
(defmacro formatting-table ((&optional (stream t) &rest options) &body body)
  (let ((var (if (member stream '(t nil)) '*standard-output* stream)))
    `(%call-formatting-table ,var (lambda (,var) ,@body) ,@options)))

(defun %call-formatting-table (stream thunk &key x-spacing y-spacing equalize-column-widths
                                              multiple-columns multiple-columns-x-spacing
                                              (move-cursor t) (record-type nil record-type-p))
  ;; The page places a table on lines of its own and moves on below it,
  ;; which is CLIM's `:move-cursor t`; there is nothing else for it to do.
  (declare (ignore move-cursor record-type multiple-columns-x-spacing))
  (when multiple-columns (%unsupported-table-option 'formatting-table :multiple-columns))
  (when record-type-p (%unsupported-table-option 'formatting-table :record-type))
  (let* ((stream (if (member stream '(t nil)) *standard-output* stream))
         (target (stream-record-stream stream)))
    (if target
        (let* ((table (make-instance
                       'table-record
                       :properties (append
                                    (if x-spacing (list :x-spacing (%table-length x-spacing)) nil)
                                    (if y-spacing (list :y-spacing (%table-length y-spacing)) nil)
                                    (if equalize-column-widths (list :equalize-column-widths t) nil)))))
          (funcall thunk (%make-table-part :table table target))
          (%add-table stream table)
          table)
        (let ((inner (%make-table-part :table nil stream)))
          (funcall thunk inner)
          (%write-text-table stream (reverse (%table-part-parts inner)))
          nil))))

;;; Built detached where the body ran, the table goes on the page from the
;;; command loop, after what STREAM has written so far, as a presentation
;;; does (#149). What is written next starts below it.
(defun %add-table (stream table)
  (force-output stream)
  (call-in-command-loop
   (lambda ()
     (let ((target (stream-record-stream stream)))
       (add-record (stream-container target) table)
       (setf (%stream-current target) nil
             (%stream-column target) 0)))))

;;; `(formatting-row (stream) body...)`, inside `formatting-table`: BODY's
;;; cells are one row.
(defmacro formatting-row ((&optional (stream t) &rest options) &body body)
  (let ((var (if (member stream '(t nil)) '*standard-output* stream)))
    `(%call-formatting-row ,var (lambda (,var) ,@body) ,@options)))

(defun %call-formatting-row (stream thunk &key (record-type nil record-type-p))
  (declare (ignore record-type))
  (when record-type-p (%unsupported-table-option 'formatting-row :record-type))
  (unless (and (typep stream '%table-part-stream) (eq (%table-part-kind stream) :table))
    (error "formatting-row is used inside formatting-table."))
  (let ((table (stream-container stream)))
    (if table
        (let ((row (make-instance 'row-record)))
          (add-record table row)
          (funcall thunk (%make-table-part :row row stream))
          row)
        (let ((inner (%make-table-part :row nil stream)))
          (funcall thunk inner)
          (push (reverse (%table-part-parts inner)) (%table-part-parts stream))
          nil))))

;;; `(formatting-cell (stream &key align-x align-y min-width min-height)
;;; body...)`, inside `formatting-row`: what BODY writes to STREAM is one
;;; cell. ALIGN-X is `:left`, `:center` or `:right`, ALIGN-Y `:baseline`,
;;; `:top`, `:center` or `:bottom`, as in CLIM; the sizes are logical
;;; pixels.
(defmacro formatting-cell ((&optional (stream t) &rest options) &body body)
  (let ((var (if (member stream '(t nil)) '*standard-output* stream)))
    `(%call-formatting-cell ,var (lambda (,var) ,@body) ,@options)))

(defun %call-formatting-cell (stream thunk &key (align-x :left) (align-y :baseline)
                                             min-width min-height
                                             (record-type nil record-type-p))
  (declare (ignore record-type))
  (when record-type-p (%unsupported-table-option 'formatting-cell :record-type))
  (unless (member align-x '(:left :center :right))
    (error 'type-error :datum align-x :expected-type '(member :left :center :right)))
  (unless (member align-y '(:baseline :top :center :bottom))
    (error 'type-error :datum align-y :expected-type '(member :baseline :top :center :bottom)))
  (unless (and (typep stream '%table-part-stream) (eq (%table-part-kind stream) :row))
    (error "formatting-cell is used inside formatting-row."))
  (let ((row (stream-container stream)))
    (if row
        (let* ((cell (make-instance
                      'cell-record
                      :properties (append
                                   (if (eq align-x :left) nil (list :align-x align-x))
                                   (if (eq align-y :baseline) nil (list :align-y align-y))
                                   (if min-width (list :min-width (%table-length min-width)) nil)
                                   (if min-height (list :min-height (%table-length min-height)) nil))))
               (inner (%inherit-stream-style (make-record-stream cell) stream)))
          (add-record row cell)
          (funcall thunk inner)
          cell)
        (let ((text (with-output-to-string (inner) (funcall thunk inner))))
          (push (cons text align-x) (%table-part-parts stream))
          nil))))

;;; A table on a stream that keeps no records: each row on a line of its
;;; own, each column as wide as its widest cell, a space between columns.
;;; ROWS are lists of `(text . align-x)`.
(defun %write-text-table (stream rows)
  (let ((widths nil))
    (dolist (row rows)
      (do ((cells row (cdr cells))
           (tail widths (cdr tail)))
          ((endp cells))
        (let ((width (length (car (car cells)))))
          (if tail
              (when (> width (car tail)) (setf (car tail) width))
              (setq widths (append widths (list width)))))))
    (fresh-line stream)
    (dolist (row rows)
      (do ((cells row (cdr cells))
           (tail widths (cdr tail)))
          ((endp cells))
        (let* ((text (car (car cells)))
               (room (- (car tail) (length text)))
               (before (case (cdr (car cells))
                         (:right room)
                         (:center (%quotient room 2))
                         (t 0))))
          (%write-spaces stream before)
          (write-string text stream)
          ;; No padding after the last cell of a row.
          (when (cdr cells)
            (%write-spaces stream (+ (- room before) 1)))))
      (terpri stream))))
