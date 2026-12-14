---
name: tia-openness-pro
description: Production-grade Siemens TIA Portal Openness (V15–V21) & PLC engineering skill. Supports multi-drive/registry PublicAPI auto-detection, attaching to already-open TIA Portal GUI processes, full inspect/export/import (SCL with automatic UTF-8 BOM & LAD XML with project-culture matching)/compile/read-back CLI, SCL-to-LAD anti-cascade conversion, and Factory I/O simulation best practices. Use whenever automating TIA Portal projects, writing or converting SCL/LAD PLC programs, or integrating Factory I/O + PLCSIM.
---

# TIA Openness Pro

## Core Workflow

1. **Detect TIA Portal & Backup First**
   - Always back up the target `.ap*` project folder before any write operation.
   - Use `scripts/new-openness-controller.ps1` to auto-detect `Siemens.Engineering.dll` across **all local drives** (`Program Files\Siemens\Automation\Portal V*`, `Portal*\Portal V*`) and the Windows Registry (`HKLM:\SOFTWARE\Siemens\Automation\_InstalledSW`), not just `C:\Program Files`.
   - Confirm current Windows user is in local group `Siemens TIA Openness`.

2. **Connect Safely (Attach vs Headless)**
   - Prefer `TiaPortal.GetProcesses()` first: if the user already has the target `.ap*` open in TIA Portal GUI, `Attach()` to that process (never call `project.Close()` or `tiaPortal.Dispose()` on an attached GUI session).
   - **Security Dialog**: Attaching a newly built `.exe` triggers a one-time TIA Portal Openness security prompt (`Yes to all`). Avoid unnecessary rebuilds of the controller `.exe` once built.
   - **Online Mode Guard**: Openness cannot delete/import external sources or blocks while `PLC_1` is Online with PLCSIM/PLC. If `This function is not supported in online mode` occurs, instruct the user to click **Go Offline (转至离线)** first.

3. **Inspect Before Writing**
   - Always run `--inspect --export <dir>` first to read:
     - All PLC tag tables (`Name`, `DataTypeName`, `LogicalAddress`, `Comment`).
     - All existing blocks (`OB`, `FC`, `FB`, `DB`) and their languages (`LAD` / `SCL` / `DB`).
     - Project `<Culture>` from an exported XML (e.g. `en-US` vs `zh-CN`) before generating any LAD XML.

4. **Import, Compile & Read-Back Verification**
   - **SCL Encoding Rule**: TIA Portal `ExternalSources.CreateFromFile()` + `GenerateBlocksFromSource()` **requires UTF-8 with BOM** (`EF BB BF`) whenever identifiers or comments contain Chinese characters; UTF-8 without BOM causes mojibake syntax errors. The controller script automatically enforces UTF-8 BOM on `.scl` files before importing.
   - **LAD XML Culture Rule**: Every `<MultilingualTextItem>` in LAD XML (`FlgNet/v4`) must use the project's active `<Culture>` (typically `en-US` even on Chinese Windows if the template was created in English); mismatched cultures fail `Blocks.Import()`.
   - **Verify**: Always run `ICompilable.Compile()`, report `Errors` and `Warnings`, save the project, and print the read-back block list after saving.

## PLC & Factory I/O Engineering Rules

Read `references/plc-engineering-patterns.md` before writing or refactoring PLC control logic:

- **Never assume sensor polarity**: Retroreflective photoelectric sensors in Factory I/O are **NC (`1` = clear/empty, `0` = blocked/present)**, whereas diffuse sensors and limit switches are **NO (`1` = present/active)**. Always verify against the live Factory I/O watch panel or existing blocks.
- **Startup/Reset All-Zero Protection**: On PLCSIM download or Factory I/O scene reset, all `%I` inputs briefly read `0`—causing NC sensors (`NOT %I`) to falsely trigger. Gate automated sequences on a latched `联机已就绪` (`500ms` of valid home/limit signals) plus `150–500ms` sensor debounce.
- **SCL-to-LAD Anti-Cascade Rule**: When converting an SCL `CASE` state machine into multi-network LAD, **never** read and write the global step variable directly across sequential networks (or a single scan will cascade `10 -> 11 -> 12 -> ...`). Latch `#当前步` into a `Temp` variable in Network 1, compare `#当前步` in all step networks, and isolate the `TON` reset (`步号 == 上周期步号`) into 3 strictly ordered networks.
- **Physical Interlocks**:
  - **Palletizing**: Never start the exit roller conveyor solely on `码垛步 == 0`; wait for `Z反馈值` / `NOT Z运动中` / `NOT 已吸附` + settle delay so the workpiece isn't pulled out from under the gantry.
  - **Emitter Pulse**: Gate Factory I/O pallet/part emitters with a `300ms` pulse limiter so a slow conveyor doesn't spawn 2–3 stacked pallets.
  - **Stacker Crane Home**: Factory I/O Numerical Stacker Crane uses `1..54` for rack cells, `0` for stop, and **`55` for Home / Loading position**.

## References & Scripts

- `scripts/new-openness-controller.ps1`: Scaffolds the full-featured `TiaOpennessController` (`.NET 4.8`) with `--inspect`, `--export`, `--import` (auto UTF-8 BOM), `--import-xml`, `--import-xml-dir`, `--delete-block`, `--compile`, `--write`, and `GetProcesses().Attach()`.
- `scripts/lad_builder.py`: Python `NetworkBuilder` & `build_fc_xml` helper for generating valid TIA Portal V18 `FlgNet/v4` LAD XML blocks.
- `references/openness-patterns.md`: Assembly resolution, attach lifecycle, and XML/SCL import details.
- `references/plc-engineering-patterns.md`: Anti-cascade LAD state machines, sensor polarity, and Factory I/O coordination patterns.
