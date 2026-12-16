# Otto

Otto is a small Mac app that lives in the menu bar and keeps a Mac tidy. It:

- clears caches, logs and Xcode build data;
- sorts the loose files in Downloads (or any folder you pick) into subfolders;
- finds identical files and moves the extra copies to the Trash;
- moves installers to the Trash once the app inside them is installed;
- quits running apps: one, a whole type, all of them, or the ones you have not used for a while.

You can do each of these by hand, ask for them in plain words, or let Otto do them
on a schedule. Everything Otto does without being asked is off until you switch it on.

![The overview in the main window](docs/screenshots/overview-light.jpg)

**What Otto never does.** It never empties the Trash or deletes anything from it.
It never deletes anything in Downloads or Documents: files there are only moved
into subfolders, and duplicates and used installers go to the Trash, where you can
put them back. It installs no helper, launch agent or system extension, and it
never force-quits an app.

The design, with the reasoning behind each rule, is in
[docs/DESIGN.md](docs/DESIGN.md). The screen-by-screen interface audit is in
[docs/UI-AUDIT.md](docs/UI-AUDIT.md).

## Install

You need a Mac running macOS 14 or later (Apple silicon or Intel).

1. Download `Otto-1.0.0.dmg` from the
   [latest release](https://github.com/vpinnaka/otto/releases/latest) and open it.
   If you built Otto yourself, the disk image is `dist/Otto-1.0.0.dmg`.
2. Drag **Otto** onto **Applications**.
3. Open Otto from Applications. A small ghost appears in the menu bar. Otto has no
   Dock icon. The first time, its main window opens once to say where it lives.

**If macOS says it cannot verify Otto.** This build is signed on this Mac without an
Apple Developer ID, so it is not notarized. A copy that was downloaded or sent to
another Mac is stopped the first time it is opened. Click **Done**, open
**System Settings › Privacy & Security**, scroll to **Security** and click
**Open Anyway** next to the line about Otto. You only do this once. (On macOS 14
you can also Control-click the app and choose **Open**.) Leave Gatekeeper switched
on; nothing here needs it off.

Installing changes nothing else on the Mac. To have Otto start when you log in,
switch on **Open Otto when I log in** on the Automation page. It is off by default.

## Using Otto

**The menu bar icon.** Click it for the panel. Right-click (or Control-click) it for
a plain menu with every page, *Run Clean-Up Tasks Now* and *Quit Otto*. A dot on the
icon means Otto found something worth a look.

| The panel | Running apps in the panel |
|---|---|
| <img src="docs/screenshots/panel-light.jpg" width="348" alt="The menu bar panel"> | <img src="docs/screenshots/panel-apps-light.jpg" width="348" alt="The Apps tab of the panel"> |

**Overview.** The five areas with what was measured. Click one to review it, or
**Review Plan** to review everything that is ready in one list.

**Reviews.** Nothing happens until you press the one filled button. Untick what you
want left alone. A row with a lock cannot be chosen, and says why.

| A plan | The result |
|---|---|
| ![Reviewing a plan](docs/screenshots/plan-light.jpg) | ![The result of a run](docs/screenshots/result-light.jpg) |

**Ask Otto.** Type what you want: `clear caches`, `sort downloads`,
`find duplicates`, `quit unused apps`, `quit Safari and Slack`,
`how much space can I free?`. A request opens the matching review with the right
rows ticked. It never carries anything out by itself. App names have to match in
full: if one does not, Otto ticks nothing and asks which apps you meant.

| Asking | The review "quit Dummy Editor and Dummy Notes" opens |
|---|---|
| ![The Ask Otto page](docs/screenshots/ask-light.jpg) | ![The review of apps to quit](docs/screenshots/apps-review-light.jpg) |

**The tools.** Clean Up, Organize, Duplicates, Installers and Running Apps each have
their own page in the main window, with every option.

| Clean Up | Running Apps |
|---|---|
| ![The Clean Up page](docs/screenshots/clean-up-light.jpg) | ![The Running Apps page](docs/screenshots/running-apps-light.jpg) |

**Keys.** Escape clears what you typed, then goes back a screen, then closes the
panel. A slash starts a request.

Dark appearance:

![The overview in dark appearance](docs/screenshots/overview-dark.jpg)

All the pictures on this page show the packaged app, in front, on a pretend home
folder with stand-in apps (see
[Try it on a pretend home folder first](#try-it-on-a-pretend-home-folder-first)).
The two panel pictures show the panel in an ordinary window with a title bar, which
the real panel does not have. More pictures, dark ones included, are in
[docs/screenshots](docs/screenshots).

## Automation

Open **Automation** in the main window.

![The Automation page](docs/screenshots/automation-light.jpg)

- **Tasks.** Five switches: clear caches and logs, organize Downloads, remove
  duplicate files, remove used installers, quit unused apps. A task that is off
  never runs by itself, whatever a schedule says.
- **Schedules.** Every so many minutes or hours, daily at a time, or on chosen
  weekdays. A schedule runs the tasks it lists that are also switched on.
- **Unused apps.** Unused after 2 hours by default, checked every 30 minutes. Only
  time you spend at the Mac counts. The app in front, apps marked Keep Open and
  apps that are playing or recording are left alone.
- **Suggestions.** Otto looks for things worth cleaning up every 6 hours and about
  a minute after it starts. Looking only reads.
- **Activity.** Every run that changed something is listed here, whether a schedule
  started it or you confirmed it in a review. A run that sorted files has an Undo.

Schedules run while Otto is open in the menu bar. If the Mac was asleep or Otto was
closed, a missed run happens once when Otto is next running.

An unattended run only ever takes the safe defaults: caches that no open app is
using, Downloads files that are more than five minutes old, duplicates in the
folders you listed, and installers whose installed app Otto has seen for itself.

**Keep code folders out of Duplicates.** Otto cannot tell a copy that a project
needs from a spare one, and it keeps no list of the files a duplicates run moves
to the Trash. See the known limits in [docs/DESIGN.md](docs/DESIGN.md).

## Command line

The same engine is available as a command inside the app:

```bash
/Applications/Otto.app/Contents/Helpers/otto --help
```

To type just `otto`, add this line to `~/.zshrc`:

```bash
alias otto="/Applications/Otto.app/Contents/Helpers/otto"
```

Commands that touch files or apps show what they would do and change nothing. Add
`--apply` to do it.

```
$ otto clean
App caches  (~/Library/Caches)
  •     7.1 MB  com.example.browser
  •     2.2 MB  com.example.editor
  •     1.3 MB  com.example.music
        655 KB  com.apple.finder  (in use)
  •     307 KB  loose-cache.db

Logs and crash reports  (~/Library/Logs)
  •     647 KB  ExampleApp
  •      98 KB  DiagnosticReports

Xcode build data  (~/Library/Developer/Xcode/DerivedData)
  •       8 MB  DemoProject-fjwqkz
  •     1.9 MB  ModuleCache.noindex

1 item in use by running apps left out (--include-in-use adds them).
Would free 21.5 MB by emptying 8 items marked •.
Nothing was deleted. Add --apply to delete permanently.
```

```
$ otto organize ~/Downloads
Archives/  (4 files, 3.7 MB)
    fonts.zip
    site-backup.tar.gz
    Sketchpad-1.8.zip
    Weather Widget.zip
Images/  (3 files, 3.1 MB)
    IMG_2041.jpg  →  IMG_2041 (2).jpg
    IMG_2042.jpg
    Screenshot 2026-11-30.png
...
20 files would move within ~/Downloads (9 new folders). Nothing is deleted or overwritten.
Nothing was moved. Add --apply to move them.
```

```
$ otto dupes ~/Downloads ~/Documents ~/Desktop
3 copies · 2.7 MB each · 5.3 MB reclaimable
    keep    ~/Documents/Photos/beach.jpg
    remove  ~/Documents/Photos/beach (1).jpg
    remove  ~/Desktop/beach.jpg
...
5 duplicates in 3 groups among 36 files; 13.3 MB reclaimable.
Nothing was removed. Add --apply to move the copies marked “remove” to the Trash.
```

```
$ otto installers
No longer needed:
  •     198 KB  ~/Downloads/Example Notes 3.2.dmg             Example Notes 3.2 is installed
  •     184 KB  ~/Desktop/Sketchpad.app                       Sketchpad 1.8 is installed
  •     181 KB  ~/Downloads/Sketchpad-1.8.zip                 Sketchpad 1.8 is installed

Kept because…
        318 KB  ~/Downloads/Photo Archive.dmg                 it doesn't contain an app
        199 KB  ~/Downloads/Example Notes 4.0.dmg             it is newer than the Example Notes you have installed
        181 KB  ~/Downloads/Weather Widget.zip                Weather Widget isn't in your Applications folder
```

```
$ otto apps
Music & Video  [media]
    Dummy Player                local.otto.dummy.player
    Dummy Radio                 local.otto.dummy.radio  (busy: keeping the Mac awake)

$ otto quit browsers communication        # shows who would be asked; --apply asks them
```

```
$ otto suggest
  • 20 loose files in Downloads can be sorted into folders          otto organize ~/Downloads
  • 5 duplicate files take up 13.3 MB                               otto dupes <folder>
  • 3 installers for apps you already have (563 KB)                 otto installers
  • 21.5 MB of caches and logs can be cleared                       otto clean
Nothing was changed.

$ otto tasks --on caches,installers
  on   caches        Clear caches and logs
  off  organize      Organize Downloads
  off  duplicates    Remove duplicate files
  on   installers    Remove used installers
  off  unused-apps   Quit unused apps

$ otto schedule add "Friday tidy" --at 18:00 --days fri --tasks caches,installers
Added “Friday tidy” (Fridays at 6:00 PM).
Schedules run while Otto is open in the menu bar.

$ otto auto
  installers    Would move 3 installers (563 KB) to the Trash.
  caches        Would clear 21.5 MB of caches and logs (8 items). 1 item in use by open apps left alone.
Nothing was changed. Add --apply to do it.
```

Other commands: `otto undo` puts the files from the last organize run back,
`otto schedule list|pause|resume|remove` manages schedules, and `otto log` lists
the runs that changed something, noting any whose files have been put back since.
The output above comes from a pretend home folder
(see the next section).

## Try it on a pretend home folder first

Otto can run against a throwaway folder instead of your real home folder. In that
mode it cannot reach your real files or the real Trash, and it can only list and
quit stand-in apps.

Run these from a copy of this repository, after `make app` has built
`dist/Otto.app`.

```bash
Scripts/make-demo-home.sh /tmp/otto-demo
```

```bash
Scripts/make-dummy-apps.sh /tmp/otto-dummies
```

```bash
open -g /tmp/otto-dummies/*.app
```

```bash
open -n dist/Otto.app --args --home /tmp/otto-demo
```

```bash
dist/Otto.app/Contents/Helpers/otto --home /tmp/otto-demo suggest
```

The app shows an orange **Sandbox** label while it runs this way. There is also
`open -n dist/Otto.app --args --demo`, a version of the front pages that runs on
sample data held in memory and only simulates.

## What macOS may ask

- The first time Otto looks in Downloads, Desktop or Documents, macOS asks whether
  Otto may access that folder. Otto only looks in a folder when you use a tool on
  it, or after you have used that tool once.
- Otto needs no administrator password, no Full Disk Access and no Accessibility
  permission.

## Build from source

Only the Xcode Command Line Tools are needed (`xcode-select --install`).

```bash
make test
```

```bash
make app
```

```bash
make dmg
```

- `make test` runs the 220 unit tests.
- `make app` builds `dist/Otto.app`, universal and signed ad hoc.
  `APP_NATIVE_ONLY=1 make app` builds for this Mac only, which is faster.
  `APP_OUT=/some/folder make app` builds there and leaves `dist/` alone.
- `make dmg` wraps the app in `dist/Otto-1.0.0.dmg`.

## Publish a release

The disk image is not kept in the repository, because `dist/` is ignored. Each
version's image is attached to a GitHub release instead.

```bash
make dmg
```

```bash
gh release create v1.0.0 dist/Otto-1.0.0.dmg --title "Otto 1.0.0" --notes-file notes.md
```

- The version number is set in `Packaging/Info.plist` and in
  `Sources/sweep/SweepCLI.swift`. Change both before building a new version.
- `make dmg` rebuilds `dist/Otto.app`. Quit a copy of Otto that is running from
  `dist/` first.
- The build is signed ad hoc. Notarizing it needs an Apple Developer ID.

## Uninstall

1. If you switched on **Open Otto when I log in**, switch it off.
2. Quit Otto (right-click the menu bar icon, **Quit Otto**).
3. Drag Otto from Applications to the Trash.
4. To remove its settings and history too, delete the folder
   `~/Library/Application Support/Otto` and the file
   `~/Library/Preferences/local.otto.Otto.plist`, if they exist.

## Layout

| Path | Contents |
|---|---|
| `Sources/SweepCore` | All behaviour: the five engines, the safety rules, schedules, settings, the request parser. No interface code. |
| `Sources/SweepApp` | The menu bar app and main window. |
| `Sources/sweep` | The command-line tool, packaged as `otto`. |
| `Tests/SweepCoreTests` | The unit tests. |
| `Packaging` | `Info.plist` template, the name (`brand.sh`), the icon and the artwork. |
| `Scripts` | Build, test, packaging and sandbox helpers. |
| `docs` | The design specification, the interface audit and screenshots. |
| `dist` | The built app and disk image, made by `make app` and `make dmg`. Not kept in the repository. |

## Notes

- **The name.** The source keeps its working name, Sweep, in module and type names.
  The product name is set in `Sources/SweepCore/Support/Brand.swift` and
  `Packaging/brand.sh`. Change both and rebuild to rename it.
- **The icon.** `Scripts/make-icon.sh` draws it. The earlier icon is kept in
  `Packaging/Previous/`. To go back to it, copy
  `Packaging/Previous/AppIcon-sparkles.icns` over `Packaging/AppIcon.icns` and run
  `make app`.
- **Old builds.** On the Mac where Otto was first built, `dist/Sweep.app` and
  `dist/Sweep-1.0.0.dmg` are from before the rename. They are not used by anything
  and can be deleted.
- **Artwork.** The ghost, the landscape band and the menu bar mark came with the
  Tidy design handoff. Their notices are in `Packaging/Artwork/NOTICES.txt` and are
  copied into the app.
