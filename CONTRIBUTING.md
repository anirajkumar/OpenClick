# Contributing to OpenClick

OpenClick is a native macOS menu-bar app built with `swiftc` and Make (no Swift Package Manager or Xcode project). You only need the Xcode Command Line Tools and macOS 13+.

## Build and test

```bash
make check                                        # type-check, tests, plist validation
make ARCH="$(uname -m)" CODESIGN_IDENTITY=-       # build build/OpenClick.app
```

Run `make check` and `git diff --check` before opening a pull request. Add a focused test for bug fixes when the behaviour can be made deterministic, using synthetic data only (never real audio, screenshots, transcripts or API keys).

## Pull requests

- Keep changes small and focused, and work on a branch.
- Call out changes to permissions, clipboard handling, Accessibility use, prompts, storage or anything that sends data off the device.
- Note any manual testing still pending (microphone, speech, Accessibility, Screen Recording).
