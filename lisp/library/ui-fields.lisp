;;;; Fields (#302, phase 6 step D; docs/design.md, *Fields* and
;;;; *Validation*).
;;;;
;;;; A **field** is an editor bound to a place, anything `setf` can write:
;;;;
;;;;   (text-field stream (search-text v) :placeholder "Search names")
;;;;   (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number)
;;;;
;;;; Typing runs one built-in command, *edit field*, which parses the text
;;;; as the field's presentation type and writes the value to the place; it
;;;; is run as a command is, so every visible viewer is drawn again after it.
;;;; CLIM's `accept` waits for input, which nothing here may do (rule 4),
;;;; and a half-filled form held as a process stopped inside `accept` would
;;;; be far harder to save and inspect than a draft in a slot.
;;;;
;;;; Text that does not parse is not written. The field keeps it, with the
;;;; complaint the type's `parse-input` signalled, between redisplays, in a
;;;; *field state* the viewer holds, so that a redisplay does not put the
;;;; place's old value back over what the person is typing.

;;; ------------------------------------------------------------------------
;;; Parsing

;;; CLIM's condition for text that is not of a presentation type. With
;;; `:format-control` its report is that, as the Rolodex's types give it;
;;; else it names the type.
(define-condition input-not-of-required-type (parse-error simple-condition)
  ((string :initarg :string :initform nil :reader input-not-of-required-type-string)
   (type :initarg :type :initform t :reader input-not-of-required-type-type))
  (:report (lambda (condition stream)
             (if (simple-condition-format-control condition)
                 (apply #'format stream (simple-condition-format-control condition)
                        (simple-condition-format-arguments condition))
                 (format stream "~S is not ~A."
                         (input-not-of-required-type-string condition)
                         (%type-heading (input-not-of-required-type-type condition)))))))

