# Security policy

## Reporting a vulnerability

Please **do not open a public issue**. Report privately through
[GitHub Security Advisories](https://github.com/alphasafal/notchburn/security/advisories/new)
(**Security → Report a vulnerability**). Include the version, macOS version and a minimal,
redacted reproduction. You should get an acknowledgement within 72 hours.

Supported versions: the latest release only.

## Threat model

Model programs, document contents and terminal output are untrusted.

- **Rendering:** the official OpenUI runtime interprets a limited component language. There is no command-execution action. Untrusted text is embedded only as escaped literals.
- **Actions:** every Mac action (open link, open file at line, calendar, reminders, timer, pin) needs a click and a confirmation. Links are limited to HTTP(S). Editor navigation requires a regular file inside the command's folder after symlink resolution. Copying multi-line or shell-like text from a live model shows a preview first.
- **Local data:** calendar titles, location ETAs, files and system status are never sent back to the model as conversation context. Weather and driving directions ask per place.
- **Terminal bridge:** only explicit `nb` invocations run commands; the app never sends commands. Datagrams use an owner-only directory, a 0600 socket, a random per-session token, a size cap, type checks and a single-owner lock. Processes running as your user account can read the token. Don't pipe secrets through `nb`.
- **Agent approvals:** `nb --ask` waits on a reply socket it creates inside the owner-only bridge folder. The app answers only sockets there named `r-*.sock`, owned by you, and tagged with the session token. It never writes to a path a packet names anywhere else. Allow and Deny need a real pointer click after a 0.7 s arming delay. Keyboard input can't reach the collapsed panel. Request text is shown verbatim and never interpreted. If there is no answer, the agent's own prompt takes over.
- **Risk ratings** are guidance, not a security boundary. They're conservative: SAFE requires a fully readable command whose every step is known to be read-only, with no environment overrides, path-run programs, write or exec options, or secret paths. Every bypass found in two adversarial review rounds is kept as a regression test. Report any command rated SAFE that isn't.
- **Network:** HTTPS is required outside loopback, and redirects are refused on model requests. Keys are stored in the Keychain per endpoint.

## Known limitations

Preview builds are ad-hoc signed, without a hardened runtime or notarization. Widgets are not isolated in separate processes. File parsing (PDFKit, Vision) runs in the app process. Moving parsing into a sandboxed XPC helper is on the roadmap.
