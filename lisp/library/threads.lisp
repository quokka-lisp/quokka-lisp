;;;; threads.lisp — processes, as a program uses them (phase 3, step E,
;;;; #34; the design is `docs/processes.md`)
;;;;
;;;; The machine runs several processes, taking turns (`crate::process`):
;;;; each has its own stack and registers and its own special bindings, and
;;;; the machine switches between them at the end of a slice, when one
;;;; yields, when one waits on the host, and when one ends. This file is what
;;;; a program sees of that: threads with names and results, locks, and
;;;; waiting for something to happen.
;;;;
;;;; Genera called them processes, and so does the design; the names here
;;;; are SBCL's, from `sb-thread`, so that code written for SBCL — or for
;;;; bordeaux-threads, whose SBCL backend is these functions — reads the
;;;; same. They are in the package `QUOKKA-THREAD` (`packages.lisp`).
;;;;
;;;; A thread that waits **parks** (#147): it names what it waits for, tests
;;;; whether that has happened, and if not leaves the scheduler's ring of
;;;; runnable processes until whoever makes it happen wakes every process
;;;; waiting for it (`%wait-until`). A parked thread costs nothing. Until
;;;; #147 waiting was a loop that yielded, which cost 150 to 650 steps a
;;;; turn, charged to whatever form was running: a hundred threads waiting
;;;; on a mutex made a loop thirty times slower, and a world with a waiting
;;;; thread in it was never idle. When every process is parked, none will
;;;; ever be woken, and the main process is told: a `thread-deadlock`.
;;;; A primitive is one step and no switch falls inside one, so
;;;; `%compare-and-swap-svref` is atomic, and the locks are built on it.

;;; A thread: its name, the machine's process, and how it ended — its
;;; values, or the condition that ended it, or `:terminated`.
(defstruct (thread (:constructor %make-thread-object (name))
                   (:predicate threadp)
                   (:copier nil))
  name
  process
  (values nil)
  (ended-by nil))

(defmethod print-object ((thread thread) stream)
  (print-unreadable-object (thread stream :type t)
    (format stream "~S ~A" (thread-name thread) (%thread-state-name thread))))

(defun %thread-state-name (thread)
  (let ((process (thread-process thread)))
    (if process
        (symbol-name (%process-state process))
        "STARTING")))


;;; SBCL's conditions for what goes wrong with a thread.
(define-condition thread-error (error)
  ((thread :initarg :thread :reader thread-error-thread)))

(define-condition join-thread-error (thread-error)
  ((problem :initarg :problem :initform :abort :reader join-thread-problem))
  (:report (lambda (condition stream)
             (let ((thread (thread-error-thread condition)))
               (case (join-thread-problem condition)
                 (:timeout (format stream "Joining thread timed out: thread ~A did not exit in time." thread))
                 (:self-join (format stream "In thread ~A, attempt to join the current thread." thread))
                 (t (format stream "Joining thread failed: thread ~A did not return normally." thread)))))))

;;; Every process is parked, waiting for another, so none will ever be woken
;;; (#147). Signalled in the main thread, whose wait the machine ends to say
;;; so. SBCL signals a condition of this name when threads wait for each
;;; other's mutexes in a cycle.
(define-condition thread-deadlock (thread-error) ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "Deadlock: every thread is waiting for another, and none can go on."))))

;;; A new thread that calls FUNCTION with ARGUMENTS (one argument may be
;;; given bare), as SBCL's `make-thread`. It starts when the scheduler next
;;; comes round to it.
(defun make-thread (function &key name arguments)
  (unless (functionp function)
    (error 'type-error :datum function :expected-type 'function))
  (setq %threads-made t)
  (let* ((thread (%make-thread-object (or name "Anonymous thread")))
         (arguments (if (listp arguments) arguments (list arguments)))
         ;; The call is in tail position, so this closure's frame is the
         ;; base thread's own, `%thread-run`, which a backtrace leaves out.
         (process (%make-process (lambda () (%thread-run thread function arguments)))))
    (setf (thread-process thread) process)
    (%set-process-data process thread)
    thread))

