;;;; ui-layouts.lisp — layout templates with named slots (phase 6 step F, #304)
;;;;
;;;; A program says where its viewers go by naming places on the screen:
;;;;
;;;;   (define-layout rolodex-layout ()
;;;;     (:side-by-side (:slot :main :weight 3)
;;;;                    (:slot :detail :weight 2)))
;;;;
;;;;   (open-viewer 'card-editor :card card :slot :detail)
;;;;
;;;; A slot always holds a viewer (decision 1 of #304): the one opened into
;;;; it, or an `empty-slot`, a viewer that says *Nothing open*. So the
;;;; surface stays the tree of viewers and splits it was (`ui-viewers.lisp`),
;;;; and the page, zooming, F6, Close and a reload need nothing new: what a
;;;; layout adds is a table from each slot's name to the viewer in it. The
;;;; other way, a node of a new kind in the tree that the page draws as an
;;;; empty tile, was truer to the idea, but every walk of the tree, and the
;;;; page, would have learnt a case.
;;;;
;;;; A layout is opened where `open-viewer` would put a viewer (decision 2):
;;;; the tile with the focus is split and the layout fills the new half, so
;;;; the listener the form was typed into stays. A desktop of its own made
;;;; from a layout is `open-desktop :layout` (`ui-desktops.lisp`, #326); a
;;;; system's `(:layout ...)` is step D of phase 7 (#327).

;;; Layout name → its specification, as `define-layout` was given it.
(defvar %layouts (make-hash-table :test 'eq))

;;; The slots on the surface, newest first, each `(name . viewer)`: the
;;; viewer in it, an `empty-slot` when nothing is. A slot's name belongs to
;;; the most recent layout opened that has it, which is the first entry of
;;; that name whose viewer is still on the surface.
(defvar %surface-slots nil)

;;; `(define-layout name () spec)`: SPEC is `(:side-by-side part...)`,
;;; `(:one-above-the-other part...)` or `(:slot name &key (weight 1))`, a
;;; part being any of the three. The empty list is where CLIM's
;;; `define-application-frame` has its superclasses; a layout has none
;;; yet, and it is kept so the form reads as the other `define-` forms do.
;;; Defining a layout again replaces it; one on the surface keeps its shape.
(defmacro define-layout (name superclasses spec)
  (when superclasses
    (error "define-layout ~S: a layout has no superclasses, not ~S" name superclasses))
  `(%define-layout ',name ',spec))

(defun %define-layout (name spec)
  (%check-layout-spec name spec)
  (setf (gethash name %layouts) spec)
  name)

(defun %check-layout-spec (name spec)
  (unless (consp spec)
    (error "define-layout ~S: ~S is not a part of a layout" name spec))
  (case (car spec)
    ((:side-by-side :one-above-the-other)
     (when (null (cdr spec))
       (error "define-layout ~S: ~S has no parts" name spec))
     (dolist (part (cdr spec)) (%check-layout-spec name part)))
    (:slot
     (unless (and (consp (cdr spec)) (symbolp (cadr spec)) (cadr spec))
       (error "define-layout ~S: ~S does not name its slot" name spec))
     (do ((tail (cddr spec) (cddr tail)))
         ((endp tail))
       (unless (and (eq (car tail) :weight) (consp (cdr tail))
                    (integerp (cadr tail)) (plusp (cadr tail)))
         (error "define-layout ~S: ~S takes only :weight, a positive integer" name spec))))
    (t (error "define-layout ~S: ~S is not :side-by-side, :one-above-the-other or :slot"
              name (car spec)))))

;;; ------------------------------------------------------------------------
;;; The empty slot

;;; What a slot holds when nothing has been opened into it. Its title is the
;;; slot's name, as a command's is its name's.
(defclass empty-slot (viewer)
  ((name :initarg :name :reader empty-slot-name)))

;;; For Close's `:when` in `ui-commands.lisp`, which is compiled before
;;; this class exists.
(defun %empty-slot-p (viewer) (typep viewer 'empty-slot))

(defmethod viewer-title ((viewer empty-slot))
  (%command-title (empty-slot-name viewer)))

(defmethod display-viewer ((viewer empty-slot) stream)
  (with-ink (stream +dim+)
    (write-string "Nothing open" stream)))

;;; ------------------------------------------------------------------------
;;; Opening a layout

;;; Put the layout NAME on the surface, its slots empty, beside the tile
;;; with the focus. Made where it is called, placed by the command loop, as
;;; `open-viewer` does; an unknown name is the caller's error. Answers NAME.
(defun open-layout (name)
  (let ((spec (or (gethash name %layouts)
                  (error "There is no layout named ~S." name))))
    (call-in-command-loop (lambda () (%place-layout spec)))
    name))

(defun %place-layout (spec)
  (let* ((made nil)
         (tree (%layout-tree spec (lambda (name viewer) (push (cons name viewer) made))))
         (beside (if (member %focused-viewer (%tile-viewers))
                     %focused-viewer
                     (car (last (%tile-viewers))))))
    ;; Slots no longer on the surface are forgotten, then the new ones come
    ;; first, in the order the layout names them.
    (%forget-closed-slots)
    (setq %surface-slots (append (nreverse made) %surface-slots))
    (setq %zoomed nil)
    (set-layout (if beside
                    (%layout-replacing *surface* beside
                                       (list :split (%longer-side beside)
                                             (list 1 beside) (list 1 tree)))
                    tree))
    (%focus-viewer (cdr (car %surface-slots)))
    tree))

;;; SPEC as a tree of the surface, an `empty-slot` in each slot, NOTE told
;;; each slot's name and viewer. Side by side is the tree's `:horizontal`,
;;; as `ui-viewers.lisp` names a split by the line its tiles stand in.
(defun %layout-tree (spec note)
  (case (car spec)
    (:slot
     (let ((viewer (make-instance 'empty-slot :name (cadr spec))))
       (funcall note (cadr spec) viewer)
       viewer))
    (t (list* :split
              (if (eq (car spec) :side-by-side) :horizontal :vertical)
              (mapcar (lambda (part)
                        (list (if (eq (car part) :slot) (getf (cddr part) :weight 1) 1)
                              (%layout-tree part note)))
                      (cdr spec))))))

(defun %forget-closed-slots ()
  (let ((on (%layout-viewers *surface*)))
    (setq %surface-slots (remove-if-not (lambda (entry) (member (cdr entry) on)) %surface-slots))))

;;; The entry of the slot NAME on the surface, or nil.
(defun %slot-entry (name)
  (let ((on (%layout-viewers *surface*)))
    (find-if (lambda (entry) (and (eq (car entry) name) (member (cdr entry) on))) %surface-slots)))

;;; The entry of the slot VIEWER is in, or nil.
(defun %slot-of (viewer)
  (let ((entry (rassoc viewer %surface-slots)))
    (and entry (eq (%slot-entry (car entry)) entry) entry)))

;;; An exported application's main view (`%make-application-surface`), which
;;; Close leaves alone: a page has no command that would open it again.
(defvar %main-viewer nil)

;;; Can Close close VIEWER (`ui-commands.lisp`)? Not the last tile, unless
;;; it is in a slot, which it leaves empty; never an empty slot. Says why
;;; not, for Close's button. Every frame asks it at every redisplay, so the
;;; slots are looked at only when there are some: asking `typep` first cost
;;; a frame 554 steps on a surface without a layout.
(defun %closable-p (viewer)
  (let ((entry (and %surface-slots (%slot-of viewer))))
    (cond ((and %main-viewer (eq viewer %main-viewer))
           (setq %unmet-reason "the application's main view stays.")
           nil)
          ((and entry (%empty-slot-p viewer))
           (setq %unmet-reason "the slot is empty.")
           nil)
          ((or entry (consp *surface*)) t)
          (t (setq %unmet-reason "the last tile stays.")
             nil))))

;;; The viewer in the slot NAME, or nil when it is empty or there is no
;;; such slot on the surface.
(defun viewer-in-slot (name)
  (let ((entry (%slot-entry name)))
    (and entry (not (typep (cdr entry) 'empty-slot)) (cdr entry))))

;;; ------------------------------------------------------------------------
;;; Viewers in slots

;;; The slot a viewer of this class goes into when `open-viewer` is not
;;; told one and the surface has a slot of that name, or nil: the design's
;;; rule that a new viewer goes into the slot for its kind, an inspector
;;; into `:tools` (#326). Otherwise it splits the tile with the focus.
(defgeneric viewer-preferred-slot (viewer))
(defmethod viewer-preferred-slot ((viewer viewer)) nil)

;;; Put VIEWER in the slot NAME, with the focus, in place of what is there:
;;; the empty slot or another viewer, which is simply dropped. Unsaved work
;;; in it is the application's policy (#128): the Rolodex makes Edit not
;;; apply while its editor is open. A viewer already elsewhere on the
;;; surface leaves that place first.
(defun %place-viewer-in-slot (viewer name)
  (let ((entry (or (%slot-entry name)
                   (error "There is no slot ~S on the surface." name))))
    (unless (eq (cdr entry) viewer)
      (when (member viewer (%layout-viewers *surface*))
        (%take-off-surface viewer))
      (let ((old (cdr entry)))
        (when (eq %zoomed old) (setq %zoomed nil))
        (setf (cdr entry) viewer)
        (set-layout (%layout-replacing *surface* old viewer))))
    (%focus-viewer viewer)
    viewer))

;;; Take VIEWER from where it is on the surface: its slot is left empty, or
;;; its tile goes. Whether it is the slot's to keep the focus.
(defun %take-off-surface (viewer)
  (let ((entry (%slot-of viewer)))
    (when (eq %zoomed viewer) (setq %zoomed nil))
    (if entry
        (let ((empty (make-instance 'empty-slot :name (car entry))))
          (setf (cdr entry) empty)
          (set-layout (%layout-replacing *surface* viewer empty))
          empty)
        (progn (set-layout (%layout-replacing *surface* viewer nil))
               nil))))
