# Otto: design specification

Otto is a macOS menu bar app, with a main window and a command-line tool, that does
five things, by hand or on a schedule:

1. clears caches, logs and Xcode build data;
2. sorts the loose files in Downloads (or another folder) into subfolders;
3. finds identical files and moves the extra copies to the Trash;
4. moves installers to the Trash once the app inside them is installed;
5. quits running apps: one, a whole type, all, or the ones nobody has used for a while.

It is built from one Swift package with no dependencies, ships as a signed `.app`
inside a disk image, and installs by dragging to Applications. It adds no helper,
launch agent or system extension.

The source keeps its working name, Sweep, in module and type names
(`SweepCore`, `SweepApp`). Nobody using the app sees those. Section 8 explains the
name and how to change it.

## 1. Scope

### How the request was read

The request grew over four messages. Where a later message contradicted an earlier
"do not", the owner was asked and chose. The readings below are the ones the code
follows.

| Asked for | Read as |
|---|---|
| "Clean up system resources" | Disk space held by files apps can rebuild: `~/Library/Caches`, `~/Library/Logs` and `~/Library/Developer/Xcode/DerivedData`. This list is fixed in the code. Nothing outside it is examined. |
| "Organize downloads and folders" | Move loose files at the top of a chosen folder into subfolders by type, by month, or both. Moving only: nothing is deleted or overwritten, and every run can be undone. |
| "Detect and remove duplicate files" | Files with identical contents (same size, then same first 64 KB, then same SHA-256). Extra copies go to the Trash. One copy of every set is always kept. |
| "Appears in the menu bar … with a single click it can close items … closing specific types of applications" | A menu bar icon that opens a panel listing running apps by type, each with Quit, plus Quit All per type. Quitting is the same request the app's own Quit command makes, so an app with unsaved work can still ask. |
| "Proactive detection" | A read-only look in the background (every 6 hours by default) that puts a dot on the menu bar icon and lists what it found. It changes nothing. |
| "Automatic execution", "Scheduled cleanup", "Configurable cleanup tasks" | Five tasks, each with its own switch, all off until switched on. Schedules run the switched-on tasks. |
| "Frequent idle-app cleanup" | While its task is on, Otto looks for unused apps every 30 minutes by default (5 minutes to 2 hours) and asks them to quit. |
| "Installers … can be moved to the trash" | Disk images, zips, packages and stray app copies in Downloads and on the Desktop, and only when Otto has seen for itself that the app inside is installed at that version or newer. "Or when a file is no longer needed" was read as these installer leftovers and nothing wider. |

### Rules from the first message that were lifted

The first message said "Do not continuously close idle applications" and "Do not
clean up downloads or documents beyond organizing them". The third and fourth
messages asked for exactly those two things. The owner was asked and answered
"Close them" and "Trash them". Both rules are lifted for those two features only,
and both features are off until switched on.

### Rules still in force

- **The Trash is never emptied and nothing is ever deleted from it.** Otto only adds to it.
- **Nothing in Downloads or Documents is deleted.** Files there are moved into
  subfolders, and duplicates and used installers go to the Trash, where they can be
  put back.
- **No system modifications.** No launch agent, daemon, helper tool, kernel or
  system extension, and no change to system settings. Schedules run inside the app
  while it is open in the menu bar. Opening at login is a switch that is off by default.
- **Nothing else is cleaned.** No memory purging, no browser history, no mail
  attachments, no language files, no system caches.

Notifications were left out on purpose: the menu bar dot and the activity list say
the same things without asking for another permission.

## 2. Architecture

```
┌──────────────────────── Otto.app ─────────────────────────┐        ┌── otto (command line) ──┐
│  menu bar icon ─ panel (popover)      main window          │        │  clean  organize  dupes  │
│        │              │                   │                │        │  installers  apps  quit  │
│        └──── front pages: overview, ask, review, result ───┤        │  suggest  tasks  auto    │
│  tool pages: Clean Up, Organize, Duplicates, Installers,   │        │  schedule  log  undo     │
│              Running Apps, Automation                      │        └────────────┬─────────────┘
│  AppState ─ LiveStore ─ tool models ─ AutomationModel      │                     │
└───────────────────────────┬────────────────────────────────┘                     │
                            │           SweepEnvironment (one home folder)         │
┌───────────────────────────┴──────────────────────────────────────────────────────┴───────────┐
│ SweepCore: no interface code, no global state                                                 │
│  CleanupEngine   OrganizeEngine + OrganizeHistory   DuplicateFinder + DuplicateRemover        │
│  InstallerFinder + InstallerRemover   AppClassifier, AppQuitter, AppUsage                     │
│  AutomationRunner (look, carry out, run)   Schedule   ActivityLog   SettingsStore             │
│  PathSafety   ProtectedLocations   FolderPolicy   Trasher                                     │
└───────────────────────────────────────────────────────────────────────────────────────────────┘
```

