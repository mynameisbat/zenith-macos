# Security

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: on the repository, open **Security** and choose
**Report a vulnerability**. If that button is not there, open an issue that asks for a private channel and leave the
details out. Do not describe the problem in a public issue or pull request.

Say which version of Zenith and macOS you use, what happens, and how to reproduce it.

## Supported version

Only the latest [release](https://github.com/mynameisbat/zenith-macos/releases) gets fixes.

## What Zenith touches on a Mac

- **System proxy**: Privacy Shield points it at a proxy on `127.0.0.1` and puts the previous settings back. The
  proxy has no authentication.
- **Network**: DNS-over-HTTPS lookups and the sites you visit while Privacy Shield is on; a check for new releases
  on GitHub (it can be switched off).
- **Clipboard**: reads it to keep a history, which stays in memory.
- **Screen, microphone, photos, calendars**: screen capture and recording, microphone audio in recordings,
  Apple Photos for Clean Photos, events for the island widgets; each behind the macOS permission.
- **Accessibility and Automation**: used by features such as snippet expansion, media keys and player control.
- **Files**: the Cleaner, the App Uninstaller and Clean Photos move to the Trash or delete files after you confirm.
  The app slimmer re-signs apps.
- **Displays**: brightness, volume, input source and resolution, and a virtual display for HiDPI.
- **Other apps' settings**: turning on Claude Code Plan Limits adds a status line script to `~/.claude/settings.json`;
  turning it off restores your setting.
- **Updates**: an update is installed only after you click, and only if it is signed with the same certificate as the
  copy you run. Zenith is not notarized by Apple.

The [README](README.md) describes each feature and its limits.
