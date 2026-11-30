# Quokka against ansi-test

Written by `ANSI_TEST_UPDATE=1 scripts/ansi-test.sh` (#60); do not edit.
*escaped* is an error no Lisp handler could catch, a fault in the machine;
*needs tier 1* a test that uses something Quokka lacks and tier 1 should
have (an operator, or reader syntax); *needs later* one that uses only
features deferred to a later tier or issue (`tests/ansi/deferred.lisp`).
A test can need several things.

| group | pass | fail | escaped | timeout | needs tier 1 | needs later | total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| cons | 1828 | 0 | 0 | 9 | 0 | 45 | 1882 |
| sequences | 3139 | 0 | 0 | 96 | 0 | 52 | 3287 |
| strings | 458 | 0 | 0 | 2 | 0 | 49 | 509 |
| arrays | 1323 | 0 | 0 | 13 | 0 | 20 | 1356 |
| characters | 220 | 0 | 0 | 17 | 0 | 22 | 259 |
| symbols | 1122 | 0 | 0 | 1 | 0 | 22 | 1145 |
| packages | 490 | 0 | 0 | 6 | 0 | 4 | 500 |
| numbers | 961 | 0 | 0 | 156 | 0 | 327 | 1444 |
| reader | 637 | 0 | 0 | 16 | 0 | 12 | 665 |
| printer | 1838 | 1 | 0 | 149 | 0 | 459 | 2447 |
| data-and-control-flow | 1381 | 0 | 0 | 5 | 0 | 42 | 1428 |
| eval-and-compile | 292 | 0 | 0 | 1 | 0 | 25 | 318 |
| iteration | 829 | 0 | 0 | 0 | 0 | 14 | 843 |
| hash-tables | 151 | 0 | 0 | 0 | 0 | 16 | 167 |
| structures | 102 | 0 | 0 | 0 | 0 | 14 | 116 |
| types-and-classes | 522 | 0 | 0 | 8 | 0 | 49 | 579 |
| objects | 809 | 0 | 0 | 1 | 0 | 53 | 863 |
| conditions | 670 | 0 | 0 | 1 | 0 | 2 | 673 |
| **all** | **16772** | **1** | **0** | **481** | **0** | **1227** | **18481** |

## Tier-1 gaps, by how many tests each blocks

| needs | tests |
| --- | ---: |

## Deferred features, by how many tests each blocks

| needs | tests |
| --- | ---: |
| `reader[#C]` | 520 |
| `LOGICAL-PATHNAME[tier-2:pathnames-and-files]` | 385 |
| `MAKE-PATHNAME[tier-2:pathnames-and-files]` | 384 |
| `COMPLEX[deferred:complex-numbers]` | 162 |
| `format-directive[tier-2:format]` | 139 |
| `PPRINT-LOGICAL-BLOCK[tier-2:pretty-printer]` | 133 |
| `PPRINT-NEWLINE[tier-2:pretty-printer]` | 65 |
| `note[NIL-VECTORS-ARE-STRINGS]` | 63 |
| `REALPART[deferred:complex-numbers]` | 35 |
| `PPRINT-TABULAR[tier-2:pretty-printer]` | 31 |
| `PPRINT-INDENT[tier-2:pretty-printer]` | 30 |
| `IMAGPART[deferred:complex-numbers]` | 27 |
| `COPY-PPRINT-DISPATCH[tier-2:pretty-printer]` | 26 |
| `PATHNAME[tier-2:pathnames-and-files]` | 26 |
| `PPRINT-FILL[tier-2:pretty-printer]` | 23 |
| `COMPLEXP[deferred:complex-numbers]` | 21 |
| `PPRINT-LINEAR[tier-2:pretty-printer]` | 21 |
| `PPRINT-TAB[tier-2:pretty-printer]` | 21 |
| `WITH-OPEN-FILE[tier-2:streams]` | 20 |
| `MAKE-TWO-WAY-STREAM[tier-2:streams]` | 18 |
| `SET-PPRINT-DISPATCH[tier-2:pretty-printer]` | 18 |
| `COMPILE-FILE[deferred:compile-file]` | 17 |
| `reader[#P]` | 17 |
| `PPRINT-POP[tier-2:pretty-printer]` | 15 |
| `sbcl[same-as-sbcl]` | 14 |
| `PHASE[deferred:complex-numbers]` | 13 |
| `UPGRADED-COMPLEX-PART-TYPE[deferred:complex-numbers]` | 13 |
| `PPRINT-EXIT-IF-LIST-EXHAUSTED[tier-2:pretty-printer]` | 10 |
| `MAKE-BROADCAST-STREAM[tier-2:streams]` | 9 |
| `note[NO-FLOATING-POINT-UNDERFLOW-BY-DEFAULT]` | 8 |
| `CIS[deferred:complex-numbers]` | 6 |
| `PPRINT[tier-2:pretty-printer]` | 6 |
| `CONJUGATE[deferred:complex-numbers]` | 5 |
| `note[LOOP-ITERATION-VALUES-IN-FINALLY]` | 5 |
| `PPRINT-DISPATCH[tier-2:pretty-printer]` | 4 |
| `STEP[tier-2:environment]` | 4 |
| `TRACE[tier-2:environment]` | 4 |
| `UNTRACE[tier-2:environment]` | 4 |
| `WITH-COMPILATION-UNIT[deferred:compile-file]` | 4 |
| `note[NEGATIVE-ZERO-IS-SIMILAR-TO-POSITIVE-ZERO]` | 3 |
| `COMPILE-FILE-PATHNAME[deferred:compile-file]` | 2 |
| `DELETE-FILE[tier-2:pathnames-and-files]` | 2 |
| `MAKE-CONCATENATED-STREAM[tier-2:streams]` | 2 |
| `MAKE-ECHO-STREAM[tier-2:streams]` | 2 |
| `MAKE-SYNONYM-STREAM[tier-2:streams]` | 2 |
| `NAMESTRING[tier-2:pathnames-and-files]` | 2 |
| `OPEN[tier-2:streams]` | 2 |
| `APROPOS-LIST[tier-2:environment]` | 1 |
| `APROPOS[tier-2:environment]` | 1 |
| `BROADCAST-STREAM-STREAMS[tier-2:streams]` | 1 |
| `CONCATENATED-STREAM-STREAMS[tier-2:streams]` | 1 |
| `DIRECTORY-NAMESTRING[tier-2:pathnames-and-files]` | 1 |
| `DIRECTORY[tier-2:pathnames-and-files]` | 1 |
| `DRIBBLE[tier-2:environment]` | 1 |
| `ECHO-STREAM-INPUT-STREAM[tier-2:streams]` | 1 |
| `ECHO-STREAM-OUTPUT-STREAM[tier-2:streams]` | 1 |
| `ENOUGH-NAMESTRING[tier-2:pathnames-and-files]` | 1 |
| `ENSURE-DIRECTORIES-EXIST[tier-2:pathnames-and-files]` | 1 |
| `FILE-AUTHOR[tier-2:pathnames-and-files]` | 1 |
| `FILE-LENGTH[tier-2:streams]` | 1 |
| `FILE-NAMESTRING[tier-2:pathnames-and-files]` | 1 |
| `FILE-POSITION[tier-2:streams]` | 1 |
| `FILE-STRING-LENGTH[tier-2:streams]` | 1 |
| `FILE-WRITE-DATE[tier-2:pathnames-and-files]` | 1 |
| `FUNCTION-KEYWORDS[tier-2:clos]` | 1 |
| `HOST-NAMESTRING[tier-2:pathnames-and-files]` | 1 |
| `INSPECT[tier-2:environment]` | 1 |
| `LISP-IMPLEMENTATION-TYPE[tier-2:environment]` | 1 |
| `LISP-IMPLEMENTATION-VERSION[tier-2:environment]` | 1 |
| `LOAD-LOGICAL-PATHNAME-TRANSLATIONS[tier-2:pathnames-and-files]` | 1 |
| `LOGICAL-PATHNAME-TRANSLATIONS[tier-2:pathnames-and-files]` | 1 |
| `LONG-SITE-NAME[tier-2:environment]` | 1 |
| `MACHINE-INSTANCE[tier-2:environment]` | 1 |
| `MACHINE-TYPE[tier-2:environment]` | 1 |
| `MACHINE-VERSION[tier-2:environment]` | 1 |
| `MERGE-PATHNAMES[tier-2:pathnames-and-files]` | 1 |
| `PARSE-NAMESTRING[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-DEVICE[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-DIRECTORY[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-HOST[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-MATCH-P[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-NAME[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-TYPE[tier-2:pathnames-and-files]` | 1 |
| `PATHNAME-VERSION[tier-2:pathnames-and-files]` | 1 |
| `PATHNAMEP[tier-2:pathnames-and-files]` | 1 |
| `PROBE-FILE[tier-2:pathnames-and-files]` | 1 |
| `RENAME-FILE[tier-2:pathnames-and-files]` | 1 |
| `ROOM[tier-2:environment]` | 1 |
| `SHORT-SITE-NAME[tier-2:environment]` | 1 |
| `SOFTWARE-TYPE[tier-2:environment]` | 1 |
| `SOFTWARE-VERSION[tier-2:environment]` | 1 |
| `STREAM-EXTERNAL-FORMAT[tier-2:streams]` | 1 |
| `SYNONYM-STREAM-SYMBOL[tier-2:streams]` | 1 |
| `TRANSLATE-LOGICAL-PATHNAME[tier-2:pathnames-and-files]` | 1 |
| `TRANSLATE-PATHNAME[tier-2:pathnames-and-files]` | 1 |
| `TRUENAME[tier-2:pathnames-and-files]` | 1 |
| `TWO-WAY-STREAM-INPUT-STREAM[tier-2:streams]` | 1 |
| `TWO-WAY-STREAM-OUTPUT-STREAM[tier-2:streams]` | 1 |
| `USER-HOMEDIR-PATHNAME[tier-2:pathnames-and-files]` | 1 |
| `WILD-PATHNAME-P[tier-2:pathnames-and-files]` | 1 |
