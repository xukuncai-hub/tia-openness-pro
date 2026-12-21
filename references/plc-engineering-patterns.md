# PLC & Factory I/O Engineering Patterns

## 0. Human-Readable LAD Framework Selection (Choose One Per Block)

Never improvise ad-hoc ladder logic. First check exported blocks from the target project and **follow its existing style** if one is already established. Otherwise, autonomously select **one** classic framework based on the project's requirements (never mix frameworks inside the same block):

| Framework | Builder Helper | Best For | Key Pattern |
| --- | --- | --- | --- |
| **Start-Hold-Stop (启保停法)** | `build_start_hold_stop_step()` | Linear sequences (≤ 15 steps), teaching, maintenance clarity | `((PrevStep AND Cond) OR Step) AND NOT NextStep AND NOT Reset -> Coil(Step)` |
| **Set/Reset (S/R 顺序法)** | `build_sr_step_transition()` | Branching, parallel, or converging flows with centralized reset | `Step AND Cond -> RCoil(Step) \|\| SCoil(NextStep)` |
| **Step Number (步号法 + 防连跳)** | `build_anti_cascade_networks()` | Large sequences, step jump/resume, HMI step display | Latch `#CurrentStep`, isolate `TON` reset, compare `#CurrentStep == K` |

### Standard 6-Section Block Layout
Organize networks inside every FC/FB in this order:
1. **Safety / Interlocks / Online Ready** (E-stop, startup all-zero guard)
2. **Input Mapping & Debounce** (`%I` → meaningful symbols / DB)
3. **Mode Selection & Homing** (Manual / Auto / Reset)
4. **Sequence Logic** (strictly one chosen framework from the table above)
5. **Output Drivers — Single-Write Rule** (`build_output_coil_network()`: drive each `%Q` in **one** network only, combining active steps with `OR` + safety interlock; avoid scattered `Set`/`Reset` on outputs)
6. **Alarms / Timeouts / Diagnostics**

### Readability Requirements
- Fill **both `Title` and `Comment`** on every network (state what the step does, transition condition, and timeout fallback).
- Split overly wide rungs using descriptive `Temp` Bool variables rather than multi-screen horizontal chains.
- Call `render_text_preview(networks)` before importing into TIA Portal so a human can review the structure quickly.

## 1. Converting SCL `CASE` State Machines to Anti-Cascade LAD

In SCL, `CASE "DB".Step OF ... END_CASE` executes **at most one branch per PLC scan**.
In LAD, networks execute sequentially top-to-bottom. If Network A checks `"DB".Step == 10` and writes `11 -> "DB".Step`, then Network B immediately checks `"DB".Step == 11` **in the same scan**—before actuators move or `TON` resets—causing a single-scan cascade (`10 -> 11 -> 12 -> ...`).

**Mandatory Anti-Cascade Pattern:**
1. **Network 1 (Snapshot)**: `MOVE("DB".Step -> #CurrentStep)` (a `Temp` `Int`).
2. **Network 2 (Step Timer)**: `IN := (#CurrentStep == "DB".PrevStep) AND (#CurrentStep > 0)` -> `TON("DB".StepTimer, PT := T#1200ms)`.
3. **Network 3 (Save Prev)**: `MOVE(#CurrentStep -> "DB".PrevStep)`.
4. **Step Networks**: Every step network compares `#CurrentStep == K` and writes `NextK -> "DB".Step`.

This guarantees:
- Exactly one step transitions per PLC scan.
- `StepTimer` cleanly resets (`IN = FALSE` for 1 scan) on every step change.

## 2. Closed-Loop Axis / Robot Control with Timeout Fallback

Instead of blind fixed delays (which either waste cycle time or fail when mechanics slow down):
- **Normal path**: `StepTimer.ET >= T#150ms AND NOT "AxisMoving"` (or `"VacuumFeedback"`).
- **Fallback path**: `OR StepTimer.Q` (e.g., `T#800ms`–`T#1200ms`) so a Z-axis pressing against a part or a missed sensor never deadlocks the machine.

## 3. Factory I/O Sensor & Actuator Pitfalls

- **Retroreflective vs Diffuse Sensors**:
  - Retroreflective sensors (reflector plate across the conveyor) are **NC**: `1` = beam unbroken (empty), `0` = blocked (pallet present).
  - Diffuse sensors and mechanical limits are **NO**: `1` = present/active.
- **All-Zero Startup/Reset Protection**:
  - When PLCSIM starts or Factory I/O resets, inputs briefly read `0`. Invert-logic (`NOT Sensor`) will falsely see all conveyors as full!
  - Latch `"DB".OnlineReady` after `500ms` of `("TurntableAt0" OR "TurntableAt90") AND "CraneAtMiddle"`. Before `OnlineReady`, hold all steps at `0` and all outputs `FALSE`.
- **Emitter Single-Pallet Pulse**:
  - Holding a Factory I/O Emitter `TRUE` until the pallet reaches a downstream sensor spawns 2–3 overlapping pallets. Override/pulse the emitter OFF after `300ms`.
- **Gantry Lift-Before-Convey Interlock**:
  - Never trigger the exit roller conveyor on `Step == 0` alone if the gantry Z-axis hasn't retracted. Require `NOT Vacuum AND NOT XYMoving AND NOT ZMoving AND ZFeedback < 2.5`.
- **Stacker Crane (Numerical ASRS)**:
  - `1..54` = rack cells, `0` = stop, **`55` = Home / Loading Conveyor**.
  - Always verify left vs right fork direction against the actual 3D scene before running.
