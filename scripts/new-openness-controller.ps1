param(
    [Parameter(Mandatory = $true)]
    [string]$OutputPath,

    [string]$ProjectName = "TiaOpennessController",

    [ValidateSet("Auto", "V15", "V15_1", "V16", "V17", "V18", "V19", "V20", "V21")]
    [string]$TiaVersion = "Auto",

    [switch]$Force
)

$ErrorActionPreference = "Stop"

function Get-TiaPublicApiInstallations {
    $supportedVersions = @("V15", "V15_1", "V15.1", "V16", "V17", "V18", "V19", "V20", "V21")
    $candidateRoots = New-Object System.Collections.Generic.List[string]

    # 1. Scan all filesystem drives for common Siemens Portal install folders
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem)) {
        $root = $drive.Root
        foreach ($sub in @("Program Files\Siemens\Automation", "Portal", "Portalv18", "Portalv19", "Portalv20", "Portalv21", "Siemens\Automation")) {
            $p = Join-Path $root $sub
            if (Test-Path -LiteralPath $p) {
                $candidateRoots.Add($p)
            }
        }
    }

    # 2. Check Windows Registry for installed TIA Portal paths
    $regPaths = Get-ItemProperty "HKLM:\SOFTWARE\Siemens\Automation\_InstalledSW\TIAP*\*" -ErrorAction SilentlyContinue
    foreach ($rp in $regPaths) {
        if ($rp.Path -and (Test-Path -LiteralPath $rp.Path)) {
            $candidateRoots.Add((Split-Path -Parent $rp.Path))
            $candidateRoots.Add($rp.Path)
        }
    }

    $installations = @()
    $seenApi = @{}

    foreach ($baseRoot in ($candidateRoots | Select-Object -Unique)) {
        $portalDirs = @()
        if ((Split-Path -Leaf $baseRoot) -like "Portal V*") {
            $portalDirs += (Get-Item -LiteralPath $baseRoot)
        } else {
            $portalDirs += @(Get-ChildItem -LiteralPath $baseRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "Portal V*" })
        }

        foreach ($portalRoot in $portalDirs) {
            $publicApiRoot = Join-Path $portalRoot.FullName "PublicAPI"
            if (-not (Test-Path -LiteralPath $publicApiRoot)) { continue }

            foreach ($apiDir in (Get-ChildItem -LiteralPath $publicApiRoot -Directory -ErrorAction SilentlyContinue)) {
                $rawVersion = $apiDir.Name
                if ($supportedVersions -notcontains $rawVersion) { continue }

                $publicApi = $apiDir.FullName
                if ($seenApi.ContainsKey($publicApi)) { continue }

                $engineeringDll = Join-Path $publicApi "Siemens.Engineering.dll"
                if (Test-Path -LiteralPath $engineeringDll) {
                    $seenApi[$publicApi] = $true
                    $normalized = $rawVersion.TrimStart("V").Replace("_", ".")
                    $parts = $normalized.Split(".")
                    $major = [int]$parts[0]
                    $minor = if ($parts.Length -gt 1) { [int]$parts[1] } else { 0 }
                    $installations += [pscustomobject]@{
                        Version    = ("V" + $normalized).Replace(".", "_")
                        PortalRoot = $portalRoot.FullName
                        PublicApi  = $publicApi
                        Major      = $major
                        Minor      = $minor
                    }
                }
            }
        }
    }

    return $installations | Sort-Object -Property Major, Minor -Descending
}

function Resolve-TiaPublicApi {
    param([string]$RequestedVersion)

    $installations = @(Get-TiaPublicApiInstallations)
    if ($RequestedVersion -eq "Auto") {
        if ($installations.Count -eq 0) {
            throw "No TIA Portal PublicAPI installation (V15-V21) was found on any drive or in registry."
        }
        return $installations[0]
    }

    $match = $installations | Where-Object { $_.Version -eq $RequestedVersion } | Select-Object -First 1
    if ($null -ne $match) {
        return $match
    }

    throw "Requested TIA Portal version '$RequestedVersion' was not found. Detected: $(($installations | ForEach-Object { $_.Version }) -join ', ')"
}

function Test-CurrentUserInTiaOpennessGroup {
    $groupName = "Siemens TIA Openness"
    $currentUser = "$env:USERDOMAIN\$env:USERNAME"
    $shortUser = "$env:USERNAME"

    try {
        $members = @(net localgroup $groupName 2>$null)
        if ($LASTEXITCODE -ne 0 -or $members.Count -eq 0) {
            Write-Warning "Could not inspect local group '$groupName'. Add user in elevated PowerShell: net localgroup `"$groupName`" `"$shortUser`" /add"
            return
        }

        $isMember = $false
        foreach ($member in $members) {
            $trimmed = $member.Trim()
            if ($trimmed -ieq $currentUser -or $trimmed -ieq $shortUser) {
                $isMember = $true
                break
            }
        }

        if (-not $isMember) {
            Write-Warning "Current user '$currentUser' is not in '$groupName'. Run as Admin: net localgroup `"$groupName`" `"$shortUser`" /add, then sign out/in."
        }
    }
    catch {
        Write-Warning "Could not verify '$groupName' membership: $($_.Exception.Message)"
    }
}

