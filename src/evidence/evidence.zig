//! Where the emulated behaviour comes from: a bibliography, and a register of
//! every point the sources contradict, leave to inference or do not print.
//!
//! Comments elsewhere cite sources by key and page in square brackets, and
//! entries by name in backquotes and parentheses. `zig build check` verifies both.

const std = @import("std");

/// Citation keys. Adding one without a bibliography entry does not compile.
pub const Source = enum {
    cours,
    instructions_fr,
    manual_1961,
    davous,
    preliminary,
    dreyfus_ejcc,
    dreyfus_wjcc,
    navy_1958,
    adp_1957,
    bosset,
    poyen,
    datamation_1958,
    patent_1957_transfers,
    patent_1957_lengths,
    patent_1957_chains,
    patent_1959,
    patent_1959_transcoder,
    computers_automation_1960,
    revue_bull_1962,
    photographs,
    bataille,
    maitre,
    tumlin,
    simh_magtape,
    natan,
};

pub const Reference = struct {
    title: []const u8,
    authors: []const u8,
    year: []const u8,
    published: []const u8,
    location: []const u8,
    /// How far the source is trusted, and for what.
    weight: []const u8,
};

/// A source that is known to exist but has not been read.
pub const Lead = struct {
    title: []const u8,
    authors: []const u8,
    year: []const u8,
    published: []const u8,
    /// Where a copy is or may be found, and where the work is mentioned.
    location: []const u8,
};

pub const Citation = struct { source: Source, pages: []const u8 };

pub const Entry = struct {
    id: []const u8,
    subject: []const u8,
    basis: Basis,
    /// What the emulator does.
    choice: []const u8,
    reason: []const u8,
    citations: []const Citation,

    pub const Basis = enum {
        /// Sources disagree and the weightier one was followed.
        contradiction,
        /// Follows from what the sources print, but none states it.
        inference,
        /// No source found. The value is ours and may be wrong.
        unknown,
    };
};

pub const bibliography: std.EnumArray(Source, Reference) = .init(@import("bibliography.zon"));
pub const leads: []const Lead = @import("leads.zon");
pub const register: []const Entry = @import("register.zon");

pub fn writeBibliography(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll("# Bibliography\n\nGenerated from `src/evidence/bibliography.zon` by `zig build docs`.\n");
    var references = bibliography;
    var iterator = references.iterator();
    while (iterator.next()) |item| {
        const reference = item.value.*;
        try writer.print("\n## `{t}`\n\n{s}. *{s}*. {s}. {s}.\n\n- Where: {s}\n- Weight: {s}\n", .{
            item.key,       reference.authors,  reference.title,  reference.published,
            reference.year, reference.location, reference.weight,
        });
    }
    try writer.writeAll("\n## Not read yet\n\nGenerated from `src/evidence/leads.zon`. Nothing in the emulator rests on these.\n\n");
    for (leads) |lead| try writer.print("- {s}. *{s}*. {s}, {s}. {s}.\n", .{ lead.authors, lead.title, lead.published, lead.year, lead.location });
}

pub fn writeRegister(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll("# Contradictions, inferences and unknowns\n\nGenerated from `src/evidence/register.zon` by `zig build docs`.\n");
    inline for (comptime std.enums.values(Entry.Basis)) |basis| {
        try writer.print("\n## {s}\n", .{switch (basis) {
            .contradiction => "Contradictions, decided by weight of evidence",
            .inference => "Inferences",
            .unknown => "Unknowns: our own choices",
        }});
        for (register) |entry| if (entry.basis == basis) try writeEntry(writer, entry);
    }
}

fn writeEntry(writer: *std.Io.Writer, entry: Entry) std.Io.Writer.Error!void {
    try writer.print("\n### `{s}`: {s}\n\n**Emulator:** {s}\n\n{s}\n", .{ entry.id, entry.subject, entry.choice, entry.reason });
    if (entry.citations.len == 0) return;
    try writer.writeAll("\nSources:");
    for (entry.citations, 0..) |citation, index| {
        try writer.print("{s} `{t}` {s}", .{ if (index == 0) "" else ";", citation.source, citation.pages });
    }
    try writer.writeAll("\n");
}

test "register entries have unique names, and only unknowns lack a source" {
    for (register, 0..) |entry, index| {
        try std.testing.expect(entry.basis == .unknown or entry.citations.len > 0);
        for (register[index + 1 ..]) |other| {
            try std.testing.expect(!std.mem.eql(u8, entry.id, other.id));
        }
    }
}
