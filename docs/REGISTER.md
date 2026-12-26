# Contradictions, inferences and unknowns

Generated from `src/evidence/register.zon` by `zig build docs`.

## Contradictions, decided by weight of evidence

### `core-cycle`: length of a core cycle

**Emulator:** 10 microseconds.

The course, the preliminary description and Dreyfus (1958) print 11. The 1961 manual, Davous and Bataille print 10, and Davous derives it from a 100 kHz clock. The 1960-61 sources describe the machine as delivered.

Sources: `manual_1961` p.23; `davous` p.17; `cours` p.5; `preliminary` p.10; `dreyfus_ejcc` p.4; `bataille` p.5

### `check-digit`: how the three check bits are formed

**Emulator:** One parity bit over the upper 9 bits, 1 when the count of ones is even, and the remainder by 3 of the lower 15.

The course, the preliminary description and the 1958 newsletter give one remainder by 7. The 1961 manual gives the split digit and explains why it was adopted. Davous describes a double digit for each word and defines the parity. Which of the three stored bits is which is not printed and has no effect.

Sources: `manual_1961` p.26; `davous` p.3; `cours` p.11; `preliminary` p.19; `navy_1958` Gamma 60 article

### `arithmetic-times`: duration of arithmetic instructions

**Emulator:** 200 microseconds to add, 350 to multiply, 550 to divide, 150 to compare, as fixed averages from request to request. Operations with no printed time take as long as an addition.

The course prints 100, 300 and 600. The 1961 manual is later, is the only one to time a comparison, and goes with the 10 microsecond cycle. Bull says real times vary with the operands, but no source gives the formula.

Sources: `manual_1961` p.36; `cours` p.66-67

### `priority-order`: order of the priority circuits

**Emulator:** Card reader, card punch, printer, paper tape, drum, tape selector, arithmetic, transcoder, logic, comparator. The same order serves data and instruction requests, and ties go to the lower number.

The 1958 newsletter prints the only full order, without the transcoder and paper tape. The course and the 1961 manual confirm that the drum precedes arithmetic, and the course that a card reader precedes the comparator. Maitre (1997) lists classes in the opposite order as decreasing priority; a recollection does not outweigh three period sources. Bull's patent of 1957 gives the reason for such an order: fast electronic units rank low because they would fill the channels, and tapes may rank high because a missed word is hard to recover. It ranks the Program Distributor below every element, but the course puts an element's instructions ahead of the data of less urgent ones, and it is followed. Maitre says that the desk could interrupt with priority. Davous puts it in class 0 with the logic unit, so it stands just before that unit. The places of the transcoder, paper tape and the desk, the shared order and the tie rule are assumptions.

Sources: `navy_1958` Gamma 60 article; `cours` p.4-6; `manual_1961` p.24; `davous` p.3-4, p.8; `maitre` software page; `patent_1957_transfers` description of figure 1

### `comparison-start`: time a comparison takes before its first word

**Emulator:** 5 cycles, then 3 or 5 a word.

The course prints this and shows it cycle by cycle, so one word takes 80 us, or 100 against two bounds. Revue Bull gives at most 70 and 90 us, one cycle less, perhaps without the cycle that receives the directive. Both give the same time for each further word, and the same 50 us for a transfer.

Sources: `cours` p.76, p.78; `revue_bull_1962` comparateur général

### `drum-speed`: speed of the drum

**Emulator:** One turn in 20 ms, 3,000 turns a minute.

The course, the 1961 manual and Dreyfus give 20 ms. Davous gives 2,975 turns a minute, or 20.17 ms, which looks like the measured speed of a motor rated at 3,000. The difference is below 1%.

Sources: `cours` p.152-153; `manual_1961` p.24; `dreyfus_ejcc` p.4; `davous` p.21

### `join-count`: where code B writes the number of extra calls of a join

**Emulator:** In C.C. of the cut. A number in X of the following blank word is also accepted and moved into the cut.

