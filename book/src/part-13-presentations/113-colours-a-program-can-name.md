# Colours a program can name

> *Where this fits.* Chapter 96 gave records inks, names such as `:coral`
> and `:dim`, and left their colours to the page's style sheet. Chapter 112
> moved a tile's frame into Lisp. This chapter moves the colours there too,
> so that a program can define an ink of its own, and shade one, as the
> tutorials do.

*Status: done, issue #150, step F of phase 5.*

## Where the colours were

When the world writes `(with-ink (stream +coral+) ...)`, the record it makes
carries the property `:ink :coral`, and the page draws it with a class
named `q-ink-coral`. Until now, what that class looked like was written in
the page's own CSS, seventeen inks in all, each with a colour for a light
page and one for a dark page. That kept the world free of CSS, which was
the point of decision 1 in `docs/display.md`, but it also put the colours
where no program could reach them. The Quokka Hop tutorial defines inks
for its sky and its quokka's fur, and the Tower of Hanoi tutorial shades
its disks by size with `(shade +teal+ (/ disk n))`. Neither had anything to
stand on, and rule 1 says that what a user may want to change belongs in
Lisp.

The review after phase 4 (chapters 101 to 103) offered three ways out
(#150). The world could send
the page CSS for its inks, which gives up decision 1. The page's CSS could
be declared the theme language, which takes `define-ink` out of the
tutorials. Or the theme could be a Lisp object that the world sends as
data. We chose the third.

## The theme as data

A theme is a structure with two lists. Its inks are `(name light dark)`,
with colours written as `"#rrggbb"`; its roles say how a few named
properties look, such as the listener's notes:

```lisp
(list :note :ink :dim :size :small :face :italic)
```

The world sends the whole theme before every `:reset`, and the page turns it
into a variable for each ink, `--q-coral`, set on the page's root element to
the ink's light or dark colour, and into the classes that records name. A role becomes a class too, and a record whose property names
a role is drawn in it, so the listener's struck-through results, notes and
output bar now look the way the theme says rather than the way the page
decided. The page keeps a handful of colours for its own bar, used only
until the world has spoken.

## A colour is only a colour

The page first wrote the theme as the text of a style sheet: a line
`--q-coral: #c8553d;` for each ink, light, and the same lines again inside a
`prefers-color-scheme: dark` rule. `define-ink` checked its colours, but
`use-theme` took a theme as it was, and the review after phase 5 (#237)
gave it one whose ink was
`"red; } body { background: url(https://example.invalid/leak) } :root { --z: 0"`.
The page wrote that into the sheet as it stood, and the sheet gained a rule
of the world's own that fetched a remote address. A page opened from a link
with a form after the `#` runs the form as it loads, so a crafted link could
do it. It was CSS and not a script, and such a page keeps no worlds, but
the page's own rule says that nothing from the world becomes CSS, and here
something did.

Now each side checks, so that neither trusts the other. `use-theme` checks
every colour as `define-ink` does and signals a `type-error` before the
theme is used, so the person learns of the mistake where they made it. The
page takes a colour only if it is `#rrggbb`. It sets the variables with
`style.setProperty`, which takes a value and cannot be made to take a rule,
and follows the person's system between light and dark by listening to the
media query rather than by writing a rule for it. Every name from the world
that becomes part of a class, an ink's, a family's, a role's, goes through
one function, `className`, which lowers it and leaves only letters, digits,
`-` and `_`. Before it, an ink named `:|coral start q-editor|` added any
class it liked to a record, and an ink with a capital letter got a rule
that its records never matched, since the rule's name was lowered and the
record's was not.

## Defining and shading

`define-ink` is a constant whose value is the ink's name, and a call that
adds the colours to the theme:

```lisp
(define-ink +sky+ :light "#cfe8f7" :dark "#1d2b3a")
```

A new ink after the page has the theme is sent as a message of its own,
`(:theme-inks ((:sky "#cfe8f7" "#1d2b3a")))`, which the page adds to what it
has.

`shade` makes an ink from another at a fraction of its strength. A fraction
of 1 is the ink itself and 0 is the page's own colour, and in between each
of red, green and blue is mixed in proportion, once for a light page and
once for a dark one. The result is an ink with a name of its own, `:teal-25`
for a quarter of teal, made the first time it is asked for and kept in the
theme, so that drawing the same disk again sends nothing new. Shades are
rounded to the nearest hundredth, which keeps the theme from growing
without end when a program shades by a computed ratio.

## What did it cost?

No Rust. One library file, `ui-themes.lisp`, and in the page a function
that turns the theme into variables and classes in place of the seventeen
fixed inks. The checks of #237 were a dozen lines on each side. One fault went with it: telling an editor to take the focus put its
caret at the end whatever the world had said, and now it goes where the
world puts it.
