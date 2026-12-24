# Juxta

A small, native macOS side-by-side text diff. Built for comparing router configs and
`show` output: fast on large files, no dependencies.

## Download

Get `Juxta-<version>.zip` from [Releases](https://github.com/ckarwoski/Juxta/releases), unzip it
and move `Juxta.app` to Applications. It's signed and notarized, and needs macOS 14 or later.

To use `juxta` from Terminal (and as a git difftool, below), install the command:

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/ckarwoski/Juxta/main/scripts/juxta -o ~/.local/bin/juxta
chmod +x ~/.local/bin/juxta
```

`~/.local/bin` needs to be on your `PATH`.

## Build & install

```sh
./scripts/build.sh            # builds build/Juxta.app
./scripts/build.sh --install  # also copies it to ~/Applications and links ~/.local/bin/juxta
```

Requires Xcode (Swift 5.10+), macOS 14+.

To make a copy that runs on other Macs, open `Juxta.xcodeproj` and choose Product → Archive, then
Distribute App → Direct Distribution. Xcode signs it with the Developer ID certificate and
notarizes it. `Sources/Juxta` is a synced folder, so new files show up in Xcode automatically.
The version is set twice: in the project's Marketing Version and Current Project Version
build settings, which the app and its Quick Look extension share, and in
`Resources/Info.plist`, which `scripts/build.sh` copies as it is. Run
`scripts/check-version.sh` before archiving to check that they match.

## Using it

- **Open files:** drop one file on either pane (or two files on either pane), ⌘O to pick two,
  or the **Open…** button in each pane header. From Terminal: `juxta before.cfg after.cfg`.
- **Paste text:** ⌘V fills the first empty side, so you can paste `show run` from one device and
  then the other. Once both sides are filled, ⌘V replaces the focused pane. Use ⌥⌘V to paste
  on the left or ⇧⌥⌘V to paste on the right. ⇧⌘N (File › New Comparison from Clipboard) starts
  a new window with the clipboard on the left, or opens the files if you copied them in Finder.
  Closing a window or quitting asks first if it would lose pasted text you haven't saved.
- **Navigate:** ⌥⌘↓ / ⌥⌘↑ (or `n` / `p`, `j` / `k` when a pane is focused), toolbar chevrons,
  or click anywhere in the change map on the right edge.
- **Colors:** blue = modified line (changed characters highlighted), red = removed,
  green = added, hatched = nothing on this side.
- **Options** (toolbar ⚙︎ or View menu): Ignore Whitespace, Ignore Case, Ignore Timers. These are
  remembered.
  - Ignore Timers compares the ages and uptimes in show output as equal: `00:12:44`, `1w2d`,
    `3w2d 04:11:22`, `2 weeks, 3 days`, `Last input never`. Timers that are bare numbers (EIGRP
    hold, ARP age) and counters still show; clock times with seconds are ignored too.
    `juxta-diff -t` does the same.
- **Font** (Juxta → Settings…, ⌘,): any installed monospaced font and typeface, size, line spacing,
  and ligatures (off by default, so a diff shows exactly which characters are in the file).
  Changes apply to every open window as you make them.
- **Save and share:** File › Save Comparison… (⌘S) writes both sides to one `.juxta` file, with
  names for each side and a note (a ticket number or purpose). Each side's original bytes are
  saved, so encoding, line endings and the final newline come back exactly; pasted text is saved
  too. Files are read again when saving, and Juxta won't save one that changed since it was
  compared. Open a `.juxta` file by double-clicking it, with ⌘O, from File › Open Recent, or from
  Terminal with `juxta saved.juxta`: it
  opens in its own window with the options it was saved with, and toggling them there doesn't
  change the options other windows use. A side edited after it was
  saved still opens, with a notice. The file is a text header followed by both sides, so it
  can be read in a text editor. Pressing Space on a `.juxta` file in Finder shows the changes
  in Quick Look, cut off after the first 200 changes or a few thousand changed lines. Only
  Xcode builds and releases include the Quick Look extension; `scripts/build.sh` builds with
  SwiftPM, which can't make one.
  File › Export as HTML… (⇧⌘E) writes one self-contained page to share with people who don't
  have Juxta: the changes with a few lines of context, or all lines, in the same colors, in
  light or dark mode, and ready to print. From Terminal:
  `juxta-diff --html [--context N | --all] [--paths] before.cfg after.cfg > changes.html`.
  `juxta-diff --save out.juxta [--note TEXT] before.cfg after.cfg` saves a comparison without
  opening the app (either file can be `-` for standard input). It prints nothing unless you
  also ask for `--stats`, `--json`, `--rows` or `--html`, and the exit status still follows
  diff. `juxta-diff` also takes one `.juxta` file in place of two:
  - It compares with the options saved in the file; `-w`, `-i` or `-t` replace them.
  - `--html` includes the note, the saved date and a notice for sides edited after saving, as
    the app's export does. `--json` adds a `saved` object with the note, date and edited sides.
  - `juxta-diff --save new.juxta old.juxta` saves it again, keeping each side's source and
    edited flag. `--note` replaces the note; without it, the note is kept.
- ⌘R reloads both files from disk, ⌥⌘S swaps sides. ⌘+ / ⌘− make the text bigger or smaller in
  every window; ⌘0 (Actual Size) goes back to the size set in Settings.
- **Select and copy:** in the text, drag to select characters, double-click for a word (an
  address like `10.1.1.1/24` or an interface name selects whole), triple-click for the line, and
  shift-click to extend. In the line numbers, click, shift-click or drag to select lines, and
  double-click to select a whole change. ⌘C copies the file's text: tabs and invisible
  characters copy as themselves.

### git difftool

```sh
git config --global difftool.juxta.cmd 'juxta -c "$LOCAL" "$REMOTE"'
git difftool -t juxta
```

`-c` copies the files first, because git deletes its temp files as soon as the command returns.
For added and deleted files, git passes `/dev/null` for the missing side; it is shown as an
empty file named `<file> (absent)`.

## How it works

- `Sources/JuxtaCore`: the diff engine (no UI). Lines are interned to integers, then aligned
  with patience anchoring on unique lines plus Myers O(ND) bisection within each region. Within
  a changed block, similar lines are paired up (bigram similarity) so they sit side by side,
  and changed characters are found with a second, character-level Myers pass.
  A 150k-line routing table compares in well under a second.
- `Sources/Juxta`: the AppKit UI. Each pane draws only its visible rows with Core Text, so
  scrolling cost doesn't depend on file size.
- `QuickLook/`: the Quick Look extension (Xcode only) that previews `.juxta` files with the
  HTML export's page, made by `QuickLookPreview` in JuxtaCore.
- `swift test` runs the engine tests (checked against a brute-force LCS).
  `scripts/test-juxta-diff.sh` checks `juxta-diff` itself: exit statuses, `--save`, reading
  `.juxta` files back and usage errors.
- `Fixtures/` holds diff test pairs (encodings, line endings, config cases, large inputs);
  `docs/testing-plan.md` describes the testing plan.
- In debug builds, `JUXTA_SNAPSHOT=/tmp/shot JUXTA_STEPS=2 .build/debug/Juxta a b` writes PNGs
  of the composited window (initially and after each "next change") and then quits. This is handy for
  checking UI changes without screen-recording permission. `JUXTA_ACTIONS=next,prev,swap,reload`
  runs other steps, `JUXTA_DARK=1` uses Dark Mode, `JUXTA_HC=1` the Increase Contrast colors,
  and `JUXTA_AX=1` prints what VoiceOver
  sees (row labels, change map, announcements).