The course uses the blank word and keeps C.C. for the A and B kinds of cut. The later tables and the 1961 manual use C.C. The two notations cannot be confused, and both give the same code A.

Sources: `instructions_fr` p.1; `manual_1961` p.31; `cours` p.52

### `release-name`: code B name of the release of a virtual element

**Emulator:** LIBE, with LIDE accepted.

The course's table prints LIDE; the later tables and the 1961 manual print LIBE.

Sources: `instructions_fr` p.1; `manual_1961` p.30; `cours` p.51

### `recall-registers`: where registers B and C of the recall chains are kept

**Emulator:** In the central unit, so that using them costs no core cycle. Addresses 0 to 127 are ordinary core.

The course calls them registers of each element. Davous says they sit in core at special addresses, and Dreyfus and Bataille say addresses 0 to 127 are reserved without saying for what. Bull's patent of 1957 draws two memories apart from core, with their own selection circuits, and counts them as part of the Program Distributor. Davous is later and carries more weight on circuits, but no source gives the layout: 128 words cannot hold two registers for each of 128 elements at one address per word. If the layout is found, chain operations will take a few cycles more and will change those addresses.

Sources: `cours` p.25-26; `davous` p.7; `dreyfus_ejcc` p.4; `bataille` p.5; `patent_1957_chains` description, memories 63 and 66

### `tape-density`: time for a word on tape

**Emulator:** 190 microseconds.

The course prints 266, for a drive at 15 kHz. The 1961 manual and Davous print 190, for 21 kHz, and describe the machine as delivered. With a gap of 2 cm at 1.9 m/s it gives the manual's average of about 230 for blocks of 250 words.

Sources: `manual_1961` p.13; `davous` p.23; `cours` p.137-139

### `tape-start-time`: time for a tape to start or stop

**Emulator:** 1 ms to stop. Starting costs nothing beyond the gap, because the tape gathers speed inside it.

The course prints 5 ms, again for the 15 kHz drive. Davous gives about 1 ms, with the speed of the drive as delivered. At 1 ms the start and the stop each use about 1 mm of the 20 mm gap.

Sources: `davous` p.23; `cours` p.139

### `protection-mark`: mark for a drive protected against recording

**Emulator:** Mark 16.

The course prints 15 once, in the description of the switch, and 16 twice, in the chapter that lists the marks.

Sources: `cours` p.144, p.150-151

### `sign-codes`: internal codes of the printed signs

**Emulator:** 58 for minus and 59 for plus.

The course prints 46 for minus and 47 for plus. The full table of the 1961 manual has the pound and dollar signs there, and the signs at 58 and 59, with the card codes 9-8-2 and 9-8-3 that the course itself gives them.

Sources: `manual_1961` p.16; `cours` p.84, p.104

## Inferences

### `occupation-mark`: position of the occupation mark of a virtual element

**Emulator:** Position 24, the leftmost.

The course says the first bit of the first image word. Bits are numbered from the right, but position 1 belongs to the address kept in the same word, and plate 4 draws the mark at the left end.

Sources: `cours` p.27, plate 4

### `interpretation-time`: time the Program Distributor takes over an instruction

**Emulator:** One cycle to select a request, three to read, one to decode, and one more to send a directive. Other instructions skip the first and last. A relative address takes one cycle more. Leaving a sequence costs only its core transfers.

The course gives 6 cycles from a request to a usable directive, and 3 from asking for a word to having it. The patent of 1959 has an instruction leave the distributor one cycle after it arrives, and its German version says that working out a relative address holds it for at least one cycle. The course does not say whether its 6 cycles cover that. The split of the other cycles is a guess, and so is every figure for instructions other than directives.

Sources: `cours` p.76, p.120; `patent_1959` p.12, and the description in DE 1192857

### `held-registers`: how a current-address register keeps its value

**Emulator:** It progresses with each word and is put back by the last transfer.