### Targets

| Target | What it is |
|---|---|
| `SweepCore` | All behaviour. No interface code. No path is ever taken from the environment: callers pass the home folder in, which is what lets the destructive code be tested on throwaway folders. |
| `SweepApp` | The app: AppKit for the menu bar icon, popover and windows, SwiftUI for what is inside them. |
| `sweep` | The command-line tool, packaged as `otto` inside the app. A thin front end over `SweepCore`. |
| `SweepCoreTests` | 220 tests in 16 suites, run with Swift Testing. |

macOS 14 is the minimum. The build is universal (Apple silicon and Intel).

### Key components

| Component | Job | Where |
|---|---|---|
| `SweepEnvironment` | Wires every engine to one home folder. In sandbox mode (`--home`) the home is a pretend folder, the Trash is a plain folder inside it, and only stand-in apps can be listed or quit. | `SweepCore/Support` |
| `PathSafety`, `ProtectedLocations`, `FolderPolicy` | Describe files with `lstat` and never follow symbolic links; refuse folders that hold the user's own files and settings; refuse to organize or scan system folders, the home folder itself or the Trash. | `SweepCore/Support` |
| `CleanupEngine` | Measures the three allow-listed folders and deletes what is ticked. Skips anything belonging to an app that is open. | `SweepCore/Cleanup` |
| `OrganizeEngine`, `OrganizeHistory` | Plan and carry out moves; record each run so it can be undone. | `SweepCore/Organize` |
| `DuplicateFinder`, `DuplicateRemover` | Find sets of identical files; move chosen copies to the Trash while keeping one. | `SweepCore/Duplicates` |
| `InstallerFinder`, `SystemInstallerInspector`, `InstallerRemover` | Look inside installers with the tools macOS ships (read-only), compare with installed apps, move the used ones to the Trash. | `SweepCore/Installers` |
| `AppClassifier`, `AppQuitter`, `QuitPolicy`, `AppUsage`, `UnusedAppRule` | Group running apps by type, decide which may be quit, remember when each was last in front, pick the unused ones. | `SweepCore/Apps` |
| `AutomationRunner` | The one door for file work. `look` reports what could be done, `carryOut` does what a person ticked, `run` does what the switches allow with nobody watching. | `SweepCore/Automation`, `SweepCore/Assistant/Review.swift` |
| `Schedule`, `ActivityLog`, `SettingsStore` | Repeating runs, the record of what Otto did, and one small JSON settings file shared by the app and the command line. | `SweepCore/Automation`, `SweepCore/Support` |
| `AssistantChat` | Turns a typed request into a screen to open. It can open a review; it cannot carry anything out. | `SweepCore/Assistant` |
| `AppState`, `LiveStore`, tool models | What the windows observe. `LiveStore` holds the one stack of front-page screens that the panel and the window both draw. | `SweepApp` |
| `AutomationModel` | The in-app scheduler: ticks every 30 seconds, runs what is due, looks for unused apps, runs background checks. | `SweepApp/Models` |

## 3. Data flow

### A run you review (panel, window or typed request)

```
Overview row, "Review Plan" or a typed request
   └─► AutomationRunner.look(area)            reads only; returns rows
         └─► review screen                    rows ticked by default where it is safe
               └─► Confirm ─► AutomationRunner.carryOut(ticked rows)
                                 ├─ takes a fresh look, acts only on ticked rows still there
                                 ├─ every per-file safety check runs again
                                 └─► ActivityLog ─► result screen in the panel and the window
```

A reviewed run does not read or change the Automation switches. Those say what may
happen with nobody watching; this is the opposite case.