;;; Text of more than one line: a field of this type takes Enter as a
;;; new line, where a field of any other is one line.
(define-presentation-type paragraph () :inherit-from 'string)

;;; `(parse-input type text)`: TEXT as a value of the presentation type
;;; TYPE, or an `input-not-of-required-type`. A type's own method
;;; (`define-presentation-method parse-input`) is found along its
;;; supertypes. Without one, a string type answers the text, and any other
;;; type reads it as Lisp and checks the value is of the type.
(defun parse-input (type text)
  (let ((method (%find-presentation-method 'parse-input type)))
    (if method
        (funcall method type text)
        (%parse-input-default type text))))

(defun %parse-input-default (type text)
  (if (presentation-subtypep type 'string)
      text
      (let ((value (handler-case
                       (let ((*read-eval* nil))
                         (multiple-value-bind (value end) (read-from-string text)
                           (when (find-if-not #'%whitespace-char-p text :start end)
                             (error "more after the value"))
                           value))
                     (error ()
                       (error 'input-not-of-required-type :string text :type type)))))
        (unless (presentation-typep value type)
          (error 'input-not-of-required-type :string text :type type))
        value)))

(defun %whitespace-char-p (char)
  (member char '(#\Space #\Tab #\Newline #\Return)))

;;; The text a field shows for VALUE: a string as it is, anything else as
;;; `prin1` writes it.
(defun %value-text (value)
  (if (stringp value) value (prin1-to-string value)))

;;; ------------------------------------------------------------------------
;;; Field states

;;; What a viewer remembers of a field between redisplays. KEY says which
;;; field it is: the place's form and the objects its subforms evaluated
;;; to, so `(phone card)` in a hundred rows is a hundred fields. TEXT is
;;; what the field shows, PLACE-VALUE what the place held when the text
;;; was last set, and COMPLAINT the report of why TEXT was not accepted,
;;; or nil. The rest is from the latest drawing.
(defstruct (%field (:constructor %make-field (key text place-value)))
  key text place-value (complaint nil) label type check reader writer)

;;; The fields drawn into a viewer are pushed onto `(car %fields-drawn)`
;;; while it draws, and after its drawing they are the viewer's, so that a
;;; field not drawn again is forgotten (`%draw-contents`, which proclaims
;;; the variable before it binds it).

(defun %same-field-key-p (a b)
  (and (equal (car a) (car b))
       (do ((x (cdr a) (cdr x))
            (y (cdr b) (cdr y)))
           ((or (endp x) (endp y)) (and (endp x) (endp y)))
         (unless (eql (car x) (car y)) (return nil)))))

(defun %find-field (viewer key)
  (find-if (lambda (field) (%same-field-key-p (%field-key field) key))
           (and viewer (%viewer-fields viewer))))

;;; Is every field in VIEWER accepting what it shows? When not, the first
;;; complaint, with its field's label, is left in `%unmet-reason`, where a
;;; command's button finds it to say why the command does not apply.
(defun viewer-fields-valid-p (viewer)
  (let ((wrong (find-if #'%field-complaint (reverse (%viewer-fields viewer)))))
    (when wrong
      (setq %unmet-reason (if (%field-label wrong)
                              (format nil "~A: ~A" (%field-label wrong) (%field-complaint wrong))
                              (%field-complaint wrong))))
    (null wrong)))

;;; ------------------------------------------------------------------------
;;; The field on the page

;;; An editor whose text is a field's (decision 5). The page draws it as
;;; any editor, one line high unless `:single-line` is absent.
(defclass field-record (editor-record)
  ((field :initarg :field :reader %record-field)))

;;; `(text-field stream place &key label placeholder type check id)`.
;;; PLACE is read when the field is drawn and written when the person
;;; types text that TYPE (default `string`) parses and CHECK accepts. CHECK
;;; is a function of the value: true accepts it, a string is the complaint,
;;; nil a complaint of its own. ID names the field, in place of its place.
(defmacro text-field (stream place &rest options &environment env)
  (multiple-value-bind (temps values stores writer reader) (get-setf-expansion place env)
    `(let* ,(mapcar #'list temps values)
       (%text-field ,stream ',place (list ,@temps)
                    (lambda () ,reader)
                    (lambda ,stores ,writer)
                    ,@options))))

(defun %text-field (stream form subvalues reader writer
                    &key label placeholder (type 'string) check id)
  (let* ((stream (if (member stream '(t nil)) *standard-output* stream))
         (viewer %drawing-viewer)
         (key (if id (list id) (cons form subvalues)))
         (value (funcall reader))
         (old (%find-field viewer key))
         ;; The typing is kept while the place holds what it held then:
         ;; what the text was parsed to, or, for text not accepted, the
         ;; value before it. Changed from elsewhere, the place wins.
         (field (if (and old (equal (%field-place-value old) value))
                    old
                    (%make-field key (%value-text value) value))))
    (setf (%field-label field) label
          (%field-type field) type
          (%field-check field) check
          (%field-reader field) reader
          (%field-writer field) writer)
    (when %fields-drawn (push field (car %fields-drawn)))
    (let ((editor (make-instance
                   'field-record
                   :field field :text (%field-text field)
                   :properties (append
                                (if placeholder (list :placeholder placeholder) nil)
                                (if (presentation-subtypep type 'paragraph) nil (list :single-line t))
                                (if (%field-complaint field) (list :invalid t) nil)
                                (if label (list :label label) nil)))))
      (setf (editor-start editor) (length (editor-text editor))
            (editor-end editor) (length (editor-text editor)))
      (%place-field stream label editor (%field-complaint field)))
    value))

;;; Put a field's editor where STREAM writes, with its label and complaint:
;;; a row of a table when STREAM is `accepting-values`' table, so that the
;;; labels line up; else a row of the label and the field.
(defun %place-field (stream label editor complaint)
  (if (and (typep stream '%table-part-stream) (eq (%table-part-kind stream) :table))
      (formatting-row (stream)
        (formatting-cell (stream)
          (when label (write-string label stream)))
        (formatting-cell (stream)
          (%add-field-records (stream-container stream) editor complaint)))
      (let ((target (stream-record-stream stream)))
        (unless target (error "~S cannot show a field" stream))
        (let ((row (make-block-record :layout :row))
              (box (make-block-record)))
          (when label
            (add-record row (%text-record (format nil "~A " label))))
          (add-record row box)
          (%add-field-records box editor complaint)
          (add-record (stream-container target) row)
          (setf (%stream-current target) nil)))))

;;; The editor, and under it the complaint, in the error's ink, which the
;;; page names as what describes the editor.
(defun %add-field-records (container editor complaint)
  (add-record container editor)
  (when complaint
    (add-record container (%text-record complaint :ink :error :complaint t))))

(defun %text-record (text &rest properties)
  (let ((record (apply #'make-text-record properties)))
    (%extend-text record text 0 (length text))
    record))

;;; ------------------------------------------------------------------------
;;; Typing in a field

;;; *Edit field*: the page sent the field's new text, which RECORD holds
;;; already (`%dispatch-event`). Parsed and checked, it is written to the
;;; place; not accepted, it is kept with the complaint and the place is
;;; left alone. Used either way, so every visible viewer is drawn again.
(defmethod %editor-edited ((record field-record))
  (let* ((field (%record-field record))
         (text (editor-text record)))
    (setf (%field-text field) text)
    (multiple-value-bind (value complaint) (%parse-field field text)
      (setf (%field-complaint field) complaint)
      (unless complaint
        (funcall (%field-writer field) value)
        (setf (%field-place-value field) (funcall (%field-reader field)))))
    t))

;;; TEXT as the field's value, and nil; or nil and the complaint.
(defun %parse-field (field text)
  (handler-case
      (let* ((value (parse-input (%field-type field) text))
             (check (%field-check field))
             (verdict (if check (funcall check value) t)))
        (cond ((stringp verdict) (values nil verdict))
              (verdict (values value nil))
              (t (values nil (format nil "~A is not accepted here." (%value-text value))))))
    (parse-error (condition) (values nil (%condition-text condition)))))

;;; The first field drawn in VIEWER, which has the focus when the viewer
;;; is given it (`viewer-focus-record`), or nil.
(defun %first-field-record (viewer)
  (%find-field-record (viewer-record viewer)))

(defun %find-field-record (record)
  (cond ((typep record 'field-record) record)
        ((typep record 'container-record)
         (let ((children (%record-children record)))
           (dotimes (i (length children) nil)
             (let ((found (%find-field-record (aref children i))))
               (when found (return found))))))
        (t nil)))

;;; ------------------------------------------------------------------------
;;; Forms

;;; `(accepting-values (stream) body...)`: the fields BODY writes, as a
;;; form, a row to each, the labels in a column. CLIM's `accepting-values`
;;; waits until the form is done and answers what was typed; here each
;;; field writes its place as it is typed, and the form is only their
;;; layout, so CLIM's options, which say how to end the waiting, have
;;; nothing to do and are refused. Output in BODY outside a field belongs
;;; in a `formatting-row` of its own, as in any table.
(defmacro accepting-values ((&optional (stream t) &rest options) &body body)
  (when options
    (error "accepting-values takes no options here: ~S" options))
  `(formatting-table (,stream :y-spacing 6) ,@body))
