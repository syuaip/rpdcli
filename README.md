# RPDCLI — Windows OS Performance Data Collector (Command-Line Tool)

> A tiny, dependency-free command-line tool that automates the full lifecycle of a Windows
> **Performance Data Collector** — register ➜ start ➜ stop ➜ clean up — with **zero manual
> Perfmon clicking**. It auto-detects SQL Server and Analysis Services instances and captures
> a curated set of counters into a standard **`.BLG`** log, ready for Perfmon, [PAL](https://github.com/clinthuffman/PAL), or AI-assisted analysis.

<p align="left">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Windows-0078D6">
  <img alt="Language" src="https://img.shields.io/badge/language-Delphi%2FPascal-E3342F">
  <img alt="Also" src="https://img.shields.io/badge/edition-PowerShell-5391FE">
  <img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue">
  <img alt="PowerShell version" src="https://img.shields.io/badge/ps1-2.5.2-green">
  <img alt="EXE version" src="https://img.shields.io/badge/exe-2.5.1-green">
</p>

---

## Table of Contents

- [What it does](#what-it-does)
- [Why use it](#why-use-it)
- [How it works](#how-it-works)
- [Two editions: EXE and PowerShell](#two-editions-exe-and-powershell)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Command reference](#command-reference)
- [What gets collected](#what-gets-collected)
- [Analyzing the results](#analyzing-the-results)
- [AI-assisted root-cause analysis](#ai-assisted-root-cause-analysis)
- [Output & working files](#output--working-files)
- [Repository layout](#repository-layout)
- [Building from source](#building-from-source)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)
- [Credits & history](#credits--history)
- [License](#license)

---

## What it does

Capturing Windows performance data for a troubleshooting session normally means clicking
through **Perfmon → Data Collector Sets → User Defined**, hand-picking dozens of counters,
setting sample intervals, starting/stopping the set, and cleaning it up afterwards. It's
slow, error-prone, and hard to do consistently across many servers.

**RPDCLI reduces that whole workflow to four commands:**

```bat
rpdcli -1     :: register the data collector
rpdcli -2     :: start collecting
rpdcli -3     :: stop collecting   (add -debug to keep temp/report files)
rpdcli -4     :: remove the data collector
```

Under the hood it builds a Perfmon data-collector definition (`RDIPDC.xml`), imports it with
the built-in Windows **`logman`** utility, and manages its lifecycle — while **automatically
detecting the SQL Server / SSAS / IIS workloads on the box** and adding the right counters for
each.

---

## Why use it

- **One-shot setup** — no manual counter picking; the right counters are baked in.
- **Workload-aware** — detects installed **SQL Server** (default + named instances),
  **SQL Server Analysis Services (SSAS/OLAP)**, and **IIS**, then includes the matching
  counter groups automatically.
- **Portable & tiny** — a single `RPDCLI.exe` (or `RPDCLI.ps1`) you copy onto the target box.
  No install, no .NET project, no agents.
- **Standard output** — produces a native Perfmon **`.BLG`** binary log that every Windows
  performance tool already understands.
- **Repeatable** — the same counter set, sample interval, and layout on every server, every
  time — ideal for support engagements and fleet troubleshooting.
- **Analysis-ready** — pairs naturally with the [PAL tool](https://github.com/clinthuffman/PAL)
  and with LLMs for root-cause analysis (see [prompt.md](prompt.md)).

---

## How it works

```
        rpdcli -1                 rpdcli -2            (load)           rpdcli -3           rpdcli -4
           │                         │                   │                 │                  │
           ▼                         ▼                   ▼                 ▼                  ▼
  ┌──────────────────┐     ┌──────────────────┐   ┌───────────┐   ┌────────────────┐  ┌──────────────┐
  │ Detect SQL/SSAS/ │     │ logman start     │   │  Windows  │   │ logman stop     │  │ logman delete│
  │ IIS via net start│ ──▶ │ RPDCLI           │──▶│  under    │──▶│ RPDCLI          │─▶│ RPDCLI        │
  │ Build RDIPDC.xml │     │ (begins logging) │   │  load     │   │ → writes .BLG   │  │ + cleanup     │
  │ logman import    │     └──────────────────┘   └───────────┘   │ (+report.html   │  └──────────────┘
  └──────────────────┘                                            │  if -debug)     │
                                                                  └────────────────┘
```

1. **Register (`-1`)** — runs `net start` to discover running services, parses out SQL Server
   and SSAS instance names and whether IIS is present, writes a Perfmon collector definition
   (`RDIPDC.xml`) with the appropriate counters, and imports it as a data collector named
   **`RPDCLI`** via `logman import`.
2. **Start (`-2`)** — `logman start RPDCLI` begins sampling (every **15 seconds**, unlimited
   duration) into a binary log.
3. **Reproduce** — let it run while the server is under load / while you reproduce the issue.
4. **Stop (`-3`)** — `logman stop RPDCLI` finalizes the **`.BLG`** file. With `-debug`, the
   temp/definition files and a generated `report.html` are **kept** for inspection instead of
   being cleaned up.
5. **Remove (`-4`)** — `logman delete RPDCLI` and removes the collector + leftover temp files.

---

## Two editions: EXE and PowerShell

| | `RPDCLI.exe` (from `RPDCLI.dpr`) | `RPDCLI.ps1` |
|---|---|---|
| Language | Delphi 7 / Object Pascal | Windows PowerShell |
| Footprint | Single self-contained `.exe`, no runtime deps | Script; runs under built-in PowerShell |
| Best for | Locked-down boxes, no scripting allowed | Boxes where PowerShell execution is permitted |
| Current version | 2.5.1 | 2.5.2 |
| Behavior | Identical command set & counters | Identical command set & counters |
| Exit codes | Not set | `0` OK, `1` action failed, `2` invalid parameter, `3` not elevated |
| On failure | Points you to the `.dat` log | Also prints `logman`'s own error message |

Both editions implement the **same `-1/-2/-3/-4` workflow** and the **same counter set** — pick
whichever fits the target environment's policy.

---

## Requirements

- **Windows** with the built-in **`logman`** and **`perfmon`** utilities (present on all modern
  Windows Server / client editions).
- **Administrator privileges** — the tool must run from an **elevated** command prompt; it
  refuses to continue otherwise.
- **Disk space** for the collected `.BLG` file (performance logs can grow quickly under load).
- For the PowerShell edition: **Windows PowerShell 3.0 or later** (built into Windows Server
  2012 / Windows 8 and newer; PowerShell 7 also works) and permission to run `.ps1` scripts
  (e.g. an appropriate `ExecutionPolicy`).

---

## Installation

1. **Get the tool:**
   - Download the source here, **or**
   - Grab a prebuilt binary from the repo's **Releases** section
     (historically also distributed inside `rditools.zip`).
2. Copy **`RPDCLI.exe`** *or* **`RPDCLI.ps1`** onto the Windows machine whose performance you
   want to capture.

No installer, no registration in Add/Remove Programs — it's a single portable file.

---

## Quick start

```bat
:: 1) Put the tool in a working folder with plenty of free disk space
mkdir C:\PerfmonData
copy RPDCLI.exe C:\PerfmonData

:: 2) Open an ELEVATED command prompt (Run as administrator) and cd into it
cd /d C:\PerfmonData

:: 3) Register, start, (reproduce your issue), stop, remove
rpdcli -1
rpdcli -2
::  ... let it run while the server is under load / reproduce the problem ...
rpdcli -3 -debug
rpdcli -4

:: 4) Analyze the resulting .BLG (and report.html if you used -debug)
```

PowerShell edition equivalent:

```powershell
# From an elevated PowerShell window, in the working folder
Set-ExecutionPolicy -Scope Process Bypass   # only if your policy blocks scripts
.\RPDCLI.ps1 -1          # or -install
.\RPDCLI.ps1 -2          # or -start
.\RPDCLI.ps1 -3 -debug   # or -stop -debug
.\RPDCLI.ps1 -4          # or -clean
$LASTEXITCODE            # 0 = the last step succeeded
```

📺 **Video walkthrough:** https://youtu.be/d8xz5r_b0sQ

---

## Command reference

Each numeric switch has friendly aliases (case-insensitive).

| Command | Aliases | Action |
|---------|---------|--------|
| `-1` | `-i`, `-install`, `-setup`, `-register` | Detect workloads, build the collector definition, and **register** the `RPDCLI` data collector |
| `-2` | `-r`, `-run`, `-start` | **Start** collecting performance data |
| `-3` | `-s`, `-stop` | **Stop** collecting and finalize the `.BLG` file |
| `-4` | `-c`, `-clear`, `-clean`, `-deregister` | **Remove** the data collector and clean up temp files |

**Modifier**

| Flag | Position | Effect |
|------|----------|--------|
| `-debug` (`-d`) | Second argument, after any command | Keep the temp files from this run instead of deleting them. With `-1` this keeps `RDIPDC.xml` and `lmimp.dat`; with `-3` it keeps `lmsto.dat` and the `report.html` / `report.xml` / `report.xsl` that Windows generates when the collector stops |

> Running the tool with **no argument** prints the list of valid parameters. An **unrecognized**
> argument prints a "not a valid parameter" message. Neither makes any changes.

**Exit codes (PowerShell edition, v2.5.2+)**

| Code | Meaning |
|------|---------|
| `0` | Success (or help shown) |
| `1` | The `logman` step failed (the message from `logman` is printed) |
| `2` | Invalid parameter |
| `3` | Not running elevated |

---

## What gets collected

RPDCLI assembles a counter set tuned for **server + SQL Server + SSAS + IIS** troubleshooting.
Sampling is every **15 seconds** with **unlimited duration** (you control the window with
`-2`/`-3`). Highlights:

**Operating system / hardware** (always)
- `\Processor(*)\*`, `\Processor Performance(*)\*`
- `\PhysicalDisk(*)\*` — disk latency, queue length, throughput
- `\Memory\*`, `\Paging File\*`
- `\System\*`, `\Process(*)\*`, `\Network Interface(*)\*`
- `\.NET CLR Memory(_Global_)\*`, `\.NET CLR Exceptions(*)\*`

**SQL Server** (default **and** named instances — `SQLServer:` / `MSSQL$<instance>:`)
- `Wait Statistics(*)`, `Access Methods`, `Buffer Manager`, `Databases(*)`,
  `Latches`, `Locks(_Total)`, `SQL Statistics`, `Transactions`

**SQL Server Analysis Services (SSAS/OLAP)**
- `MSAS*` counter groups (Cache, Connection, Locks, MDX, Memory, Processing, Proc
  Aggregations/Indexes, Storage Engine, Threads, …) — for a default SSAS instance, every
  version from **SSAS 2008 (`MSAS10`) through SSAS 2022 (`MSAS16`)** is requested; named
  instances use `MSOLAP$<instance>:`

**IIS / web stack** (when IIS is detected)
- `Web Service(*)`, `Web Service Cache`, `HTTP Service*`, `W3SVC_W3WP`, `WAS_W3WP`
- `ASP.NET`, `Active Server Pages`

> Named SQL/SSAS instances are injected dynamically based on what `net start` reports, so you
> don't have to know instance names ahead of time.
>
> **Fallback:** if no SQL Server instance is running (or `net start` fails), the tool uses its
> **default** profile: the default-instance `SQLServer:` counters plus `ASP.NET` and
> `Active Server Pages`. Counters that don't exist on the box are simply not collected.

---

## Analyzing the results

After `-3`, you'll have a **`.BLG`** binary performance log. Analyze it any of these ways:

1. **Perfmon (manual)** — open the `.BLG` in Performance Monitor and chart the counters.
2. **`report.html`** — if you stopped with `-3 -debug`, open the auto-generated HTML summary
   in a browser for a quick overview.
3. **PAL tool** — feed the `.BLG` to the
   [Performance Analysis of Logs (PAL)](https://github.com/clinthuffman/PAL) tool to get a
   thresholds-based HTML analysis report (`*_PAL_ANALYSIS.htm`).

---

## AI-assisted root-cause analysis

The repo includes [`prompt.md`](prompt.md) — a ready-made prompt for handing a PAL analysis
report to an LLM to accelerate diagnosis:

> *"Analyze the content of file `XXXXXXX_PAL_ANALYSIS.htm`, dive deep on disk latencies, CPU
> load and SQL Server wait statistics, provide me a list of critical findings based on
> priority, and suggest the most likely root cause(s) of the server issue."*

Workflow: **RPDCLI** (`.BLG`) → **PAL** (`_PAL_ANALYSIS.htm`) → **LLM** (prioritized findings +
root-cause hypotheses).

---

## Output & working files

Run the tool from a dedicated working directory (e.g. `C:\PerfmonData`). Files you'll see:

| File | Purpose |
|------|---------|
| `<COMPUTERNAME>_RDIPDC_yyyyMMdd_HHmm.blg` | ✅ **The collected performance log** (the thing you keep & analyze) |
| `report.html`, `report.xml`, `report.xsl` | Summary report generated by Windows when the collector stops (kept only with `-3 -debug`) |
| `RDIPDC.xml` | Generated Perfmon collector definition (temp) |
| `mssqlinst.dat` | Output of `net start`, used for instance detection (temp) |
| `lmimp.dat`, `lmsta.dat`, `lmsto.dat`, `lmdel.dat` | `logman` command logs (temp) |
| `RDIPDC.lck`, `RDIPDC.log` | Collector lock/log (temp) |

Every run deletes leftover temp files when it starts, and deletes its own temp files when it
finishes unless `-debug` is the second argument. The `.blg` file is never deleted.

> In the PowerShell edition (v2.5.2+), the `.dat` logs capture both the normal output and the
> error output of `net` / `logman`.

---

## Repository layout

```
rpdcli/
├── RPDCLI.dpr      # Delphi/Object Pascal source for RPDCLI.exe (the core tool)
├── RPDCLI.ps1      # PowerShell edition (same workflow & counters)
├── RPDCLI.cfg      # Delphi compiler configuration
├── RPDCLI.dof      # Delphi project options
├── prompt.md       # LLM prompt for analyzing a PAL report
├── README.md       # This file
└── LICENSE         # Apache License 2.0
```

---

## Building from source

The `.exe` is built from `RPDCLI.dpr` with **Delphi 7.0 Ultimate** (the reference binaries were
compiled on a Windows XP VM). To build:

1. Open `RPDCLI.dpr` in Delphi 7 (the project uses `RPDCLI.cfg` / `RPDCLI.dof`).
2. Build the console application (`{$APPTYPE CONSOLE}`) to produce `RPDCLI.exe`.

> It targets classic Win32 APIs (`Windows`, `ShellAPI`, `logman`) and should also compile under
> Free Pascal / Lazarus or newer Delphi with minor adjustments. The PowerShell edition needs no
> build step.

---

## Troubleshooting

- **"Not started in Elevated mode. Tool cannot run any further."**
  You must launch the command prompt / PowerShell **as Administrator**. `logman` requires
  elevation to create and manage data collectors.
- **No SQL/SSAS counters appear.**
  Instances are detected from **running services** via `net start`. Make sure the SQL
  Server / Analysis Services services are actually started before `rpdcli -1`.
- **`.BLG` file grows very large.**
  That's expected under heavy load with a 15s interval. Keep the collection window short — start
  (`-2`), reproduce the issue, stop (`-3`) — and ensure the working directory has free space.
- **"Collector creation failed" / "starting failed" / "stopping failed".**
  Re-run the same command with `-debug` as the second argument (e.g. `rpdcli -1 -debug`) and
  read the matching `.dat` file (`lmimp.dat`, `lmsta.dat`, `lmsto.dat`, `lmdel.dat`). The
  PowerShell edition also prints `logman`'s error message and exit code directly.
- **PowerShell: "A parameter cannot be found that matches parameter name 'install'"**, or
  `-debug` doesn't keep any files.
  You're running `RPDCLI.ps1` v2.5.1, where only `-1`…`-4` worked. Update to v2.5.2.
- **`logman` says the collector already exists.**
  Run `rpdcli -4` to remove a previous `RPDCLI` collector, then re-register with `-1`.
- **PowerShell won't run the script.**
  Adjust your execution policy (e.g. run an elevated
  `Set-ExecutionPolicy -Scope Process Bypass`) per your organization's policy.

---

## FAQ

**Does it need SQL Server installed?**
No. On a plain Windows box it still collects the OS/hardware counters. Named SQL Server
instances, SSAS and the full IIS counter group are added only when those workloads are
detected. With no SQL Server running, the default-instance SQL counters are still requested and
Perfmon simply skips them (see the fallback note under
[What gets collected](#what-gets-collected)).

**Does it modify my server or SQL Server?**
No. It only creates/starts/stops/deletes a Perfmon **data collector** via `logman` and writes
log files into its working directory.

**What's the sample interval / how long does it run?**
15-second samples, unlimited duration — you bound the window yourself with `-2` (start) and
`-3` (stop).

**EXE or PowerShell — which should I use?**
Same commands and counters. Use the `.exe` on locked-down boxes; use the `.ps1` where scripting
is allowed and you'd rather read/modify the source. The `.ps1` also sets exit codes and prints
`logman`'s error messages, which helps when you call it from other scripts.

**Where does the name come from?**
**RPDCLI** = **R**eksadata **P**erformance **D**ata collector, **CLI** edition — originally an
internal tool at PT. Reksa Data Indonesia, later open-sourced.

---

## Credits & history

- **Version 2.5.2 (PowerShell edition)** — word switches (`-install`, `-start`, `-stop`,
  `-clean`, …) and `-debug` work again; all files are written to the folder the script runs
  from; the default SSAS instance is detected correctly; the collector XML uses `<Name>`
  elements again; each step's result comes from `logman`'s exit code, so it works on
  non-English Windows; exit codes added; requires PowerShell 3.0+.
- **Version 2.5.1** — version text updated, SSAS 2019 counters added, `FileContent` enabled,
  and the `-debug` flag introduced (keeps temp/report files for examination).
- © 2016–2020 **PT. Reksa Data Indonesia** (decommissioned).
- © 2020–2022 **Arief Nugraha** — released to the public under the Apache License 2.0.
- PowerShell edition converted with the help of **Amazon Q**.

Related: the [PAL tool](https://github.com/clinthuffman/PAL) by Clint Huffman for analyzing the
resulting `.BLG` logs.

---

## License

Licensed under the **Apache License 2.0** — see [`LICENSE`](LICENSE) for the full text. You may
use, modify, and distribute this software under the terms of that license.

---

<sub>RPDCLI — stop clicking through Perfmon. Register, collect, analyze, clean up — from the command line.</sub>
