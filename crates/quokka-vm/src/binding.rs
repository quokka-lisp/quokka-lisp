//! Special variables: the value each process sees (#175).
//!
//! A special variable has one **global value**, in its symbol's value cell,
//! and, in every process that has bound it, a **value cell of that
//! process's own**. This is SBCL's arrangement for threads (its
//! *thread-local storage*), and before it Genera's for processes on a
//! machine that had the hardware for it.
//!
//! - A symbol that has ever been bound dynamically has an **index**
//!   ([`symbol::CELL`]), the same in every process. The first binding hands
//!   one out from the heap's counter; a symbol that is never bound has none,
//!   and costs nothing.
//! - Each process has a **bindings vector**, a cell per index, which the
//!   register [`Register::Bindings`] holds for the running process and the
//!   process saves when it is switched out, as it saves its stack. A cell
//!   holds the process's own value, or [`Value::NO_CELL`] when the process
//!   has no binding of that symbol and sees the global value.
//! - **Reading** a special variable is one indirection: the symbol's index,
//!   the running process's cell, and only if that is empty the symbol's own
//!   value. **Binding** writes the cell and keeps what was in it, `NO_CELL`
//!   included, in the binding's record (`crate::vm::mark::SPECIAL`);
//!   unbinding puts it back.
//!
//! Until #175 bindings were *shallow* in the strict sense: the value lived
//! in the symbol, and a switch between processes had to swap every binding
//! of the leaving process out and every one of the arriving process in,
//! walking both stacks in one step. At ten thousand bindings deep a switch
//! took milliseconds, and an idle thread made arithmetic five times slower
//! (the numbers are in `docs/processes.md`). Now a switch exchanges one
//! register. The cost moved to the reference — one slot read more — and to
//! the first binding of a symbol in a process, which may grow its vector.
//!
//! The rejected alternatives were *deep binding* (search a list of bindings
//! at every reference: a switch is free, a reference is not) and keeping
//! the swap but walking only the binding records (a switch still grows with
//! the bindings open).

use crate::heap::{symbol, Mutation, ObjectType, Register};
use crate::value::Value;

/// How many cells the first bindings vector a process gets has.
const FIRST_SIZE: usize = 32;

/// The index of SYMBOL's cell in the running process's bindings vector, if
/// that process has bound it.
#[inline]
fn own_cell<'h>(mc: &Mutation<'h>, symbol: Value<'h>) -> Option<(Value<'h>, usize)> {
    let index = mc.slot(symbol, symbol::CELL).as_fixnum()?;
    let bindings = mc.register(Register::Bindings);
    if !bindings.is_object() || mc.header(bindings).object_type != ObjectType::Vector {
        return None;
    }
    let index = usize::try_from(index).ok()?;
    if index >= mc.header(bindings).slots || mc.slot(bindings, index) == Value::NO_CELL {
        return None;
    }
    Some((bindings, index))
}

/// The value SYMBOL has in the running process: its own binding's, or the
/// global value. [`Value::UNBOUND`] if it has none.
#[inline]
pub fn value<'h>(mc: &Mutation<'h>, symbol: Value<'h>) -> Value<'h> {
    match own_cell(mc, symbol) {
        Some((bindings, index)) => mc.slot(bindings, index),
        None => mc.slot(symbol, symbol::VALUE),
    }
}

/// Assign SYMBOL in the running process: its own binding if it has one,
/// otherwise the global value. `setq`, `set`, and `makunbound` with
/// [`Value::UNBOUND`].
#[inline]
pub fn set<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>, v: Value<'h>) {
    match own_cell(mc, symbol) {
        Some((bindings, index)) => mc.set_slot(bindings, index, v),
        None => mc.set_slot(symbol, symbol::VALUE, v),
    }
}

/// Bind SYMBOL to V in the running process, and return what its cell held
/// before — a value, [`Value::UNBOUND`], or [`Value::NO_CELL`] — for the
/// binding's record to keep and [`unbind`] to put back.
pub fn bind<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>, v: Value<'h>) -> Value<'h> {
    let index = index_of(mc, symbol);
    let bindings = room_for(mc, index);
    let old = mc.slot(bindings, index);
    mc.set_slot(bindings, index, v);
    old
}

/// Undo a binding of SYMBOL: its cell gets back SAVED, what [`bind`]
/// returned. A symbol with no index, or a vector too short, was never bound
/// here, which only a damaged image could claim; there is nothing to undo.
pub fn unbind<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>, saved: Value<'h>) {
    let Some(index) = mc.slot(symbol, symbol::CELL).as_fixnum() else {
        return;
    };
    let bindings = mc.register(Register::Bindings);
    if let Ok(index) = usize::try_from(index) {
        if bindings.is_object()
            && mc.header(bindings).object_type == ObjectType::Vector
            && index < mc.header(bindings).slots
        {
            mc.set_slot(bindings, index, saved);
        }
    }
}

/// What a binding record's SAVED value means for SYMBOL: the value it had
/// before the binding, which is the global value when the process had no
/// binding of its own. For walks over the records (`%handler-marks`).
pub fn outer<'h>(mc: &Mutation<'h>, symbol: Value<'h>, saved: Value<'h>) -> Value<'h> {
    if saved == Value::NO_CELL {
        mc.slot(symbol, symbol::VALUE)
    } else {
        saved
    }
}

/// SYMBOL's index, handed out now if it has none.
fn index_of<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>) -> usize {
    if let Some(n) = mc.slot(symbol, symbol::CELL).as_fixnum() {
        if let Ok(n) = usize::try_from(n) {
            return n;
        }
    }
    let n = mc.next_cell_index();
    mc.set_slot(
        symbol,
        symbol::CELL,
        Value::fixnum(n as i64).expect("a cell index is a fixnum"),
    );
    n
}

/// The running process's bindings vector, grown if it has no cell INDEX:
/// doubled, so that binding N new symbols copies O(N) cells in all. A new
/// vector's cells are empty.
fn room_for<'h>(mc: &mut Mutation<'h>, index: usize) -> Value<'h> {
    let old = mc.register(Register::Bindings);
    let have = if old.is_object() && mc.header(old).object_type == ObjectType::Vector {
        mc.header(old).slots
    } else {
        0
    };
    if index < have {
        return old;
    }
    let size = (index + 1).max(have * 2).max(FIRST_SIZE);
    let grown = mc.alloc_vector(size);
    for i in 0..size {
        let v = if i < have {
            mc.slot(old, i)
        } else {
            Value::NO_CELL
        };
        mc.set_slot(grown, i, v);
    }
    mc.set_register(Register::Bindings, grown);
    grown
}