$target = Join-Path -Path (Resolve-Path -Path $OutputPath).Path -ChildPath $ProjectName
if ((Test-Path -LiteralPath $target) -and -not $Force) {
    throw "Target already exists: $target. Re-run with -Force to overwrite."
}

New-Item -ItemType Directory -Path $target -Force | Out-Null

$tiaInstall = Resolve-TiaPublicApi -RequestedVersion $TiaVersion
$resolvedTiaVersion = $tiaInstall.Version
$publicApi = $tiaInstall.PublicApi
Test-CurrentUserInTiaOpennessGroup

$csprojTemplate = @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net48</TargetFramework>
    <LangVersion>latest</LangVersion>
    <TiaPublicApi>__PUBLIC_API__</TiaPublicApi>
  </PropertyGroup>

  <ItemGroup>
    <Reference Include="Siemens.Engineering">
      <HintPath>$(TiaPublicApi)\Siemens.Engineering.dll</HintPath>
      <Private>false</Private>
    </Reference>
  </ItemGroup>
</Project>
'@

$programTemplate = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using Siemens.Engineering;
using Siemens.Engineering.Compiler;
using Siemens.Engineering.HW;
using Siemens.Engineering.HW.Features;
using Siemens.Engineering.SW;
using Siemens.Engineering.SW.Blocks;
using Siemens.Engineering.SW.ExternalSources;
using Siemens.Engineering.SW.Tags;

namespace TiaOpennessController
{
    internal static class Program
    {
        private static string publicApiPath = @"__PUBLIC_API__";

        private static int Main(string[] args)
        {
            try
            {
                Options options = Options.Parse(args);
                if (!string.IsNullOrWhiteSpace(options.PublicApiPath))
                {
                    publicApiPath = options.PublicApiPath;
                }

                AppDomain.CurrentDomain.AssemblyResolve += ResolveEngineeringAssembly;
                PreloadEngineeringAssembly();

                return InvokeOpennessRunner(options);
            }
            catch (TargetInvocationException ex)
            {
                Exception inner = ex.InnerException ?? ex;
                Console.Error.WriteLine(inner.GetType().FullName);
                Console.Error.WriteLine(inner.Message);
                Console.Error.WriteLine(inner.StackTrace);
                return 1;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine(ex.GetType().FullName);
                Console.Error.WriteLine(ex.Message);
                Console.Error.WriteLine(ex.StackTrace);
                return 1;
            }
        }

        private static void PreloadEngineeringAssembly()
        {
            string engineeringDll = Path.Combine(publicApiPath, "Siemens.Engineering.dll");
            if (!File.Exists(engineeringDll))
            {
                throw new FileNotFoundException("Siemens.Engineering.dll was not found. Use --api to pass the matching TIA Portal PublicAPI path.", engineeringDll);
            }

            Assembly.LoadFrom(engineeringDll);
        }

        private static Assembly ResolveEngineeringAssembly(object sender, ResolveEventArgs args)
        {
            int commaIndex = args.Name.IndexOf(',');
            if (commaIndex < 0) return null;

            string assemblyFile = args.Name.Substring(0, commaIndex) + ".dll";
            string candidate = Path.Combine(publicApiPath, assemblyFile);
            return File.Exists(candidate) ? Assembly.LoadFrom(candidate) : null;
        }

        private static int InvokeOpennessRunner(Options options)
        {
            Type runnerType = typeof(Program).Assembly.GetType("TiaOpennessController.OpennessRunner", true);
            MethodInfo runMethod = runnerType.GetMethod("Run", BindingFlags.Public | BindingFlags.Static);
            if (runMethod == null)
            {
                throw new MissingMethodException("TiaOpennessController.OpennessRunner", "Run");
            }

            object result = runMethod.Invoke(null, new object[] { options });
            return result is int exitCode ? exitCode : 0;
        }
    }

