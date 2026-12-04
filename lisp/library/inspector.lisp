;;;; The inspector (#208, phase 5 step E; docs/design.md, *Environment and
;;;; UI*).
;;;;
;;;; The environment's way of looking inside an object: what it is, and a
;;;; table of its parts, each part a presentation that a click inspects in
;;;; turn. It is the interaction loop `docs/design.md` describes, "pick a
;;;; command that fits the object's type, and land in another viewer with
;;;; the object itself": a right press on any presentation offers *Inspect*.
;;;; Genera's inspector and SLIME's are the models; neither shows an object
;;;; as text to be read again, and nor does this one.

;;; ------------------------------------------------------------------------
;;; What an object is made of

;;; The parts of OBJECT as the inspector lists them: `(label . value)`,
;;; the label a string. A program adds a method for its own objects.
(defgeneric inspector-fields (object))

;;; What a slot with no value shows, in place of one.
(defvar %unbound-field (make-symbol "UNBOUND"))

;;; How many parts are listed; a longer list or vector says how many more.
(defvar %inspector-field-limit 100)

(defmethod inspector-fields ((object t))
  (list (cons "type" (type-of object))))

(defmethod inspector-fields ((object standard-object))
  (%slot-fields object))

(defmethod inspector-fields ((object structure-object))
  (%slot-fields object))

(defmethod inspector-fields ((object condition))
  (%slot-fields object))

(defun %slot-fields (object)
  (let ((class (class-of object)))
    (unless (class-finalized-p class) (finalize-inheritance class))
    (mapcar (lambda (slot)
              (let ((name (slot-definition-name slot)))
                (cons (string-downcase (symbol-name name))
                      (if (slot-boundp object name) (slot-value object name) %unbound-field))))
            (class-slots class))))

(defmethod inspector-fields ((object cons))
  (let ((fields nil)
        (i 0))
    (do ((rest object (cdr rest)))
        ((or (atom rest) (>= i %inspector-field-limit))
         (cond ((null rest))
               ((atom rest) (push (cons "tail" rest) fields))
               (t (push (cons "…" "and more") fields))))
      (push (cons (princ-to-string i) (car rest)) fields)
      (setq i (+ i 1)))
    (nreverse fields)))

(defmethod inspector-fields ((object vector))
  (if (stringp object)
      (list (cons "type" (type-of object)) (cons "length" (length object)))
      (let ((fields (list (cons "length" (length object))))
            (count (min (length object) %inspector-field-limit)))
        (dotimes (i count)
          (push (cons (princ-to-string i) (aref object i)) fields))
        (when (> (length object) count)
          (push (cons "…" (format nil "~D more" (- (length object) count))) fields))
        (nreverse fields))))

(defmethod inspector-fields ((object hash-table))
  (let ((fields (list (cons "count" (hash-table-count object))
                      (cons "test" (hash-table-test object))))
        (n 0))
    (maphash (lambda (key value)
               (when (< n %inspector-field-limit)
                 (push (cons (let ((*print-length* 5) (*print-level* 2))
                               (prin1-to-string key))
                             value)
                       fields))
               (setq n (+ n 1)))
             object)
    (nreverse fields)))

