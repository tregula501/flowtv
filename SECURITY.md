# Security Policy

## Supported Versions

FlowTV is an actively developed desktop/mobile IPTV player. Only the latest
released version receives security fixes. Please update to the most recent
release before reporting an issue.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report privately using GitHub's
[private vulnerability reporting](https://github.com/tregula501/flowtv/security/advisories/new)
(Security tab → "Report a vulnerability"), or email **tregula501@gmail.com**.

Please include:

- A description of the issue and its impact
- Steps to reproduce (or a proof of concept)
- Affected version / platform (Windows, Android, etc.)

You can expect an initial response within a few days. Once a fix is available,
it will be published in a new release and the reporter credited (unless you
prefer to remain anonymous).

## Scope & Notes

FlowTV stores Xtream user names and passwords in the secure storage of the
system via `flutter_secure_storage` (Windows DPAPI; on Android AES-GCM with a
key in the Android Keystore). The addresses of playlists, guides and channels,
which often contain the login, are stored in a local SQLite database that the
app does not encrypt. Logins are removed from logs and error messages.

When casting a channel that is sent as MPEG-TS, FlowTV runs a short-lived local
HLS proxy bound to the LAN so that the TV can fetch segments. It serves only the
currently buffered part of the active stream, contains no login, and runs only
while casting. It has no password, so other devices in the same network can open
the stream. Other channels, including those of Xtream accounts, are not sent
through the proxy: the TV gets the provider's address, which can contain the
login.
