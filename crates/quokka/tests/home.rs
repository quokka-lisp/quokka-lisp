//! A system's home (#330): its packages kept as files on the disk, written
//! by a commit and read back definition by definition. Through the real
//! `quokka` program, since the files are the terminal host's, and it is the
//! program's `--allow-write` that lets a world write any.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;

fn world() -> &'static PathBuf {
    static WORLD: OnceLock<PathBuf> = OnceLock::new();
    WORLD.get_or_init(|| {
        let path = PathBuf::from(env!("CARGO_TARGET_TMPDIR"))
            .join(format!("quokka-home-{}.qi", std::process::id()));
        let built = Command::new(env!("CARGO_BIN_EXE_quokka"))
            .arg("build")
            .arg(&path)
            .output()
            .expect("quokka runs");
        assert!(built.status.success(), "quokka build failed");
        path
    })
}

/// A directory of one test's own, which worlds are started in.
struct Place(PathBuf);

impl Place {
    fn new(name: &str) -> Place {
        let path = PathBuf::from(env!("CARGO_TARGET_TMPDIR"))
            .join(format!("home-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        Place(path)
    }

    /// What a session prints: LINES typed at the world WORLD, a file of this
    /// place, which is saved as WORLD again at the end.
    fn session(&self, flags: &[&str], world: &str, lines: &str) -> String {
        let mut child = Command::new(env!("CARGO_BIN_EXE_quokka"))
            .args(flags)
            .arg(world)
            .current_dir(&self.0)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("quokka runs");
        let input = format!("{lines}\n:save {world}\n");
        child
            .stdin
            .take()
            .unwrap()
            .write_all(input.as_bytes())
            .unwrap();
        let out = child.wait_with_output().expect("quokka ends");
        String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr)
    }

    /// The same in the world `shop.qi`, which may write here.
    fn shop(&self, lines: &str) -> String {
        self.session(
            &["--allow-write", "."],
            "shop.qi",
            &format!("(in-package :shop)\n{lines}"),
        )
    }

    fn read(&self, name: &str) -> String {
        std::fs::read_to_string(self.0.join(name)).unwrap()
    }

    fn edit(&self, name: &str, changes: &[(&str, &str)]) -> String {
        let mut text = self.read(name);
        for (old, new) in changes {
            assert_eq!(text.matches(old).count(), 1, "{old} in {text}");
            text = text.replace(old, new);
        }
        std::fs::write(self.0.join(name), &text).unwrap();
        text
    }

    fn has(&self, name: &str) -> bool {
        Path::new(&self.0).join(name).exists()
    }
}

impl Drop for Place {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

const SHOP: &str = "\
(defpackage :shop (:use :common-lisp :quokka-ui))
(in-package :shop)
(defun price (x) (* 2 x))
(defvar *tax* 10)
(defun total (l) (reduce #'+ (mapcar #'price l)))
(define-system :shop (:packages :shop))
(set-system-home \"shop\" \"src/shop\")";

/// A place with a world in which LINES, which end in a commit, were typed.
fn started(name: &str, lines: &str) -> Place {
    let place = Place::new(name);
    std::fs::copy(world(), place.0.join("shop.qi")).unwrap();
    let said = place.session(&["--allow-write", "."], "shop.qi", lines);
    assert!(said.contains("COMMIT shop 1"), "{said}");
    place
}

/// A place with a shop committed in it.
fn committed(name: &str) -> Place {
    let place = started(name, &format!("{SHOP}\n(commit-system \"shop\" \"First\")"));
    assert!(place.has("src/shop/shop.lisp") && place.has("src/shop/system.lisp"));
    place
}

/// A commit changes only what the world changed: everything someone put
/// between the definitions stays as it was, byte for byte.
#[test]
fn a_commit_changes_only_what_changed() {
    let place = committed("patch");
    let edited = place.edit(
        "src/shop/shop.lisp",
        &[
            (
                "(defpackage",
                ";;;; The shop.\n;;;; Licence: MIT\n\n(defpackage",
            ),
            (
                "(defvar *tax* 10)",
                ";;; ---- Taxes ----\n\n\n(defvar *tax* 10)   ; per cent",
            ),
        ],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(defun price (x) (* 5 x))
(defun added () :new)
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("Written: src/shop/shop.lisp."), "{said}");
    let wanted = edited.replace("(* 2 x)", "(* 5 x)").trim_end().to_string();
    assert_eq!(
        place.read("src/shop/shop.lisp").trim_end(),
        format!("{wanted}\n\n(defun added () :new)")
    );
}

#[test]
fn a_definition_removed_or_moved_here_is_in_the_file() {
    let place = committed("move");
    place.edit(
        "src/shop/shop.lisp",
        &[("(defun total", ";;; ---- Sums ----\n\n(defun total")],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(quokka-debug:remove-definition '*tax* :variable)
(quokka-debug:order-definitions '((:function total) (:function price)))
(write-system-home \"shop\")",
    );
    assert!(said.contains("(\"src/shop/shop.lisp\")"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert!(!text.contains("*tax*"), "{text}");
    let at = |what: &str| {
        text.find(what)
            .unwrap_or_else(|| panic!("{what} in {text}"))
    };
    assert!(at("(defun total") < at(";;; ---- Sums"), "{text}");
    assert!(at(";;; ---- Sums") < at("(defun price"), "{text}");
}

/// A file changed since the world last saw it is not written over, and the
/// commit is not made.
#[test]
fn a_commit_never_overwrites_what_it_has_not_read() {
    let place = committed("overwrite");
    let edited = place.edit("src/shop/shop.lisp", &[("(* 2 x)", "(* 3 x)")]);
    let said = place.shop(
        "(defun total (l) (length l))
(commit-system \"shop\" \"Too early\")
(length (system-commits \"shop\"))",
    );
    assert!(
        said.contains("Changed on the disk since the world last wrote or read it"),
        "{said}"
    );
    assert!(said.contains("quokka> 1\n"), "{said}");
    assert_eq!(place.read("src/shop/shop.lisp"), edited);
}

#[test]
fn a_change_on_each_side_is_merged_and_the_same_one_twice_is_a_conflict() {
    let place = committed("conflict");
    place.edit(
        "src/shop/shop.lisp",
        &[
            ("(* 2 x)", "(* 3 x)"),
            ("(defvar *tax* 10)\n\n", ""),
            ("(defun total", "(defun theirs () :theirs)\n\n(defun total"),
        ],
    );
    let said = place.shop(
        "(defun price (x) (* 4 x))
(defun ours () :ours)
(read-system-home \"shop\")
(list (price 1) (boundp '*tax*) (fboundp 'theirs))",
    );
    assert!(
        said.contains("Changed both here and on the disk, differently: (defun price (x) (* 3 x))."),
        "{said}"
    );
    // Nothing was read, the changes that were no conflict included.
    assert!(said.contains("(4 T NIL)"), "{said}");
    let said = place.shop(
        "(read-system-home \"shop\" :conflicts :file)
(list (price 1) (boundp '*tax*) (theirs) (ours))
(commit-system \"shop\" \"Merged\")",
    );
    assert!(said.contains("(3 NIL :THEIRS :OURS)"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert!(
        text.contains("(* 3 x)") && text.contains("(defun ours"),
        "{text}"
    );
    // The other way: this world's version is kept, and then written.
    place.edit("src/shop/shop.lisp", &[("(* 3 x)", "(* 6 x)")]);
    let said = place.shop(
        "(defun price (x) (* 7 x))
(read-system-home \"shop\" :conflicts :world)
(price 1)
(write-system-home \"shop\")",
    );
    assert!(said.contains("quokka> 7\n"), "{said}");
    assert!(place.read("src/shop/shop.lisp").contains("(* 7 x)"));
}

/// Without `--allow-write` nothing is written and no commit is made, and the
/// same commit goes through once it is given.
#[test]
fn a_world_writes_only_where_it_may() {
    let place = Place::new("refused");
    std::fs::copy(world(), place.0.join("shop.qi")).unwrap();
    let commit = "(commit-system \"shop\" \"First\")";
    let said = place.session(&[], "shop.qi", &format!("{SHOP}\n{commit}"));
    assert!(
        said.contains("which is outside what this world may write"),
        "{said}"
    );
    assert!(!place.has("src"));
    let said = place.shop(&format!("(system-commits \"shop\")\n{commit}"));
    assert!(said.contains("quokka> NIL\n"), "{said}");
    assert!(said.contains("COMMIT shop 1 \"First\""), "{said}");
    assert!(place.has("src/shop/shop.lisp"));
}

/// A checkout taken up by another world: loaded, given its home, and read,
/// which finds nothing to do; and from then on it is that world's home too.
#[test]
fn another_world_takes_a_home_up() {
    let place = committed("fresh");
    let before = place.read("src/shop/shop.lisp");
    std::fs::copy(world(), place.0.join("other.qi")).unwrap();
    let said = place.session(
        &["--allow-write", "."],
        "other.qi",
        "(load \"src/shop/system.lisp\")
(in-package :shop)
(set-system-home \"shop\" \"src/shop/\")
(read-system-home \"shop\")
(write-system-home \"shop\")
(total '(1 2))
(defun total (l) (length l))
(commit-system \"shop\" \"From the other\")",
    );
    assert!(said.contains("0 definitions read, 0 removed"), "{said}");
    assert!(said.contains("quokka> 6\n"), "{said}");
    assert_eq!(
        place.read("src/shop/shop.lisp"),
        before.replace(
            "(defun total (l) (reduce #'+ (mapcar #'price l)))",
            "(defun total (l) (length l))"
        )
    );
}

/// Definitions a form of the file makes, which have no text of their own,
/// are not written a second time.
#[test]
fn what_a_progn_defines_is_not_written_twice() {
    let place = committed("progn");
    place.edit(
        "src/shop/shop.lisp",
        &[(
            "(defun total",
            "(progn (defun one () 1) (defun two () 2))\n\n(defun total",
        )],
    );
    let said = place.session(
        &["--allow-write", "."],
        "shop.qi",
        "(load \"src/shop/shop.lisp\")
(in-package :shop)
(read-system-home \"shop\")
(read-system-home \"shop\")
(+ (one) (two))
(defun price (x) x)
(commit-system \"shop\" \"Third\")",
    );
    assert!(said.contains("quokka> 3\n"), "{said}");
    // Reading says that it leaves such a form to the person, once.
    let told = "New in src/shop/shop.lisp and not run, since they are not definitions: (progn";
    assert_eq!(said.matches(told).count(), 1, "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert_eq!(text.matches("(defun one").count(), 1, "{text}");
    assert!(text.contains("(defun price (x) x)"), "{text}");
}

/// A pull that exports a symbol from one package and uses it in another:
/// the second file reads only once the first one's package is defined again.
#[test]
fn packages_are_read_before_what_is_read_by_them() {
    let place = Place::new("packages");
    std::fs::copy(world(), place.0.join("shop.qi")).unwrap();
    let said = place.session(
        &["--allow-write", "."],
        "shop.qi",
        "(defpackage :base (:use :common-lisp) (:export #:unit))
(defpackage :shop (:use :common-lisp))
(in-package :base)
(defun unit () 1)
(in-package :shop)
(defun price (x) (* 2 x (base:unit)))
(quokka-ui:define-system :shop (:packages :base :shop))
(quokka-ui:set-system-home \"shop\" \"src\")
(quokka-ui:commit-system \"shop\" \"First\")",
    );
    assert!(said.contains("COMMIT shop 1"), "{said}");
    place.edit(
        "src/base.lisp",
        &[
            ("#:unit)", "#:unit #:twice)"),
            (
                "(defun unit () 1)",
                "(defun unit () 1)\n\n(defun twice (x) (* 2 x))",
            ),
        ],
    );
    place.edit(
        "src/shop.lisp",
        &[
            ("(:use :common-lisp)", "(:use :common-lisp :quokka-ui)"),
            ("(* 2 x (base:unit))", "(base:twice x)"),
            (
                "(quokka-ui:define-system",
                "(define-command (greet) () (base:twice 2))\n\n(quokka-ui:define-system",
            ),
        ],
    );
    let said = place.shop(
        "(quokka-ui:read-system-home \"shop\")
(list (price 4) (greet))
(quokka-ui:write-system-home \"shop\")",
    );
    assert!(
        said.contains("the definitions of BASE, SHOP.") && said.contains("5 definitions read"),
        "{said}"
    );
    assert!(said.contains("(8 4)"), "{said}");
    // Only the loader, which lists what each package exports.
    assert!(said.contains("quokka> (\"src/system.lisp\")\n"), "{said}");
    // And away again, here: the old text, which says `base:twice`, no longer
    // reads, and the file is changed all the same.
    let said = place.shop(
        "(defun price (x) x)
(quokka-debug:remove-definition 'greet :command)
(in-package :base)
(quokka-debug:remove-definition 'twice)
(unexport 'twice)
(defpackage :base (:use :common-lisp) (:export #:unit))
(quokka-ui:write-system-home \"shop\")",
    );
    assert!(
        said.contains("(\"src/base.lisp\" \"src/shop.lisp\" \"src/system.lisp\")"),
        "{said}"
    );
    assert!(!place.read("src/shop.lisp").contains("twice"));
}

/// A package that came with a pull is not in the world until its file is
/// loaded, and `system.lisp` is not written without it.
#[test]
fn a_system_with_a_package_missing_is_not_written() {
    let place = committed("missing");
    place.edit(
        "src/shop/shop.lisp",
        &[(":packages :shop", ":packages :shop :extra")],
    );
    let loader = place.edit(
        "src/shop/system.lisp",
        &[("\"shop.lisp\"", "\"shop.lisp\" \"extra.lisp\"")],
    );
    std::fs::write(
        place.0.join("src/shop/extra.lisp"),
        "(defpackage :extra (:use :common-lisp))\n\n(in-package #:extra)\n\n(defun more () 1)\n",
    )
    .unwrap();
    let said = place.shop(
        "(read-system-home \"shop\")
(commit-system \"shop\" \"Too early\")",
    );
    assert!(
        said.contains("shop names packages this world does not have: EXTRA."),
        "{said}"
    );
    assert!(!said.contains("COMMIT shop 2"), "{said}");
    assert_eq!(place.read("src/shop/system.lisp"), loader);
    let said = place.shop(
        "(load \"src/shop/extra.lisp\")
(read-system-home \"shop\")
(commit-system \"shop\" \"With both\")",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    assert!(place.read("src/shop/system.lisp").contains("extra.lisp"));
}

/// A method moved to the file of a package that is loaded earlier is moved in
/// the world, and not installed there and then removed here. (Anything but a
/// method belongs to its name's package, and has one file it can be in.)
#[test]
fn a_method_can_move_to_another_file() {
    let place = Place::new("moved");
    std::fs::copy(world(), place.0.join("shop.qi")).unwrap();
    place.session(
        &["--allow-write", "."],
        "shop.qi",
        "(defpackage :base (:use :common-lisp))
(defpackage :shop (:use :common-lisp :base))
(in-package :base)
(defgeneric helper (x))
(in-package :shop)
(defun price (x) (* 2 x))
(defmethod base::helper ((x integer)) :helped)
(quokka-ui:define-system :shop (:packages :base :shop))
(quokka-ui:set-system-home \"shop\" \"src\")
(quokka-ui:commit-system \"shop\" \"First\")",
    );
    let helper = "(defmethod base::helper ((x integer)) :helped)";
    let shop = place.edit("src/shop.lisp", &[(&format!("{helper}\n\n"), "")]);
    let mut base = place.read("src/base.lisp");
    base.push_str(&format!("\n{helper}\n"));
    std::fs::write(place.0.join("src/base.lisp"), &base).unwrap();
    let said = place.shop(
        "(quokka-ui:read-system-home \"shop\")
(base::helper 1)
(quokka-ui:write-system-home \"shop\")",
    );
    assert!(said.contains("1 definition read, 0 removed"), "{said}");
    assert!(said.contains("quokka> :HELPED\n"), "{said}");
    assert_eq!(place.read("src/shop.lisp"), shop);
    assert_eq!(place.read("src/base.lisp"), base);
}

/// A package made without a `defpackage` is written with one, which is the
/// file's alone: a commit leaves it, and a change to it is no conflict.
#[test]
fn a_package_definition_only_the_file_has_stays() {
    let place = started(
        "made",
        "(make-package :shop :use '(:common-lisp :quokka-ui))
(in-package :shop)
(defun price (x) (* 2 x))
(define-system :shop (:packages :shop))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    );
    assert!(place.read("src/shop.lisp").contains("(defpackage"));
    let said = place.shop("(defun price (x) (* 3 x))\n(commit-system \"shop\" \"Second\")");
    assert!(said.contains("COMMIT shop 2"), "{said}");
    let text = place.read("src/shop.lisp");
    assert!(
        text.contains("(defpackage") && text.contains("(* 3 x)"),
        "{text}"
    );
    let start = text.find("(:use").unwrap();
    let changed = format!("{}(:export #:price) {}", &text[..start], &text[start..]);
    std::fs::write(place.0.join("src/shop.lisp"), changed).unwrap();
    let said = place.shop(
        "(read-system-home \"shop\")
(nth-value 1 (find-symbol \"PRICE\" \"SHOP\"))",
    );
    assert!(said.contains("quokka> :EXTERNAL\n"), "{said}");
}

/// A method for another library's generic function belongs by its name to
/// that library, and is in the file somebody wrote it in.
#[test]
fn a_method_for_another_library_stays_in_its_file() {
    let place = started(
        "foreign",
        &format!(
            "(defpackage :lib (:use :common-lisp) (:export #:render))
(defgeneric lib:render (x))
{SHOP}
(commit-system \"shop\" \"First\")"
        ),
    );
    let method = "(defmethod lib:render ((x integer)) :drawn)";
    let edited = place.edit(
        "src/shop/shop.lisp",
        &[("(defun total", &format!("{method}\n\n(defun total"))],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(lib:render 1)
(defun price (x) (* 5 x))
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("quokka> :DRAWN\n"), "{said}");
    assert_eq!(
        place.read("src/shop/shop.lisp"),
        edited.replace("(* 2 x)", "(* 5 x)")
    );
    // Taken out of the file, it is taken out of the world.
    place.edit("src/shop/shop.lisp", &[(&format!("{method}\n\n"), "")]);
    let said = place.shop("(read-system-home \"shop\")");
    assert!(said.contains("0 definitions read, 1 removed"), "{said}");
}

/// Definitions a `progn` typed here made have no text and are in no form of
/// the file, so they are written, whatever is read in between.
#[test]
fn what_a_progn_typed_here_defines_is_written() {
    let place = committed("typed");
    place.edit("src/shop/shop.lisp", &[("(* 2 x)", "(* 3 x)")]);
    place.shop(
        "(progn (defun one () 1) (defun two () 2))
(read-system-home \"shop\")
(commit-system \"shop\" \"Second\")",
    );
    let text = place.read("src/shop/shop.lisp");
    assert!(
        text.contains("(* 3 x)") && text.contains("(defun one") && text.contains("(defun two"),
        "{text}"
    );
}

/// `#.` is not run to find the definitions, in the world's text or the file's.
#[test]
fn read_time_evaluation_is_left_as_written() {
    let place = committed("sharp-dot");
    let said = place.shop(
        "(defvar *runs* 0)
(defconstant +six+ #.(progn (incf *runs*) (* 2 3)))
(commit-system \"shop\" \"Second\")
(commit-system \"shop\" \"Third\")
(list :runs *runs*)",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    assert!(said.contains("(:RUNS 1)"), "{said}");
    let text = place.edit("src/shop/shop.lisp", &[("(* 2 x)", "(* #.(* 2 2) x)")]);
    assert!(text.contains("#.(progn (incf *runs*) (* 2 3))"), "{text}");
    let said = place.shop(
        "(read-system-home \"shop\")
(price 1)
(write-system-home \"shop\")",
    );
    assert!(said.contains("quokka> 4\nquokka> NIL\n"), "{said}");
}

/// A definition that names a symbol its package has stopped exporting is
/// written so that it reads.
#[test]
fn what_no_longer_reads_is_written_so_that_it_does() {
    let place = started(
        "unexport",
        "(defpackage :base (:use :common-lisp) (:export #:unit))
(defpackage :shop (:use :common-lisp :quokka-ui))
(in-package :base)
(defun unit () 1)
(in-package :shop)
(defun price (x) (* x (base:unit)))
(define-system :shop (:packages :base :shop))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    );
    let said = place.shop(
        "(unexport 'base::unit \"BASE\")
(write-system-home \"shop\")
(write-system-home \"shop\")",
    );
    // Once: the second time there is nothing to write.
    assert!(
        said.contains("\"src/shop.lisp\"") && said.contains(")\nquokka> NIL\n"),
        "{said}"
    );
    assert!(place.read("src/shop.lisp").contains("base::unit"));
}

/// The order was changed here and something else in the file: both stay.
#[test]
fn an_order_changed_here_survives_reading() {
    let place = committed("order");
    place.edit(
        "src/shop/shop.lisp",
        &[
            ("(* 2 x)", "(* 3 x)"),
            ("(defvar *tax*", "(defun near-price () 1)\n\n(defvar *tax*"),
        ],
    );
    place.shop(
        "(quokka-debug:order-definitions '((:function total) (:function price)))
(read-system-home \"shop\")
(commit-system \"shop\" \"Second\")",
    );
    let text = place.read("src/shop/shop.lisp");
    let at = |what: &str| {
        text.find(what)
            .unwrap_or_else(|| panic!("{what} in {text}"))
    };
    assert!(at("(defun total") < at("(defun price"), "{text}");
    assert!(at("(defun price") < at("(defun near-price"), "{text}");
}

#[test]
fn a_method_is_removed_with_its_class() {
    let place = started(
        "class",
        &format!(
            "{SHOP}
(defgeneric show (x))
(defclass card () ())
(defmethod show ((x card)) :card)
(defclass card () (name))
(commit-system \"shop\" \"First\")"
        ),
    );
    place.edit(
        "src/shop/shop.lisp",
        &[
            ("(defclass card () (name))\n\n", ""),
            ("\n\n(defmethod show ((x card)) :card)", ""),
        ],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(list :left (length (quokka-mop:generic-function-methods #'show)))",
    );
    assert!(said.contains("(:LEFT 0)"), "{said}");
}

/// The system was defined in no package of its own, so a package that came
/// with a pull is named in `system.lisp` alone.
#[test]
fn a_loader_that_names_an_unknown_file_is_not_written_over() {
    let place = started(
        "loader",
        "(defpackage :shop (:use :common-lisp :quokka-ui))
(quokka-ui:define-system :shop (:packages :shop))
(in-package :shop)
(defun price (x) (* 2 x))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    );
    let loader = place.edit(
        "src/system.lisp",
        &[("\"shop.lisp\"", "\"shop.lisp\" \"extra.lisp\"")],
    );
    std::fs::write(
        place.0.join("src/extra.lisp"),
        "(defpackage :extra (:use :common-lisp))\n\n(in-package #:extra)\n\n(defun more () 1)\n",
    )
    .unwrap();
    let said = place.shop(
        "(read-system-home \"shop\")
(defun price (x) (* 3 x))
(commit-system \"shop\" \"Too early\")",
    );
    assert!(said.contains("extra.lisp. Load it"), "{said}");
    assert!(!said.contains("COMMIT shop 2"), "{said}");
    assert_eq!(place.read("src/system.lisp"), loader);
    let said = place.shop(
        "(load \"src/extra.lisp\")
(define-system :shop (:packages :shop :extra))
(read-system-home \"shop\")
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    assert!(place.read("src/system.lisp").contains("\"extra.lisp\""));
}

#[test]
fn a_file_someone_emptied_is_filled_again() {
    let place = committed("empty");
    std::fs::write(
        place.0.join("src/shop/shop.lisp"),
        "\n;;;; Licence: MIT\n\n",
    )
    .unwrap();
    // What Common Lisp can undefine is removed; the rest is written again.
    place.shop(
        "(read-system-home \"shop\")
(defun one () 1) ; the first
(defun two () 2)
(commit-system \"shop\" \"Second\")",
    );
    let text = place.read("src/shop/shop.lisp");
    assert!(
        text.starts_with(";;;; Licence: MIT\n\n(defpackage")
            && text.contains("(in-package #:shop)"),
        "{text}"
    );
    assert!(
        text.contains("(defun one () 1) ; the first\n\n(defun two"),
        "{text}"
    );
}

/// The pull makes SHOP import from BASE, which this world loads after it.
#[test]
fn a_package_that_needs_another_waits_for_it() {
    let place = started(
        "import",
        "(defpackage :base (:use :common-lisp))
(defpackage :shop (:use :common-lisp :quokka-ui))
(in-package :base)
(defun unit () 1)
(in-package :shop)
(defun price (x) x)
(define-system :shop (:packages :shop :base))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    );
    place.edit(
        "src/base.lisp",
        &[
            (
                "(:use :common-lisp)",
                "(:use :common-lisp) (:export #:fresh)",
            ),
            (
                "(defun unit () 1)",
                "(defun unit () 1)\n\n(defun fresh () 7)",
            ),
        ],
    );
    place.edit(
        "src/shop.lisp",
        &[
            ("(:use", "(:import-from :base #:fresh) (:use"),
            ("(defun price (x) x)", "(defun price (x) (* x (fresh)))"),
        ],
    );
    let said = place.shop("(read-system-home \"shop\")\n(price 2)");
    assert!(said.contains("quokka> 14\n"), "{said}");
}

/// A definition removed here is taken out of the file by the next commit,
/// also when something else in the file was read in between.
#[test]
fn a_removal_here_survives_reading() {
    let place = committed("removal");
    place.edit("src/shop/shop.lisp", &[("(* 2 x)", "(* 3 x)")]);
    let said = place.shop(
        "(quokka-debug:remove-definition 'total)
(read-system-home \"shop\")
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert!(
        text.contains("(* 3 x)") && !text.contains("(defun total"),
        "{text}"
    );
    // Removed here and changed there is a conflict, and `:world` removes it.
    place.edit("src/shop/shop.lisp", &[("(* 3 x)", "(* 4 x)")]);
    let said = place.shop(
        "(quokka-debug:remove-definition 'price)
(read-system-home \"shop\")
(read-system-home \"shop\" :conflicts :world)
(write-system-home \"shop\")",
    );
    assert!(said.contains("Changed both here and on the disk"), "{said}");
    assert!(!place.read("src/shop/shop.lisp").contains("(defun price"));
}

/// A method named by what `#.` stands for is the one the world has.
#[test]
fn a_method_on_a_read_time_value_is_found() {
    let place = started(
        "eql",
        &format!(
            "{SHOP}
(defconstant +six+ 6)
(defgeneric show (x))
(defmethod show ((x (eql #.+six+))) :six)
(commit-system \"shop\" \"First\")"
        ),
    );
    let said = place.shop(
        "(defun price (x) (* 3 x))
(commit-system \"shop\" \"Second\")
(write-system-home \"shop\")",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert_eq!(text.matches("(defmethod show").count(), 1, "{text}");
}

/// What a `progn` made goes when the file no longer has the `progn`.
#[test]
fn a_progn_taken_out_of_the_file_is_taken_out_of_the_world() {
    let place = started(
        "unprogn",
        &format!("{SHOP}\n(commit-system \"shop\" \"First\")"),
    );
    let both = "(progn (defun one () 1) (defun two () 2))\n\n";
    place.edit(
        "src/shop/shop.lisp",
        &[("(defun total", &format!("{both}(defun total"))],
    );
    place.shop("(load \"src/shop/shop.lisp\")\n(read-system-home \"shop\")");
    let text = place.edit("src/shop/shop.lisp", &[(both, "")]);
    let said = place.shop(
        "(read-system-home \"shop\")
(list (fboundp 'one) (fboundp 'two))
(write-system-home \"shop\")",
    );
    assert!(said.contains("2 removed"), "{said}");
    assert!(said.contains("(NIL NIL)"), "{said}");
    assert_eq!(place.read("src/shop/shop.lisp"), text);
}

/// Two files with one definition both keep it, and both are changed.
#[test]
fn a_definition_in_two_files_stays_in_both() {
    let base = "(defpackage :base (:use :common-lisp))";
    let place = started(
        "twice",
        &format!(
            "{base}
(defpackage :shop (:use :common-lisp :quokka-ui))
(in-package :base)
(defun unit () 1)
(in-package :shop)
(defun price (x) (* 2 x))
(define-system :shop (:packages :base :shop))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")"
        ),
    );
    place.edit(
        "src/shop.lisp",
        &[("(defpackage :shop", &format!("{base}\n\n(defpackage :shop"))],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(defun price (x) (* 3 x))
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("COMMIT shop 2"), "{said}");
    let text = place.read("src/shop.lisp");
    assert!(text.contains(base) && text.contains("(* 3 x)"), "{text}");
    assert!(place.read("src/base.lisp").contains(base));
}

/// Taking a package out of the system here is not mistaken for one that
/// came with a pull.
#[test]
fn a_package_taken_out_here_is_not_asked_for() {
    let place = started(
        "taken-out",
        "(defpackage :extra (:use :common-lisp))
(defun extra::more () 1)
(defpackage :shop (:use :common-lisp :quokka-ui))
(quokka-ui:define-system :shop (:packages :shop :extra))
(in-package :shop)
(defun price (x) (* 2 x))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    );
    place.edit(
        "src/system.lisp",
        &[(";;;; Loading", ";;;; (Ours.) Loading")],
    );
    let said = place.shop(
        "(define-system :shop (:packages :shop))
(read-system-home \"shop\")
(write-system-home \"shop\")",
    );
    assert!(said.contains("the next commit replaces them"), "{said}");
    assert!(!place.read("src/system.lisp").contains("extra.lisp"));
}

/// Two packages of one system, `base.lisp` and `shop.lisp`.
fn two_files(name: &str) -> Place {
    started(
        name,
        "(defpackage :base (:use :common-lisp))
(defpackage :shop (:use :common-lisp :quokka-ui))
(in-package :base)
(defun unit () 1)
(in-package :shop)
(defun price (x) (* 2 x))
(defun total (l) (reduce #'+ (mapcar #'price l)))
(define-system :shop (:packages :base :shop))
(set-system-home \"shop\" \"src\")
(commit-system \"shop\" \"First\")",
    )
}

/// A `progn` cut from one file and pasted into another is not run again,
/// and what it made stays.
#[test]
fn a_progn_can_move_to_another_file() {
    let place = two_files("progn-moved");
    let both = "(progn (defun one () 1) (defun two () 2))\n\n";
    place.edit(
        "src/shop.lisp",
        &[("(defun total", &format!("{both}(defun total"))],
    );
    place.shop("(load \"src/shop.lisp\")\n(read-system-home \"shop\")");
    let shop = place.edit("src/shop.lisp", &[(both, "")]);
    let base = place.edit(
        "src/base.lisp",
        &[(
            "(defun unit",
            "(progn (defun shop::one () 1) (defun shop::two () 2))\n\n(defun unit",
        )],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(list (one) (two))
(write-system-home \"shop\")",
    );
    assert!(said.contains("0 removed"), "{said}");
    assert!(said.contains("(1 2)"), "{said}");
    assert_eq!(place.read("src/shop.lisp"), shop);
    assert_eq!(place.read("src/base.lisp"), base);
}

/// Removed here and moved to another file there: a conflict, and keeping
/// this world's side cuts it from the file it is in now.
#[test]
fn a_removal_here_follows_a_move_there() {
    let place = two_files("removed-moved");
    let total = "(defun total (l) (reduce #'+ (mapcar #'price l)))";
    place.edit("src/shop.lisp", &[(total, "")]);
    place.edit(
        "src/base.lisp",
        &[(
            "(defun unit",
            "(defun shop::total (l) (reduce #'+ (mapcar #'shop::price l)))\n\n(defun unit",
        )],
    );
    let said = place.shop(
        "(quokka-debug:remove-definition 'total)
(read-system-home \"shop\")
(read-system-home \"shop\" :conflicts :world)
(write-system-home \"shop\")",
    );
    assert!(said.contains("Changed both here and on the disk"), "{said}");
    assert!(!place.read("src/base.lisp").contains("total"), "{said}");
    assert!(!place.read("src/shop.lisp").contains("(defun total"));
}

/// A method written in the system's package for another library's generic
/// function is the system's: a commit has it, changed or new.
#[test]
fn a_commit_has_a_method_for_another_library() {
    let place = started(
        "foreign-commit",
        &format!(
            "(defpackage :lib (:use :common-lisp) (:export #:render))
(defgeneric lib:render (x))
{SHOP}
(commit-system \"shop\" \"First\")"
        ),
    );
    let said = place.shop(
        "(defmethod lib:render ((x integer)) :drawn)
(commit-system \"shop\" \"Second\")
(defmethod lib:render ((x integer)) :painted)
(commit-system \"shop\" \"Third\")",
    );
    assert!(said.contains("COMMIT shop 3"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert_eq!(text.matches("(defmethod lib:render").count(), 1, "{text}");
    assert!(text.contains(":painted"), "{text}");
}

/// A file made again does not repeat what another file holds.
#[test]
fn a_file_filled_again_leaves_out_what_another_holds() {
    let place = two_files("refilled");
    place.edit("src/shop.lisp", &[("(defun price (x) (* 2 x))", "")]);
    place.edit(
        "src/base.lisp",
        &[(
            "(defun unit",
            "(defun shop::price (x) (* 3 x))\n\n(defun unit",
        )],
    );
    place.shop("(read-system-home \"shop\")");
    std::fs::write(place.0.join("src/shop.lisp"), ";;;; The shop.\n").unwrap();
    place.shop(
        "(read-system-home \"shop\" :conflicts :world)
(defun total (l) (length l))
(write-system-home \"shop\")",
    );
    let text = place.read("src/shop.lisp");
    assert!(
        text.contains(";;;; The shop.") && text.contains("(length l)"),
        "{text}"
    );
    assert!(!text.contains("(defun price"), "{text}");
}

/// A definition put inside another form, as it was, is still there, and is
/// not written beside that form.
#[test]
fn a_definition_can_be_wrapped_in_the_file() {
    let place = committed("wrapped");
    let price = "(defun price (x) (* 2 x))";
    let text = place.edit(
        "src/shop/shop.lisp",
        &[(
            price,
            &format!("(eval-when (:compile-toplevel :load-toplevel :execute)\n  {price})"),
        )],
    );
    let said = place.shop(
        "(read-system-home \"shop\")
(price 4)
(write-system-home \"shop\")
(defun total (l) (length l))
(commit-system \"shop\" \"Second\")",
    );
    assert!(said.contains("0 removed"), "{said}");
    assert!(
        said.contains("SHOP> 8\n") || said.contains("quokka> 8\n"),
        "{said}"
    );
    let after = place.read("src/shop/shop.lisp");
    assert_eq!(after.matches("(defun price").count(), 1, "{after}");
    assert!(
        after.contains("(eval-when") && after.contains("(length l)"),
        "{after}"
    );
    assert_ne!(after, text);
    // Changed here, it is the world's, and is written after everything, since
    // the form would undo it; and stays there when the order changes.
    place.shop(
        "(defun price (x) (* 9 x))
(commit-system \"shop\" \"Third\")
(quokka-debug:order-definitions '((:function total) (:function price)))
(defun total (l) (list l))
(commit-system \"shop\" \"Fourth\")",
    );
    let after = place.read("src/shop/shop.lisp");
    let ours = after.find("(* 9 x)").expect("our version is written");
    assert!(ours > after.find("(eval-when").unwrap(), "{after}");
    assert!(ours > after.find("(list l)").unwrap(), "{after}");
    std::fs::copy(world(), place.0.join("other.qi")).unwrap();
    let said = place.session(
        &[],
        "other.qi",
        "(load \"src/shop/system.lisp\")\n(shop::price 4)",
    );
    assert!(said.contains("quokka> 36\n"), "{said}");
}

/// What a form around a definition says is not compared with the world's
/// text: a vector in it is never the same one. What was changed in it is
/// said, and not written over.
#[test]
fn a_wrapped_definition_is_known_by_who_changed_it() {
    let place = started(
        "wrapped-vector",
        &format!("{SHOP}\n(defparameter *sizes* #(1 2 3))\n(commit-system \"shop\" \"First\")"),
    );
    place.edit(
        "src/shop/shop.lisp",
        &[
            (
                "(defparameter *sizes* #(1 2 3))",
                "(progn (defparameter *sizes* #(1 2 3)))",
            ),
            (
                "(defun price (x) (* 2 x))",
                "(eval-when (:execute :load-toplevel) (defun price (x) (* 3 x)))",
            ),
        ],
    );
    let text = place.read("src/shop/shop.lisp");
    let said = place.shop(
        "(setq *sizes* 12)
(read-system-home \"shop\")
(list *sizes* (price 1))
(write-system-home \"shop\")",
    );
    assert!(
        said.contains("0 removed") && said.contains("(12 2)"),
        "{said}"
    );
    assert!(
        said.contains("Load the file if the form changed it"),
        "{said}"
    );
    assert_eq!(place.read("src/shop/shop.lisp"), text);
    // Loaded, the form's version is the world's.
    let said = place.shop(
        "(load \"src/shop/shop.lisp\")
(price 1)
(write-system-home \"shop\")
(quokka-debug:remove-definition 'price)
(write-system-home \"shop\")",
    );
    assert!(said.contains("quokka> 3\n"), "{said}");
    assert!(
        said.contains("Removed here, but a form in shop.lisp"),
        "{said}"
    );
    assert_eq!(place.read("src/shop/shop.lisp"), text);
}

/// Wrapped there and changed here is a conflict, and neither side loses the
/// function.
#[test]
fn a_definition_wrapped_there_and_changed_here_is_a_conflict() {
    for (side, written) in [(":world", true), (":file", false)] {
        let place = committed(&format!("wrapped-both{}", &side[1..]));
        place.edit(
            "src/shop/shop.lisp",
            &[(
                "(defun price (x) (* 2 x))",
                "(progn (defun price (x) (* 2 x)))",
            )],
        );
        let said = place.shop(&format!(
            "(defun price (x) (* 7 x))
(read-system-home \"shop\")
(read-system-home \"shop\" :conflicts {side})
(price 1)
(write-system-home \"shop\")"
        ));
        assert!(said.contains("Changed both here and on the disk"), "{said}");
        assert!(said.contains("quokka> 7\n"), "{said}");
        let text = place.read("src/shop/shop.lisp");
        assert_eq!(text.contains("(* 7 x)"), written, "{text}");
    }
}

/// A macro that signals hides what its form makes, and no other form's.
#[test]
fn a_form_that_does_not_expand_removes_nothing_else() {
    let place = started(
        "unexpanded",
        &format!("{SHOP}\n(defmacro picky (a) a)\n(commit-system \"shop\" \"First\")"),
    );
    place.edit(
        "src/shop/shop.lisp",
        &[
            (
                "(defun price (x) (* 2 x))",
                "(progn (defun price (x) (* 2 x)))",
            ),
            ("(defun total", "(picky 1 2 3)\n\n(defun total"),
        ],
    );
    let said = place.shop("(read-system-home \"shop\")\n(price 4)");
    assert!(
        said.contains("0 removed") && said.contains("quokka> 8\n"),
        "{said}"
    );
}

/// A method stays with the system it was written in when it is redefined
/// from another package, one of another system's too.
#[test]
fn a_method_redefined_from_elsewhere_stays() {
    let place = started(
        "redefined",
        &format!(
            "(defpackage :lib (:use :common-lisp) (:export #:render))
(defgeneric lib:render (x))
(defpackage :other (:use :common-lisp))
(quokka-ui:define-system :other (:packages :other))
{SHOP}
(defmethod lib:render ((x integer)) :drawn)
(commit-system \"shop\" \"First\")"
        ),
    );
    let said = place.shop(
        "(in-package :other)
(defun more () 1)
(defmethod lib:render ((x integer)) :from-other)
(quokka-ui:commit-system \"shop\" \"Second\")
(in-package :cl-user)
(defmethod lib:render ((x integer)) :from-user)
(quokka-ui:commit-system \"shop\" \"Third\")
(quokka-ui:commit-system \"other\" \"First\")
(defmethod lib:render ((x integer)) :later)
(quokka-ui:roll-back-system \"other\" 1)
(lib:render 1)",
    );
    assert!(said.contains("COMMIT shop 3"), "{said}");
    assert!(said.contains("quokka> :LATER\n"), "{said}");
    let text = place.read("src/shop/shop.lisp");
    assert_eq!(text.matches("lib:render").count(), 1, "{text}");
    assert!(text.contains(":from-user"), "{text}");
}

/// A constant changed here, which a method in the file is named by.
#[test]
fn a_constant_a_method_is_named_by_can_change() {
    let place = started(
        "constant",
        &format!(
            "{SHOP}
(defconstant +six+ 6)
(defgeneric show (x))
(defmethod show ((x (eql #.+six+))) :six)
(commit-system \"shop\" \"First\")"
        ),
    );
    let said = place.shop(
        "(handler-bind ((error #'continue)) (eval (read-from-string \"(defconstant +six+ 7)\")))
(defmethod show ((x (eql #.+six+))) :seven)
(commit-system \"shop\" \"Second\")",
    );
    println!("{said}\n{}", place.read("src/shop/shop.lisp"));
    assert!(said.contains("COMMIT shop 2"), "{said}");
}