;;; A definition (#55): what it is, where it came from, its versions and
;;; what calls it. Its text is shown under the table (`%inspector-text`).
(defmethod inspector-fields ((object definition))
  (let ((name (definition-name object)))
    (append (list (cons "kind" (definition-kind object))
                  (cons "name" name)
                  (cons "package" (definition-package object))
                  (cons "source" (or (definition-source object) "typed in")))
            (if (definition-object object) (list (cons "object" (definition-object object))) nil)
            (list (cons "versions" (length (definition-versions object))))
            (if (symbolp name)
                (let ((callers (who-calls name)))
                  (if callers (list (cons "called by" callers)) nil))
                nil))))

;;; Text shown under an object's table, in a fixed font, or nil: a
;;; definition's source.
(defgeneric %inspector-text (object))
(defmethod %inspector-text ((object t)) nil)
(defmethod %inspector-text ((object definition)) (definition-text object))

(defmethod inspector-fields ((object symbol))
  (append (list (cons "name" (symbol-name object))
                (cons "package" (symbol-package object)))
          (if (boundp object) (list (cons "value" (symbol-value object))) nil)
          (if (fboundp object) (list (cons "function" (fdefinition object))) nil)
          (if (symbol-plist object) (list (cons "plist" (symbol-plist object))) nil)
          (%definition-fields object)))

;;; A function: its name, and the definition that made it, whose source
;;; shows under the table (#321). A generic function is a function and a
;;; standard object, `function` first among its classes, so this method is
;;; the one it gets: it keeps its slots, which say its name, its methods and
;;; its lambda list, after the definition.
(defmethod inspector-fields ((object function))
  (let ((name (%inspected-function-name object)))
    (if (typep object 'standard-object)
        (append (list (cons "type" (type-of object)))
                (%definition-fields name)
                (%slot-fields object))
        (append (list (cons "type" (type-of object)))
                (if name (list (cons "name" name)) nil)
                (%definition-fields name)))))

;;; FUNCTION's name, or nil for an anonymous one: the third value of
;;; `function-lambda-expression`, which knows what the compiler calls a
;;; function made with no name.
(defun %inspected-function-name (function)
  (nth-value 2 (function-lambda-expression function)))

;;; The row that leads from a name to what defines it (#321): one
;;; definition, or a list when the name has several, a function and a class
;;; say. Cmd-click on a name in an editor leads to the same place (#203).
(defun %definition-fields (name)
  (let ((definitions (if name (definitions-named name) nil)))
    (cond ((null definitions) nil)
          ((null (cdr definitions)) (list (cons "definition" (car definitions))))
          (t (list (cons "definitions" definitions))))))

;;; ------------------------------------------------------------------------
;;; The viewer

(defclass inspector (viewer)
  ((object :initarg :object :accessor inspector-object)
   ;; The objects looked at before, newest first, for *Back*.
   (history :initform nil :accessor %inspector-history))
  (:default-initargs :object nil))

(defmethod viewer-title ((viewer inspector))
  (format nil "Inspector · ~A" (%type-heading (class-name (class-of (inspector-object viewer))))))

(defmethod display-viewer ((viewer inspector) stream)
  (let ((object (inspector-object viewer))
        (*print-length* 20)
        (*print-level* 3)
        (*print-circle* t))
    (with-text-style (stream (make-text-style :fixed nil nil))
      (present object (presentation-type-of object) :stream stream))
    (terpri stream)
    (with-ink (stream +dim+)
      (format stream "~A~%" (%object-kind-text object)))
    (let ((table (make-block-record)))
      (add-record (stream-container stream) table)
      (setf (%stream-current stream) nil)
      (dolist (field (inspector-fields object))
        (let* ((row (make-block-record :layout :row))
               (label (make-block-record :ink +dim+ :style (make-text-style :fixed nil nil)))
               (cell (make-block-record :style (make-text-style :fixed nil nil)))
               (out (make-record-stream cell)))
          (format (make-record-stream label) "~16A " (car field))
          (if (eq (cdr field) %unbound-field)
              (with-ink (out +dim+) (write-string "unbound" out))
              (present (cdr field) (presentation-type-of (cdr field)) :stream out))
          (add-record row label)
          (add-record row cell)
          (add-record table row))))
    (let ((text (%inspector-text object)))
      (when text
        (let ((block (make-block-record :style (make-text-style :fixed nil nil) :bar t)))
          (add-record block (%text-record text))
          (add-record (stream-container stream) block))))))

;;; "A list of 3", "An instance of POINT", "A FIXNUM".
(defun %object-kind-text (object)
  (cond ((consp object) (format nil "a list~@[ of ~D~]" (handler-case (list-length object)
                                                          (error () nil))))
        ((typep object 'standard-object)
         (format nil "an instance of ~S" (class-name (class-of object))))
        (t (format nil "~(~A~)" (type-of object)))))

;;; It shows a person's objects, so it prints them as the command loop
;;; does, not in its own package.
(defmethod viewer-package ((viewer inspector)) *package*)

;;; A click on one of the parts inspects it, here.
(defmethod viewer-input ((viewer inspector) (event pointer-press))
  (let ((presentation (and (eql (event-button event) 0)
                           (event-presentation event))))
    (when (and presentation
               (not (eq (presentation-object presentation) (inspector-object viewer))))
      (push (inspector-object viewer) (%inspector-history viewer))
      (setf (inspector-object viewer) (presentation-object presentation))
      t)))

(define-command (inspector-back :applies-to inspector :label "Back" :bar t
                                :when (%inspector-history v))
    (v)
  "Look again at the object looked at before this one."
  (setf (inspector-object v) (pop (%inspector-history v))))

;;; ------------------------------------------------------------------------
;;; Editing a definition (#321)
;;;
;;; Until the environment gives a definition an editor of its own (phase 8,
;;; docs/design.md, *The world is a database of definitions*), *Edit* puts
;;; its text in the listener's form at the bottom, as Up puts an earlier
;;; form there (#200), and Enter installs the new version. It replaces what
;;; was typed there, as Up does.

;;; The listener on the surface whose form at the bottom can take a
;;; definition's text: not one running a form, whose form at the bottom is
;;; that form. Nil if there is none.
(defun %listener-to-edit-in ()
  (let ((listener (find-if (lambda (v) (typep v 'listener)) (visible-viewers))))
    (if (and listener (not (%listener-busy listener))) listener nil)))

;;; The text replaces the form's by a range, so that what the page has
;;; not yet told the world is not wiped out (docs/display.md, decision 5),
;;; and the form is the typed one again for Up and Down.
(defun %edit-in-listener (definition)
  (let* ((listener (%listener-to-edit-in))
         (editor (listener-entry-editor (%input-entry listener))))
    (replace-editor-text editor 0 (length (editor-text editor)) (definition-text definition))
    (setf (%history-place listener) nil)
    (%focus-viewer listener)))

(define-command (edit-definition :applies-to definition :label "Edit Definition"
                                 :when (and (definition-text d) (%listener-to-edit-in)))
    (d)
  "Put this definition's source in the listener's form, to change and enter again."
  (%edit-in-listener d))

;;; The definition *Edit* in the inspector's bar works on: the one shown;
;;; for a function, the definition that made it; for a symbol, the one
;;; definition it names, when it names only one. Nil when there is none
;;; with source to edit. A person who inspects a function they just wrote
;;; expects Edit to reach its source without a click on the row first.
(defun %inspected-definition (object)
  (let ((definition
          (cond ((typep object 'definition) object)
                ((functionp object)
                 (let ((name (%inspected-function-name object)))
                   (and name
                        (or (find-definition name :function)
                            (find-definition name :generic-function)))))
                ((and object (symbolp object))
                 (let ((definitions (definitions-named object)))
                   (if (and definitions (null (cdr definitions))) (car definitions) nil)))
                (t nil))))
    (if (and definition (definition-text definition)) definition nil)))

(define-command (edit-inspected-definition
                 :applies-to inspector :label "Edit" :bar t
                 :when (and (%inspected-definition (inspector-object v))
                            (%listener-to-edit-in)))
    (v)
  "Put the source of the definition shown here in the listener's form, to change and enter again."
  (%edit-in-listener (%inspected-definition (inspector-object v))))

;;; Show OBJECT in the inspector on the surface, or in a new one beside the
;;; tile with the focus. In the command loop.
(defun %show-in-inspector (object)
  (let ((inspector (find-if (lambda (v) (typep v 'inspector)) (visible-viewers))))
    (if inspector
        (progn
          (unless (eq (inspector-object inspector) object)
            (push (inspector-object inspector) (%inspector-history inspector))
            (setf (inspector-object inspector) object))
          (%focus-viewer inspector))
        (open-viewer 'inspector :object object))
    object))

;;; `inspect`, CLHS 25.1.4: in the environment, the inspector; at a
;;; terminal, what the object is and its parts, as SBCL's first page shows.
(defun inspect (object)
  (if *surface*
      (call-in-command-loop (lambda () (%show-in-inspector object)))
      (let ((*print-length* 10) (*print-level* 3))
        (format t "~&~S~%  ~A~%" object (%object-kind-text object))
        (dolist (field (inspector-fields object))
          (format t "  ~16A ~:[~S~;unbound~]~%" (car field)
                  (eq (cdr field) %unbound-field) (cdr field)))))
  (values))

;;; *Inspect*, on anything shown as a presentation.
(define-command (inspect-object :applies-to t :label "Inspect") (object)
  "Look inside OBJECT in the inspector."
  (inspect object))

;;; A name opened in an editor (#203, `ui-editing.lisp`): its one
;;; definition in the inspector; a choice when it has several, a function
;;; and a class say; and the symbol itself when it names nothing defined.
(defun %open-definitions (symbol definitions editor place)
  (cond ((null definitions) (%show-in-inspector symbol))
        ((null (cdr definitions)) (%show-in-inspector (car definitions)))
        (t (%open-choice-menu
            editor place (let ((*package* (find-package "KEYWORD"))) (prin1-to-string symbol))
            (mapcar (lambda (definition)
                      (cons (string-downcase (%kind-name (definition-kind definition)))
                            (lambda () (%show-in-inspector definition))))
                    (sort (copy-list definitions) #'string<
                          :key (lambda (d) (symbol-name (definition-kind d)))))))))

(setq *name-opener* #'%open-definitions)
