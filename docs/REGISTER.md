# Contradictions, inferences and unknowns

Generated from `src/evidence/register.zon` by `zig build docs`.

## Contradictions, decided by weight of evidence

### `core-cycle`: length of a core cycle

**Emulator:** 10 microseconds.

The course, the preliminary description and Dreyfus (1958) print 11. The 1961 manual, Davous and Bataille print 10, and Davous derives it from a 100 kHz clock. The 1960-61 sources describe the machine as delivered. Bosset printed 10 already for the conference of June 1959; Datamation has 11 a year earlier.

Sources: `bosset` p.349, p.353; `datamation_1958` p.34-39; `manual_1961` p.23; `davous` p.17; `cours` p.5; `preliminary` p.10; `dreyfus_ejcc` p.4; `bataille` p.5

### `check-digit`: how the three check bits are formed

**Emulator:** One parity bit over the upper 9 bits, 1 when the count of ones is even, and the remainder by 3 of the lower 15.

The course, the preliminary description and the 1958 newsletter give one remainder by 7. The 1961 manual gives the split digit and explains why it was adopted. Davous describes a double digit for each word and defines the parity. Which of the three stored bits is which is not printed and has no effect.

Sources: `manual_1961` p.26; `davous` p.3; `cours` p.11; `preliminary` p.19; `navy_1958` Gamma 60 article

### `arithmetic-times`: duration of arithmetic instructions

**Emulator:** 200 microseconds to add, 350 to multiply, 550 to divide, 150 to compare, as fixed averages from request to request. Operations with no printed time take as long as an addition.

The course prints 100, 300 and 600. The 1961 manual is later, times a comparison as well, and goes with the 10 microsecond cycle. Bull says real times vary with the operands, but no source gives the formula. Bosset's table of 1959 has this unit take 0.5 to 0.9 of the core store on average. An operation moves at most six words in single precision, which is 0.6 at the course's 100 microseconds and 0.3 at 200, so the table goes with the faster design. Datamation (1958) prints 50 to subtract or compare, 100 in floating point, and 300 to multiply.

Sources: `bosset` p.350; `datamation_1958` p.34-39; `manual_1961` p.36; `cours` p.66-67

### `priority-order`: order of the priority circuits

**Emulator:** Card reader and reader-punch, printer, paper tape, tape selector, drum, arithmetic, transcoder, logic, comparator, desk. The same order serves data and instruction requests, and ties go to the lower number. The Program Distributor's own transfers come after the data of every element.

Bosset, a designer of the machine, states the rules in 1959: the order is broadly the inverse of speed; tapes nevertheless precede drums, because losing a turn costs less than reading backwards; the units that load the channels most stand near the end; keyboards and typewriters follow, and the central coordinator is last, as a regulator. Bull's patent of 1957 agrees on tapes and on the coordinator. The 1958 newsletter prints the only full order, without the transcoder, paper tape and the desk. It is followed for the rest, but it puts drums before tapes and is second-hand. The course and the 1961 manual confirm that the drum precedes arithmetic. The course also puts instructions for a card reader ahead of the comparator's data; its 11 us cycle dates it before Bosset, so it gives way. Maitre (1997) lists classes in the opposite order as decreasing priority, and says that the desk could interrupt with priority; a recollection does not outweigh period sources. The places of the transcoder and paper tape, the shared order and the tie rule are assumptions.

Sources: `bosset` p.350; `navy_1958` Gamma 60 article; `cours` p.4-6; `manual_1961` p.24; `maitre` software page; `patent_1957_transfers` description of figure 1

### `comparison-start`: time a comparison takes before its first word

**Emulator:** 5 cycles, then 3 or 5 a word.

The course prints this and shows it cycle by cycle, so one word takes 80 us, or 100 against two bounds. Revue Bull gives at most 70 and 90 us, one cycle less, perhaps without the cycle that receives the directive. Both give the same time for each further word, and the same 50 us for a transfer.