The course says registers without progression do progress and are then brought back. Davous says the element tells the distributor the step and mentions only +1 and -1, which would not bring back a register in one step after four words.

Sources: `cours` p.66; `davous` p.5

### `late-words`: words requested ahead when a comparison stops

**Emulator:** The comparator finishes without waiting and ignores them. Their registers still step.

This gives both the printed time, 5 + 3 cycles a word, and the printed final registers, 3 and 2 past the last pair. Under heavy core traffic a late step could follow the next instruction; no source says what happened then.

Sources: `cours` p.76, p.78

### `output-register`: what RI stores after other words have been sent to core

**Emulator:** The address part of whatever last went through the output register.

RI stores the return address held in RSDP, and the course says all words leaving the distributor pass through RSDP. It also tells programmers to put RI first in a subroutine. Words written by recall chains are assumed not to disturb it.

Sources: `cours` p.14, p.30, p.53

### `qualitative-lifetime`: how long an element keeps its qualitative word

**Emulator:** Until its next directive ends.

The course describes 24 bit stores belonging to the element, sent along with each request. A sequence that takes over an element therefore first sees the marks of the previous one.

Sources: `cours` p.6, p.54

### `register-lines`: how the 128 current-address registers are shared out

**Emulator:** Every element number has four registers.

Davous counts 128 lines in all, too few for four per element number, so the real matrix must map elements to lines. The patent of 1959 confirms it: 128 lines, one or more to an element, four for the arithmetic unit. The mapping is not printed. It would matter only to a program using registers its element does not have.

Sources: `davous` p.16; `cours` p.43; `patent_1959` p.5

### `comparator-marks`: marks 7 to 10 of a one-way comparison

**Emulator:** 7: operand 0 all zeros. 8: operand 0 all ones. 9 and 10: the same for the other operand.

The printed table is damaged at this point. This reading matches its headings and marks 7 and 8 of the two-way comparison.

Sources: `cours` p.77-78

### `two-way-stop`: when a two-way comparison may stop early

**Emulator:** Once the variable differs from both limits and is neither all zeros nor all ones.

The course says it stops on detecting an inequality. Stopping at the first of two would leave the order against the other limit unknown, and with it marks 1 to 6.

Sources: `cours` p.75, p.77-78

### `remainder-sign`: sign of the remainder of a division

**Emulator:** The sign of the dividend, with the remainder normalised.

The course says only that the remainder matches the quotient and that its point cannot be known in advance. With a quotient cut short towards zero, the remainder takes the sign of the dividend.

Sources: `cours` p.70

### `cold-start`: how the machine starts

**Emulator:** An empty machine starts as the prototype did: a few words set on the keys read a programme from the desk's paper tape, and the operator's intervention starts them. The loader in the examples is ours. A programme named on the command line is placed in core directly, and START begins it.

Davous says that the desk's paper tape reader brings in the few words needed when all stores are blank. Maitre tells how it was done early in 1960: small programmes set in binary at the desk, such as one that read the tape. No listing of one was found.

Sources: `davous` p.35; `maitre` software page

### `desk-appearance`: what the desk's lamps and buttons were, and their labels

**Emulator:** Checkers' lamps, keys and switches are at the left, the typewriter with its paper tape and the programmes' lamps in the centre, switching on and the units at the right. Every part of the desk that Davous or Maitre lists is there. The arrangement within the zones is ours, made for use on a screen.

Davous describes three zones and Maitre four, which agree if his fourth, the state of the units, is taken with the switching on. The colour photograph shows eight rows of lamps right of the typewriter, as Maitre says. It also shows a button before each row, a plate of three columns of lamps, and two grids with buttons, whose use no source tells, so they are left out. No label can be read, no drawing was found, and no source describes a dial. Colours follow that photograph, corrected by eye for its magenta cast. The programme listing, the printer's paper, the units' record, the tape plate, CLEAR, the speed and the explanations are additions.

Sources: `davous` p.35; `maitre` software page; `manual_1961` p.47-49; `photographs` both views; `natan` photograph in 2018/2