    internal static class OpennessRunner
    {
        [MethodImpl(MethodImplOptions.NoInlining)]
        public static int Run(Options options)
        {
            TiaPortalMode mode = options.Headless ? TiaPortalMode.WithoutUserInterface : TiaPortalMode.WithUserInterface;
            int exitCode = 0;

            TiaPortal tiaPortal = null;
            bool attached = false;
            Project project = null;
            bool openedByUs = false;

            try
            {
                if (!string.IsNullOrWhiteSpace(options.ProjectPath))
                {
                    string targetProjectFull = Path.GetFullPath(options.ProjectPath);
                    foreach (TiaPortalProcess proc in TiaPortal.GetProcesses())
                    {
                        try
                        {
                            if (proc.ProjectPath != null &&
                                string.Equals(Path.GetFullPath(proc.ProjectPath.FullName), targetProjectFull, StringComparison.OrdinalIgnoreCase))
                            {
                                Console.WriteLine("Found running TIA Portal with target project (PID " + proc.Id + "), attaching...");
                                tiaPortal = proc.Attach();
                                attached = true;
                                if (tiaPortal.Projects.Count > 0)
                                {
                                    project = tiaPortal.Projects[0];
                                }
                                break;
                            }
                        }
                        catch (Exception ex)
                        {
                            Console.WriteLine($"Warning: skipped TIA Portal process PID {proc.Id}: {ex.Message}");
                        }
                    }
                }

                if (tiaPortal == null)
                {
                    tiaPortal = new TiaPortal(mode);
                    Console.WriteLine("TIA Portal started: " + mode);
                }

                if (string.IsNullOrWhiteSpace(options.ProjectPath))
                {
                    Console.WriteLine("No project path supplied. Startup check completed.");
                    return 0;
                }

                if (project == null)
                {
                    project = tiaPortal.Projects.Open(new FileInfo(options.ProjectPath));
                    openedByUs = true;
                }

                Console.WriteLine("Active project: " + project.Name);
                List<PlcSoftware> plcs = FindPlcSoftwares(project);

                bool hasMutations = options.DeleteBlocks.Count > 0 ||
                                    !string.IsNullOrWhiteSpace(options.ImportDir) ||
                                    !string.IsNullOrWhiteSpace(options.ImportXmlDir) ||
                                    !string.IsNullOrWhiteSpace(options.ImportXml);

                if (options.Inspect)
                {
                    InspectProject(plcs, options.ExportDir);
                }

                if (options.InspectHw || !string.IsNullOrWhiteSpace(options.HwJsonPath))
                {
                    InspectHardware(project, plcs, options.HwJsonPath);
                }

                PlcSoftware targetPlc = hasMutations ? SelectTargetPlc(plcs, options.PlcName) : null;

                if (options.DeleteBlocks.Count > 0)
                {
                    foreach (string blockName in options.DeleteBlocks)
                    {
                        PlcBlock existing = FindBlockRecursive(targetPlc.BlockGroup, blockName);
                        if (existing != null)
                        {
                            existing.Delete();
                            Console.WriteLine("Deleted existing block: " + blockName);
                        }
                        else
                        {
                            Console.WriteLine("Block not found for delete: " + blockName);
                        }
                    }
                }

                if (!string.IsNullOrWhiteSpace(options.ImportDir))
                {
                    ImportSources(targetPlc, options.ImportDir);
                }

                if (!string.IsNullOrWhiteSpace(options.ImportXmlDir))
                {
                    string[] xmlFiles = Directory.GetFiles(options.ImportXmlDir, "*.xml");
                    Array.Sort(xmlFiles, StringComparer.OrdinalIgnoreCase);
                    foreach (string xf in xmlFiles)
                    {
                        ImportXmlBlock(targetPlc, xf, options.ReplaceLanguage);
                    }
                }

                if (!string.IsNullOrWhiteSpace(options.ImportXml))
                {
                    ImportXmlBlock(targetPlc, options.ImportXml, options.ReplaceLanguage);
                }

                if (options.Compile)
                {
                    List<PlcSoftware> compileTargets = !string.IsNullOrWhiteSpace(options.PlcName)
                        ? new List<PlcSoftware> { SelectTargetPlc(plcs, options.PlcName) }
                        : plcs;
                    foreach (PlcSoftware plc in compileTargets)
                    {
                        if (!CompilePlc(plc)) exitCode = 2;
                    }
                }

                if (!options.DryRun)
                {
                    if (exitCode != 0 && !options.SaveOnError)
                    {
                        Console.WriteLine("Compile reported errors; skipping project.Save(). Pass --save-on-error to save anyway.");
                    }
                    else
                    {
                        project.Save();
                        Console.WriteLine("Project saved.");

                        if (hasMutations)
                        {
                            Console.WriteLine("=== Read-back verification after save ===");
                            ListBlocks(targetPlc.BlockGroup, "  ");
                        }
                    }
                }
                else
                {
                    Console.WriteLine("Dry run: no save performed. (Pass --write to save changes.)");
                }
            }
            finally
            {
                if (openedByUs && project != null) project.Close();
                if (!attached && tiaPortal != null) tiaPortal.Dispose();
            }

            return exitCode;
        }

        private static List<PlcSoftware> FindPlcSoftwares(Project project)
        {
            var result = new List<PlcSoftware>();
            foreach (Device device in project.Devices)
            {
                Console.WriteLine("Device: " + device.Name);
                foreach (DeviceItem item in device.DeviceItems)
                {
                    Console.WriteLine("  Item: " + item.Name + " (" + item.Classification + ")");
                    SoftwareContainer container = item.GetService<SoftwareContainer>();
                    if (container != null && container.Software is PlcSoftware plc)
                    {
                        Console.WriteLine("    -> PlcSoftware: " + plc.Name);
                        result.Add(plc);
                    }
                }
            }
            return result;
        }