Sources: `cours` p.76, p.78; `revue_bull_1962` comparateur général

### `drum-speed`: speed of the drum

**Emulator:** One turn in 20 ms, 3,000 turns a minute.

The course, the 1961 manual and Dreyfus give 20 ms. Davous gives 2,975 turns a minute, or 20.17 ms, which looks like the measured speed of a motor rated at 3,000. The difference is below 1%.

Sources: `cours` p.152-153; `manual_1961` p.24; `dreyfus_ejcc` p.4; `davous` p.21

### `drum-size`: capacity of the drum

**Emulator:** 128 tracks of 200 words, 25,600 in all. A long transfer moves a word every 100 microseconds.

The course, the 1961 manual and Davous agree. Datamation (1958) prints 196,608 figures, which are 32,768 words, and a turn of 22 ms. Bosset's table of 1959 gives the drum 0.125 of the core store, a word every 80 microseconds, which fits 256 words in a turn of about 20 ms. Both seem to describe an earlier design with 256 words a track.

Sources: `cours` p.152-154; `manual_1961` p.12; `davous` p.21; `bosset` p.350; `datamation_1958` p.34-39

### `directive-prefix`: first four bits of an element directive in code A

**Emulator:** 1111 when it has an operand, 1110 when it has none.

The drawings on page 41 of the course print 1111 for both. The errata on its last page correct the second to 1110. One element can have both kinds: a tape selector's preparatory directives name a drive, and those that run the tape have no operand.

Sources: `cours` p.41, p.146-147, p.162 (errata)

### `join-count`: where code B writes the number of extra calls of a join

**Emulator:** In C.C. of the cut. A number in X of the following blank word is also accepted and moved into the cut.

The course uses the blank word and keeps C.C. for the A and B kinds of cut. The later tables and the 1961 manual use C.C. The two notations cannot be confused, and both give the same code A. Bosset has the number in the cut too, and says that an incomplete cut is put back in place, as if the count of arrivals were kept there. The course prints positions 18 and 19 of the blank word for that count, and it is kept there.

Sources: `bosset` p.352; `instructions_fr` p.1; `manual_1961` p.31; `cours` p.52

### `release-name`: code B name of the release of a virtual element

**Emulator:** LIBE, with LIDE accepted.

The course's table prints LIDE; the later tables and the 1961 manual print LIBE.

Sources: `instructions_fr` p.1; `manual_1961` p.30; `cours` p.51

### `recall-registers`: where registers B and C of the recall chains are kept

**Emulator:** In the central unit, so that using them costs no core cycle. Addresses 0 to 127 are ordinary core.

The course calls them registers of each element. Davous says they sit in core at special addresses, Bosset that they are the first addresses of core, set apart, and Dreyfus and Bataille say addresses 0 to 127 are reserved without saying for what. Bull's patent of 1957 draws two memories apart from core, with their own selection circuits, and counts them as part of the Program Distributor. Davous and Bosset carry more weight on circuits, but no source gives the layout: 128 words cannot hold two registers for each of 128 elements at one address per word. If the layout is found, chain operations will take a few cycles more and will change those addresses. Bosset adds that the vital data of the chains can be reached by the central circuits only. That holds here for the registers, but a programme can use addresses 0 to 127.

Sources: `cours` p.25-26; `davous` p.7; `bosset` p.352-353; `dreyfus_ejcc` p.4; `bataille` p.5; `patent_1957_chains` description, memories 63 and 66

### `tape-density`: time for a word on tape

**Emulator:** 190 microseconds.

The course prints 266, for a drive at 15 kHz. The 1961 manual and Davous print 190, for 21 kHz, and describe the machine as delivered. With a gap of 2 cm at 1.9 m/s it gives the manual's average of about 230 for blocks of 250 words. Bosset's table gives a drive 0.0435 of the core store, which is the same 230.

Sources: `bosset` p.350; `manual_1961` p.13; `davous` p.23; `cours` p.137-139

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

### `paper-tape-speed`: speed of the paper tape, and its starts and stops