### `selector-numbers`: element numbers of a tape selector

**Emulator:** Selector n answers to DERU 2n - 1 and DERU 2n. Selectors 1 to 5 serve drives 1 to 24, and 6 to 10 drives 25 to 48.

The course says that the two numbers are consecutive, one odd and one even, and uses 1 and 2 as its example. It prints which drives each selector reaches for one group of five.

Sources: `cours` p.145, p.148

### `transcoder-speed`: time the transcoder takes for a character

**Emulator:** 5 microseconds and the transfers with core, which gives 17 on average for text.

The 1961 manual says that the exact calculation is highly complex and gives 15 to 20 as a fair approximation. The split between the character and the transfers is ours.

Sources: `manual_1961` p.39

### `card-marks`: positions of a card column in the qualitative word

**Emulator:** Row 9 in position 1, down to row 12 in position 12, the order in which the rows are read.

The course gives only the range 1 to 12. Its one example tests row 2 with branch 07. No simple order puts row 2 there: this one puts it at 8, and the reverse at 5.

Sources: `cours` p.89, p.104, p.109

### `card-image`: which bit of a card's image is which column

**Emulator:** The first of each 24 columns is leftmost, in position 24.

The course says which columns and rows go to which word, not to which bit. Characters fill words from the left everywhere else.

Sources: `cours` p.88-89

### `absent-marks`: marks 13 and 14 of the transcoder

**Emulator:** A word is absent if all that was translated in it was spaces or zeros. A zone is absent if that is true of everything since the phase directive.

The course says: null translation between two positioning clichés, or between two phase directives. Null is taken to mean that nothing but blanks came through.

Sources: `cours` p.109

### `printer-cycle`: when in a turn of the drum the printer is free

**Emulator:** A line is printed in the first turn that begins after its 30 words have arrived. The printer asks for its next instruction 31 ms before that turn ends, and the paper moves in the time left.

The sources print 300 turns and 300 lines a minute, so a line takes one turn. They also say that a skip of ten lines costs no turn, and Davous gives the speed of the paper, from which the 31 ms follow. The course says skips under 10 are free and those over 10 are not; 10 itself is taken as free.

Sources: `cours` p.130, p.134; `manual_1961` p.45; `davous` p.27

### `second-paper`: the second paper drive

**Emulator:** SDF counts for the time of the skip, but only the first paper is shown.

The second drive was an option, for two forms side by side or one over the other. Both receive the same line of print.

Sources: `cours` p.130-134; `manual_1961` p.46-47

### `operator-intervention`: what the operator's intervention does to the programmes that run

**Emulator:** A sequence starts at the address on the keys, for no element, once the Program Distributor has finished the sequence it is in and before it answers any element. Other programmes go on. It cannot break into a loop that never leaves the Program Distributor, and after an incident CLEAR must come first.

Dreyfus describes a special cut at the console: set a new first address, press the button, and a new programme starts, also when the machine already runs; the other one may stop. Maitre names the button, says that it first launched the machine and later the supervisor, and that only the desk could interrupt with priority. Neither says at which point it takes effect.

Sources: `dreyfus_wjcc` discussion after the paper; `maitre` software page

### `power-sequence`: steps of switching the machine on and off

**Emulator:** First the supplies, then the clock, for the whole machine. Switching off is a single step that can be taken at any time. Core, drums, tapes and paper keep what they hold, and every register is lost.

Davous says that the desk switches on clocks and supplies in the wanted order, without giving it. A clock needs its supplies. Maitre says that the central unit and the elements were switched separately, which is not emulated. Magnetic cores and surfaces hold without current.

Sources: `davous` p.34-35; `maitre` software page

## Unknowns: our own choices

### `incident-marks`: marks raised by incidents in the arithmetic and logic units

**Emulator:** Position 24 only. The registers keep their previous contents and no result is stored.

