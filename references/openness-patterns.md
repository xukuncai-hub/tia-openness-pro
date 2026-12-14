# TIA Portal Openness Implementation Patterns

## 1. Multi-Drive & Registry PublicAPI Discovery

Do not hardcode `C:\Program Files\Siemens\Automation`. TIA Portal is frequently installed on `D:\Portal\Portal V18` or `D:\Portalv21\Portal V21`. Always scan:
1. All fixed filesystem drives (`Get-PSDrive -PSProvider FileSystem`):
   - `<Drive>:\Program Files\Siemens\Automation\Portal V*\PublicAPI\V*`
   - `<Drive>:\Portal\Portal V*\PublicAPI\V*`
   - `<Drive>:\Portalv*\Portal V*\PublicAPI\V*`
2. Windows Registry:
   - `HKLM:\SOFTWARE\Siemens\Automation\_InstalledSW\TIAP*\PublicAPI` or `Path`

## 2. Clean `Program.Main` Assembly Bootstrap

Keep `Program.Main` free of any `Siemens.Engineering.*` types. Register `AppDomain.CurrentDomain.AssemblyResolve`, preload `Siemens.Engineering.dll` via `Assembly.LoadFrom()`, and invoke `OpennessRunner.Run(options)` marked `[MethodImpl(MethodImplOptions.NoInlining)]` via reflection.

## 3. Attaching to an Open TIA Portal GUI Session

```csharp
foreach (TiaPortalProcess proc in TiaPortal.GetProcesses())
{
    if (proc.ProjectPath != null &&
        string.Equals(Path.GetFullPath(proc.ProjectPath.FullName),
                      Path.GetFullPath(options.ProjectPath),
                      StringComparison.OrdinalIgnoreCase))
    {
        tiaPortal = proc.Attach();
        attached = true;
        if (tiaPortal.Projects.Count > 0)
            project = tiaPortal.Projects[0];
        break;
    }
}
```
- When `attached == true`, **never** call `project.Close()` or `tiaPortal.Dispose()` in `finally`—doing so closes the user's open TIA Portal window or project.
- Keep the compiled `TiaOpennessController.exe` stable; recompiling it changes its binary hash/timestamp and triggers a new TIA Portal Openness security confirmation dialog.

## 4. Handling Online Mode

If `PLC_1` is currently online with PLCSIM or a physical PLC, `PlcExternalSource.Delete()`, `PlcBlock.Delete()`, and `Blocks.Import()` throw `EngineeringTargetInvocationException` with `"This function is not supported in online mode"`. Catch or report this clearly and ask the user to click **Go Offline (转至离线)** before retrying.

## 5. SCL External Source Encoding (UTF-8 with BOM)

TIA Portal reads `.scl` files using the system code page unless a UTF-8 BOM (`0xEF 0xBB 0xBF`) is present. Always re-encode `.scl` files with `new UTF8Encoding(true)` right before `plc.ExternalSourceGroup.ExternalSources.CreateFromFile(...)` and `src.GenerateBlocksFromSource()`.

## 6. LAD XML (`FlgNet/v4`) Import Rules

- Check `<Culture>` in an exported block from the target project (e.g., `en-US` vs `zh-CN`). Every `<MultilingualTextItem>` in imported LAD XML must use an existing project culture.
- When replacing an existing block of a **different programming language** (e.g., SCL -> LAD or LAD -> SCL), delete the existing block first (`plc.BlockGroup.Blocks.Find(name)?.Delete()`) before calling `Blocks.Import(..., ImportOptions.Override)` or `GenerateBlocksFromSource()`.
- In `NetworkBuilder` XML:
  - `Move`, `Add`, `Sub` use `DisabledENO="true"` when they are the terminal instruction on a rung, and omit it when chaining `eno -> en`.
  - `TON` uses `<Instance Scope="GlobalVariable" ...><Component Name="DBName" /><Component Name="MemberName" /></Instance>` and `<OpenCon UId="..." />` for unused `ET`.
  - `Contact` negation uses `<Negated Name="operand" />`.