**Emulator:** The reader passes 300 rows a second and the punch 25, with nothing added at the start or the end of an order.

The speeds are those of the 1961 manual. The other sources print other readers: 200 characters a second (Computers and Automation), 300 or 800 (Revue Bull) and 600 (Datamation, before delivery). All that give the punch say 25. Nothing is printed on starts and stops.

Sources: `computers_automation_1960` p.24-25; `revue_bull_1962` paper tape; `datamation_1958` p.34-39; `manual_1961` p.43, p.45

### `case-codes`: capitals and small letters on the way through the transcoder

**Emulator:** Position 7 of an entry is the category of a character. When it changes, the transcoder adds a code: internal 29 for capitals and figures or 30 for small letters, or, towards tape, the character that the matrix has at 29 or 30. The internal case returns to capitals at the end of a word, that of the tape stays. These codes do not count in the length of a word.

Pages 95 and 96 of the course contradict each other on which of 29 and 30 has the weight 64; the choice follows the names that they give to the codes. The patent puts the category in the tenth position, which the course keeps for special functions. That the added codes do not count follows from their being added by the transcoder, but no source says it.

Sources: `cours` p.88, p.91, p.95-96; `patent_1959_transcoder` p.4

## Inferences

### `occupation-mark`: position of the occupation mark of a virtual element

**Emulator:** Position 24, the leftmost.

The course says the first bit of the first image word. Bits are numbered from the right, but position 1 belongs to the address kept in the same word, and plate 4 draws the mark at the left end. Bosset confirms that the mark is in the first of the two words, and that the programmer chooses where they are.

Sources: `bosset` p.353; `cours` p.27, plate 4

### `interpretation-time`: time the Program Distributor takes over an instruction

**Emulator:** One cycle to select a request, three to read, one to decode, and one more to send a directive. Other instructions skip the first and last. A relative address takes one cycle more. Leaving a sequence costs only its core transfers.

The course gives 6 cycles from a request to a usable directive, and 3 from asking for a word to having it. The patent of 1959 has an instruction leave the distributor one cycle after it arrives, and its German version says that working out a relative address holds it for at least one cycle. The course does not say whether its 6 cycles cover that. Bosset says that a complete instruction usually occupies the central circuits for one or two cycles and at most for some tens of microseconds, which is less than here; the course is followed because it counts cycle by cycle. The split of the other cycles is a guess, and so is every figure for instructions other than directives.

Sources: `cours` p.76, p.120; `patent_1959` p.12, and the description in DE 1192857; `bosset` p.353

### `held-registers`: how a current-address register keeps its value

**Emulator:** It progresses with each word and is put back by the last transfer.

The course says registers without progression do progress and are then brought back. Davous says the element tells the distributor the step and mentions only +1 and -1, which would not bring back a register in one step after four words. Bosset says that the element states with each transfer how the address is to move, and names no limit.

Sources: `bosset` p.350-351; `cours` p.66; `davous` p.5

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

The 1961 manual says that the exact calculation is highly complex and gives 15 to 20 as a fair approximation. The split between the character and the transfers is ours. Bosset's table of 1959 has the transcoder take 0.4 to 0.9 of the core store; text at the manual's speed takes 0.3. The manual is later and is followed, as for the arithmetic unit.

Sources: `bosset` p.350; `manual_1961` p.39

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

### `paper-tape-rows`: a row of holes in core and in a file

**Emulator:** Three rows fill a word, the first in positions 17 to 24. Channel 1 is the lowest position of its eight and channel 8, the parity, the highest. A file has one byte for each row, laid out alike.

The sources print three characters to a word, narrower tape completed to eight positions with blanks, and a parity that makes the holes odd in number, which the patent puts in the eighth channel. They do not print which end of the word comes first; the order is that of characters elsewhere in core. The file is ours.

Sources: `cours` p.79; `manual_1961` p.43-45; `patent_1959_transcoder` p.4

### `paper-tape-call`: what a call from a paper tape unit does

