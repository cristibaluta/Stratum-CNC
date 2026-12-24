# 3D Probing: order of commands

Examples use the default settings: safe Z 10, search distance 20, retract 1.5, fast feed 100, slow feed 15, ball Ø2, side depth 3, dot distance 10, outside clearance 5, work system G54.

The cycle moves **relative** (`G91`). A "touch" is always these three lines (shown once, then abbreviated as **TOUCH**):

```
G38.2 <axis><±20> F100     fast search until contact
G0    <axis><∓1.5>         back off
G38.2 <axis><±2.5> F15     slow touch (the machine stops on the contact point)
```

After a step marked 📍 the app reads the machine position and stores it for later steps.

---

## 1. Z surface

```
G21 / G92.1 / G54 / M5 / G91 prepare: mm, clear G92 offsets, select G54, spindle off, relative mode   📍 start
G38.2 Z-20 F100              touch down
G0 Z1.5
G38.2 Z-2.5 F15                                                                           📍 top
<zero Z>                     set Z0 on the touched surface
G0 Z10                       lift to safe height
G90                          finish
```

Nothing else to do afterwards: Z0 was already written.

## 2. Boss corner (example: bottom-left)

Tip starts above the boss, 10 mm from both sides.

```
G21 / G92.1 / G54 / M5 / G91 prepare                                                      📍 start
TOUCH Z                      touch the top
<zero Z>                     Z0 on the top
G0 Z10

── left side ──
G0 X-15                      move out past the left edge
G38.3 Z-13 F100              lower 3 mm below the top (no error if it doesn't touch)      📍
TOUCH X+                     touch the left side, moving toward the boss                  📍 left
G0 Z13                       back up
G0 X11                       back to the dot

── bottom side ──
G0 Y-15
G38.3 Z-13 F100                                                                           📍
TOUCH Y+                     touch the bottom side                                        📍 bottom
G0 Z13
G0 Y11

G90                          finish
```

Afterwards: X0 = left contact + 1 (ball radius), Y0 = bottom contact + 1.

## 3. Pocket corner (example: bottom-left)

Tip starts above the pocket, 10 mm from both walls, above the stock.

```
G21 / G92.1 / G54 / M5 / G91 prepare                                                      📍 start
TOUCH Z (search 30)          touch the pocket floor, only to learn the height
G0 Z3                        rise 3 mm above the floor

G38.2 X-20 … (TOUCH X-)      touch the left wall, moving outward                          📍 left
G0 X9                        back to the dot
G38.2 Y-20 … (TOUCH Y-)      touch the bottom wall                                        📍 bottom
G0 Y9

G90 / G53 G0 Z<start Z> / G91   raise back to the starting height
G90                          finish
```

Afterwards: X0 = left contact − 1, Y0 = bottom contact − 1. Z0 is not changed.

## 4. Boss center (a round boss, or a rectangular one with its center chosen)

Tip starts as close to the middle of the boss as the person can jog by eye. Being off-center is fine; every side only has to be within the reach of the dot (about Ø40 mm with the default search distance).

```
G21 / G92.1 / G54 / M5 / G91 prepare                                                      📍 start
TOUCH Z, <zero Z>, G0 Z10    touch the top, Z0, lift

── repeat for left (X+), right (X-), bottom (Y+), top (Y-) ──
G0 <axis>∓25                 move out past the edge
G38.3 Z-13 F100              lower
TOUCH <axis>                 touch the side                                               📍
G0 Z13                       back up
G90 / G53 G0 X<start X> Y<start Y> / G91     return to the start point

── second pass (only for round features, to make their size accurate; a rectangle needs one pass) ──
G90 / G53 G0 X<middle> Y<middle> / G91       go to the center found so far                📍
(repeat the four sides, returning to this new point each time)

G90 / G53 G0 X<middle> Y<middle> / G91       go to the final center
G90                          finish
```

Afterwards: X0 = (left + right) / 2, Y0 = (bottom + top) / 2.

## 5. Pocket center (a round pocket, or a rectangular one with its center chosen)

Tip starts roughly in the middle of the pocket, above the stock.

```
G21 / G92.1 / G54 / M5 / G91 prepare                                                      📍 start
TOUCH Z (search 30)          touch the floor
G0 Z3

── repeat for left (X-), right (X+), bottom (Y-), top (Y+) ──
TOUCH <axis>                 touch the wall, moving outward                               📍
G90 / G53 G0 X<start X> Y<start Y> / G91     return to the start point

── second pass ──
G90 / G53 G0 X<middle> Y<middle> / G91       go to the center found so far                📍
(repeat the four walls, returning to this new point each time)

G90 / G53 G0 X<middle> Y<middle> / G91       go to the final center
G90 / G53 G0 Z<start Z> / G91                raise back to the starting height
G90                          finish
```

Afterwards: same as the boss center. Z0 is not changed.

---

## After the cycle (XY only)

The cycle never writes the XY origin. When the person presses **Apply origin**, the app sends:

```
G10 L2 P1 X<origin X> Y<origin Y>      origin = this machine position (P1 = G54)
```

**Undo** sends the same command with the previous origin.

## If something goes wrong

If a touch finds nothing (or a check fails), the cycle stops. A touch that finds nothing leaves the machine in Alarm, and an alarm refuses moves, so the app first sends the unlock command and waits for the alarm to clear, then raises the probe (`G91 / G0 Z10 / G90`). If the alarm does not clear, it says so in the log and leaves the probe where it is.

The Stop button stops the machine (soft reset) but sends no raise. If the machine is then in alarm, the Run step shows an **Unlock the machine** button.

---

## Code layout

`ProbingSheet` is only the container: it owns the state shared between steps (the flow and the sequencer) and shows one step view at a time.

| Step | View | File |
| --- | --- | --- |
| 1. What | `ProbingStep1` | `steps/ProbingStep1.swift` |
| 2. Probe | `ProbingStep2` | `steps/ProbingStep2.swift` |
| 3. Position | `ProbingStep3` | `steps/ProbingStep3.swift` |
| 4. Run | `ProbingStep4` | `steps/ProbingStep4.swift` |
| 5. Result | `ProbingStep5` | `steps/ProbingStep5.swift` |

The progress row at the top is `ProbingStepIndicator`: finished steps show a checkmark, except "What", "Probe" and "Position", which show the probing type, the probe and the point that were chosen.

The Run step's list shows, for every step of the cycle: what it does and by how much (`ProbingStepPlan.detail`), the G-code it sends, and the machine's response (the contact position read, `ok`, or the error). Under the list, "How the result is set" (`ProbingCycleBuilder.resultNotes`) says what the cycle writes itself (Z0) and what Apply writes later (`G10 L2`).

What is probed is one value, `ProbingType` (`.z`, `.rectBoss(point:)`, `.roundBoss`, `.rectPocket(point:)`, `.roundPocket`): a rectangle is found by one corner, by the middle of one edge (only X or only Y is found, the other axis keeps its origin) or by its center, chosen on the Position step, and a round feature by its center. `ProbingType.supports(_:)` says which probes can do it (the wired probe only finds Z); the Probe step shows the others disabled. The rules and state are in `ProbingFlow`; the cycle is built by `ProbingCycleBuilder` and run by `ProbingSequencer`. Every probe measures by touching the stock. On the laser probe the laser is only an indicator that shows where the tip is over the workpiece. The `probes/` folder (hardware and glyph drawings) keeps the `Probe` prefix.
