# Changelog

Earlier versions are described on the [releases page](https://github.com/levups/archiviste/releases).

## 1.7.0 — 2 December 2026

### New

- **One settings file**: the Settings window now writes `~/.config/archiviste/config.json`
  itself, which the `archiviste` command reads and you can still edit by hand. It only
  rewrites the keys you changed: the others, those it doesn't know included, stay as
  written, and so does a key changed in the file since the app read it. Settings left at
  their default aren't added. A `config.json` (or `rules.json`) that links to a missing file
  is reported as an error, and the link is never replaced. `config.local.json` is gone, and
  with it the "Specific to this Mac" line and "Revert to config.json" in Settings › General.
  On first launch (of the app or the command), its keys are merged into `config.json`, as
  they applied until now, then it is moved to `~/.config/archiviste/backups/`, with the
  `config.json` it replaced. If you share `config.json` between Macs through your dotfiles,
  this Mac's overrides end up in the shared file; the old `config.local.json` stays in
  `backups/`.
- **Backups of settings and rules**: before the app changes `config.json` or `rules.json`,
  the previous version is copied to `~/.config/archiviste/backups/`, once a day at most per
  file. The 30 most recent are kept; both can be changed in Settings › Backups and Cleanup.

### Changes

- **The menu bar icon opens its menu on a click**, as in Blablabla, instead of the window
  ("Open Archiviste" is its first item, ⌘0). A new version found by the automatic check
  shows first ("Install Archiviste 1.7.0…"), and each item has its icon. Files can still be
  dropped on the icon.

### Fixes

- **Rules, with the tester open**: the page no longer runs past the window's edges. The rule
  list gives up width before the editor does, and in a window too narrow for four columns
  the sidebar steps aside while the tester is open (it comes back when the tester closes
  or the window widens). Showing the sidebar again there closes the tester instead. A rule
  list dragged wide earlier no longer pushes the editor out either.
- **Rule editor**: no more empty space above and below the "Words | Regular expression"
  switch in a narrow editor; it goes under "The file name" when both don't fit on one line.

## 1.6.0 — 2 December 2026

### New

- **The app is available in 34 languages**, all those macOS offers, and follows the system
  language; English is now the default. The `archiviste` command answers in English. File
  names stay in French.

### Fixes

- **Settings › General**: the button that checks for updates said "Find" (or its
  translation) instead of "Check for Updates".
- **French**: Quick Look, Get Info, Login Items and "Open at Login" now use macOS's own
  words (« Coup d'œil », « Lire les informations », « Ouverture et extensions »,
  « Ouvrir avec la session »).

## 1.5.0 — 2 December 2026

### New

- **Check for Updates…** in the Archiviste menu (under "About Archiviste") and in the icon's
  menu: the check runs right away and always answers, with an offer to install,
  "Archiviste is up to date" or "Check failed". A version already found shows up there
  directly ("Install Archiviste 1.5.0…").
- **A notification announces each new version**, only once: "Archiviste 1.5.0 is
  available", with an Install button. The automatic check (at launch, then every 12 hours)
  used to go unnoticed as long as neither a menu nor Settings was opened.

### Fixes

- **Menus**: "Settings…" no longer appears twice in the Archiviste menu, and the
  "Enable/Disable Rule" item of the Rules menu loses its "(Space)", which is still shown on
  each rule's switch.

## 1.4.1 — 1 December 2026

### Security

- **Images: only the real expected formats are opened** (JPEG, PNG, HEIC/HEIF, WebP,
  TIFF), whatever the file's extension. A booby-trapped file dropped into a watched folder
  can no longer target a rarer image decoder; it is left as is ("Couldn't open").

## 1.4.0 — 1 December 2026

### New

- **Automatic updates**: Archiviste checks at launch, then every 12 hours, whether a new
  version is out, and offers to install it (icon menu, Settings › General). The downloaded
  app is only installed if it is signed with Archiviste's release key; it then reopens on
  its own. Can be turned off.
- **Stable signature**: versions are signed with an Archiviste certificate, no longer ad
  hoc. macOS therefore keeps the permissions (controlling Mail…) from one version to the
  next. This version still has to be installed by hand, with the install command; the next
  ones will arrive on their own.

## 1.3.0 — 1 December 2026

### New

- **Invoices received by mail** (Settings › Mail): mails from your Gmail labels, read in
  Apple Mail, have their PDFs saved in the folder of your choice, where they are named and
  filed like other files. The mail then gets the `Archiviste/Traité` label. A mail with no
  PDF gets `Archiviste/À récupérer` (the invoice is on the website), or is itself saved as
  a PDF if you prefer.

## 1.2.1 — 30 November 2026

### Fixes

- **Undo in the Rules page**: ⌘Z also silently undid the changes made in the editor since,
  and could make a rule created from a card disappear. Each change now counts as one step
  ("Undo Edit Rule"), and the fields show what the undo restores.
- **Editing a rule just before deleting or moving it** no longer writes into the
  neighbouring rule.
- **Rule tester**: the link to the matching rule and "Create Variant for This File" point
  to the right rule, even after reordering the list.
- **Renaming only the case** (`facture.PDF` → `Facture.pdf`) no longer gives
  `Facture - 1.pdf` and no longer makes a needless backup copy.
- **Rule created from a dated file** (`2026-09-16 - Facture EDF.pdf`, `(1) Facture.pdf`):
  it now takes that file.
- **Rules in words**: "Facture EDF" also finds `Facture.EDF.pdf`, and an expression
  `Facture[ _.-]+EDF` edited in words keeps the dot.
- **Disk ejected or share lost while the app is running**: files that arrived in the
  meantime are taken when it comes back. Before, they passed for already there.
- **Relay folder to a missing disk**: files wait for the disk instead of failing once and
  for all (or going into a folder created on the Mac).
- **Unreadable configuration at startup**: files that arrived while the app was closed are
  taken once the file is fixed.
- **"Tidy Up Now"** no longer holds back files that a relay folder has just passed on: they
  are filed as on arrival.
- **A notification's "Undo"** still works after correcting the name in the window.
- **Mac calendar other than Gregorian** (Buddhist, Japanese, Hebrew): dates in names stay
  Gregorian, and the app no longer crashes on some days.
- **Abbreviated dates**: "12 avr. 2026", "3 fév. 2026" and "15 aoû. 2026" are recognized.
- **Photos from a camera whose clock was never set**: no more names in `0000-00-00`.
- **OCR on a virtual Mac** (or without access to the Neural Engine): when Vision's accurate
  recognition cannot load, Archiviste switches to the fast one instead of reading nothing.
- **Cleanup of the originals folder** (option "Move other files to the Trash after"): a
  Pages, Numbers or Keynote document goes as a whole, never in pieces. A hidden folder
  (`.git`) is left alone, and an emptied folder goes to the Trash instead of being deleted.
- **Settings**: "My names" shows the names restored by "Revert to config.json" (before,
  the next keystroke brought back the old ones). A delay written by hand in `config.json`
  is shown instead of an empty menu.
- **Command**: `archiviste a.pdf b.pdf` without `--rename` proposes names without renaming,
  and an error during `--rename` gives exit code 2.

## 1.2.0 — 29 November 2026

### New

- **Rules by origin**: a rule can take files downloaded from a website, based on the
  Finder's Get Info "Where from". For example, `impots.gouv.fr` files everything that comes
  from the French tax site, whatever its name, without reading the document (`from` key in
  `rules.json`). This also works for PDFs that a customer area (bank, insurance) builds in
  the page, of which Safari only keeps a `blob:` address.
- **More documents read by content rules**: Word (`.docx`, `.doc`), RTF, OpenDocument,
  PowerPoint (`.pptx`), Pages, Numbers and Keynote, and text files (`.txt`, `.md`, `.csv`,
  `.json`…), in addition to PDFs, images and Excel. For Pages, Numbers and Keynote, only
  the first page is read (by OCR, from the preview the document keeps).
- **The rule tester says how it read the content** (PDF text, OCR, spreadsheet…), or why it
  could not. `archiviste --rules` too, with the file's origin.
- **Binders by quarter**: subfolders `2026-T1` to `2026-T4`, handy for quarterly VAT.
- **Finder tags**: a rule can add some to what it files (`tags` key). As an option
  (Settings › General), files the model names get a tag with their type, in French
  ("Facture", "Relevé de compte"…).

### More reliable

- **Undo only touches the right file**: if the renamed file has been moved, deleted or
  replaced by another one with the same name, nothing moves and the app says so, likewise
  if the original folder is on a disconnected disk. The file is recognized even after
  reconnecting its disk or restarting the Mac, and even on a USB stick (FAT), which reuses
  file numbers. Tags added by Archiviste are removed. If undo is not possible, the card
  keeps its buttons to try again later.
- **Undoing one file no longer erases the history of others** that arrived under the same
  name ("Scan.pdf", "document.pdf"): they can still be undone from the history and their
  notifications.
- **A file is only taken once fully written**: besides the size, Archiviste watches the
  modification date. It also waits for Finder and AirDrop copies to finish (including from
  a NAS), and ignores the empty file Firefox reserves during a download. An interrupted
  copy, left 10 minutes without changing, is set aside with a card that says so.
- **The right file is read**: a file whose name contains square brackets
  ("Facture [2026].xlsx") is no longer mixed up with a neighbour with a similar name.
- **Package documents** (`.rtfd`, Pages saved as a package): when dropped, they are no
  longer opened like folders, which renamed the files inside them.
- **System files never touched**: `.DS_Store`, `Thumbs.db`, `desktop.ini`, `._…` files,
  Office locks (`~$…`) and iCloud files not yet downloaded.
- **Disconnected disk or network share**: a rule that files under `/Volumes/…` no longer
  creates anything on the Mac. The file waits, a notification says so once, and it goes as
  soon as the disk is back. A watched folder on a disk or share connected after the app
  launched is watched as soon as it appears, and what arrived there in the meantime is
  caught up.

Several of these ideas come from [Forel](https://github.com/lab421/forel). They were
rewritten for Archiviste, without reusing its code.
