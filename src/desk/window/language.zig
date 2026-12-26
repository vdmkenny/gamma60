//! Everything the desk says, in each language. A text missing from a language
//! does not compile. The English terms are those of the 1961 manual and the
//! French ones those of the course; code B stays as Bull wrote it.

const std = @import("std");
const gamma60 = @import("gamma60");
const Kind = gamma60.catalogue.Kind;
const Machine = gamma60.machine.Machine;
const Code = gamma60.desk.Code;

pub const Language = enum {
    en,
    fr,

    pub fn text(self: Language) *const Text {
        return switch (self) {
            .en => &english,
            .fr => &french,
        };
    }

    pub fn name(self: Language) []const u8 {
        return switch (self) {
            .en => "ENGLISH",
            .fr => "FRANÇAIS",
        };
    }
};

/// Reasons for which the central unit stops.
pub const Fault = enum {
    check_digit,
    address,
    code,
    element,
    directive,
    request,
    busy,
    other,

    /// The checkers that have a lamp.
    pub const checked = [_]Fault{ .check_digit, .address, .code, .element, .directive, .request, .busy };

    pub fn of(err: Machine.Error) Fault {
        return switch (err) {
            error.CheckFailure => .check_digit,
            error.AddressOutOfRange => .address,
            error.UnassignedCode => .code,
            error.UnknownElement => .element,
            error.StrayDirective => .directive,
            error.RequestWithoutAddress => .request,
            error.ElementBusy => .busy,
            error.Suspended, error.TooManyTransfers, error.OutOfMemory => .other,
        };
    }
};

/// What the line at the bottom explains when it is pointed at.
pub const Hint = enum {
    none,
    start,
    halt,
    step,
    clear,
    each_cycle,
    each_complete_instruction,
    at_address,
    at_instruction,
    program,
    follow,
    page,
    printer,
    printer_start,
    second_paper,
    units,
    memory,
    address_keys,
    word_keys,
    read,
    write,
    distributor,
    drives,
    drive,
    paper_tape,
    cards,
    speed,
    language,
    power,
    supplies,
    clock,
    switch_off,
    checks,
    registers,
    typewriter,
    punch,
    reader,
    transfer,
    programme_lamps,
    intervention,
    switches,
};

fn PerValue(comptime Enum: type) type {
    return std.enums.EnumFieldStruct(Enum, []const u8, null);
}

pub const Text = struct {
    // Control bar.
    start: []const u8,
    halt: []const u8,
    step: []const u8,
    clear: []const u8,
    running: []const u8,
    halted: []const u8,
    ready: []const u8,
    at_rest: []const u8,
    incident: []const u8,
    at: []const u8,
    nothing_left: []const u8,
    start_again: []const u8,
    waits_printer: []const u8,
    waits_drive: []const u8,
    waits_paper_tape: []const u8,
    waits_cards: []const u8,
    refused_read: []const u8,
    refused_write: []const u8,
    stop_after: []const u8,
    each_cycle: []const u8,
    each_complete_instruction: []const u8,
    at_address: []const u8,
    at_instruction: []const u8,
    faults: PerValue(Fault),
    waiting: []const u8,
    waits_typewriter: []const u8,
    off: []const u8,
    needs_supplies: []const u8,
    needs_clock: []const u8,
    needs_programme: []const u8,
    power: []const u8,
    supplies: []const u8,
    clock: []const u8,
    switch_off: []const u8,

    // Plates.
    program: []const u8,
    page_back: []const u8,
    page_on: []const u8,
    follow: []const u8,
    printer: []const u8,
    nothing_printed: []const u8,
    no_printer: []const u8,
    printer_calls: []const u8,
    printer_start: []const u8,
    second_paper: []const u8,
    units: []const u8,
    elements: PerValue(Kind),
    free: []const u8,
    waits: []const u8,
    works: []const u8,
    marks: []const u8,
    memory: []const u8,
    address: []const u8,
    word: []const u8,
    read: []const u8,
    write: []const u8,
    distributor: []const u8,
    current_address: []const u8,
    serving: []const u8,
    return_address: []const u8,
    recall: []const u8,
    nobody: []const u8,
    checks: []const u8,
    checkers: PerValue(Fault),
    unit_incident: []const u8,
    registers: []const u8,
    next_instruction: []const u8,
    register: []const u8,
    typewriter: []const u8,
    no_typewriter: []const u8,
    /// What an order may be written in, after the number of characters.
    order: PerValue(Code),
    punch: []const u8,
    reader: []const u8,
    transfer: []const u8,
    programme_lamps: []const u8,
    intervention: []const u8,
    switches: []const u8,
    tape_state: []const u8,
    tape_drives: []const u8,
    no_tapes: []const u8,
    tape_punched: []const u8,
    cards_to_read: []const u8,
    cards_stacked: []const u8,
    cards_in_pockets: []const u8,
    speed: []const u8,
    hints: PerValue(Hint),
};

const english: Text = @import("text/en.zon");
const french: Text = @import("text/fr.zon");

/// The text of one value of an enumeration.
pub fn of(texts: anytype, value: anytype) []const u8 {
    return switch (value) {
        inline else => |tag| @field(texts, @tagName(tag)),
    };
}