The panel and the window share one `LiveStore`, so a review opened in one is the
same review in the other, and the result appears in both.

### A run nobody watches (schedule, Run Now, `otto auto --apply`)

```
AutomationModel tick (every 30 s) ─► schedules that are due (a missed run happens once, late)
   └─► AutomationRunner.run(tasks, apply: true)
         ├─ drops any task whose switch is off, whoever asked for it
         ├─ order: organize, duplicates, installers, caches
         └─► ActivityLog ─► Activity list on the Automation page, and `otto log`
```

An unattended run is limited to safe defaults: caches not in use by an open app;
Downloads only, leaving files that arrived in the last 5 minutes; duplicates in the
folders the user listed, with the keep rule the user chose; installers whose
installed app Otto has actually seen.

### Looking for suggestions

About a minute after it starts, and then every 6 hours by default, the app runs
the same `look` with nothing applied, keeps what is above a size worth mentioning,
shows a dot on the menu bar icon and lists the finds on the Overview. Caches and unused apps are looked at from the start.
Downloads, Desktop and the duplicate folders join the first time the user opens
that tool, so macOS never asks for access to a folder out of the blue.

### Quitting apps

```
NSWorkspace ─► AppClassifier (type) ─► QuitPolicy (may it be listed and quit?)
   ├─ Quit, Quit All, a typed "Quit Slack and Safari" ─► review ─► NSRunningApplication.terminate()
   └─ unused apps, while the task is on:
        AppUsage (time since each app was in front, counted only while someone is at the Mac)
        └─► UnusedAppRule (not in front, not marked Keep Open, not busy) ─► terminate()
```

"Busy" means the app holds a power assertion: it is playing, recording or otherwise
keeping the Mac awake. Otto never force-quits. An app that does not quit is reported
as still open.

### A typed request

```
text ─► AssistantChat (rules, in SweepCore) ─► a screen to open, or an answer from measured facts
          └─ no rule matched, and Apple's on-device model is available
               └─► the model may name one screen from a fixed list ─► offered as a button
```

App names must match in full and every name in the request must match, or nothing
is ticked and Otto asks which apps were meant. A request never becomes "quit all".
The on-device model gets the typed words and nothing else: no paths, no file
contents, no list of apps. It cannot tick, confirm or run anything. On a Mac
without the model (Intel, macOS before 26, or the model switched off) the typed
commands work the same.

## 4. Safety rules

| Area | Rules enforced in `SweepCore` |
|---|---|
| Caches and logs | Permanent delete, and the only one in the app (the Trash would free nothing). Right before each item is touched: its folder must still resolve inside `~/Library` and outside every protected folder; the item must sit directly inside that folder; the item must not be a symbolic link. Items of apps that are open are skipped. |
| Organize | Moves only, within the chosen folder. A name clash gets a number, so both files survive. Subfolders, apps, hidden files, symbolic links and unfinished downloads stay where they are. Each run is recorded and can be undone. |
| Duplicates | To the Trash, never a delete. A set is touched only if a copy outside the selection still exists unchanged on disk, whatever selection arrives. |
| Installers | To the Trash. Removed only when the installed app was found at the same or a newer version. A file name that looks like an app is never enough. Encrypted disk images and ones with a license agreement are not opened. Each file is checked again at the last moment. |
| Apps | Only ordinary apps with a Dock presence. Finder, the Dock and other parts of macOS are never listed. Otto never quits itself, the app in front, an app marked Keep Open or (for unused apps) a busy one. |
| Trash | Never emptied, never deleted from. |
| Everything unattended | Off until switched on. Written to the activity log. |

## 5. Automation

- **Tasks** (each with its own switch): clear caches and logs, organize Downloads,
  remove duplicate files, remove used installers, quit unused apps.
- **Schedules**: every N minutes or hours, daily at a time, or on chosen weekdays at
  a time. A schedule lists tasks; it runs the ones that are also switched on. A
  schedule can be paused.
- **Unused apps**: unused after 2 hours by default (15 minutes to 8 hours), checked
  every 30 minutes by default. Only time at the Mac counts, so a night asleep does
  not make every open app look abandoned.
- **Where it runs**: inside the app. If the Mac was asleep or Otto was not open, a
  missed run happens once when Otto next looks.