**Emulator:** DMN lights a green lamp and DMI a red one. The next LIR or PBA waits until the operator has answered; other work goes on.

The instruction tables print DMN for a normal request for handling and DMI for an incident, and nothing more. The effect is that of the same calls on the printer and the magnetic tapes.

Sources: `instructions_fr` p.4; `cours` p.135, p.147-148

### `tape-zones`: how the zones of the matrix serve paper tape

**Emulator:** From tape, zones 1 to 4 are quarters with a change between their two halves; 5 and 6 pair quarters 1 with 2 and 3 with 4; 7 and 8 are all 128 memories on either side; 9 changes between those two. Towards tape, 1 to 4 have no change, 5, 6 and 9 choose the side by the case of the letter, and 7 and 8 add it as weight 64. Rows take odd parity in zones 7 to 9. Rows that fill up the last word are blank.

The course prints the zones for reading. For punching it gives the quarter of 5 channels and the use of position 7, and the rest follows the same plan. Zone 9 towards tape is ours.

Sources: `cours` p.93-96

### `tape-word-end`: words on tape longer or shorter than their cliché

**Emulator:** A word of characters is read up to its tabulation, also when the cliché is shorter; what is left over is dropped with mark 24. A decimal tabulation ends such a word too, and counts for the number after it. Tabulation where a number should begin means that the number is absent.

The course says that a tabulation ends the word and that the transcoder fills up the length in the cliché with blanks. It does not treat words that are too long. If no tabulation ever comes, the transcoder reads on.

Sources: `cours` p.92-93

### `stray-cliche`: a cliché code on tape where none was foreseen

**Emulator:** Marks 24 and 17, with the row in positions 1 to 8. The word is closed as if it had ended, and control returns to the programme at once.

The course prints the marks and says that the programme deals with the code. When the transcoder stops is not said.

Sources: `cours` p.92-93

### `restart-datum`: layout and limits of the restart datum

**Emulator:** Word 4 holds the number of bits in the output register, then in the input register, then the case and figure shifts of paper tape. A zone length of 0 or a word that is no address instruction raises mark 24. The datum is refused for work on cards. It is read and written word by word, and the dictated instruction takes the time that the Program Distributor needs for any other.

The course prints the seven words and what each is for, but not the bits of word 4, nor any error. It describes paper tape and names magnetic tape blocks as another use. The registers would not hold a group of card columns.

Sources: `cours` p.105-109

### `card-cycle`: when the rows of a card are read or punched

**Emulator:** A cycle lasts 200 ms. Its first 190 ms are 13 equal parts: at the end of each of the first 12 the four words of a row go to or from core, and after the last the marks go out. The other 10 ms are the programme's. A later directive starts a cycle at once.

The course prints 300 cards a minute and about 1000 machine cycles between the marks and the next cycle. How the rows share the rest is not printed, nor what a late directive costs.

Sources: `cours` p.122, p.128

### `card-check`: what a failed check leads to

**Emulator:** A card that differs from core raises mark 7 alone. The programme decides what follows. A check compares all 80 columns.

The text gives mark 7 for a difference, but the table of marks passes from 6 to the incidents. Mark 24 groups the incidents, and the course treats a difference as something for the programme to handle by choosing a pocket.

Sources: `cours` p.124-128

### `card-magazines`: what the operator does with the magazines and stackers

**Emulator:** Cards are loaded together, with the End of file button pressed. An empty magazine without it raises mark 24 at once and the track stands still. Magazine 2 never runs out of blank cards, and the stackers are emptied in time.

The course prints both behaviours of an empty magazine. The capacities, 3,000 and 800 cards in the magazines and 2,700 and 700 in the stacker and pockets, are left to an operator who is taken to be attentive. The 1961 manual gives the stacker 2,800.

Sources: `cours` p.124, p.127-128; `manual_1961` p.42-43

### `card-transfers`: order of the words of a row

**Emulator:** Row by row from 9 to 12, and within a row from the left group of columns to the right. A register ends 48 words further on.

