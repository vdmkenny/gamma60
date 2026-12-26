//! An emulator of the Bull Gamma 60 (1960), built from Bull's own documents.
//!
//! Comments cite sources as [key page]; the keys are in docs/BIBLIOGRAPHY.md.
//! A name in backquotes and parentheses, as in (`core-cycle`), points to an entry
//! of docs/REGISTER.md: a contradiction, an inference or an unknown.

pub const catena = @import("word/catena.zig");
pub const paper = @import("media/paper.zig");
pub const paper_tape = @import("media/paper_tape.zig");
pub const punched_tape = @import("media/punched_tape.zig");
pub const catalogue = @import("units/catalogue.zig");
pub const card_unit = @import("units/card_unit.zig");
pub const paper_tape_units = @import("units/paper_tape.zig");
pub const typescript = @import("media/typescript.zig");
pub const tape = @import("media/tape.zig");
pub const port = @import("units/port.zig");
pub const desk = @import("units/desk.zig");
pub const printer = @import("units/printer.zig");
pub const tape_drive = @import("units/tape_drive.zig");
pub const tape_file = @import("media/tape_file.zig");
pub const character = @import("word/character.zig");
pub const card = @import("media/card.zig");
pub const decimal = @import("word/decimal.zig");
pub const instruction = @import("word/instruction.zig");
pub const element = @import("central/element.zig");
pub const timing = @import("central/timing.zig");
pub const program_distributor = @import("central/program_distributor.zig");
pub const machine = @import("machine.zig");
pub const assembler = @import("code_b/assembler.zig");
pub const listing = @import("code_b/listing.zig");
pub const control = @import("desk/control.zig");
pub const evidence = @import("evidence/evidence.zig");

test {
    _ = catena;
    _ = paper_tape;
    _ = punched_tape;
    _ = paper_tape_units;
    _ = card_unit;
    _ = desk;
    _ = character;
    _ = card;
    _ = @import("units/cliche.zig");
    _ = @import("units/translation.zig");
    _ = @import("units/transcoder.zig");
    _ = decimal;
    _ = instruction;
    _ = catalogue;
    _ = @import("code_b/sheet.zig");
    _ = program_distributor;
    _ = machine;
    _ = assembler;
    _ = listing;
    _ = @import("code_b/matrix_table.zig");
    _ = control;
    _ = evidence;
    _ = @import("central/core_store.zig");
    _ = @import("central/data_distributor.zig");
    _ = @import("central/event_queue.zig");
    _ = @import("central/recall_chain.zig");
    _ = @import("units/arithmetic.zig");
    _ = @import("units/comparator.zig");
    _ = @import("units/drum.zig");
    _ = @import("units/logic.zig");
    _ = @import("units/tape_selector.zig");
    _ = tape;
    _ = paper;
    _ = printer;
    _ = tape_drive;
    _ = tape_file;
    _ = @import("tests/central.zig");
    _ = @import("tests/calculation.zig");
    _ = @import("tests/magnetic_tape.zig");
    _ = @import("tests/transcoder.zig");
    _ = @import("tests/printer.zig");
    _ = @import("tests/paper_tape.zig");
    _ = @import("tests/cards.zig");
    _ = @import("tests/core_share.zig");
    _ = @import("units/code_matrix.zig");
}