The course says position 24 groups the incidents of every element, and lists the detailed positions for the comparator but not for these two units. It says the logic unit gives a meaningless result after an overflowing division.

Sources: `cours` p.71, p.78, p.117

### `code-a-values`: values of the operation fields in code A

**Emulator:** Our own values, in the enumerations of `instruction.zig` and of each unit.

The course prints the position of every field, and the values for the instruction families and the branches, but not for cuts, address instructions, central directives or element directives. No later source found prints them. Programs in code B do not depend on them; an original program in code A would not run until they are replaced.

Sources: `cours` p.33-46; `maitre` technical page

### `element-numbers`: numbers of the elements

**Emulator:** Comparator 2 and drum n at 100 + n, as printed. The others are ours.

Only these two are printed. Programs in code B name elements by family.

Sources: `cours` p.51, plate 2

### `central-faults`: what the central unit does on a fault

**Emulator:** The run stops with an error for a wrong check digit, an address outside core, an undefined code, a cut on an absent element, a directive with no element to receive it, or an element called while it is working.

Davous says an error causes either an automatic retry or a stop with the cause shown on lamps, without saying which faults do which. The left panel of the desk showed the state of every checker in the central unit. The last case needs a misplaced cut of kind B, which the course says must follow a cut of kind A.

Sources: `davous` p.3, p.35; `cours` p.39

### `undefined-codes`: branches 25 to 30 and other unused codes

**Emulator:** Treated as a fault.

The course gives them no meaning.

Sources: `cours` p.42

### `normalised-zero`: normalised form of zero

**Emulator:** Sign plus, exponent 0, mantissa 0. In fixed point it keeps the exponent of that point.

Normalising asks for a first digit other than zero, which zero cannot have. No source mentions the case.

### `exponent-of-s`: exponent of S when that of P is below 10

**Emulator:** 0.

The exponent of S is that of P less 10, but exponents cannot be negative. No source mentions the case.

Sources: `cours` p.62, p.65

### `selector-misuse`: tape directives that make no sense where they are given

**Emulator:** A preparation while the other element is at work, a recording directive after a reading preparation, or the reverse, does nothing and raises mark 24 alone, the mark of the selector's circuits.

The course says only that the first would disturb the transfers under way, and that SAU has no meaning after ECR. No source says what the machine did.

Sources: `cours` p.147, p.149

### `block-length`: recording a block with an impossible length, or with two lengths that differ

**Emulator:** A length outside 16 to 4,095 stops the directive with mark 24 and records nothing. If the two lengths differ the block is recorded but reads as bad.

The limits are printed, not what happens beyond them.

Sources: `cours` p.137, p.142

### `tape-ends`: reading where nothing more is recorded

**Emulator:** The tape runs on until the end is announced, or back to its start, and the directive ends with mark 20.

The course says that mark 20 comes about 5 m before the end. It does not describe reading blank tape.

Sources: `cours` p.139, p.151

### `tape-file`: how a tape is kept in a file

**Emulator:** SIMH's tape format. A block is a record of three bytes a word, leftmost byte first, without pilot or length words; a mark block is a tape mark and an erased stretch an erase gap.

A convention of ours, so that existing tools can read the files. No image of a Gamma 60 tape is known.

Sources: `simh_magtape` record formats

### `transcoder-wiring`: intermediate codes of the wired pretranscoder and post-transcoder

**Emulator:** The internal code of the character, so a table for Bull cards leaves codes as they are. Perforations that are no character raise mark 24.

The course says that the wiring exists and that its code has 6 bits going in and 7 coming out, but prints neither code. The patent of 1959 has the wiring turn 12 positions into 7, and prints no code either. The seventh bit is always 0 here. An original table would need the original wiring.

Sources: `cours` p.88; `patent_1959_transcoder` p.7

### `mic-layout`: how a table in core fills the matrix for the interpretation of codes

**Emulator:** Each word holds two codes of 10 bits, the first in positions 1 to 10 and the second in 11 to 20. Within a code come 7 bits of character, its parity, the parity of its address and the mark of a special function. Parity is 1 when the count of ones is even.

