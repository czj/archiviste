# Archiviste

## Language

Everything written in this repository and on GitHub is in English: code, comments, log messages, UI source strings, the command line tool's output, docs, README, CHANGELOG, commit messages, pull request and issue titles and bodies, release notes.

The app's UI is localized in 9 languages: English (the source), French, German, Italian, Spanish, Portuguese, Dutch, Danish and Polish.

- UI strings are written in English in the Swift code. Their translations live only in `Resources/Localizable.xcstrings` (and `Resources/InfoPlist.xcstrings` for `Info.plist` keys).
- Every new or changed UI string gets an entry in the catalog with a value in all 8 other languages (`fr`, `de`, `it`, `es`, `pt`, `nl`, `da`, `pl`). Use plural variations where the count changes the wording, the same format specifiers as the English key (positional ones, `%1$@`, when a language reorders them), and macOS's own wording for standard terms (Settings, Quit, Undo, Login Items…). "Archiviste" is never translated.
- Strings from `ArchivisteCore` that the app shows (errors, chips) use `String(localized:)` with an English key: the app finds them in its catalog, the `archiviste` command prints the English key.

These stay in French on purpose, because the app names French documents and was tuned on a French corpus:

- the model's prompts and instructions, and the document type names and field descriptions given to it (`Config`, `Strategy`, `PromptParts`, `Engine` in `ArchivisteCore`);
- the generated file name format and its words (`AAAA-MM-JJ - Type Émetteur - Détail - MONTANT`), the document types used as Finder tags, "Pièce jointe N.pdf";
- French date and amount parsing (`Candidates`, `Naming`);
- the Gmail labels `Archiviste/Traité` and `Archiviste/À récupérer`, already set on users' mail;
- the `corpus/` documents and their labels, and the test fixtures made of French documents (`Tests/…/Fixtures`, `ParityTests` expectations, French sample text in tests).

A change to any of those changes the model's behaviour: check it with `archiviste --eval corpus/controle` before and after.
