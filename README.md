# OpenClick for Windows 11

Type a task, or hold Right Ctrl and say it. The AI you choose sees your primary screen and clicks and types.
Esc or moving the mouse stops it. It stops after 40 steps.

A port of [OpenClick for Mac](https://github.com/anirajkumar/OpenClick). Also here: spoken replies with silent,
normal and talkative modes; local memory; screen walkthroughs; 3D explanations (the last 20 are saved);
a small mascot beside the pointer while it uses the mouse;
camera questions ("what am I holding?"); PC commands that work offline (shut down, restart, sleep,
sign out, Wi-Fi, Bluetooth and Nearby Sharing settings), and a sad mascot when the internet drops; reading a dialog aloud and pressing the button you name; AI usage and estimated cost, answered on the PC from token counts; a Safety page, with a countdown card before it sends, deletes, pays or types a password; "how do I" guides that follow your clicks, speaking each next step and circling it on screen; reminders and calendar (its own list, plus classic Outlook); email search and drafts, and WhatsApp messages, sent only on your word; repeating wellbeing nudges, and opt-in screen time and video limits; "show me how to" lessons that do it while explaining, and "resume" after a stop. Not yet here: wake word, instant commands, phone remote.

## Build

Needs the .NET 10 SDK (Microsoft's build) and NSIS. Works on Windows and macOS:

```bash
./build.sh
```

The installer is `dist/OpenClick-Setup-<version>.exe`. It is not code-signed.
`.github/workflows/build.yml` builds the same file on a Windows runner.

## Privacy

Screenshots, the front window's title and your request go to the provider you choose, only while a task runs.
API keys are encrypted with Windows DPAPI for your user in `%APPDATA%\OpenClick\settings.json`.
Hold-to-talk uses Windows speech recognition, which sends audio to Microsoft. There is no logging or telemetry.
The camera turns on only when your words ask for it, takes one photo after a countdown, sends it to your
provider and does not save it.
Saved facts, recent tasks (off by default) and 3D models are plain files in `%APPDATA%\OpenClick`, and go along
with requests to your provider. With Claude, walkthroughs and 3D use `claude-sonnet-5-5`, which costs more.

## Also

- Instant commands and window arranging ("put this on the left") run on the PC with no AI call.
- Hold **Shift + Right Ctrl** to dictate into a text box.
- Optional Cartesia, ElevenLabs or OpenAI voices, and Hindi or Telugu voice input. These send text or audio to the service you pick.
- Optional phone remote on your own Wi-Fi, off by default. Anyone with its link can command the PC.
- Guard mode ("guard my laptop", "silent guard"): covers the screen, watches by camera and keeps photos for 3 days on this PC. If you enter your email address, it sends alerts with photos and visitor messages through classic desktop Outlook. It is a deterrent, not a lock: use Win+L for security.
