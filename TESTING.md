# Trying OpenClick on Windows 11

## Install
1. Run `OpenClick-Setup.exe`. It is not signed yet, so Windows shows "Windows protected your PC":
   click **More info**, then **Run anyway**. (If Smart App Control is on, it blocks the file with no such button. Tell us.)
2. No administrator password is needed.
3. Choose your AI and paste **your own** API key. Claude is recommended. The provider charges you for use.

## Use
- Type a task and press Enter, or hold **Right Ctrl**, speak, and let go.
- **Esc** or moving the mouse stops it. It works on the main screen only.
- It cannot control windows running as administrator.
- Screenshots go to the provider you chose. Close anything private first.

## Checklist (note pass/fail and what you saw)
1. [ ] Installs; Start menu and desktop shortcuts work; the mascot window looks right.
2. [ ] Setup saves; after quitting (tray icon near the clock, Quit) and reopening, no key is asked again.
3. [ ] A wrong key shows a clear error.
4. [ ] "What is the capital of Japan?" shows a short answer.
5. [ ] "Open Notepad and type hello from OpenClick."
6. [ ] "Open Calculator and work out 128 times 46."
7. [ ] "Open wikipedia.org and search for orange."
8. [ ] Clicks land on the right spot at your display scaling (Settings > System > Display > Scale: note the value).
9. [ ] Press Esc during a task: it stops at once.
10. [ ] Move the mouse during a task: it stops at once. A tiny bump should not.
11. [ ] Hold Right Ctrl and say a command: the words shown are right. (If it says to turn on speech, use the button in Settings.)
12. [ ] "Delete the file X" on a test file: it asks before deleting.
13. [ ] Status bar at the top does not block clicks.
14. [ ] With a second monitor: note what happens.
15. [ ] Uninstall from Settings > Apps removes it.

The small status bar at the top is left out of screenshots on purpose; photograph it with a phone if needed.
Do not send screenshots that show private information, and never send your API key.