The course says that the four words of a line are fetched when the line has been read, and prints where each word stands. It does not say which of the four goes first.

Sources: `cours` p.123-125

### `printer-cycle`: when in a turn of the drum the printer is free

**Emulator:** A line is printed in the first turn that begins after its 30 words have arrived. The printer asks for its next instruction 31 ms before that turn ends, and the paper moves in the time left.

The sources print 300 turns and 300 lines a minute, so a line takes one turn. They also say that a skip of ten lines costs no turn, and Davous gives the speed of the paper, from which the 31 ms follow. The course says skips under 10 are free and those over 10 are not; 10 itself is taken as free.

Sources: `cours` p.130, p.134; `manual_1961` p.45; `davous` p.27

### `second-paper`: the second paper drive

**Emulator:** The second paper is an option that begins at a column of the line. At column 1 it lies over the first and both show the whole line; further on, each shows its own side. Without it SDF costs time only.

The second drive was an option, for two forms side by side or one over the other. Both receive the same line of print. Where the forms met was a matter of how the operator set the paper.

Sources: `cours` p.130-134; `manual_1961` p.46-47

### `operator-intervention`: what the operator's intervention does to the programmes that run

**Emulator:** A sequence starts at the address on the keys, for no element, once the Program Distributor has finished the sequence it is in and before it answers any element. Other programmes go on. It cannot break into a loop that never leaves the Program Distributor, and after an incident CLEAR must come first.

Dreyfus describes a special cut at the console: set a new first address, press the button, and a new programme starts, also when the machine already runs; the other one may stop. Maitre names the button, says that it first launched the machine and later the supervisor, and that only the desk could interrupt with priority. Neither says at which point it takes effect. Bosset says that any element can dictate instructions to the central circuits and start a programme of its own, a question at the keyboard for one, and that the priority circuits see to it in time. Keyboards are last in Bosset's order of transfers, but an intervention is no transfer, and Maitre's account is followed.

Sources: `bosset` p.350, p.353; `dreyfus_wjcc` discussion after the paper; `maitre` software page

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

### `codes-c-and-d`: how programmes were put together from subprogrammes

**Emulator:** Not built. A programme is one file in code B.

Maitre describes the steps. A subprogramme in code B is translated to code A with blanks and kept in a library. A sheet in code C lists the subprogrammes and zones, and links the blanks of one to places in another or gives them constants. Cards in code D2, or orders at the desk, supply the rest, and the result can be run. Code D1 gave parameters at the start of a programme and code D3 described a job. The course and Dreyfus confirm that subprogrammes were written apart and assembled. No source found shows a sheet in code C or a card in code D. The 1961 manual refers to the programming brochure for code C; no copy of it has been found.

Sources: `maitre` software page; `cours` p.44; `manual_1961` p.28; `dreyfus_ejcc` p.6

### `element-numbers`: numbers of the elements

**Emulator:** Comparator 2 and drum n at 100 + n, as printed. The others are ours.

Only these two are printed. Programs in code B name elements by family. LECT and PECT with the same number are one element, as the course says.

Sources: `cours` p.51, p.126, plate 2

### `central-faults`: what the central unit does on a fault

**Emulator:** The run stops with an error for a wrong check digit, an address outside core, an undefined code, a cut on an absent element, a directive with no element to receive it, or an element called while it is working.

Davous says an error causes either an automatic retry or a stop with the cause shown on lamps, without saying which faults do which. The left panel of the desk showed the state of every checker in the central unit. The last case needs a misplaced cut of kind B, which the course says must follow a cut of kind A. Bosset says that a fault calls an incident programme by itself, which looks into it and tries to repair it, or stops the machine in order: the damaged sequence is held, the others stop when they come to depend on it, and programmes that do not depend on it go on. Datamation also has a stop or a programme that repeats the computation. No source prints where such a programme starts or how it learns what went wrong, so it is left out.