        private static PlcSoftware SelectTargetPlc(List<PlcSoftware> plcs, string plcName)
        {
            if (plcs.Count == 0)
            {
                throw new InvalidOperationException("No PlcSoftware found in project.");
            }

            if (string.IsNullOrWhiteSpace(plcName))
            {
                return plcs[0];
            }

            foreach (PlcSoftware plc in plcs)
            {
                if (string.Equals(plc.Name, plcName, StringComparison.OrdinalIgnoreCase))
                {
                    return plc;
                }
            }

            var names = new List<string>();
            foreach (PlcSoftware plc in plcs) names.Add(plc.Name);
            throw new InvalidOperationException($"PLC '{plcName}' not found. Available PLCs: {string.Join(", ", names)}");
        }

        private static PlcBlock FindBlockRecursive(PlcBlockGroup group, string blockName)
        {
            PlcBlock found = group.Blocks.Find(blockName);
            if (found != null) return found;

            foreach (PlcBlockGroup sub in group.Groups)
            {
                found = FindBlockRecursive(sub, blockName);
                if (found != null) return found;
            }
            return null;
        }

        private static void ImportXmlBlock(PlcSoftware plc, string xmlFilePath, bool replaceLanguage)
        {
            if (replaceLanguage)
            {
                try
                {
                    var doc = new System.Xml.XmlDocument();
                    doc.Load(xmlFilePath);
                    var nameNode = doc.SelectSingleNode("/Document/*[starts-with(local-name(),'SW.Blocks.')]/AttributeList/Name");
                    var langNode = doc.SelectSingleNode("/Document/*[starts-with(local-name(),'SW.Blocks.')]/AttributeList/ProgrammingLanguage");
                    if (nameNode != null && !string.IsNullOrWhiteSpace(nameNode.InnerText))
                    {
                        PlcBlock existing = FindBlockRecursive(plc.BlockGroup, nameNode.InnerText.Trim());
                        if (existing != null && langNode != null &&
                            !string.Equals(existing.ProgrammingLanguage.ToString(), langNode.InnerText.Trim(), StringComparison.OrdinalIgnoreCase))
                        {
                            Console.WriteLine($"Deleting '{existing.Name}' ({existing.ProgrammingLanguage}) before importing {langNode.InnerText.Trim()} XML...");
                            existing.Delete();
                        }
                    }
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"Warning: could not inspect XML metadata before import ({xmlFilePath}): {ex.Message}");
                }
            }

            plc.BlockGroup.Blocks.Import(new FileInfo(xmlFilePath), ImportOptions.Override);
            Console.WriteLine("Imported XML block: " + xmlFilePath);
        }

        private static void InspectProject(List<PlcSoftware> plcs, string exportDir)
        {
            foreach (PlcSoftware plc in plcs)
            {
                Console.WriteLine("=== PLC: " + plc.Name + " ===");
                Console.WriteLine("--- Tag Tables ---");
                ListTagTables(plc.TagTableGroup, "  ");

                Console.WriteLine("--- Blocks ---");
                ListBlocks(plc.BlockGroup, "  ");

                Console.WriteLine("--- External Sources ---");
                ListExternalSources(plc.ExternalSourceGroup, "  ");

                if (!string.IsNullOrWhiteSpace(exportDir))
                {
                    string plcExportDir = plcs.Count > 1
                        ? Path.Combine(exportDir, SanitizeFileName(plc.Name))
                        : exportDir;
                    Directory.CreateDirectory(plcExportDir);
                    ExportBlocks(plc.BlockGroup, plcExportDir);
                }
            }
        }

        private static string SanitizeFileName(string name)
        {
            return string.Join("_", name.Split(Path.GetInvalidFileNameChars()));
        }

        private static void ListTagTables(PlcTagTableGroup group, string indent)
        {
            foreach (PlcTagTable table in group.TagTables)
            {
                Console.WriteLine(indent + "TagTable: " + table.Name + " (Tags: " + table.Tags.Count + ")");
                foreach (PlcTag tag in table.Tags)
                {
                    string comment = "";
                    if (tag.Comment != null)
                    {
                        foreach (var item in tag.Comment.Items)
                        {
                            if (!string.IsNullOrWhiteSpace(item.Text))
                            {
                                comment = item.Text;
                                break;
                            }
                        }
                    }
                    Console.WriteLine($"{indent}  Tag: {tag.Name} | {tag.DataTypeName} | {tag.LogicalAddress} | {comment}");
                }
            }
            foreach (PlcTagTableGroup sub in group.Groups)
            {
                Console.WriteLine(indent + "TagGroup: " + sub.Name);
                ListTagTables(sub, indent + "  ");
            }
        }

