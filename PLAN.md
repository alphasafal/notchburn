# Notchburn build plan

Target macOS 14+, Swift 6.4, Apple silicon first. The menu bar process owns one nonactivating panel and a main-actor state store. A separate executable forwards developer-selected commands. The official OpenUI libraries handle the language and view rendering. No custom parser.

1. Build notch geometry, mouse and keyboard transitions, screen changes, reduced motion and a compact fallback pill.
2. Connect the official runtime, dark native controls and five offline examples. Check streamed partial programs and interactive state.
3. Support compatible streaming endpoints, Keychain credentials, cancellation, history and confirmed local actions.
4. Add bounded local file extraction with explicit review, a bill calculator and chart explorer.
5. Add live device and time data, optional weather, route and calendar access, three persistent pins and wake refresh.
6. Connect the authenticated local command bridge, status, test results and safe file navigation.
7. Exercise tests and real build products. Ship source, release automation, installation, privacy, security and demo notes.

## Risks and release gates

Network access during builds may require staging upstream sources separately. Never replace the runtime with a handwritten parser. Distinguish example programs from live recordings. Keep permissions opt-in. Test display hardware, accessibility, live credentials and clean installation separately when available. Leave publishing, external posts and developer-account signing to the owner.
