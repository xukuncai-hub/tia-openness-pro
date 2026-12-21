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

TIA Portal reads `.scl` files using the system code page unless a UTF-8 BOM (`0xEF 0xBB 0xBF`) is present. Never overwrite the user's original `.scl` file blindly with `Encoding.UTF8` (which corrupts GBK/GB2312 files). Instead, detect BOM first, decode strictly as UTF-8 (falling back to `Encoding.Default` if invalid), write a UTF-8 with BOM copy to a **temporary staging directory**, pass that staged path to `CreateFromFile(...)`, and clean up the temp folder in `finally`.

## 6. LAD XML (`FlgNet`) Import & Version Rules

- Check `<Culture>` in an exported block from the target project (e.g., `en-US` vs `zh-CN`). Every `<MultilingualTextItem>` in imported LAD XML must use an existing project culture.
- Match `<Engineering version="V..." />` and `FlgNet` schema version to your target TIA Portal version (commonly `FlgNet/v4` on V16–V21; earlier V15/V15.1 exports may use `v2`/`v3`—always confirm against an exported block from the target project).
- When replacing an existing block of a **different programming language** (e.g., SCL -> LAD or LAD -> SCL), delete the existing block first (recursively searching subfolders via `FindBlockRecursive` or passing `--replace-language` to the controller) before calling `Blocks.Import(..., ImportOptions.Override)` or `GenerateBlocksFromSource()`.
- In `NetworkBuilder` XML:
  - `Move`, `Add`, `Sub`, `Mul`, `Div` use `DisabledENO="true"` when they are the terminal instruction on a rung, and omit it when chaining `eno -> en`.
  - `TON`/`TOF` use `<Instance Scope="GlobalVariable" ...><Component Name="DBName" /><Component Name="MemberName" /></Instance>` for global DB timers, or `Scope="LocalVariable"` for FB multi-instance timers, with `<OpenCon UId="..." />` for unused `ET`.
  - `Contact` negation uses `<Negated Name="operand" />`.
