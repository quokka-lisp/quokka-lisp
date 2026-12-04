# Files

> *Where this fits.* Quokka has had streams since chapter 95, Gray
> streams that a program can define, and stores since chapter 116, objects
> kept in the world and journalled. What it did not have was files: a
> reader following *Practical Common Lisp* got through two chapters and
> stopped at the third, where the book saves its first database with
> `with-open-file`. This chapter adds the smallest file host the design
> allows, files kept in the world itself, and the two commands that move a
> file between a world in the browser and the person's own disk.

*Status: done, step H of phase 6 (#306), for the image host and files of
characters. Pathnames, binary files and the other hosts are later (#257).*

## What a beginner types

The third chapter of *Practical Common Lisp* builds a small database of
CDs and saves it like this:

```lisp
(defun save-db (filename)
  (with-open-file (out filename :direction :output :if-exists :supersede)
    (with-standard-io-syntax
      (print *db* out))))
```

and reads it back with `(with-open-file (in filename) ... (read in))`.
Before this step, Quokka answered the first of these with *The function
COMMON-LISP:WITH-OPEN-FILE is undefined*. The review after phase 5 (#211)
found it, and noticed that files were in no phase of the plan at all: the
design had four file hosts, and every one of them waited for the
environment phase.

## Where the file goes

The design reaches files through Common Lisp's pathnames, whose host part
says which kind of storage holds the file: `image:` for files kept in the
world's heap, `browser:` for the browser's own storage, `local:` for the
disk of the machine the native program runs on, and later a remote host.
Each host is a class, and the file functions call generic functions on it.
That is how Genera and Interlisp worked, and it is a lot to build.

What the beginner needs is one of those hosts, and the one that needs no
help from outside the world is the image host. A file there is an object
in the heap like any other: a name, a string of text and the time it was
last written, in a table from names to files. Interlisp had the same idea
in its `{CORE}` device, files in memory that disappeared when the machine
was switched off. Quokka's survive that, because the heap does: a snapshot
of the world (chapter 117) keeps the table with everything else, and when
a reload replays the listener forms typed since the snapshot, the form that
wrote a file writes it again. So the image host needed no storage code of
its own, and that is most of why it came first.

There are no pathnames yet, so a file is named by a string. That raised
the one question the issue had to settle. In the browser a string can only
mean a file in the world. In `quokka world.qi`, at a terminal, it could
mean the same, or it could mean a file in the directory the world was
started in, as it would in SBCL. We chose the world in both places, so
that a form does the same thing wherever it is typed, and so that the
tutorials, which are tested in the browser, are true at the terminal too.
SBCL's behaviour, writing to the disk, will come with the `local:` host.
The cost is a surprise for anyone who expects the file in their directory,
which the manual warns about.

`load` reads its file from the host, the disk or the files bundled with
the page, and that is how the system's own sources are read. A program
that writes a file and then loads it must find what it wrote, so `load`
now looks on the image host first and goes to the host only for a name the
world does not have.

## Streams on the image host

A file is read and written through a stream, and Quokka's streams are Gray
streams (chapter 95): classes whose methods `read-char`, `write-char` and
the rest call. The image host's are three such classes, for input, output
and both, with one more superclass, `file-stream`, so that `(typep s
'file-stream)` is true of them as CLHS says it must be. A stream holds a
string and a position in it. Reading takes the character at the position;
writing puts one there, or adds one at the end.

`file-stream` is one of Common Lisp's built-in classes, and Quokka refused
to let a class defined with `defclass` have a built-in class among its
superclasses, except `stream`. We asked SBCL, which allows `file-stream`
and `string-stream` too, and widened Quokka's rule by `file-stream`, the
one this step needs.

## Closing without keeping

`with-open-file` closes its stream however its body is left. If the body
returns normally, the stream is closed normally; if it is left by an error
or a `throw`, the stream is closed with `:abort t`:

```lisp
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
```

CLHS says what an abort means for a file: one the stream created is
deleted, and "any previously existing file is not superseded". So a save
that fails half way must leave the old save in place. We tried that on
SBCL before writing any code, and found that SBCL does not do it: a body
that fails inside `:if-exists :supersede` leaves no file at all. The
standard is plain here, so we followed it, and that case is tested apart
from the files that SBCL checks.

Following it turned out to be the simple design. An output stream writes
into a copy of the text, and the copy becomes the file's text only when
the stream is closed normally:

```lisp
(defmethod close ((stream image-file-stream) &key abort)
  (when (slot-value stream '%open-p)
    (let ((name (slot-value stream 'name)))
      (cond ((not (output-stream-p stream)))
            (abort
             (when (slot-value stream 'created) (remhash name %image-files)))
            (t (%put-image-file name (copy-seq (slot-value stream 'buffer)))))))
  (call-next-method))
```

An input stream reads the file's own string, which nothing changes: a file
written again gets a new string, so a stream that was reading it goes on
reading what it opened.

## In the browser

A page in the browser cannot read a file on the person's computer unless
the person chooses it, and cannot write one except as a download. One
interface, the File System Access API, lets a page keep a directory open,
but only Chromium has it, and the design does not build on a capability
one browser has (#257). So a browser world reaches the disk through two
commands in the listener's bar and at the command line.

*Upload File* sends the page a message, `(:upload)`. The page asks the
person to choose a file, reads it, and sends its name and text back to the
world as an event, `(:upload :name "todo.txt" :text "...")`. Events became
objects in chapter 122, so this one is an instance of a new class,
`upload`, and the platform puts the file on the image host before any
viewer is asked. *Download File* asks for a file's name and sends the page
`(:download name text)`, which the page saves the way it saves a world.

Events are not journalled (chapter 117, #219), so an uploaded file is not
made again by replaying anything. It is kept by the next snapshot, which
the page takes as soon as the world has been idle for a moment.

## What did it cost?

No Rust. `lisp/library/files.lisp` holds the table, the three stream
classes, `open` with CLHS's options and defaults, `with-open-file`,
`probe-file`, `truename`, `delete-file`, `rename-file`, `file-write-date`,
`file-length` and `file-position`. The errors are the two SBCL names,
`file-does-not-exist` and `file-exists`, and `simple-file-error` for the
rest, all `file-error`s. Outside that file, `load` learned to look on the
image host, the type algebra learned that a `file-stream` can have
instances, `clos.lisp` allows `file-stream` as a superclass, and the page
learned two messages.

Where CLHS answers a pathname, from `probe-file`, `truename` and
`rename-file`, Quokka answers the name, a string. Those are the places a
pathnames step will change.

The tests are a differential file, `tests/lisp/files.lisp`, that writes,
appends, overwrites, reads by line and by character, moves the position,
saves and loads a list as *Practical Common Lisp* does, renames and deletes,
and agrees with SBCL, which runs it in its own directory and deletes every
file it made. A test of Quokka alone covers the abort that SBCL gets
wrong, `load` of a written file and the error messages, and a test in the
browser's world writes a file, reloads the world, reads it back, uploads
one and downloads one.