The course prints the order of the ten bits, and the patent of 1959 confirms two codes to an address and the special mark in the tenth position. Neither gives their place in the word or the sense of the parity, which is taken from the check digit of core. A memory whose parities are wrong raises mark 24.

Sources: `cours` p.87, p.91; `davous` p.3; `patent_1959_transcoder` p.7-8

### `certification`: the character that CE puts before the first digit

**Emulator:** An asterisk. None if no zero was suppressed, or if the whole number is zero.

The course says that a certification code is injected before the first significant digit unless the number has its full length, but not which character it is. An asterisk was the usual protection on cheques.

Sources: `cours` p.101

### `transcoder-missing`: parts of the transcoder not emulated

**Emulator:** Paper tape (BPT, TBP), IBM cards (CET, CEM) and the restart datum (RCL with G, FIN with R) are refused by the assembler.

The restart datum and paper tape are described at length and can follow with the paper tape units; the codes of the special functions in the matrix are not printed. No Bull source prints the IBM card code or its pretranscoder.

Sources: `cours` p.91-96, p.105-108

### `skip-limit`: a skip of more than 255 lines

**Emulator:** Nothing is printed and marks 24 and 21 are raised.

The limit is printed. Mark 21 is listed only as skip safety, and this is the likeliest reading.

Sources: `cours` p.134-135

### `sheet-length`: length of a sheet of paper, and place of its control hole

**Emulator:** 66 lines, or 11 inches, with the hole at the first line.

Each customer ordered paper in any length by the half inch, and the hole could be at any level.

Sources: `cours` p.133

### `desk-directives`: directives of the desk as an element

**Emulator:** LIR reads X words from the operator and TAP types X words, both at current address 0. C.C. is empty for characters, N for figures and B for binary. An order may be shorter than asked: text is filled with blanks at the right, figures with zeros at the left. Mark 1 says that nothing was typed. VOY 23 lights lamp 3 of programme 2 and VOY 123 puts it out. COM gives marks 1 to 6 for the switches that are set. Marks 24 and 21 refuse an operand that makes no sense. A key that the code does not have is refused as it is struck.

That the desk is an element with a typewriter, that directives light and put out its 64 lamps, and that programmes test its six switches is all told by Davous and Maitre. The cut is PUPI for Maitre and DESK in the 1961 manual; the French name goes with the other cuts here. No source found prints a directive or a mark, and the manual's instruction tables leave the desk out. LIR with a length is the directive of the paper tape reader. The other names are ours, from taper, voyant and commutateur.

Sources: `davous` p.8, p.35; `maitre` software page; `manual_1961` p.47, p.57, p.62-66; `instructions_fr` p.4

### `desk-codes`: how binary is typed, and the code of the desk's paper tape

**Emulator:** Binary is typed as eight octal digits a word. The paper tape holds the typewriter's characters and line ends, and its file is plain text.

Davous names three codes, pure binary, decimal digits of 4 bits and characters of 6, without saying how binary looked on paper. Octal is how listings here show words. No source gives the code of the desk's own tape.

Sources: `davous` p.35

### `typewriter-line`: length of the typewriter's line

**Emulator:** 72 characters, or 18 words. The carriage returns after each directive and takes no time.

Only the speed, 10 characters a second, is printed. Natan names Remington as its maker but gives no model. 72 is a whole number of words in all three codes.

Sources: `davous` p.35; `natan` 2018/2

### `checker-lamps`: which checkers the desk's incident lamps showed

**Emulator:** A lamp for each fault that stops the emulated central unit, and one that is lit while an element's last marks include an incident.

Davous says that lamps give the state of all the checkers of the central unit, and that they show the word in error and the place. He names two of the checks: check digits, which Maitre also puts on the desk, and the address that core has selected. The other lamps are for faults of the emulator.

Sources: `davous` p.3, p.35; `maitre` software page
