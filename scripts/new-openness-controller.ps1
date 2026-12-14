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
                    foreach (TiaPortalProcess proc in TiaPortal.GetProcesses())
                    {
                        if (proc.ProjectPath != null &&
                            string.Equals(Path.GetFullPath(proc.ProjectPath.FullName), Path.GetFullPath(options.ProjectPath), StringComparison.OrdinalIgnoreCase))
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

                if (options.Inspect)
                {
                    InspectProject(plcs, options.ExportDir);
                }

                if (options.DeleteBlocks.Count > 0)
                {
                    if (plcs.Count == 0) throw new InvalidOperationException("No PlcSoftware found in project.");
                    PlcSoftware plc = plcs[0];
                    foreach (string blockName in options.DeleteBlocks)
                    {
                        PlcBlock existing = plc.BlockGroup.Blocks.Find(blockName);
                        if (existing != null)
                        {
                            existing.Delete();
                            Console.WriteLine("Deleted existing block: " + blockName);
                        }
                    }
                }

                if (!string.IsNullOrWhiteSpace(options.ImportDir))
                {
                    if (plcs.Count == 0) throw new InvalidOperationException("No PlcSoftware found in project.");
                    ImportSources(plcs[0], options.ImportDir);
                }

                if (!string.IsNullOrWhiteSpace(options.ImportXmlDir))
                {
                    if (plcs.Count == 0) throw new InvalidOperationException("No PlcSoftware found in project.");
                    PlcSoftware plc = plcs[0];
                    string[] xmlFiles = Directory.GetFiles(options.ImportXmlDir, "*.xml");
                    Array.Sort(xmlFiles, StringComparer.OrdinalIgnoreCase);
                    foreach (string xf in xmlFiles)
                    {
                        plc.BlockGroup.Blocks.Import(new FileInfo(xf), ImportOptions.Override);
                        Console.WriteLine("Imported XML block: " + xf);
                    }
                }

                if (!string.IsNullOrWhiteSpace(options.ImportXml))
                {
                    if (plcs.Count == 0) throw new InvalidOperationException("No PlcSoftware found in project.");
                    plcs[0].BlockGroup.Blocks.Import(new FileInfo(options.ImportXml), ImportOptions.Override);
                    Console.WriteLine("Imported XML block: " + options.ImportXml);
                }

                if (options.Compile)
                {
                    foreach (PlcSoftware plc in plcs)
                    {
                        if (!CompilePlc(plc)) exitCode = 2;
                    }
                }

                if (!options.DryRun)
                {
                    project.Save();
                    Console.WriteLine("Project saved.");

                    if (!string.IsNullOrWhiteSpace(options.ImportDir) || !string.IsNullOrWhiteSpace(options.ImportXml) || !string.IsNullOrWhiteSpace(options.ImportXmlDir))
                    {
                        Console.WriteLine("=== Read-back verification after save ===");
                        foreach (PlcSoftware plc in plcs)
                        {
                            ListBlocks(plc.BlockGroup, "  ");
                        }
                    }
                }
                else
                {
                    Console.WriteLine("Dry run: no save performed.");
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
                    Directory.CreateDirectory(exportDir);
                    ExportBlocks(plc.BlockGroup, exportDir);
                }
            }
        }

        private static void ListTagTables(PlcTagTableGroup group, string indent)
        {
            foreach (PlcTagTable table in group.TagTables)
            {
                Console.WriteLine(indent + "TagTable: " + table.Name + " (Tags: " + table.Tags.Count + ")");
                foreach (PlcTag tag in table.Tags)
                {
                    string comment = tag.Comment != null && tag.Comment.Items.Count > 0 ? tag.Comment.Items[0].Text : "";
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
            foreach (PlcBlock block in group.Blocks)
            {
                string safeName = string.Join("_", block.Name.Split(Path.GetInvalidFileNameChars()));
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
                ExportBlocks(sub, exportDir);
            }
        }

        private static void ImportSources(PlcSoftware plc, string importDir)
        {
            string[] files = Directory.GetFiles(importDir, "*.scl");
            Array.Sort(files, StringComparer.OrdinalIgnoreCase);
            UTF8Encoding utf8Bom = new UTF8Encoding(true);

            foreach (string file in files)
            {
                // Enforce UTF-8 with BOM so Chinese identifiers/comments never mojibake in TIA Portal
                string text = File.ReadAllText(file, Encoding.UTF8);
                File.WriteAllText(file, text, utf8Bom);

                string fileName = Path.GetFileName(file);
                PlcExternalSource existingSrc = plc.ExternalSourceGroup.ExternalSources.Find(fileName);
                if (existingSrc != null) existingSrc.Delete();

                PlcExternalSource src = plc.ExternalSourceGroup.ExternalSources.CreateFromFile(fileName, file);
                Console.WriteLine("Added external source: " + fileName);
                src.GenerateBlocksFromSource();
                Console.WriteLine("Generated blocks from: " + fileName);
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
    }

    internal sealed class Options
    {
        public bool Headless { get; private set; }
        public string ProjectPath { get; private set; }
        public string PublicApiPath { get; private set; }
        public bool DryRun { get; private set; }
        public bool Inspect { get; private set; }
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

        public static Options Parse(string[] args)
        {
            Options options = new Options();
            for (int i = 0; i < args.Length; i++)
            {
                string arg = args[i];
                if (arg == "--headless") options.Headless = true;
                else if (arg == "--ui") options.Headless = false;
                else if (arg == "--write") options.DryRun = false;
                else if (arg == "--inspect") options.Inspect = true;
                else if (arg == "--compile") options.Compile = true;
                else if (arg == "--project" && i + 1 < args.Length) options.ProjectPath = args[++i];
                else if (arg == "--api" && i + 1 < args.Length) options.PublicApiPath = args[++i];
                else if (arg == "--export" && i + 1 < args.Length) options.ExportDir = args[++i];
                else if (arg == "--import" && i + 1 < args.Length) options.ImportDir = args[++i];
                else if (arg == "--import-xml" && i + 1 < args.Length) options.ImportXml = args[++i];
                else if (arg == "--import-xml-dir" && i + 1 < args.Length) options.ImportXmlDir = args[++i];
                else if (arg == "--delete-block" && i + 1 < args.Length) options.DeleteBlocks.Add(args[++i]);
                else if (arg == "--help" || arg == "-h") { Environment.Exit(0); }
                else throw new ArgumentException("Unknown or incomplete argument: " + arg);
            }
            return options;
        }
    }
}
'@

$csproj = $csprojTemplate.Replace("__PUBLIC_API__", $publicApi)
$program = $programTemplate.Replace("__PUBLIC_API__", $publicApi)

Set-Content -LiteralPath (Join-Path $target "$ProjectName.csproj") -Value $csproj -Encoding UTF8
Set-Content -LiteralPath (Join-Path $target "Program.cs") -Value $program -Encoding UTF8

Write-Host "Created TIA Openness Pro controller at $target"
Write-Host "TIA version: $resolvedTiaVersion"
Write-Host "PublicAPI path: $publicApi"
Write-Host "Build with: dotnet build `"$target`""
