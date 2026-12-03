;;;; Themes (#150, phase 5 step F; docs/display.md, decision 3).
;;;;
;;;; An ink is a name, `:coral` or `:dim`, and a **theme** says what colour
;;;; each name is, in a light page and in a dark one. Until #150 the theme
;;;; was the page's CSS, where a program could not reach it: nobody could
;;;; define a colour, and the tutorials' `define-ink` and `shade` had nothing
;;;; to stand on. Now the theme is a Lisp object, and the world sends it to
;;;; the page as data, `(:theme ...)`, which the page turns into style rules.
;;;; The world still never sends CSS (`docs/display.md`, decision 1): it
;;;; sends colours by name and the looks of a few named roles, and the page
;;;; decides how to draw them.

;;; A theme: its inks, `(name light dark)` with colours as `"#rrggbb"`, and
;;; its roles, `(name . plist)`, the looks of a property such as the
;;; listener's `:note`: an `:ink`, a `:size` and a `:face` as text styles
;;; name them, and a `:decoration`, `:strike` or `:bar`. Its scheme says
;;; which of each ink's two colours the page uses: `:light`, `:dark`, or
;;; `:auto`, what the person's system prefers (#242). Until phase 6 the
;;; browser's preference alone decided, and a world could not choose.
(defstruct (theme (:constructor make-theme))
  name inks roles (scheme :auto))

;;; Quokka's own colours: the brand palette (`assets/README.md`), cream and
;;; brown in a light page, dark teal and cream in a dark one. The first
;;; seven are the page's own and the rest are inks for programs.
(defvar *theme*
  (make-theme
   :name "Quokka"
   :inks (list (list :page "#fdf7ec" "#073a39")
               (list :surface "#fffdf8" "#0a4543")
               (list :rule "#e8dcc8" "#10534f")
               (list :editor "#f6eedf" "#0e4e4b")
               (list :ink "#4c2311" "#fdf7ec")
               (list :dim "#8a6a55" "#7fa6a0")
               (list :structure "#b8a58a" "#3f8a84")
               (list :accent "#105c55" "#a2d9c5")
               (list :error "#a32d2d" "#f09595")
               (list :success "#3b6d11" "#97c459")
               (list :warning "#854f0b" "#fac775")
               (list :coral "#c8553d" "#f0997b")
               (list :amber "#c98a12" "#f2c26b")
               (list :teal "#105c55" "#a2d9c5")
               (list :blue "#2c6aa0" "#85b7eb")
               (list :purple "#6b4ea0" "#b9a2e8")
               (list :pink "#b04a7a" "#ed93b1")
               ;; A delimiter with no partner, and the two at the caret
               ;; (#202). Red and green are what colour-blind readers most
               ;; often cannot tell apart, so the page also draws both bold.
               (list :unmatched "#c62828" "#ff8a80")
               (list :matched "#2e7d32" "#a5d6a7"))
   :roles (list (list :note :ink :dim :size :small :face :italic)
                (list :strike :decoration :strike)
                (list :bar :decoration :bar))))

;;; The theme as the page reads it.
(defun %theme-message (theme)
  (list :theme (list :name (theme-name theme)
                     :inks (theme-inks theme)
                     :roles (theme-roles theme)
                     :scheme (if (member (theme-scheme theme) '(:light :dark))
                                 (theme-scheme theme)
                                 :auto))))

;;; Show THEME from now on: the page is told, and draws everything in it.
;;; Its colours are checked first, as `define-ink` checks one: the page
;;; makes a style sheet of them, and a colour that was any string could
;;; write any rule into it (#237).
(defun use-theme (theme)
  (%check-theme theme)
  (%in-command-loop
   (lambda ()
     (setq *theme* theme)
     (%queue-message (lambda () (%theme-message *theme*)))))
  theme)

;;; The colours of INK, `(name light dark)`, or nil.
(defun %theme-ink (ink &optional (theme *theme*))
  (%assoc-eq ink (theme-inks theme)))

;;; Give INK these colours in the theme, telling the page.
;;; In the command loop (#234), which `define-ink` and `shade` come to here.
(defun %set-theme-ink (ink light dark)
  (%in-command-loop
   (lambda ()
     (let ((entry (%theme-ink ink)))
       (if entry
           (setf (second entry) light (third entry) dark)
           (setf (theme-inks *theme*) (append (theme-inks *theme*) (list (list ink light dark)))))
       (%queue-message (lambda () (list :theme-inks (list (list ink light dark))))))))
  ink)

;;; `(define-ink +sky+ :light "#cfe8f7" :dark "#1d2b3a")`: a new ink, a
;;; constant whose value is its name, `:sky`, with a colour for a light page
;;; and one for a dark page (the light one if no dark is given).
(defmacro define-ink (name &key light dark)
  (let ((ink (%ink-keyword name)))
    `(progn (defconstant ,name ,ink)
            (%set-theme-ink ,ink (%check-colour ,light) (%check-colour (or ,dark ,light)))
            ',name)))

;;; +SKY+ → :SKY; a name without the plus signs is taken as it is.
(defun %ink-keyword (name)
  (let* ((text (symbol-name name))
         (count (length text)))
    (intern (if (and (> count 2) (char= (char text 0) #\+) (char= (char text (- count 1)) #\+))
                (subseq text 1 (- count 1))
                text)
            "KEYWORD")))

;;; THEME, if it is a theme whose every ink is a keyword and one or two
;;; colours.
(defun %check-theme (theme)
  (unless (theme-p theme)
    (error 'type-error :datum theme :expected-type 'theme))
  (dolist (ink (theme-inks theme) theme)
    (unless (and (consp ink) (keywordp (car ink)) (consp (cdr ink)))
      (error 'type-error :datum ink :expected-type '(cons keyword (cons string list))))
    (%check-colour (second ink))
    (when (cddr ink) (%check-colour (third ink)))))

;;; A colour is `"#rrggbb"`.
(defun %check-colour (colour)
  (unless (and (stringp colour) (= (length colour) 7) (char= (char colour 0) #\#)
               (every (lambda (c) (digit-char-p c 16)) (subseq colour 1)))
    (error 'type-error :datum colour :expected-type '(string 7)))
  colour)

;;; ------------------------------------------------------------------------
;;; Shades

;;; INK at FRACTION of its strength, a real from 0 (the page's own colour)
;;; to 1 (the ink itself), in a light page and a dark one: the tutorial's
;;; `(shade +teal+ (/ disk n))`. Each shade is an ink of its own, named for
;;; its ink and its strength in hundredths (`:teal-25`), made the first time
;;; it is asked for and kept in the theme, so the page is told once.
(defun shade (ink fraction)
  (let* ((entry (or (%theme-ink ink) (error "~S is not an ink of the theme" ink)))
         (percent (max 0 (min 100 (round (* 100 fraction)))))
         (name (intern (format nil "~A-~D" (symbol-name ink) percent) "KEYWORD")))
    (unless (%theme-ink name)
      (let ((page (or (%theme-ink :page) (list :page "#ffffff" "#000000"))))
        (%set-theme-ink name
                        (%mix-colours (second entry) (second page) percent)
                        (%mix-colours (third entry) (third page) percent))))
    name))

;;; PERCENT of colour A and the rest of B, channel by channel.
(defun %mix-colours (a b percent)
  (flet ((channel (colour at) (parse-integer colour :start at :end (+ at 2) :radix 16)))
    (format nil "#~{~2,'0X~}"
            (mapcar (lambda (at)
                      (round (+ (* percent (channel a at)) (* (- 100 percent) (channel b at))) 100))
                    '(1 3 5)))))