        private static void ListBlocks(PlcBlockGroup group, string indent)
        {
            foreach (PlcBlock block in group.Blocks)
            {
                Console.WriteLine($"{indent}Block: {block.Name} | Type={block.GetType().Name} | Number={block.Number} | Lang={block.ProgrammingLanguage}");
            }
            foreach (PlcBlockGroup sub in group.Groups)
            {
                Console.WriteLine(indent + "BlockGroup: " + sub.Name);
                ListBlocks(sub, indent + "  ");
            }
        }

        private static void ListExternalSources(PlcExternalSourceGroup group, string indent)
        {
            foreach (PlcExternalSource src in group.ExternalSources)
            {
                Console.WriteLine(indent + "ExternalSource: " + src.Name);
            }
            foreach (PlcExternalSourceGroup sub in group.Groups)
            {
                Console.WriteLine(indent + "ExternalSourceGroup: " + sub.Name);
                ListExternalSources(sub, indent + "  ");
            }
        }

        private static void ExportBlocks(PlcBlockGroup group, string exportDir)
        {
            Directory.CreateDirectory(exportDir);
            foreach (PlcBlock block in group.Blocks)
            {
                string safeName = SanitizeFileName(block.Name);
                string outFile = Path.Combine(exportDir, safeName + ".xml");
                try
                {
                    if (File.Exists(outFile)) File.Delete(outFile);
                    block.Export(new FileInfo(outFile), ExportOptions.WithDefaults);
                    Console.WriteLine("  Exported: " + outFile);
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"  Skip export {block.Name}: {ex.Message}");
                }
            }
            foreach (PlcBlockGroup sub in group.Groups)
            {
                string subDir = Path.Combine(exportDir, SanitizeFileName(sub.Name));
                ExportBlocks(sub, subDir);
            }
        }

        private static bool HasUtf8Bom(byte[] bytes)
        {
            return bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
        }

        private static string ReadTextSafely(string filePath)
        {
            byte[] raw = File.ReadAllBytes(filePath);
            if (HasUtf8Bom(raw))
            {
                return Encoding.UTF8.GetString(raw, 3, raw.Length - 3);
            }

            try
            {
                var strictUtf8 = new UTF8Encoding(false, true);
                return strictUtf8.GetString(raw);
            }
            catch (DecoderFallbackException)
            {
                Console.WriteLine($"  Note: '{Path.GetFileName(filePath)}' is not UTF-8; decoding with system default code page.");
                return Encoding.Default.GetString(raw);
            }
        }

        private static void ImportSources(PlcSoftware plc, string importDir)
        {
            string[] files = Directory.GetFiles(importDir, "*.scl");
            Array.Sort(files, StringComparer.OrdinalIgnoreCase);
            UTF8Encoding utf8Bom = new UTF8Encoding(true);
            string tempDir = Path.Combine(Path.GetTempPath(), "tia-openness-scl-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDir);

            try
            {
                foreach (string file in files)
                {
                    // Stage a UTF-8 with BOM copy in tempDir so original .scl files are never mutated
                    string text = ReadTextSafely(file);
                    string fileName = Path.GetFileName(file);
                    string stagedPath = Path.Combine(tempDir, fileName);
                    File.WriteAllText(stagedPath, text, utf8Bom);

                    PlcExternalSource existingSrc = plc.ExternalSourceGroup.ExternalSources.Find(fileName);
                    if (existingSrc != null) existingSrc.Delete();

                    PlcExternalSource src = plc.ExternalSourceGroup.ExternalSources.CreateFromFile(fileName, stagedPath);
                    Console.WriteLine("Added external source: " + fileName);
                    src.GenerateBlocksFromSource();
                    Console.WriteLine("Generated blocks from: " + fileName);
                }
            }
            finally
            {
                try { Directory.Delete(tempDir, true); } catch { }
            }
        }

        private static bool CompilePlc(PlcSoftware plc)
        {
            ICompilable compilable = plc.GetService<ICompilable>();
            if (compilable == null)
            {
                Console.WriteLine("PlcSoftware is not ICompilable.");
                return false;
            }

            CompilerResult result = compilable.Compile();
            Console.WriteLine($"Compile Result for {plc.Name}: State={result.State}, Errors={result.ErrorCount}, Warnings={result.WarningCount}");
            PrintCompilerMessages(result.Messages, "  ");
            return result.ErrorCount == 0;
        }

        private static void PrintCompilerMessages(CompilerResultMessageComposition messages, string indent)
        {
            foreach (CompilerResultMessage msg in messages)
            {
                Console.WriteLine($"{indent}[{msg.State}] {msg.Path}: {msg.Description}");
                if (msg.Messages != null && msg.Messages.Count > 0)
                {
                    PrintCompilerMessages(msg.Messages, indent + "  ");
                }
            }
        }

        private static string TryGetAttr(IEngineeringObject obj, string attrName)
        {
            if (obj == null) return null;
            try
            {
                object val = obj.GetAttribute(attrName);
                return val != null ? val.ToString() : null;
            }
            catch
            {
                return null;
            }
        }

        private static string JsonStr(string s)
        {
            if (s == null) return "null";
            var sb = new StringBuilder(s.Length + 2);
            sb.Append('"');
            foreach (char c in s)
            {
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default:
                        if (c < 32) sb.Append("\\u").Append(((int)c).ToString("x4"));
                        else sb.Append(c);
                        break;
                }
            }
            sb.Append('"');
            return sb.ToString();
        }

        private static void InspectHardware(Project project, List<PlcSoftware> plcs, string hwJsonPath)
        {
            Console.WriteLine("=== Hardware & Network Inventory ===");
            var json = new StringBuilder();
            json.AppendLine("{");
            json.AppendLine($"  \"project\": {JsonStr(project.Name)},");
            json.AppendLine("  \"devices\": [");

            for (int d = 0; d < project.Devices.Count; d++)
            {
                Device device = project.Devices[d];
                string devType = TryGetAttr(device, "TypeIdentifier") ?? "";
                Console.WriteLine($"Device: {device.Name} | Type={devType}");

                json.AppendLine("    {");
                json.AppendLine($"      \"name\": {JsonStr(device.Name)},");
                json.AppendLine($"      \"typeIdentifier\": {JsonStr(devType)},");
                json.AppendLine("      \"items\": [");
                var itemJsons = new List<string>();
                InspectDeviceItems(device.DeviceItems, "  ", itemJsons);
                for (int i = 0; i < itemJsons.Count; i++)
                {
                    json.Append(itemJsons[i]);
                    json.AppendLine(i + 1 < itemJsons.Count ? "," : "");
                }
                json.AppendLine("      ]");
                json.Append("    }");
                json.AppendLine(d + 1 < project.Devices.Count ? "," : "");
            }
            json.AppendLine("  ],");

            Console.WriteLine("=== Technology Objects (Axes / Servos) ===");
            json.AppendLine("  \"plcs\": [");
            for (int p = 0; p < plcs.Count; p++)
            {
                PlcSoftware plc = plcs[p];
                Console.WriteLine($"PLC: {plc.Name}");
                var toJsons = new List<string>();
                InspectTechnologicalObjects(plc, "  ", toJsons);

                json.AppendLine("    {");
                json.AppendLine($"      \"name\": {JsonStr(plc.Name)},");
                json.AppendLine("      \"technologicalObjects\": [");
                for (int t = 0; t < toJsons.Count; t++)
                {
                    json.Append(toJsons[t]);
                    json.AppendLine(t + 1 < toJsons.Count ? "," : "");
                }
                json.AppendLine("      ]");
                json.Append("    }");
                json.AppendLine(p + 1 < plcs.Count ? "," : "");
            }
            json.AppendLine("  ]");
            json.AppendLine("}");

            if (!string.IsNullOrWhiteSpace(hwJsonPath))
            {
                string dir = Path.GetDirectoryName(Path.GetFullPath(hwJsonPath));
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllText(hwJsonPath, json.ToString(), new UTF8Encoding(false));
                Console.WriteLine("Exported hardware inventory JSON: " + hwJsonPath);
            }
        }

        private static void InspectDeviceItems(DeviceItemComposition items, string indent, List<string> itemJsons)
        {
            if (items == null) return;
            foreach (DeviceItem item in items)
            {
                string typeId = TryGetAttr(item, "TypeIdentifier") ?? "";
                string cls = item.Classification.ToString();
                int pos = item.PositionNumber;
                string pnName = TryGetAttr(item, "PnDeviceName");

                var addrSummaries = new List<string>();
                var addrJsons = new List<string>();
                try
                {
                    if (item.Addresses != null)
                    {
                        foreach (Address addr in item.Addresses)
                        {
                            string ioType = addr.IoType.ToString();
                            int start = addr.StartAddress;
                            int len = addr.Length;
                            addrSummaries.Add($"{ioType}:{start}..{start + Math.Max(0, len - 1)}");
                            addrJsons.Add($"{{\"ioType\":{JsonStr(ioType)},\"start\":{start},\"length\":{len}}}");
                        }
                    }
                }
                catch { }

                var netSummaries = new List<string>();
                var netJsons = new List<string>();
                try
                {
                    NetworkInterface ni = item.GetService<NetworkInterface>();
                    if (ni != null && ni.Nodes != null)
                    {
                        foreach (Node node in ni.Nodes)
                        {
                            string ip = TryGetAttr(node, "Address") ?? "";
                            string mask = TryGetAttr(node, "SubnetMask") ?? "";
                            string subnet = node.ConnectedSubnet != null ? node.ConnectedSubnet.Name : "";
                            if (!string.IsNullOrEmpty(ip) || !string.IsNullOrEmpty(subnet))
                            {
                                netSummaries.Add($"IP={ip}/{mask} Subnet={subnet}");
                                netJsons.Add($"{{\"ip\":{JsonStr(ip)},\"subnetMask\":{JsonStr(mask)},\"subnet\":{JsonStr(subnet)}}}");
                            }
                        }
                    }
                }
                catch { }

                var line = new StringBuilder();
                line.Append($"{indent}Item: {item.Name} | Class={cls} | Pos={pos}");
                if (!string.IsNullOrEmpty(typeId)) line.Append($" | Type={typeId}");
                if (!string.IsNullOrEmpty(pnName)) line.Append($" | PN={pnName}");
                if (addrSummaries.Count > 0) line.Append($" | Addr=[{string.Join(", ", addrSummaries)}]");
                if (netSummaries.Count > 0) line.Append($" | Net=[{string.Join("; ", netSummaries)}]");
                Console.WriteLine(line.ToString());

                itemJsons.Add(
                    "        {" +
                    $"\"name\":{JsonStr(item.Name)}," +
                    $"\"classification\":{JsonStr(cls)}," +
                    $"\"position\":{pos}," +
                    $"\"typeIdentifier\":{JsonStr(typeId)}," +
                    $"\"pnDeviceName\":{JsonStr(pnName)}," +
                    $"\"addresses\":[{string.Join(",", addrJsons)}]," +
                    $"\"networkNodes\":[{string.Join(",", netJsons)}]" +
                    "}"
                );

                if (item.DeviceItems != null && item.DeviceItems.Count > 0)
                {
                    InspectDeviceItems(item.DeviceItems, indent + "  ", itemJsons);
                }
            }
        }

        private static void InspectTechnologicalObjects(PlcSoftware plc, string indent, List<string> toJsons)
        {
            try
            {
                PropertyInfo prop = plc.GetType().GetProperty("TechnologicalObjectGroup");
                object toGroup = prop != null ? prop.GetValue(plc, null) : null;
                if (toGroup == null)
                {
                    Console.WriteLine(indent + "(No TechnologicalObjectGroup exposed on this PLC/version)");
                    return;
                }
                WalkTechnologicalObjectGroup(toGroup, indent, "", toJsons);
            }
            catch (Exception ex)
            {
                Console.WriteLine($"{indent}(Skipped TechnologicalObjects: {ex.Message})");
            }
        }

        private static void WalkTechnologicalObjectGroup(object group, string indent, string pathPrefix, List<string> toJsons)
        {
            Type gType = group.GetType();
            PropertyInfo objsProp = gType.GetProperty("TechnologicalObjects");
            if (objsProp != null)
            {
                var objs = objsProp.GetValue(group, null) as System.Collections.IEnumerable;
                if (objs != null)
                {
                    foreach (object toObj in objs)
                    {
                        if (toObj == null) continue;
                        IEngineeringObject eng = toObj as IEngineeringObject;
                        string name = TryGetAttr(eng, "Name") ?? toObj.ToString();
                        string number = TryGetAttr(eng, "Number") ?? "";
                        string toType = TryGetAttr(eng, "TOType") ?? toObj.GetType().Name;
                        string fullPath = string.IsNullOrEmpty(pathPrefix) ? name : pathPrefix + "/" + name;
                        Console.WriteLine($"{indent}TO: {fullPath} | Number={number} | Type={toType}");
                        toJsons.Add(
                            "        {" +
                            $"\"name\":{JsonStr(name)}," +
                            $"\"group\":{JsonStr(pathPrefix)}," +
                            $"\"number\":{JsonStr(number)}," +
                            $"\"type\":{JsonStr(toType)}" +
                            "}"
                        );
                    }
                }
            }

            PropertyInfo groupsProp = gType.GetProperty("Groups");
            if (groupsProp != null)
            {
                var subGroups = groupsProp.GetValue(group, null) as System.Collections.IEnumerable;
                if (subGroups != null)
                {
                    foreach (object sub in subGroups)
                    {
                        if (sub == null) continue;
                        string subName = TryGetAttr(sub as IEngineeringObject, "Name") ?? "Group";
                        string subPath = string.IsNullOrEmpty(pathPrefix) ? subName : pathPrefix + "/" + subName;
                        Console.WriteLine($"{indent}TOGroup: {subName}");
                        WalkTechnologicalObjectGroup(sub, indent + "  ", subPath, toJsons);
                    }
                }
            }
        }
    }

    internal sealed class Options
    {
        public bool Headless { get; private set; }
        public string ProjectPath { get; private set; }
        public string PublicApiPath { get; private set; }
        public string PlcName { get; private set; }
        public bool DryRun { get; private set; }
        public bool SaveOnError { get; private set; }
        public bool ReplaceLanguage { get; private set; }
        public bool Inspect { get; private set; }
        public bool InspectHw { get; private set; }
        public string HwJsonPath { get; private set; }
        public bool Compile { get; private set; }
        public string ExportDir { get; private set; }
        public string ImportDir { get; private set; }
        public string ImportXml { get; private set; }
        public string ImportXmlDir { get; private set; }
        public List<string> DeleteBlocks { get; private set; }

        private Options()
        {
            Headless = false;
            DryRun = true;
            DeleteBlocks = new List<string>();
        }

        public static void PrintUsage()
        {
            Console.WriteLine("TiaOpennessController - Siemens TIA Portal Openness CLI (V15-V21)");
            Console.WriteLine();
            Console.WriteLine("Options:");
            Console.WriteLine("  --headless              Start TIA Portal without UI (if not attaching)");
            Console.WriteLine("  --ui                    Start TIA Portal with UI (default)");
            Console.WriteLine("  --project <path>        Path to .ap* TIA Portal project");
            Console.WriteLine("  --api <dir>             Override Siemens.Engineering.dll PublicAPI directory");
            Console.WriteLine("  --plc <name>            Target PlcSoftware name (defaults to first PLC)");
            Console.WriteLine("  --inspect               Print devices, tag tables, blocks, and external sources");
            Console.WriteLine("  --inspect-hw            Print hardware, MLFB, IO addresses, IP/subnet, and TO axes");
            Console.WriteLine("  --hw-json <file>        Export hardware & TO inventory as JSON (implies --inspect-hw)");
            Console.WriteLine("  --export <dir>          Export all PLC blocks as XML (with --inspect)");
            Console.WriteLine("  --import <dir>          Import all *.scl files (staged as UTF-8 with BOM)");
            Console.WriteLine("  --import-xml <file>     Import a single block XML file");
            Console.WriteLine("  --import-xml-dir <dir>  Import all *.xml block files from directory");
            Console.WriteLine("  --replace-language      Delete existing block if XML language differs before import");
            Console.WriteLine("  --delete-block <name>   Delete block by name (searches subfolders recursively)");
            Console.WriteLine("  --compile               Compile PlcSoftware after changes");
            Console.WriteLine("  --write                 Save project (skipped if compile fails unless --save-on-error)");
            Console.WriteLine("  --save-on-error         Allow project.Save() even when --compile reports errors");
            Console.WriteLine("  -h, --help              Show this help message and exit");
        }

        public static Options Parse(string[] args)
        {
            Options options = new Options();
            for (int i = 0; i < args.Length; i++)
            {
                string arg = args[i];
                if (arg == "--headless") options.Headless = true;
                else if (arg == "--ui") options.Headless = false;
                else if (arg == "--write") options.DryRun = false;
                else if (arg == "--save-on-error") options.SaveOnError = true;
                else if (arg == "--replace-language") options.ReplaceLanguage = true;
                else if (arg == "--inspect") options.Inspect = true;
                else if (arg == "--inspect-hw") options.InspectHw = true;
                else if (arg == "--compile") options.Compile = true;
                else if (arg == "--project" && i + 1 < args.Length) options.ProjectPath = args[++i];
                else if (arg == "--api" && i + 1 < args.Length) options.PublicApiPath = args[++i];
                else if (arg == "--plc" && i + 1 < args.Length) options.PlcName = args[++i];
                else if (arg == "--hw-json" && i + 1 < args.Length) options.HwJsonPath = args[++i];
                else if (arg == "--export" && i + 1 < args.Length) options.ExportDir = args[++i];
                else if (arg == "--import" && i + 1 < args.Length) options.ImportDir = args[++i];
                else if (arg == "--import-xml" && i + 1 < args.Length) options.ImportXml = args[++i];
                else if (arg == "--import-xml-dir" && i + 1 < args.Length) options.ImportXmlDir = args[++i];
                else if (arg == "--delete-block" && i + 1 < args.Length) options.DeleteBlocks.Add(args[++i]);
                else if (arg == "--help" || arg == "-h") { PrintUsage(); Environment.Exit(0); }
                else throw new ArgumentException("Unknown or incomplete argument: " + arg);
            }
            return options;
        }
    }
}
'@

$publicApiXml = [System.Security.SecurityElement]::Escape($publicApi)
$publicApiCs = $publicApi.Replace('"', '""')
$csproj = $csprojTemplate.Replace("__PUBLIC_API__", $publicApiXml)
$program = $programTemplate.Replace("__PUBLIC_API__", $publicApiCs)

Set-Content -LiteralPath (Join-Path $target "$ProjectName.csproj") -Value $csproj -Encoding UTF8
Set-Content -LiteralPath (Join-Path $target "Program.cs") -Value $program -Encoding UTF8

Write-Host "Created TIA Openness Pro controller at $target"
Write-Host "TIA version: $resolvedTiaVersion"
Write-Host "PublicAPI path: $publicApi"
Write-Host "Build with: dotnet build `"$target`""
