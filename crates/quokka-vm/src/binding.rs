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

use crate::error::EvalError;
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

/// Is SYMBOL one the machine never lets a program bind or assign: `nil`,
/// `t` or a keyword, each of which must go on meaning itself? `set` and
/// `makunbound` ask this of a name computed at run time (#113), and so
/// does `progv`, which binds one (#248). A `defconstant` name is the
/// library's to refuse (`%progv`), since only it knows the name is one.
pub fn is_constant<'h>(mc: &Mutation<'h>, symbol: Value<'h>) -> bool {
    symbol.is_nil() || symbol == Value::T || mc.is_keyword(symbol)
}

/// Make sure SYMBOL has a cell index and the running process a cell for
/// it, so that [`bind`] cannot fail. Called before the binding's record is
/// pushed, so that a binding that cannot be made leaves no record behind.
/// The only failure is a full heap: a vector grown to a size an image or a
/// program asked for is checked first (#244), since `alloc` never refuses.
pub fn make_room<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>) -> Result<(), EvalError> {
    let index = index_of(mc, symbol)?;
    room_for(mc, index)?;
    Ok(())
}

/// Bind SYMBOL to V in the running process, and return what its cell held
/// before — a value, [`Value::UNBOUND`], or [`Value::NO_CELL`] — for the
/// binding's record to keep and [`unbind`] to put back.
pub fn bind<'h>(
    mc: &mut Mutation<'h>,
    symbol: Value<'h>,
    v: Value<'h>,
) -> Result<Value<'h>, EvalError> {
    let index = index_of(mc, symbol)?;
    let bindings = room_for(mc, index)?;
    let old = mc.slot(bindings, index);
    mc.set_slot(bindings, index, v);
    Ok(old)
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

/// SYMBOL's index, handed out now if it has none: the next after every
/// index in use. The collector closes up the indices a dead symbol held
/// (#247), so there is no hole below it to hand out instead.
fn index_of<'h>(mc: &mut Mutation<'h>, symbol: Value<'h>) -> Result<usize, EvalError> {
    if let Some(n) = mc.slot(symbol, symbol::CELL).as_fixnum() {
        if let Ok(n) = usize::try_from(n) {
            return Ok(n);
        }
    }
    let n = mc.next_cell_index();
    // `Heap::verify` holds the counter below the heap's size (#244), so the
    // index is a fixnum; an error, not a panic, if it ever were not.
    let cell = Value::fixnum(n as i64).ok_or(EvalError::HeapExhausted)?;
    mc.set_slot(symbol, symbol::CELL, cell);
    Ok(n)
}

/// The running process's bindings vector, grown if it has no cell INDEX:
/// doubled, so that binding N new symbols copies O(N) cells in all. A new
/// vector's cells are empty. The size comes from an index, which an image
/// could make anything, so it is asked of `fits` first (#244): `alloc`
/// never refuses, and a counter of 2^40 had the process killed.
fn room_for<'h>(mc: &mut Mutation<'h>, index: usize) -> Result<Value<'h>, EvalError> {
    let old = mc.register(Register::Bindings);
    let have = if old.is_object() && mc.header(old).object_type == ObjectType::Vector {
        mc.header(old).slots
    } else {
        0
    };
    if index < have {
        return Ok(old);
    }
    let size = index
        .checked_add(1)
        .ok_or(EvalError::HeapExhausted)?
        .max(have.saturating_mul(2))
        .max(FIRST_SIZE);
    if !mc.fits(size) {
        return Err(EvalError::HeapExhausted);
    }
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
    Ok(grown)
}

/// Close up the cell indices after a collection (#247). RANK gives, for
/// each index below the old counter, the index it now has, or `None` if
/// no live symbol held it; the collector has already written the new
/// index into each symbol that holds one. Here every process's bindings
/// vector is brought into line: a live cell moves down to its new index,
/// a dead one is emptied, and a vector longer than the next power of two
/// above the new counter, and longer than a first vector, is replaced by
/// one that size. Answers whether one was.
///
/// Until this, an index was a symbol's for the life of the world, and a
/// bindings vector never shrank: 300,000 gensyms bound once each under
/// `progv` left every process a vector of 524,288 empty cells, four
/// megabytes the collector copied at every collection from then on, and
/// the saved world grew by as much. SBCL has the same shape, and ends in
/// "thread local storage exhausted". We considered giving an uninterned
/// symbol no index, and binding those through a short list in the
/// process; but that is a second way to bind a variable, and it does not
/// cover a symbol interned and later uninterned. This covers both.
///
/// We first only freed the dead indices and handed them out again lowest
/// first, leaving the live ones where they were. That left a hole the
/// moment a symbol that lives for good was first bound in the middle of a
/// churn: between two collections nothing is free, the counter had
/// climbed past thirty thousand, and the symbol kept the vector that long
/// for ever. Closing up makes the vector's length depend only on how many
/// live symbols hold an index. It is safe because nothing keeps an index
/// but its symbol: a binding's record names the symbol and finds the
/// index through it when it unbinds, and compiled code names symbols too.
///
/// The live indices keep their order, so each moves down or stays, and one
/// pass upwards moves every cell: the place a cell moves to was either
/// emptied or vacated earlier in the same pass.
pub(crate) fn close_up_cells<'h>(
    mc: &mut Mutation<'h>,
    rank: &[Option<usize>],
    live: usize,
) -> bool {
    let size = live.next_power_of_two().max(FIRST_SIZE);
    let mut shrunk = false;
    // The running process's vector is the register; its own slot is
    // written from the register when it is switched out.
    let running = mc.register(Register::Bindings);
    if let Some(cut) = close_up(mc, running, rank, size) {
        mc.set_register(Register::Bindings, cut);
        shrunk = true;
    }
    let current = mc.register(Register::Process);
    if crate::process::is(mc, current) {
        for p in crate::process::ring(mc) {
            if p == current {
                continue;
            }
            let bindings = mc.slot(p, crate::process::BINDINGS);
            if let Some(cut) = close_up(mc, bindings, rank, size) {
                mc.set_slot(p, crate::process::BINDINGS, cut);
                shrunk = true;
            }
        }
    }
    shrunk
}

/// Move each live cell of BINDINGS to its new index and empty the rest;
/// if it is longer than SIZE, a copy of its first SIZE cells to put in
/// its place.
fn close_up<'h>(
    mc: &mut Mutation<'h>,
    bindings: Value<'h>,
    rank: &[Option<usize>],
    size: usize,
) -> Option<Value<'h>> {
    if !(bindings.is_object() && mc.header(bindings).object_type == ObjectType::Vector) {
        return None;
    }
    let length = mc.header(bindings).slots;
    for i in 0..length {
        let v = mc.slot(bindings, i);
        match rank.get(i).copied().flatten() {
            Some(j) if j == i => {}
            Some(j) => {
                mc.set_slot(bindings, j, v);
                mc.set_slot(bindings, i, Value::NO_CELL);
            }
            None if v != Value::NO_CELL => mc.set_slot(bindings, i, Value::NO_CELL),
            None => {}
        }
    }
    if length <= size || !mc.fits(size) {
        return None;
    }
    let cut = mc.alloc_vector(size);
    for i in 0..size {
        let v = mc.slot(bindings, i);
        mc.set_slot(cut, i, v);
    }
    Some(cut)
}
