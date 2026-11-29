# NOVA AI 1.7 — Windows desktop AI workspace

NOVA AI is an Electron desktop application for Windows with a regular AI chat and a separate **NOVA CODEX** workspace. It connects to the APInex OpenAI-compatible Chat Completions API.

> Project language: Russian. See [`README_RU.md`](README_RU.md) for the full Russian guide and feature details.

## Features

- Separate Chat and CODEX workspaces.
- 16 configurable APInex model routes supplied for this project.
- CODEX assigns different specialist roles to model responses and synthesizes one combined answer.
- Light theme by default, optional dark theme, saved locally.
- Site-code workflow for sending HTML/CSS/JavaScript with a requested change.
- Local conversation history, model finder, exports, and a branded Windows icon.
- API key is handled by the Electron main process and stored using Electron `safeStorage` when available.

## Requirements

- Windows 10 or later.
- Node.js and npm. Node.js 22 LTS is a good starting point.
- An APInex API key for live model requests.

## Run from source

1. Download or clone this repository.
2. Open Command Prompt in the project folder.
3. Install dependencies:

   ```cmd
   npm install
   ```

4. Run the syntax check:

   ```cmd
   npm run check
   ```

5. Start NOVA AI:

   ```cmd
   npm start
   ```

   On Windows, `NOVA_START.bat` is also provided. It installs dependencies on first launch and attempts to repair a missing Electron binary from the local Electron cache or installer.

6. Open connection settings in the app and enter your own APInex key. Never paste the key into source files or commit it to GitHub.

## Build a Windows installer

After dependencies are installed, run:

```cmd
npm run dist
```

The installer is written to the `release` folder. Build artifacts and dependencies are excluded from Git by `.gitignore`.

## CODEX usage and quota

A CODEX run can issue up to 17 APInex requests: up to 16 independent agent/model calls and one synthesis call. Availability, rate limits, prices, and daily quotas are controlled by APInex and may change. The agent roles are prompt specializations, not separate human experts or a guarantee of correctness. Review generated code and run tests before using it.

## Security notes

- Do not commit API keys, passwords, private tokens, user data, or local application data.
- The application stores the API key locally through Electron `safeStorage` when encryption is available.
- Keep `.env`, private keys, logs, build output, and `node_modules` out of the repository.
- Do not send secrets in support issues or screenshots.

See [`SECURITY.md`](SECURITY.md) for reporting guidance.

## License

No open-source license is included in this repository. Unless a license is added, others should not assume they have permission to reuse, modify, or distribute the source.
