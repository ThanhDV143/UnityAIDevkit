# UnityAIDevkit

Interactive installer for the AI coding tools I use with Unity on Windows: T3 Code, Claude Code, Codex CLI, CodeGraph, plus the Unity MCP / Unity skills configuration for Claude Code, Codex and Antigravity.

## Run

In Windows PowerShell:

```powershell
irm https://raw.githubusercontent.com/ThanhDV143/UnityAIDevkit/main/install.ps1 | iex
```

From a local checkout:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\UnityAIDevkit.ps1
```

## Menu

| Key | Action |
|---|---|
| 1 | Install / Update all, then configure T3 and sync agents |
| 2 | Install / Update chosen components |
| 3 | Configure T3 and telemetry |
| 4 | Sync guidelines, MCP, skills |
| 5 | Check status |
| 6 | Uninstall (configuration only / programs / programs + data) |

Logs and backups of every changed file: `%LOCALAPPDATA%\UnityAIDevkit`.

See [docs/DESIGN.md](docs/DESIGN.md) for what each step does and why.

## Tests

The tests run every flow on a throw-away fake machine (temp HOME, fake `claude` / `codex` / `winget` / `codegraph` / `uv` / `git` CLIs that only log their arguments), so they never touch the real machine or the network. They need Pester 5.5+:

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
```
