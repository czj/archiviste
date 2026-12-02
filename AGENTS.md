# Archiviste

## Language

Everything written in this repository and on GitHub is in English: code, comments, log messages, UI source strings, the command line tool's output, docs, README, CHANGELOG, commit messages, pull request and issue titles and bodies, release notes.

The app's UI is localized in 34 languages, all those macOS offers: English (the source) and the 33 listed in `CFBundleLocalizations` in `Resources/Info.plist` (ar, ca, cs, da, de, el, es, fi, fr, he, hi, hr, hu, id, it, ja, ko, ms, nb, nl, pl, pt-BR, pt-PT, ro, ru, sk, sv, th, tr, uk, vi, zh-Hans, zh-Hant).

- UI strings are written in English in the Swift code. Their translations live only in `Resources/Localizable.xcstrings` (and `Resources/InfoPlist.xcstrings` for `Info.plist` keys).
- Every new or changed UI string gets an entry in the catalog with a value in every one of those languages. Use plural variations with each language's CLDR categories where a count changes the wording (ru, uk, pl, cs, sk: one/few/many/other; ar: zero/one/two/few/many/other; ja, ko, zh, th, vi, id, ms: other only), the same format specifiers as the English key (positional ones, `%1$@`, when a language reorders them), and macOS's own wording for standard terms (Settings, Quit, Undo, Login Items…). "Archiviste" is never translated.
- Every new or changed translation gets an independent review before it is committed: a separate agent, given only the English source, where the string appears and the translations, back-translates each one and checks meaning, register, macOS terminology, plural forms and format specifiers. Fix what it finds, and list in the PR what remains uncertain.
- Arabic and Hebrew are right-to-left: use `.leading`/`.trailing` (never `.left`/`.right`), directional SF Symbols in their `forward`/`backward` form, and no arrow glued to text in code (a localized "→ %@" lets RTL languages point the other way).
- Strings from `ArchivisteCore` that the app shows (errors, chips) use `String(localized:)` with an English key: the app finds them in its catalog, the `archiviste` command prints the English key.

These stay in French on purpose, because the app names French documents and was tuned on a French corpus:

- the model's prompts and instructions, and the document type names and field descriptions given to it (`Config`, `Strategy`, `PromptParts`, `Engine` in `ArchivisteCore`);
- the generated file name format and its words (`AAAA-MM-JJ - Type Émetteur - Détail - MONTANT`), the document types used as Finder tags, "Pièce jointe N.pdf";
- French date and amount parsing (`Candidates`, `Naming`);
- the Gmail labels `Archiviste/Traité` and `Archiviste/À récupérer`, already set on users' mail;
- the `corpus/` documents and their labels, and the test fixtures made of French documents (`Tests/…/Fixtures`, `ParityTests` expectations, French sample text in tests).

A change to any of those changes the model's behaviour: check it with `archiviste --eval corpus/controle` before and after.
