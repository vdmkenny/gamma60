# gamma60

An emulator of the Bull Gamma 60, a French mainframe of 1960. Its arithmetic unit, logic
unit, comparator, drums, tapes, card units and printer each ran on their own and shared
one core store, so one programme could keep several of them busy at once.

It is written in Zig from Bull's own documents, without code or tables from any other
emulator. It runs programmes in code B, Bull's symbolic code, from the command line or
at an operator's desk on the screen.

![The operator's desk during a stock update](docs/images/desk.png)

## Start

It needs [Zig](https://ziglang.org/download/) 0.17.1, which fetches the libraries.

    zig build -Ddesk
    zig-out/bin/gamma60 run examples/sort.g60
    zig-out/bin/gamma60-desk examples/invoice_list.g60

The first line builds both programs; without `-Ddesk` it builds only the command line.
The second runs an example and shows what it prints. The third opens the desk: press
START. Below, `gamma60` stands for `zig-out/bin/gamma60`.

    gamma60 run --trace examples/invoice.g60       show each instruction as it runs
    gamma60 list examples/invoice.g60              show the programme in code A
    gamma60 help                                   all options

It is developed on macOS. The command line also builds for Linux and Windows, but has not
been tried there.

## Examples

Each file in `examples/` starts with what it does, and which tapes or cards it needs.

| Programme | What it shows |
|---|---|
| `sort` | the comparator: ten towns put in alphabetical order |
| `invoice` | arithmetic while the drum is read, then a join |
| `invoice_line`, `invoice_list` | the transcoder laying out lines, and the printer |
| `addition`, `lamps` | the desk: typewriter, lamps and switches |
| `loader` | starting an empty machine from its keys |
| `card_punch`, `card_list` | the card units |
| `tape_copy` | magnetic tape |
| `tape_punch`, `tape_list`, `tape_zones` | paper tape |
| `stock_master`, `stock_update` | all of it together |

### Units at work together

    gamma60 run --tape 5=stock.tap examples/stock_master.g60
    gamma60 run --tape 5=stock.tap --tape 6=new.tap --cards examples/stock_moves.crd examples/stock_update.g60

The first records a master file of ten items of stock on tape. The second brings it up to
date from cards, writes the new file on another tape and prints a report. It is four kinds
of sequence that run at once. While one computes an item, another writes the item before
it and reads the one after, a third reads and checks cards, and a fourth prints. They hand
each other buffers and wait for each other at virtual elements, with `PROT` and `LIBE`.

The units work for 7.8 seconds in all, and the machine is done in 4.2. On the desk, UNITS
shows how they overlap.

## The desk

    zig-out/bin/gamma60-desk examples/invoice.g60

The operator's desk in a window, in the style of the real ones. It takes the same
options for tapes and cards as `gamma60 run`. Press START to run, or STEP for one
instruction at a time (Space and S on the keyboard). On the left is the programme as it
stands in core, and a lamp for each check that can stop the machine. In the middle are
the printer's paper, the typewriter, and eight lamps for each of eight programmes. On
the right is what each unit is doing, when it worked, and its address registers. Below,
core and those registers can be read and changed while the machine is stopped, and there
are six switches that a programme can test. Point at anything and the line at the bottom
says what it is.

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

`--second-paper 61` loads the printer's second drive with paper that begins at column
61 of the line; at column 1 it lies over the first. `SDF` moves it. It is printed after
the first, and on the desk 2ND PAPER shows it.

## Cards

    gamma60 run --stacker stock.crd examples/card_punch.g60
    gamma60 run --cards stock.crd examples/card_list.g60

The first punches three items of stock into blank cards, the second reads them back and
prints them. Both check each card at the next pair of brushes, as Bull's manual advises.
`--cards` fills the magazine, with the End of file button pressed, and `--stacker` keeps
the cards that have left the track. Those sent to a pocket go to `stock.crd.1` and
`stock.crd.2`. A deck is a text file with one card a line; `src/media/card.zig` explains
how columns that are no character are written.

`LECT 1` and `PECT 1` call the same reader-punch. On the desk its lamp and counts stand
above the drives, and pressing its name answers a call.

## Tapes

    gamma60 run --tape 5=copy.tap examples/tape_copy.g60

puts the file `copy.tap` on drive 5. A file that does not exist is a new tape. Tapes
that were recorded on are written back when the program ends or the desk is closed;
killing the desk loses them. `--protect 5` forbids recording on the drive.

The files are in SIMH's tape format, three bytes to a word (`tape-file` in the
register). On the desk, the lamp beside a drive's number shows that it calls the
operator, green after a normal end and red after trouble. Its button stands for
shutting the drive's door, which lets waiting work go on.

## Paper tape

    gamma60 run --peba stock.ptp examples/tape_punch.g60
    gamma60 run --leba stock.ptp examples/tape_list.g60

The first punches three items of stock, the second reads them back through the
transcoder and prints them. `--leba` puts a file in the reader and `--peba` keeps what
the punch made, one byte for each row of holes. `--channels 5` sets the reader to
narrower tape, which has no parity to check. This is not the desk's own paper tape,
which is a text file.

    gamma60 run --leba stock.ptp examples/tape_zones.g60

lists the same tape from two short zones of core that are filled in turn. The
transcoder's restart datum takes it from one to the other in the middle of a word.

Bull's machine had no fixed code for paper tape: the programme loads a table into the
transcoder. `.mic` writes such a table, and `src/code_b/matrix_table.zig` explains its
cells. On the desk the two units stand above the drives, with a lamp for calls; pressing
a unit's name answers.

## Machines

`--machine` takes a ZON file, for example a smaller machine without a logic unit:

    .{ .blocks = 2, .elements = .{ .{ .kind = .arit }, .{ .kind = .comp }, .{ .kind = .tamb, .index = 1 } } }

## What works

| Part | State |
|---|---|
| Core store with check digits, Data Distributor with priorities | done |
| Program Distributor: cuts, recall chains, SIMU, joins, virtual elements, all 20 central directives | done |
| Arithmetic unit, logic unit, comparator, drum | done |
| Transcoder: Bull cards, paper tape, printed lines, processing and storage forms, restart datum | done; no IBM cards, whose code no source prints |
| Paper tape reader and punch | done; what they report to the programme is ours |
| Printer with two paper drives, on the desk and as text | done |
| Card reader and reader-punch, decks as text | done; they never jam or fill up |
| Magnetic tape: selectors as double elements, continuous running, 48 drives, tape files | done |
| Code B assembler and lister | done for the units above |
| Desk: lamps, keys, switches, step modes, registers, switching on, operator's intervention, typewriter with paper tape | done; its directives are ours, as no source prints them |

### Not built

Three things are known to have existed, but the sources found so far say too little to
build them:

- **The incident programme.** A fault in the machine could start a programme that tried
  to repair it, or stop only the work that depended on it. Here every such fault stops
  the run. Missing: where that programme started, and how it learned what went wrong
  (`central-faults` in the register).
- **AP3**, the language for scientific work. Only a summary of half a page was found
  (`poyen` in the bibliography). Missing: its grammar, or a programme written in it.
- **Codes C and D**, which joined subprogrammes written apart in code B into one
  programme and gave it its last values, such as the number of a tape drive. Here a
  programme is a single file in code B. Missing: how either was written. Bull's manual of
  1961 refers to a "programming brochure" for code C, and no copy has been found
  (`codes-c-and-d` in the register).

If you know of a document that has any of these, please open an issue.

## How far to trust it

Every contradiction between sources, every inference and every unknown is in
[docs/REGISTER.md](docs/REGISTER.md), with the choice made and why. The largest
unknown: no source found prints the operation codes of code A. The emulator uses
its own, so it runs programs in code B but could not yet run an original tape.

Comments cite sources by key and page. The keys, and how much weight each source
was given, are in [docs/BIBLIOGRAPHY.md](docs/BIBLIOGRAPHY.md).

## Working on it

    zig build test                                 run the tests
    zig build check                                check formatting and citations
    zig build docs                                 rewrite the two documents in docs/

The tests include Bull's own worked examples: plates 2 to 5 of the programming course and
the four waiting sequences in a designer's paper of 1959, followed register by register;
the printed times of the logic unit and the comparator; a programme that reads tape
without stopping between blocks; and a punched card. The share of the core store that
the printer, card reader, tapes and drum take is compared with that paper's table.

### Layout

    src/word/       the 24-bit word, decimal numbers, instruction layouts
    src/central/    core store, the two distributors, recall chains, events
    src/units/      one file per unit; port.zig, the interface they share; and
                    catalogue.zig, the list of them all
    src/media/      tapes and their files, paper, cards, paper tape
    src/code_b/     assembler, lister and the programming sheet
    src/desk/       what the operator can do, and the window that shows it
    src/evidence/   bibliography and register, as data
    src/tests/      Bull's examples, run on a whole machine
    src/machine.zig joins the parts and keeps time

Each unit is a device of its own. It knows only `port.zig`: it receives a directive,
words and elapsed delays, and answers with transfers, delays and an end. Its
directives in code B and what the operator loads into it are in its own file too.
`catalogue.zig` lists the units and gives them their element numbers and priorities;
the machine, the distributors, the assembler and the lister work from there. To add a
unit, write it, add it to that file, and name it in the configuration of a machine.

The Program Distributor runs each instruction as a transaction that is repeated
when a word it needed arrives; `src/central/journal.zig` explains why.

## Licence

BSD 3-Clause. The desk contains the fonts Barlow Condensed and Courier Prime, under the
SIL Open Font License; their licences are beside them in `src/desk/window/fonts/`.

The build fetches these libraries, which are not in this repository: zig-clap, zgui,
zglfw, zopengl, system_sdk and Dear ImGui under the MIT licence, and GLFW under the zlib
licence.