- **Settings**: `~/Library/Application Support/Otto/settings.json`. The app and the
  command line both write it; each change is merged setting by setting, so one does
  not undo the other.

## 6. Interface

- **Menu bar icon.** A click opens the panel. A right-click (or Control-click) opens
  a plain menu with every page, Run Clean-Up Tasks Now, About and Quit. A dot on the
  icon means there are suggestions.
- **Panel** (348 points wide, as tall as its content). Two tabs. *Overview* lists
  the five areas with what was measured, a Review Plan button and a box to type a
  request in. *Apps* lists running apps by type with Quit buttons. The panel takes
  its light or dark look from the app, not from the menu bar it hangs from.
- **Main window.** Sidebar: Overview and Ask Otto, the five tools, Automation. The
  front pages are the same screens as the panel, drawn wider.
- **Review screens.** One per area, plus a plan that combines the areas that are
  ready. Nothing happens until the one filled button is pressed.
- **Results stay current.** A result says what a run did. If the files it sorted
  are put back later, the result, the history, the activity list and `otto log`
  say that too.
- **Keyboard and VoiceOver.** Escape clears what is typed, then goes back a
  screen, then closes the panel. A slash starts a request. The panel's request box
  has the cursor whenever the panel's first screen is showing: when the panel
  opens, and after every way back to it. The window's first screen leaves the
  cursor where it is. When the panel and the
  window show the same screen, only the request box in the window that has the
  keyboard takes it. Icon-only buttons have names, and every row that can be
  ticked can be ticked through accessibility.
- **One set of sizes** for both surfaces (`DemoMetrics`, `DemoTheme` in
  `SweepApp/Demo/DemoComponents.swift`): 13-point names, 11-point details, nothing
  smaller. File and app names that are too long are cut in the middle and shown in
  full in a tooltip. Text written by the app is never cut.

The screen-by-screen audit, with what was wrong and what was done, is in
[UI-AUDIT.md](UI-AUDIT.md).

## 7. The sample world (`--demo`)

`Otto --demo` runs on sample data held in memory: sample apps, sample files, a
pretend clock. It was built first, from the Tidy design handoff, to try the
review-and-confirm flow without touching anything. It builds none of the real
tools, settings or schedules, never starts the scheduler, and every confirm button
in it says "Simulate". The live app does not embed it; it is reachable only with
the flag. `SweepCore/Demo` holds its rules and `SweepApp/Demo` its screens. The
shared components in `SweepApp/Demo/DemoComponents.swift` are also what the live
screens are drawn with.

## 8. Name and packaging

- **Name.** The app is called Otto: short, easy to say, and not tied to cleaning, so
  it still fits if it later finds files, runs scripts or opens apps. The name lives in two
  places that must agree: `Sources/SweepCore/Support/Brand.swift` (for the code)
  and `Packaging/brand.sh` (for the build scripts). `Scripts/build-app.sh` stops if
  they differ. To rename, change both and rebuild.
- **Identifiers.** Bundle identifier `local.otto.Otto`, settings folder
  `~/Library/Application Support/Otto`, command `otto`.
- **Bundle.** `Otto.app/Contents/MacOS/Otto` (the app),
  `Contents/Helpers/otto` (the command line), `Contents/Resources` (icon and
  artwork). Signed ad hoc, because this Mac has no Developer ID. That is why the
  first launch needs Open Anyway (see the README).
- **Icon.** `Packaging/AppIcon.icns`, drawn by `Scripts/make-icon.sh`. The earlier
  icon is kept in `Packaging/Previous/`.
- **Build.** `make app` then `make dmg`, with only the Xcode Command Line Tools.

## 9. Testing and diagnostics

- **Unit tests** (`make test`): 220 tests on throwaway folders and fake app lists.
  They cover the safety rules above, the scheduler, the settings merge, the request
  parser (including partial names and cancellation) and the sample world.
- **Sandbox mode.** `--home <folder>` makes that folder the home folder for the app
  or the command line. `Scripts/make-demo-home.sh <new folder>` fills one with
  sample caches, downloads, duplicates and installers.
  `Scripts/make-dummy-apps.sh <new folder>` builds stand-in apps, the only ones a
  sandboxed Otto can list or quit.
