# 🚀 TIA Openness Pro

![TIA Portal](https://img.shields.io/badge/TIA%20Portal-V15--V21-0f766e)
![Openness](https://img.shields.io/badge/Siemens-Openness-2563eb)
![AI Ready](https://img.shields.io/badge/AI-Ready-7c3aed)
![Windows](https://img.shields.io/badge/Platform-Windows-475569)

实战级 **Siemens TIA Portal Openness（V15–V21）** 与 PLC 自动化工程 AI Skill，覆盖多盘符自动探测、附加已打开博途进程、SCL/LAD 双向导入与编译、防同周期连跳梯形图生成及 Factory I/O 联调最佳实践。

## ✨ 核心增强特性

- **全盘符 + 注册表自动探测**：不再写死 `C:\Program Files`，自动扫描所有本地盘符（如 `D:\Portal\Portal V18`、`D:\Portalv21\Portal V21`）及注册表定位 `Siemens.Engineering.dll`。
- **智能附加（Attach）已开博途**：优先通过 `TiaPortal.GetProcesses()` 附加到桌面已打开的目标项目，操作完成后不会误关你的博途窗口。
- **开箱即用 CLI 控制器**：内置 `--inspect`（读取设备、全量变量表、块列表）、`--inspect-hw` / `--hw-json <file>`（导出硬件 MLFB、IO 地址段、IP/子网/PROFINET 名称与伺服工艺对象 TO 清单）、`--export`（保留子组目录）、`--plc`（多 PLC 选择）、`--import`（**临时目录转 UTF-8 with BOM**，不改坏原 `.scl` 文件）、`--import-xml` / `--import-xml-dir`、`--replace-language`（跨语言自动先删后导）、`--delete-block`（递归查找子组）、`--compile`、`--write`（编译报错默认不保存，可用 `--save-on-error` 覆盖）、`--help` 与保存后回读确认。
- **可复用 LAD 梯形图生成器**（`scripts/lad_builder.py`）：支持 AI 根据项目自主选择 **启保停法**（`build_start_hold_stop_step`）、**S/R 顺序法**（`build_sr_step_transition`）或 **步号防连跳法**（`build_anti_cascade_networks`），内置 **单一写点输出模板**（`build_output_coil_network`）、网络注释、`render_text_preview` 导入前可读预览、`build_interface_xml`、`build_fc_xml`、`build_fb_xml` 及 XML/连线引用校验（`validate_block_xml`）。
- **Factory I/O 实战经验库**（`references/plc-engineering-patterns.md`）：沉淀反光板光电常闭极性、上电全 0 联机自锁、生成器 `300ms` 单托盘限幅、桁架闭环互锁及堆垛机回原点（`55`）等规范。

## 📦 安装 Skill

复制整个 `tia-openness-pro` 文件夹到你的 AI Agent skills 目录（例如 `~/.gemini/config/skills/tia-openness-pro`），或使用：

```bash
npx skills add https://github.com/xukuncai-hub/tia-openness-pro --skill tia-openness-pro
```

## 🚀 快速开始

生成并构建 Openness 控制器：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\new-openness-controller.ps1 -OutputPath . -ProjectName TiaOpennessController
dotnet build .\TiaOpennessController
```

常用命令示例：

```powershell
# 1. 只读检视项目并导出所有现有块 XML
.\TiaOpennessController\bin\Debug\net48\TiaOpennessController.exe --headless --project "D:\Projects\Demo.ap18" --inspect --export ".\exported"

# 2. 导入 SCL（自动转 UTF-8 BOM）、编译并保存
.\TiaOpennessController\bin\Debug\net48\TiaOpennessController.exe --headless --project "D:\Projects\Demo.ap18" --import ".\scl_sources" --compile --write

# 3. 导入 LAD XML 块（需先确认项目语言 Culture）、编译并保存
.\TiaOpennessController\bin\Debug\net48\TiaOpennessController.exe --headless --project "D:\Projects\Demo.ap18" --import-xml-dir ".\lad_xml" --compile --write
```

## ⚠️ 使用前提与安全提醒

1. 当前 Windows 用户需加入本地用户组 `Siemens TIA Openness`（管理员运行 `net localgroup "Siemens TIA Openness" "$env:USERNAME" /add` 后注销重登）。
2. 操作项目前请先备份；若 `PLC_1` 处于在线监控状态，需先在博途点击 **“转至离线”** 再执行导入。
3. 本项目不包含 Siemens TIA Portal、`Siemens.Engineering.dll` 或任何专有软件，详见 [DISCLAIMER.md](./DISCLAIMER.md)。
