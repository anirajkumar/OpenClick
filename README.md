# OpenClick for Windows 11

Type a task, or hold Right Ctrl and say it. The AI you choose sees your primary screen and clicks and types.
Esc or moving the mouse stops it. It stops after 40 steps.

Stage 1 of a port of [OpenClick for Mac](https://github.com/anirajkumar/OpenClick). Not yet here: wake word,
instant commands, spoken replies, phone remote, memory, screen walkthroughs, 3D.

## Build

Needs the .NET 10 SDK (Microsoft's build) and NSIS. Works on Windows and macOS:

```bash
./build.sh
```

The installer is `dist/OpenClick-Setup.exe`. It is not code-signed.
`.github/workflows/build.yml` builds the same file on a Windows runner.

## Privacy

Screenshots, the front window's title and your request go to the provider you choose, only while a task runs.
API keys are encrypted with Windows DPAPI for your user in `%APPDATA%\OpenClick\settings.json`.
Hold-to-talk uses Windows speech recognition, which sends audio to Microsoft. There is no logging or telemetry.
