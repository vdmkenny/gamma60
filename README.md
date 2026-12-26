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
the programme as it stands in core, and a lamp for each check that can stop the
machine. In the middle are the printer's paper, the typewriter, and eight lamps for each
of eight programmes. On the right is what each unit is doing, when it worked, and its
address registers. Below, core and those registers can be read and changed while the
machine is stopped, and there are six switches that a programme can test. Point at
anything and the line at the bottom says what it is.

INTERVENTION starts a programme at the address on the keys, also while another one runs.
`examples/lamps.g60` shows the lamps, and goes round while switch 1 is set.

To stop at a certain place, press its line in the programme and choose KEYED ADDRESS.
What is Bull's and what is ours is under `desk-appearance` in the register.

### The typewriter and paper tape

    zig-out/bin/gamma60-desk examples/addition.g60

A programme can type to the operator and read what the operator types. While it waits
for an order, a green lamp shows how much it wants, and the keyboard types: end the
order with RETURN. At other times press the paper to type.

PUNCH records every line on paper tape. PUNCHED TO READER puts that tape in the
reader, where READER lets it answer in your place, so orders can be prepared before a
run. `--reader FILE` loads a text file as a tape, and `--punch FILE` keeps what was
punched. Without the desk, `gamma60 run --reader FILE` answers a programme too.

### Starting from nothing

    gamma60 punch examples/addition.g60 > addition.tape
    zig-out/bin/gamma60-desk --reader addition.tape

Without a programme the machine is switched off and empty. It starts as the prototype
did in 1960: with a small programme, set on the keys, that reads a larger one from the
desk's paper tape.

1. Press SUPPLIES, then CLOCK.
2. Set each address and word of `gamma60 list examples/loader.g60` on the keys under
   CORE, and press WRITE. The list gives words in octal, one digit for each group of
   three keys. Word 1 is blank and can be left out.
3. Press READER, set address 0 and press INTERVENTION.

The tape comes in at 10 characters a second, so this one takes 41 seconds. It then
starts by itself.

### Languages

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
| Desk: lamps, keys, switches, step modes, registers, switching on, operator's intervention, typewriter with paper tape | done; its directives are ours, as no source prints them |
| Cards, paper tape units | not started |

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
    src/media/      tapes and their files, paper, paper tape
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
