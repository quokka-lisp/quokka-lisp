;;;; time.lisp — the clock, as a program asks for it (CLHS 25.1.4; phase 5
;;;; step C, #146)
;;;;
;;;; The machine has no clock and never will (`docs/processes.md`, *Time*):
;;;; the time is a host request, `%current-time`, answered with the
;;;; milliseconds since 1970 (`%now` in `threads.lisp`). Everything here is
;;;; arithmetic on that one number.
;;;;
;;;; Common Lisp counts *universal time* in seconds from the start of 1900,
;;;; and *internal time* in units of the implementation's choosing; ours are
;;;; the host's milliseconds. The host does not say which time zone it is in,
;;;; so a decoded time is in Greenwich time, zone 0 with no daylight saving,
;;;; unless the caller names a zone. SBCL asks the operating system for the
;;;; local zone; a world in a browser tab has no operating system to ask.

(defconstant internal-time-units-per-second 1000)

;;; Seconds from 1900 to 1970, the start of the host's count.
(defconstant %unix-epoch 2208988800)

(defun get-internal-real-time () (%now))

;;; The machine cannot measure the time spent computing apart from the time
;;; spent waiting (it never sees a clock), so this is the real time, which
;;; CLHS allows: run time is "an approximation".
(defun get-internal-run-time () (%now))

(defun get-universal-time ()
  (+ (%quotient (%now) 1000) %unix-epoch))

;;; Days since 1970-01-01 as a year, month (1-12) and day (1-31): the
;;; proleptic Gregorian calendar, by Howard Hinnant's `civil_from_days`,
;;; which works in eras of 400 years so that no case is special.
(defun %civil-from-days (days)
  (let* ((z (+ days 719468))
         (era (values (floor z 146097)))
         (doe (- z (* era 146097)))
         (yoe (values (floor (- doe (floor doe 1460) (- (floor doe 36524)) (floor doe 146096)) 365)))
         (y (+ yoe (* era 400)))
         (doy (- doe (- (+ (* 365 yoe) (floor yoe 4)) (floor yoe 100))))
         (mp (values (floor (+ (* 5 doy) 2) 153)))
         (d (+ (- doy (values (floor (+ (* 153 mp) 2) 5))) 1))
         (m (if (< mp 10) (+ mp 3) (- mp 9))))
    (values (if (<= m 2) (+ y 1) y) m d)))

;;; The inverse: days since 1970-01-01 of YEAR, MONTH and DAY.
(defun %days-from-civil (year month day)
  (let* ((y (if (<= month 2) (- year 1) year))
         (era (values (floor y 400)))
         (yoe (- y (* era 400)))
         (doy (+ (values (floor (+ (* 153 (if (> month 2) (- month 3) (+ month 9))) 2) 5))
                 (- day 1)))
         (doe (+ (* yoe 365) (floor yoe 4) (- (floor yoe 100)) doy)))
    (+ (* era 146097) doe -719468)))

;;; CLHS: second, minute, hour, date, month, year, day of the week (0 is
;;; Monday), daylight-saving-p and zone, of UNIVERSAL-TIME in TIME-ZONE
;;; (hours west of Greenwich, a rational), Greenwich if none is given.
(defun decode-universal-time (universal-time &optional time-zone)
  ;; Checked as SBCL declares them (#260): before, -1, 3.5 and a zone of 25
  ;; were decoded into a date.
  (check-type universal-time unsigned-byte)
  (check-type time-zone (or null (rational -24 24)))
  (let* ((zone (or time-zone 0))
         (local (- universal-time %unix-epoch (%zone-seconds zone))))
    (multiple-value-bind (days seconds) (floor local 86400)
      (multiple-value-bind (hour rest) (floor seconds 3600)
        (multiple-value-bind (minute second) (floor rest 60)
          (multiple-value-bind (year month date) (%civil-from-days days)
            ;; 1970-01-01 was a Thursday, day 3 counting Monday as 0.
            (values second minute hour date month year (mod (+ days 3) 7) nil zone)))))))

(defun get-decoded-time () (decode-universal-time (get-universal-time)))

;;; ZONE, hours west of Greenwich, in seconds. SBCL's zone is any rational
;;; from -24 to 24 that comes to a whole number of seconds, and a type-error
;;; otherwise; Quokka rounded 1/7 of an hour to 514 seconds (#260).
(defun %zone-seconds (zone)
  (let ((seconds (* zone 3600)))
    (if (integerp seconds)
        seconds
        (error 'type-error :datum seconds :expected-type 'fixnum))))

;;; CLHS: the universal time of a decoded time. A year below 100 means the
;;; year with those last two digits within fifty years of now; one exactly
;;; fifty years ahead is the one fifty years back, as in SBCL (#260). Each
;;; field is checked as SBCL declares it, and so is the answer, which is a
;;; universal time only from 1900 on: 31 February is taken, as SBCL takes it.
(defun encode-universal-time (second minute hour date month year &optional time-zone)
  (check-type second (mod 60))
  (check-type minute (mod 60))
  (check-type hour (mod 24))
  (check-type date (integer 1 31))
  (check-type month (integer 1 12))
  (check-type year (or (mod 100) (integer 1899)))
  (check-type time-zone (or null (rational -24 24)))
  (let* ((year (if (< year 100)
                   (let* ((now (nth-value 5 (get-decoded-time)))
                          (century (* 100 (floor now 100)))
                          (guess (+ century year)))
                     (cond ((>= (- guess now) 50) (- guess 100))
                           ((> (- now guess) 50) (+ guess 100))
                           (t guess)))
                   year))
         (time (+ (* 86400 (%days-from-civil year month date))
                  (* 3600 hour) (* 60 minute) second
                  %unix-epoch
                  (* (or time-zone 0) 3600))))
    (if (typep time 'unsigned-byte)
        time
        (error 'type-error :datum time :expected-type 'unsigned-byte))))

;;; CLHS: evaluate FORM and say how long it took on `*trace-output*`, in
;;; SBCL's words. Only the real time: the machine cannot tell computing from
;;; waiting, and what it allocated is not something Lisp is told (rule 4).
(defmacro time (form)
  (let ((start (gensym "START")))
    `(let ((,start (get-internal-real-time)))
       (multiple-value-prog1 ,form
         (%report-time (- (get-internal-real-time) ,start))))))

(defun %report-time (milliseconds)
  (format *trace-output* "~&Evaluation took:~%  ~,3F seconds of real time~%"
          (/ milliseconds 1000)))
