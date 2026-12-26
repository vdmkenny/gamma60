# gamma60

An emulator of the Bull Gamma 60 (1960), a mainframe whose arithmetic unit, logic
unit, comparator, drums and tapes each ran on their own and shared one core store.
Written in Zig from Bull's own documents, without using code or tables from any
other emulator.

## Use

Needs Zig 0.17.1.

    zig build                                      build zig-out/bin/gamma60
    zig build test                                 run the tests
    zig build check                                check formatting and citations
    zig build docs                                 rewrite the two generated documents

    gamma60 run --trace examples/invoice.g60       run a code B program
    gamma60 list examples/invoice.g60              show it in code A
    gamma60 help                                   all options

`examples/invoice_line.g60` multiplies a quantity by a price and lays out a line for
the printer with the transcoder.

`examples/sort.g60` prints ten towns, puts them in alphabetical order with the
comparator, and prints them again.

## The desk

    zig build -Ddesk
    zig-out/bin/gamma60-desk examples/invoice.g60

![The operator's desk](docs/images/desk.png)

The operator's desk in a window, in the style of the real ones. Press START to run,
or STEP for one instruction at a time (Space and S on the keyboard). On the left is
the programme as it stands in core, in the middle the printer's paper, on the right
what each unit is doing and when it worked. Below, core can be read and changed. Point
at anything and the line at the bottom says what it is.

To stop at a certain place, press its line in the programme and choose KEYED ADDRESS.
What is Bull's and what is ours is under `desk-appearance` in the register.

It speaks English and French (`--language fr`, or the buttons at the bottom right).
The texts are in `src/desk/window/text/`; to add a language, copy one, translate it
and add it to `language.zig`. A missing text does not compile.

It is a separate program because it needs Dear ImGui and GLFW. Zig
fetches and builds both.

## The printer

    gamma60 run examples/invoice_list.g60

What a program prints follows the first line of the output, or goes to a file with
`--paper FILE`. On the desk it appears on the paper. A printer that calls the operator
holds the next line until START is pressed below its paper.

## Tapes

    gamma60 run --tape 5=copy.tap examples/tape_copy.g60

puts the file `copy.tap` on drive 5. A file that does not exist is a new tape. Tapes
that were recorded on are written back when the program ends or the desk is closed;
killing the desk loses them. `--protect 5` forbids recording on the drive.

The files are in SIMH's tape format, three bytes to a word (`tape-file` in the
register). On the desk, the lamp beside a drive's number shows that it calls the
operator, green after a normal end and red after trouble. Its button stands for
shutting the drive's door, which lets waiting work go on.

## Machines

`--machine` takes a ZON file, for example a smaller machine without a logic unit:

    .{ .blocks = 2, .elements = .{ .{ .kind = .arit }, .{ .kind = .comp }, .{ .kind = .tamb, .index = 1 } } }

## What works

| Part | State |
|---|---|
| Core store with check digits, Data Distributor with priorities | done |
| Program Distributor: cuts, recall chains, SIMU, joins, virtual elements, all 20 central directives | done |
| Arithmetic unit, logic unit, comparator, drum | done |
| Transcoder: Bull cards, printed lines, processing and storage forms | done; no paper tape or IBM cards |
| Printer, on the desk and as text | done; one paper drive |
| Magnetic tape: selectors as double elements, continuous running, 48 drives, tape files | done |
| Code B assembler and lister | done for the units above |
| Desk: lamps, keys, step modes, faults | done; the operator cannot type orders yet |
| Cards, paper tape | not started |

Bull's worked examples run as tests in `src/worked_examples.zig`: plates 2 to 5
register by register, and the printed times of the logic unit and comparator, and the course's program for
reading tape without stopping between blocks, and its punched card, which must leave
the transcoder's output index on bit 13.

## How far to trust it

Every contradiction between sources, every inference and every unknown is in
[docs/REGISTER.md](docs/REGISTER.md), with the choice made and why. The largest
unknown: no source found prints the operation codes of code A. The emulator uses
its own, so it runs programs in code B but could not yet run an original tape.

Comments cite sources by key and page. The keys, and how much weight each source
was given, are in [docs/BIBLIOGRAPHY.md](docs/BIBLIOGRAPHY.md).

## Layout

    src/word/       the 24-bit word, decimal numbers, instruction layouts
    src/central/    core store, the two distributors, recall chains, events
    src/units/      one file per unit, and port.zig, the interface they share
    src/media/      tapes and their files
    src/code_b/     assembler and lister
    src/desk/       what the operator can do, and the window that shows it
    src/evidence/   bibliography and register, as data
    src/machine.zig joins the parts and keeps time

A unit knows only `port.zig`: it receives a directive, words and elapsed delays,
and answers with transfers, delays and an end. To add one, write the unit, then
add it to `Unit` in `machine.zig` and its directives to `src/code_b/`.

The Program Distributor runs each instruction as a transaction that is repeated
when a word it needed arrives; `src/central/journal.zig` explains why.

## Licence

BSD 3-Clause. The desk embeds the fonts Barlow Condensed and Courier Prime, under
the SIL Open Font License; their licences are beside them. zig-clap, zgui, zglfw and
zopengl (MIT) are fetched by the build.
