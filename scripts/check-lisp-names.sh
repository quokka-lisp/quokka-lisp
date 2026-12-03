#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# A name defined in more than one Lisp file (#255).
#
# The prelude, the compiler and every library file are read into one
# package, QUOKKA, so two files that define the same name define the same
# symbol, and whichever loads later silently replaces the other for every
# caller. `%position`, `%stream-column`, `%common-lisp-package` and
# `%proper-list-p` each collided that way, and nothing noticed: the warm
# rebuild checks only that every name was defined again. This lists every
# name defined in two or more files, in its namespace (a function or macro,
# a variable, a setf expander, a type), and fails for one that is not in
# scripts/lisp-names-allowed.txt, where each deliberate redefinition is
# listed with its reason.
#
# It reads definitions by their text: a line that opens with a defining
# operator and a name, at any indentation. What it does not see: a
# definition later on a line (`(progn (defun ...))`), one a macro writes
# (`define-command`, a structure's accessors), one whose name is computed,
# and a name defined twice in one file. A name in a backquoted template
# (`,name`) is skipped. The allow-list is by name: a third definition of a
# listed name passes. An entry that is no longer defined twice fails, so
# the list cannot outlive its reasons.

allowed=scripts/lisp-names-allowed.txt
files=(lisp/prelude.lisp lisp/compiler/*.lisp lisp/library/*.lisp)

definitions() {
  for file in "${files[@]}"; do
    awk -v file="$file" '
      match($0, /^[ \t]*\((defun|defmacro|defgeneric|define-modify-macro|define-compiler-macro|define-method-combination|defvar|defparameter|defconstant|define-symbol-macro|defsetf|define-setf-expander|deftype|defstruct|define-condition|defclass)[ \t]+/) {
        kind = substr($0, 1, RSTART + RLENGTH - 1)
        sub(/^[ \t]*\(/, "", kind)
        sub(/[ \t]+$/, "", kind)
        rest = substr($0, RSTART + RLENGTH)
        if (rest ~ /^\(setf[ \t]+[^() \t]+\)/) {
          name = rest
          sub(/\).*$/, ")", name)
          gsub(/[ \t]+/, " ", name)
          gsub(/ /, "_", name)
        } else {
          name = rest
          sub(/^\(/, "", name)
          sub(/[() \t].*$/, "", name)
        }
        if (name == "" || name ~ /^[,`"#]/) next
        if (kind ~ /^(defvar|defparameter|defconstant|define-symbol-macro)$/) space = "variable"
        else if (kind ~ /^(defsetf|define-setf-expander)$/) space = "setf"
        else if (kind == "define-compiler-macro") space = "compiler-macro"
        else if (kind == "define-method-combination") space = "method-combination"
        else if (kind ~ /^(deftype|defstruct|define-condition|defclass)$/) space = "type"
        else space = "function"
        print space, tolower(name), file
      }' "$file"
  done
}

# Into a variable first: a failure in the pipeline then stops the script
# (`set -e`), where a loop reading it through `< <(...)` would see no input
# and pass.
duplicates=$(definitions | sort -u | awk '
  { key = $1 " " $2
    if (!(key in files)) order[++n] = key
    files[key] = files[key] " " $3; count[key]++ }
  END { for (i = 1; i <= n; i++) if (count[order[i]] > 1) print order[i] files[order[i]] }')

if [ -z "$duplicates" ]; then
  echo "found no name defined twice, which cannot be right: the allow-list has some" >&2
  exit 1
fi

status=0
count=0
while read -r space name where; do
  count=$((count + 1))
  if ! grep -qE "^${space}[[:space:]]+$(printf '%s' "$name" | sed 's/[][\.*^$+?(){}|/]/\\&/g')([[:space:]]|$)" "$allowed"; then
    echo "defined in more than one file: $space $name, in $where" >&2
    status=1
  fi
done <<< "$duplicates"

while read -r space name _; do
  case "$space" in ''|'#'*) continue ;; esac
  if ! printf '%s\n' "$duplicates" | grep -qF -- "$space $name "; then
    echo "listed in $allowed but no longer defined twice: $space $name" >&2
    status=1
  fi
done < "$allowed"

if [ "$status" -eq 0 ]; then
  echo "lisp names: $count defined in more than one file, all on purpose"
else
  echo "Rename the new one, or, if replacing the other is the point, list it in $allowed with the reason." >&2
fi
exit $status