- **Flags for checking the app** (all optional; none is needed in normal use):

  | Flag | Effect |
  |---|---|
  | `--home <folder>` | Sandbox mode on a pretend home folder. |
  | `--only-bundle-prefix <id>` | Only list or quit apps whose bundle identifier starts with this. |
  | `--demo` | The sample world. |
  | `--open <page>`, `--start` | Open the window on a page; start that page's scan. |
  | `--panel-window`, `--show-popover`, `--panel-tab overview\|apps` | Show the panel in an ordinary window, or open the real one; choose its tab. |
  | `--steps "<steps>"` | Walk the front pages through steps (`open:caches; wait; confirm`). Accepted only with `--home`, because a step can confirm a run. |
  | `--demo-steps "<steps>"` | The same for the sample world. Needs `--demo`. |
  | `--snapshot <folder>`, `--snapshot-after <s>`, `--exit-after-snapshot` | Save a picture of each window and a text report, then optionally quit. |
  | `--appearance light\|dark`, `--window-size <w>x<h>` | Force an appearance; size the window (it may be taller than the screen, to photograph a long page whole). |
  | `--background` | Open windows without coming to the front. |
  | `--tick <s>`, `--minute-seconds <n>`, `--assume-present`, `--pretend-front <id>` | Speed up the scheduler and idle timing so they can be tried without waiting. |
  | `--no-model` | Behave as on a Mac without Apple's on-device model. |

  The report written by `--snapshot` holds counts, screen names and the kind of
  control that has the keyboard: never a path, a file name or what was typed.

## 10. Not tested, and known limits

- **Intel.** The Intel half of the build was compiled and its load commands
  checked. It was never run, because there is no Intel Mac here.
- **macOS 14 and 15.** Built for macOS 14 and checked on macOS 27 only.
- **Open at login.** The switch was never turned on during testing, so that nothing
  on this Mac was changed.
- **The on-device model.** The model reported as available on this Mac. The checks
  used typed commands, which are answered by rule; the model's own suggestions for
  free wording were not judged.
- **A real hand on the mouse.** Clicks on the menu bar icon and key presses were
  sent through the app's own event queue, and typing, review and confirm were also
  driven from outside through accessibility. Nobody clicked the icon in the menu bar
  by hand as part of these checks.
- **Checks on the last build.** The last build changed one line of the app: the
  panel's request box takes the cursor on every way back to the panel's first
  screen. That was checked in front on a development build of the same code, with
  the panel on its own and with the main window open behind it. On the packaged
  build it has not been checked in front: the presses were sent while another app
  was in use and did not arrive. The other work in front (keys, ticking through
  accessibility, "Open Otto window", dark appearance) was done on the two builds
  before it. Not looked at in front in dark: a conversation, a result and the
  history. Details are in [UI-AUDIT.md](UI-AUDIT.md).
- **Duplicates in a folder of software projects.** Any two files with the same
  contents count as copies, and all but one go to the Trash. "Skip developer
  folders" skips dependency and build folders by name, such as `node_modules`,
  `.git` and `.build`. It does not recognise the rest of a project. A file that a
  project needs goes to the Trash if an older copy exists anywhere in the folders
  listed, and the project is then missing it. Do not list a code folder under
  Duplicates.
- **No list of what a duplicates run moved.** A run records how many files went to
  the Trash, not which ones. Otto cannot list them afterwards or put them back.
  They stay in the Trash, which Otto never empties.
- **Gatekeeper.** The app is signed ad hoc, not with a Developer ID, and is not
  notarized. A copy downloaded from the internet needs Open Anyway once.
- **Schedules need Otto open.** There is no background helper by design, so nothing
  runs while Otto is not in the menu bar.
- **Disk images.** Encrypted images and images with a license agreement are never
  opened, so installers of that kind are kept.

## 11. Room to grow

The owner expects more than cleanup later: finding files, saved searches, custom
scripts with triggers, opening apps, and modes such as a development or an
entertainment mode. None of that is built. What the design offers for it:

- a new capability is an engine in `SweepCore`, a case in `AutomationTask` if it
  should be schedulable, and rows for the shared review screen;
- the sidebar and the right-click menu are driven by one list (`Tool`);
- the request parser maps words to screens, so new commands are new rules;
- a mode could be a named set of app types to quit and apps to open, run through the
  same review-then-confirm path.