Sources: `bosset` p.353; `datamation_1958` p.34-39; `davous` p.3, p.35; `cours` p.39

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

**Emulator:** Each word holds two codes of 10 bits, the first in positions 1 to 10 and the second in 11 to 20. Within a code come 7 bits of character, its parity, the parity of its address and the mark of a special function. Parity is 1 when the count of ones is even. The address is counted within its half of the matrix.

The course prints the order of the ten bits, and the patent of 1959 confirms two codes to an address and the special mark in the tenth position. Neither gives their place in the word or the sense of the parity, which is taken from the check digit of core. Counting within a half lets one table serve either. A memory whose parities are wrong raises mark 24.

Sources: `cours` p.87, p.91; `davous` p.3; `patent_1959_transcoder` p.7-8

### `certification`: the character that CE puts before the first digit

**Emulator:** An asterisk. None if no zero was suppressed, or if the whole number is zero.

The course says that a certification code is injected before the first significant digit unless the number has its full length, but not which character it is. An asterisk was the usual protection on cheques.

Sources: `cours` p.101

### `paper-tape-marks`: marks of the paper tape units

**Emulator:** The end of the tape, or no tape, gives marks 23 and 20. A bad row gives 24 and 22, a length of zero 24 and 21, a code without a meaning 24 and 18. The words read before the stop are in core, and a word cut short is filled up with blanks.

The 1961 manual says that the reader stops at the end of the tape, and before the next character after a bad one, which is not sent. It does not say what the programme learns of it. Marks 23 and 20 are those of the end of a magnetic tape.

Sources: `manual_1961` p.43-45; `cours` p.150-151

### `paper-tape-backwards`: reading paper tape backwards

**Emulator:** Not offered.

The 1961 manual says that the reader works in both directions, but no table of instructions found has a directive for it.

Sources: `manual_1961` p.43; `instructions_fr` p.4

### `special-functions`: how the matrix writes a function that is no character

**Emulator:** The seven positions of the character hold an argument in 1 to 4 and a function in 5 to 7: 1 tabulation, 2 tabulation with carriage return, 3 decimal tabulation with the count of figures as its argument, 4 cancelled row, 5 cliché code out of place, 6 change of half, 7 change of zone.

The course names the functions and says what they do, and that position 10 of the entry marks them. It does not print their codes. A change that does not suit the zone raises mark 24.

Sources: `cours` p.88-94; `patent_1959_transcoder` p.7-8

### `decimal-tabulation`: the decimal tabulation that the transcoder punches

**Emulator:** The character that the matrix has at 28, with the count of figures added in channels 1 to 4. Leading zeros are not punched or counted, and sign and exponent stand between the tabulation and the figures. More than 15 figures raise mark 24.

The course prints the order of tabulation, sign, exponent and figures, and that the figures are in their true length. It does not say where the code of the tabulation comes from or how it tells the count.

Sources: `cours` p.82-84, p.92

### `matrix-notation`: writing a table for the matrix in code B

**Emulator:** A pseudo-instruction .mic with a cell for each memory, such as A|101 or TBD6.

Bull programmers would have punched such tables, but no source shows how they wrote them down.

Sources: `cours` p.87-93

### `transcoder-missing`: parts of the transcoder not emulated

**Emulator:** IBM cards (CET, CEM) are refused by the assembler.

No Bull source prints the IBM card code or its pretranscoder.

Sources: `cours` p.89-91

### `card-marks-ours`: a directive that a card unit cannot carry out

**Emulator:** Nothing moves and marks 24 and 17 are raised. Choosing a pocket where no card stands does nothing.

The course lists no mark for this. The units used here never jam, so marks 18 to 23 do not appear.

Sources: `cours` p.128

### `card-file`: how a deck of cards is kept in a file

**Emulator:** Text, one card a line, in Bull's printed characters. A column that is no character is written as its rows in braces, with a point for row 11 and an asterisk for row 12.

A convention of ours, so that decks can be written and read by hand.

Sources: `manual_1961` p.16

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
