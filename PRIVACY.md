# Privacy

The app has no analytics or telemetry. Local examples, command summaries, OCR, PDF extraction, tables, the calculator and timers can run on your Mac. Dropping a web link does not fetch it.

Live requests send the question, local date and time zone, widget instructions, limited context from a prior live program (its field values only when it used no local-only data such as calendar titles, location, files or system status), and any approved file name and text to your selected endpoint. File bytes are never uploaded. Review the extract first. Avoid sharing secrets. Provider retention varies. Free gateway models may use requests for training. A loopback endpoint can itself forward requests elsewhere.

Weather sends an approved place to Open-Meteo. Driving estimates use Apple Maps and current location, with permission asked for each destination. `nb --notify` messages stay on your Mac. Calendar and reminder operations use EventKit and may sync through the account configured on your Mac. Review each prompt before proceeding. Clipboard contents may sync through Universal Clipboard.

Keys are scoped to each endpoint in Keychain. Remove a saved key in Settings. Endpoint, model, shortcut and pin data use local preferences. Pins can include program text, form values, extracts and command output in plain text. Remove sensitive pins before sharing your Mac. Recent turns stay in memory until evicted or quit. The socket and session token live under Application Support/Notchburn. A new session replaces the token.