;;; What else is done when an error ended a thread, given the thread and the
;;; condition: nil, or in an exported application a function that stops it
;;; (`application.lisp`, #329).
(defvar %thread-error-function nil)

;;; A thread's base: its own compiler state, an `abort` restart that ends
;;; it, and a note on the console if an error nobody handled ended it.
;;;
;;; The compiler keeps its work in progress in the globals bound here (#34,
;;; decision 5). Bound dynamically at the base of every thread, the
;;; compiler's `setq` of one writes that thread's own binding, which the
;;; machine swaps out whenever another process runs, so threads compiling
;;; at the same time do not meet. The compiler itself is unchanged, and so
;;; is what it produces. A local `special` declaration and not `progv`,
;;; which binds a symbol a call, and would put a frame each into every
;;; thread's backtrace.
;;;
;;; The outermost handler is reached only by a condition nobody else
;;; handled, so recording the condition there and declining is how the
;;; thread learns why it is about to be aborted.
(defun %thread-run (thread function arguments)
  (%set-process-data (%current-process) thread)
  (let ((%code nil) (%constants nil) (%constant-count nil) (%constant-table nil)
        (%pending-name nil) (%toplevel-form nil) (%references nil)
        ;; Its own console buffer (#34): a line it reads is its own.
        (%console-input (make-string-input-stream "")))
    (declare (special %code %constants %constant-count %constant-table
                      %pending-name %toplevel-form %references))
    (unwind-protect
         (let ((*standard-input* %console-input)
               (unhandled nil))
           (restart-case
               (handler-bind ((serious-condition
                                 (lambda (condition) (setq unhandled condition))))
                 (setf (thread-values thread) (multiple-value-list (apply function arguments))))
             (abort ()
               :report "Terminate this thread."
               (setf (thread-ended-by thread) (or unhandled :aborted))
               ;; Made whole first and written in one call (#265): written
               ;; by `format` a piece at a time, the line could be cut in
               ;; two by another process's output if this one was switched
               ;; out in the middle.
               (when unhandled
                 (fresh-line *error-output*)
                 (write-string (format nil "; thread ~S ended: ~A~%"
                                       (thread-name thread) (%condition-text unhandled))
                               *error-output*)
                 (when %thread-error-function
                   (funcall %thread-error-function thread unhandled)))
               nil)))
      ;; A thread that ends holding the console — a debugger in it
      ;; terminated — lets it go, and whoever waits for it may take it.
      (%release-console-of (%current-process)))))

(defun %release-console-of (process)
  (when (eq (svref %console-owner 0) process)
    (setf (svref %console-owner 0) nil)
    (%process-wake %console-owner)))

;;; The thread running now. The main process, which the host's calls run
;;; in, gets a thread object the first time anyone asks.
(defun current-thread ()
  (%process-thread (%current-process)))

(defun %process-thread (process)
  (or (%process-data process)
      (let ((thread (%make-thread-object (if (%process-main-p process) "main thread" "thread"))))
        (setf (thread-process thread) process)
        (%set-process-data process thread)
        thread)))

(defun main-thread ()
  (%process-thread (find-if #'%process-main-p (%all-processes))))

;;; Every thread that has not ended.
(defun list-all-threads ()
  (mapcar #'%process-thread (%all-processes)))

(defun thread-alive-p (thread)
  (member (%process-state (thread-process thread)) '(:running :runnable :waiting)))

;;; Where a thread may not be ended (#34). `terminate-thread` only asks; the
;;; machine ends the thread at its next step outside such a region, and
;;; outside a cleanup an unwind is running (`Vm::deliver_termination`).
;;; The library marks the places where an end would leave the world
;;; inconsistent: taking and letting go of a lock, a channel's bookkeeping,
;;; and every `unwind-protect` cleanup around them, which an end falling in
;;; the middle of would cut short. SBCL calls these `without-interrupts`
;;; and `with-interrupts`. Waiting is always interruptible (`%wait-until`),
;;; so a thread blocked in a deferred region can still be ended. The
;;; variable itself, `%interrupts-deferred`, is defined in `clos.lisp`,
;;; whose dispatch lock binds it before this file loads.

(defmacro %without-interrupts (&body body)
  `(let ((%interrupts-deferred t)) ,@body))

(defmacro %with-interrupts (&body body)
  `(let ((%interrupts-deferred nil)) ,@body))

(defun thread-yield () (%process-yield))

;;; Wait until TEST, a function, says yes, and answer t; or, with TIMEOUT in
;;; seconds, answer nil once that long has passed and TEST still says no
;;; (#147). The thread parks between tests, and runs again when another
;;; process wakes ON (`%process-wake`): whoever changes what TEST looks at
;;; must wake whatever its waiters wait on. The waiting begins before the
;;; first test, so a change that falls between a test and the park is not
;;; missed: its wake-up makes the park return at once.
;;;
;;; While the main process waits like this, a background thread may read
;;; the console (`%await-console`): the main process is not reading it, and
;;; a thread it waits for may need to, as a thread stopped in the debugger
;;; does. A thread may be ended while it waits, whatever region it waits in:
;;; the park is where the machine can end it, and the cleanups around the
;;; wait then run whole.
(defun %wait-until (test &key on timeout)
  (let ((deadline (and timeout (%deadline timeout))))
    (if (and %threads-made (%process-main-p (%current-process)))
        (let ((outer %main-waiting))
          (unwind-protect
               (progn (setq %main-waiting t)
                      (%process-wake %console-owner)
                      (%park-until test on deadline))
            (setq %main-waiting outer)))
        (%park-until test on deadline))))

(defun %park-until (test on deadline)
  (%process-wait on)
  (unwind-protect
       (do () ((funcall test) t)
         (let ((woken (%with-interrupts
                        (if deadline (%process-park deadline) (%process-park)))))
           (cond ((eq woken :deadlock)
                  (error 'thread-deadlock :thread (current-thread)))
                 ;; The host's timer: the time is up. One last look.
                 ((stringp woken) (return (funcall test))))))
    (%process-stop-waiting)))

;;; ------------------------------------------------------------------------
;;; The host's answers to a listener form (#219)
;;;
;;; Every form the listener finishes is journalled and evaluated again when
;;; the world is opened from an earlier snapshot. That gives the same
;;; result only if the form is told what it was told the first time: the
;;; time, the lines it read, the text of a file it loaded. A host request
;;; is the only way out of a world (rule 4), so those answers are all the
;;; difference there can be, and the listener keeps them with the form.
;;;
;;; `%host-answers` says what the current thread does with them: nil, the
;;; host answers; `(:record . answers)`, the host answers and the answer is
;;; kept, newest first; `(:replay . answers)`, the kept answers are given
;;; back, oldest first, and the host is not asked. It is bound in a listener
;;; form's thread, so a thread the form starts, which begins with the global
;;; value, is not covered, as `docs/design.md` says.
(defvar %host-answers nil)

;;; Replay asked for an answer the journal does not hold next: the form did
;;; something it did not do the first time. Not an `error`, so that the
;;; debugger a replayed form is in does not take it: whoever replays
;;; handles it, and gives the form up.
(define-condition %replay-diverged (condition)
  ((kind :initarg :kind :reader %diverged-kind)))

;;; The answer of KIND that ASK, a function, gets from the host, or that the
;;; journal holds for it.
(defun %host-answer (kind ask)
  (let ((answers %host-answers))
    (cond ((null answers) (funcall ask))
          ((eq (car answers) :record)
           (let ((answer (funcall ask)))
             (setf (cdr answers) (cons (list kind answer) (cdr answers)))
             answer))
          (t
           (let ((next (car (cdr answers))))
             (unless (and next (eq (car next) kind))
               (signal '%replay-diverged :kind kind)
               (error "replay asked the host for ~S, which the journal does not hold next" kind))
             (setf (cdr answers) (cdr (cdr answers)))
             (second next))))))

(defun %replaying-answers-p ()
  (and %host-answers (eq (car %host-answers) :replay)))

;;; The time, as the host tells it, in milliseconds since 1970: the machine
;;; has no clock of its own, and never will (`docs/processes.md`).
;;; The host's answer is milliseconds since 1970 as decimal digits, nothing
;;; else, so a loop over the digits reads it; `parse-integer`, which
;;; skips spaces, takes a sign and a radix and returns two values, was
;;; some five hundred of the six hundred steps a reading cost (#256).
(defun %now () (%host-answer :time (lambda () (%clock-value (%current-time) 0 0))))

(defun %clock-value (digits at value)
  (if (< at (length digits))
      (%clock-value digits (+ at 1) (+ (* value 10) (- (char-code (aref digits at)) 48)))
      value))

;;; The host time SECONDS from now, a real number of them.
(defun %deadline (seconds)
  (unless (and (realp seconds) (not (minusp seconds)))
    (error 'type-error :datum seconds :expected-type '(real 0)))
  (+ (%now) (values (ceiling (* seconds 1000)))))

;;; CLHS: wait SECONDS, and answer nil. The process sleeps on the host's
;;; timer, and the others run meanwhile; a world with nothing else to do is
;;; idle while it sleeps.
(defun sleep (seconds)
  (let ((deadline (%deadline seconds)))
    ;; A listener form replayed does not wait (#219): the time it read after
    ;; is the time the journal holds.
    (when (%replaying-answers-p)
      (return-from sleep nil))
    (%process-wait nil)
    (unwind-protect
         (do () ((stringp (%with-interrupts (%process-park deadline)))))
      (%process-stop-waiting))
    nil))

;;; The console is the main process's. A background thread that wants a
;;; line waits until the main process is itself waiting, and the console is
;;; free, or held by a thread that has ended; then takes it, atomically. In
;;; SBCL too a background thread waits for the terminal.
(defun %await-console ()
  (let ((me (%current-process)))
    (unless (or (%process-main-p me) (eq (svref %console-owner 0) me))
      (%wait-until (lambda () (and %main-waiting (%take-console me)))
                   :on %console-owner))))

;;; A debugger in a background thread is about to wait for the console:
;;; unless it can have it now, say so in one line on `*error-output*`
;;; (#265), `; thread "worker" is waiting for the console: boom`. Without
;;; it, the thread waited without a word until someone joined it, and a
;;; thread nobody joins failed in silence: `list-all-threads` shows it, but
;;; a person has to think to look. The line is made whole and written in
;;; one call after a `fresh-line`, so other output cannot cut it in two.
(defun %say-waiting-for-console (condition)
  (let ((me (%current-process)))
    (unless (or (%process-main-p me)
                (eq (svref %console-owner 0) me)
                (and %main-waiting (%take-console me)))
      (fresh-line *error-output*)
      (write-string (format nil "; thread ~S is waiting for the console: ~A~%"
                            (thread-name (current-thread)) (%condition-text condition))
                    *error-output*))))

(defun %take-console (me)
  (let ((owner (svref %console-owner 0)))
    (and (or (null owner)
             (not (member (%process-state owner) '(:running :runnable :waiting))))
         (eq owner (%compare-and-swap-svref %console-owner 0 owner me)))))

;;; Let the console go after a line, unless the reader holds it for longer.
(defun %release-console ()
  (unless %holding-console
    (%release-console-of (%current-process))))

;;; Wait for THREAD to end, and return its values. A thread that did not
;;; finish — an error ended it, or it was terminated — or did not end within
;;; TIMEOUT seconds gives DEFAULT if one was given, with `:abort` or
;;; `:timeout` as a second value saying which, and otherwise is a
;;; `join-thread-error` whose `join-thread-problem` says it, as in SBCL. The
;;; machine wakes whoever waits for a process when it ends.
(defun join-thread (thread &key (default nil default-p) timeout)
  (when (eq thread (current-thread))
    (error 'join-thread-error :thread thread :problem :self-join))
  (%wait-until (lambda () (not (thread-alive-p thread)))
               :on (thread-process thread) :timeout timeout)
  (let ((problem (if (thread-alive-p thread) :timeout :abort)))
    (cond ((and (eq (%process-state (thread-process thread)) :finished)
                (null (thread-ended-by thread)))
           (values-list (thread-values thread)))
          (default-p (values default problem))
          (t (error 'join-thread-error :thread thread :problem problem)))))

;;; End THREAD: it unwinds to its base, running its cleanups, as Genera's
;;; `process-kill` does. The main thread cannot be ended.
(defun terminate-thread (thread)
  (when (%process-main-p (thread-process thread))
    (error 'thread-error :thread thread))
  (%process-terminate (thread-process thread))
  thread)

;;; ------------------------------------------------------------------------
;;; Locks

;;; A mutex: its name, and a cell holding its owner, which only an atomic
;;; compare-and-swap changes from nil.
(defstruct (mutex (:constructor make-mutex (&key name))
                  (:copier nil))
  name
  (cell (vector nil)))

(defun mutex-owner (mutex) (svref (mutex-cell mutex) 0))

;;; Take MUTEX, waiting while another thread has it; with WAITP false, give
;;; up at once instead and return nil, and with TIMEOUT give up after that
;;; many seconds. Taking a mutex one already holds is an error, as in SBCL,
;;; since it would wait for ever.
(defun grab-mutex (mutex &key (waitp t) timeout)
  (let ((me (current-thread)))
    (when (eq (mutex-owner mutex) me)
      (error "~S is already held by this thread." mutex))
    (if waitp
        (%wait-until (lambda () (null (%compare-and-swap-svref (mutex-cell mutex) 0 nil me)))
                     :on mutex :timeout timeout)
        (null (%compare-and-swap-svref (mutex-cell mutex) 0 nil me)))))

;;; Let MUTEX go, and wake whoever waits for it: all of them, each of which
;;; tries to take it, and all but one park again.
(defun release-mutex (mutex &key (if-not-owner :punt))
  (if (eq (mutex-owner mutex) (current-thread))
      (progn (setf (svref (mutex-cell mutex) 0) nil)
             (%process-wake mutex)
             t)
      (if (eq if-not-owner :error)
          (error "~S is not held by this thread." mutex)
          nil)))

;;; Taking the mutex and letting it go are done where the thread cannot be
;;; ended, and the body where it can, as SBCL's `with-mutex` does: ended in
;;; the body, the cleanup lets the mutex go, whole; ended while it waits for
;;; the mutex, it holds nothing to let go.
;;;
;;; The cleanup lets go only of a mutex this form took. It used to ask
;;; whether the thread held the mutex at all, so a `with-mutex` inside
;;; another on the same mutex — an error, signalled by `grab-mutex` — let
;;; go of the outer one's hold on its way out, and the rest of the outer
;;; body ran unprotected (#183).
(defmacro with-mutex ((mutex &key (wait-p t)) &body body)
  (let ((m (gensym "MUTEX")) (got (gensym "GOT")))
    `(let ((,m ,mutex) (,got nil))
       (%without-interrupts
         (unwind-protect
              (when (setq ,got (grab-mutex ,m :waitp ,wait-p)) (%with-interrupts ,@body))
           (when ,got (release-mutex ,m)))))))

;;; `with-mutex`, except that a thread which holds the mutex already just
;;; runs the body: SBCL's `with-recursive-lock`, which bordeaux-threads'
;;; backend for SBCL uses.
(defmacro with-recursive-lock ((mutex &key (wait-p t)) &body body)
  (let ((m (gensym "MUTEX")))
    `(let ((,m ,mutex))
       (if (eq (mutex-owner ,m) (current-thread))
           (progn ,@body)
           (with-mutex (,m :wait-p ,wait-p) ,@body)))))

;;; A wait queue: threads waiting to be told that something has changed,
;;; each with a token the notifier sets. The mutex given to `condition-wait`
;;; is held by whoever changes the queue, as SBCL's protocol has it.
(defstruct (waitqueue (:constructor make-waitqueue (&key name))
                      (:copier nil))
  name
  (waiters nil))

;;; Release MUTEX, wait until notified, and take MUTEX again; answer t, or
;;; nil if TIMEOUT seconds passed first, as SBCL's does.
;;;
;;; Each waiter puts a token in the queue, a one-slot vector that holds nil
;;; while it waits. Exactly one of two things then happens to it, decided by
;;; one compare-and-swap, so they cannot both: a notifier sets it from nil
;;; to t, or the waiter, leaving without having been told (its timeout came,
;;; or the thread was ended), sets it from nil to :gone. Whichever loses the
;;; swap sees what the other did. A waiter that finds its token t was told,
;;; and says so even if its timeout came first; a notifier that finds a
;;; token gone passes over it to the next, and the notification is not
;;; spent.
;;;
;;; So a leaving waiter never edits the queue, which it could do only
;;; without the mutex (#252): it used to `remove` its token there, a slice
;;; could end inside the `remove`, and the stale queue it wrote back gave
;;; later notifications to waiters long gone, or took a token a notifier had
;;; just set and answered nil, so the notification went to nobody. Gone
;;; tokens are dropped from the queue by the next waiter to arrive, which
;;; holds the mutex, as everyone who changes the queue does.
;;;
;;; If it unwinds, it does so without the mutex, as SBCL's may.
(defun condition-wait (queue mutex &key timeout)
  (let ((token (vector nil)))
    (%without-interrupts
      (setf (waitqueue-waiters queue)
            (append (%waiting-tokens (waitqueue-waiters queue)) (list token)))
      (release-mutex mutex)
      (unwind-protect
           (%wait-until (lambda () (eq (svref token 0) t)) :on token :timeout timeout)
        (%compare-and-swap-svref token 0 nil :gone))
      (grab-mutex mutex))
    (eq (svref token 0) t)))

;;; TOKENS without those whose waiters have left.
(defun %waiting-tokens (tokens)
  (cond ((null tokens) nil)
        ((eq (svref (car tokens) 0) :gone) (%waiting-tokens (cdr tokens)))
        (t (cons (car tokens) (%waiting-tokens (cdr tokens))))))

;;; Wake N of the threads waiting on QUEUE, the longest-waiting first.
(defun condition-notify (queue &optional (n 1))
  ;; A notifier ended between taking a token and setting it would lose the
  ;; wake-up for good.
  (%without-interrupts
    (%notify-waiters queue n))
  nil)

;;; Tell the first N waiters in QUEUE that are still waiting, passing over
;;; the tokens of those that left.
(defun %notify-waiters (queue n)
  (when (and (> n 0) (waitqueue-waiters queue))
    (let ((token (pop (waitqueue-waiters queue))))
      (cond ((null (%compare-and-swap-svref token 0 nil t))
             (%process-wake token)
             (%notify-waiters queue (- n 1)))
            (t (%notify-waiters queue n))))))

(defun condition-broadcast (queue)
  (condition-notify queue (length (waitqueue-waiters queue))))
