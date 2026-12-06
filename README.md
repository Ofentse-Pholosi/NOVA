# NOVA

A small, voice-driven desktop assistant for Windows, inspired by movie-style AI
sidekicks. NOVA greets you when you sign in, and NOVA Dev briefs you on your
code projects when you sit down to work.

Everything runs locally in PowerShell. There's nothing to build.

## NOVA: the sign-in briefing

Every time you sign in, NOVA:

1. waits for your Wi-Fi to connect
2. pops up a holographic window with a 3D orb that pulses as it speaks
3. greets you and tells you the time, date and network you're on
4. reads the weather for your area: now, today's high and low, and rain warnings
5. checks the PC's health: processor, memory, disk space, battery, and any
   unexpected shutdowns, blue screens or critical errors in the last 24 hours

## NOVA Dev: the project briefing

A quiet watcher starts with Windows. When you open **Antigravity** or your
**projects folder** in File Explorer, NOVA Dev:

- finds the two git projects you worked on most recently
- tells you where each one stands: branch, last commit, uncommitted changes
- nudges you about housekeeping: unpushed commits, branches that were never
  pushed, projects with no remote, stale changes and forgotten stashes
- asks a **local AI** ([Ollama](https://ollama.com)) to suggest a concrete next
  step for each project, then asks you one useful question
- gives you buttons to open a project in Antigravity or push it, and a reply
  box to keep the conversation going

On a PC without a GPU, local AI is slow, so NOVA Dev works out its suggestions
in the background when you **close** Antigravity. Next time you open it, the
suggestions are ready instantly, as long as the projects haven't changed since.

## Requirements

- Windows 10 or 11 with Windows PowerShell 5.1 (built in)
- Python 3 with [edge-tts](https://github.com/rany2/edge-tts) for the natural
  neural voice: `pip install edge-tts`. Without it, NOVA uses the built-in
  Windows voice.
- For NOVA Dev: [git](https://git-scm.com), [Ollama](https://ollama.com) with a
  model pulled (the default is `qwen3.5:9b-q4_K_M`), and optionally the
  Antigravity IDE

## Install

```powershell
git clone https://github.com/<you>/NOVA.git
cd NOVA
copy settings.example.ps1 settings.ps1   # then edit settings.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

The installer:

- copies everything to `%LOCALAPPDATA%\Nova`
- adds two shortcuts to your Startup folder: the sign-in briefing and the
  NOVA Dev watcher
- adds a **NOVA Dev** Start-menu shortcut so you can bring it up any time

Run the installer again after changing settings or pulling updates.

To uninstall:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

## Settings

Copy `settings.example.ps1` to `settings.ps1` and change what you like: what
NOVA calls you, your town, the voice, your projects folder, the AI model and
how long to wait between pop-ups. `settings.ps1` is git-ignored, so personal
details stay on your machine.

## Files

| File | What it does |
| --- | --- |
| `nova.ps1` | Sign-in briefing: network, weather, PC health, voice and window |
| `nova-dev.ps1` | Project briefing: git state, AI suggestions, interactive window |
| `nova-dev-watcher.ps1` | Background watcher that triggers NOVA Dev |
| `install.ps1` | Installs and uninstalls everything |
| `settings.example.ps1` | Template for your personal `settings.ps1` |

Logs are written to `%TEMP%\nova.log` and `%TEMP%\nova-dev.log`.

## How it's built

- **PowerShell** does the orchestration, the PC health checks (CIM and the
  Windows Event Log) and the git queries.
- **WPF** draws the window. The orb is a real `Viewport3D` scene, and its
  pulse follows the speech.
- **edge-tts** provides Microsoft's neural voices, with sentence timings
  driving the subtitles.
- **Ollama** answers on `localhost`, with a JSON schema that makes it reply in
  a fixed structure, so your code never leaves your PC.
- **wttr.in** supplies the weather, with no API key needed.

## License

[MIT](LICENSE): free to use, change and share, as long as the copyright notice
stays with it.
