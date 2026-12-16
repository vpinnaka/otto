# Interface audit

A screen-by-screen list of what was wrong with the interface and what was done
about each item. The first list was written before anything was changed. Items
found later, on worst-case data and on a live window, are listed after it.

Status words: **Fixed**, **Improved** (better, with something left), **Kept**
(left as it was on purpose, with the reason).

## How this was done

1. Every screen was captured in the main window and in the menu bar panel, in light
   and in dark, on sample data and on a pretend home folder.
2. The pictures were read against the rules of the Taste Skill
   (`design-taste-frontend`, version 2.5.1). That skill is written for web pages,
   so only the parts that carry over to a Mac app were used: one system, equal
   edges, rows of one height, nothing cut off, one filled button per view, button
   and heading wording, one fact in one wording, real icons for named products,
   contrast, focus and pointer feedback. Its page-building parts (heroes,
   photographs, scroll effects, its Node checks) do not apply and were not run.
3. Fit was checked again on worst-case data: long app and file names, large
   counts, lists of none, one and more than twenty.
4. The packaged app was then run in front, on a pretend home folder, and worked
   with presses, typing and key presses from outside the app. That pass found the
   last thirteen items in the second list, none of which a still picture shows.
   [How it was checked](#how-it-was-checked) says which build each check ran on.

Sizes are in points. The panel is 348 wide, which leaves 316 for content.

## What the cause was

**The type sizes were not the problem.** An earlier note in this work said they
were, and that was wrong. The panel captures are saved at twice their size (696
pixels for 348 points), which makes the text look large. Measured, the panel uses
13 for names, 11 for details and 12 for amounts, which is the macOS norm. No text
was made smaller to make it fit, and nothing in the app is under 11.

Things failed to fit for six other reasons:

1. **Labels too long for where they sit.** The worst were the confirm buttons.
2. **Two things side by side where there is room for one.** Two equal columns in
   the panel gives 154 points each.
3. **One fixed panel height.** Short screens left an empty band; long ones were cut
   by the footer.
4. **Sample numbers.** They never changed, so nothing reflected the Mac.
5. **Names cut at the end.** The end of a file name is the part that tells two
   files apart.
6. **Space spent twice.** Each row kept 28 points between its caption and its
   figure where 20 does the job.

## Two worlds

The live app is what ships. The sample world (`--demo`) is the simulation built
first from the design handoff; it is reachable only with that flag. Where an item
is fixed in the live app and kept in the sample world, the table says so. The
sample world keeps its "Simulate" wording and its handoff copy on purpose: a
simulation has to say that it is one.

## The first list

### Across the whole app

| # | Issue | Status | What was done |
|---|---|---|---|
| A1 | Two looks in one app: cards and tinted tiles on the new screens, plain lists and their own header on the six tool pages. | Fixed | The tool pages use the same header, gutter, type sizes and button styles as the front pages. One window, 1000 × 700. |
| A2 | Spelling split between "Organise" and "Organize". | Fixed | American spelling throughout, in the app, the command line and the documents. |
| A3 | Sample data labelled four ways on one screen. | Kept | Only in the sample world, where it belongs. The live app has no such labels. A pretend home folder shows one "Sandbox" label. |
| A4 | Numbers were fixed samples; nothing changed after a run. | Fixed | Everything is measured. Figures update after each run and each check, and the overview says when it last looked. |
| A5 | The main action was not the one filled button. | Fixed | One filled button per screen. Confirmed on a window in front: "Run 3 Tasks" filled beside a gray "Cancel"; "Clear…" filled beside "Scan Again"; "Done" filled beside "Put Files Back". |
| A6 | Tick boxes sat above the middle of their rows. | Fixed | The row draws its own box, centered on the row. |
| A7 | Content started on different left lines from screen to screen. | Fixed | One gutter (24 in the window, 16 in the panel) and one column, at most 734 wide. |
| A8 | Sample apps drawn as generic glyphs. | Fixed in the live app | Running apps show their own icons. The sample world keeps glyphs: it has no real apps to take icons from. |
| A9 | Window titles used a dash. | Fixed | The title is the app's name. No dashes in interface text. |
| A10 | Three labels at 10 points. | Fixed | Nothing under 11. |
| A11 | Headings that were not names of things. | Fixed in the live app | "Overview", "Plan", "Apps to quit", "Result", "History". The sample world keeps the handoff's wording. |

### Menu bar panel

| # | Screen | Issue | Status | What was done |
|---|---|---|---|---|
| P1 | Home | The line under the title broke mid-phrase. | Fixed | Reworded to fit one line. |
| P2 | Home | About 90 points of empty space above the button. | Fixed | The panel is as tall as its content. Its list scrolls once it passes 430. |
| P3 | Home | A sparkle where the app's mark should be; icon-only buttons with no names. | Fixed | The packaged app shows its ghost. Icon buttons have tooltips and VoiceOver names ("History", "Open Otto window", "Send", "Back"). |
| P4 | Plan | One caption wrapped, so its row was taller than the rest. | Fixed | Shorter captions; rows are one height. |
| P5 | Reviews | The confirm button was cut off. | Fixed | Shorter labels ("Quit 2 Apps", "Run 3 Tasks"), and see P6. |
| P6 | Reviews | Two buttons shared the width equally. | Fixed | "Cancel" takes the width of its word; the confirm button takes the rest. |
| P7 | Reviews | The title and the headline under it said the same thing. | Fixed in the live app | One title. The sample world keeps both, as designed. |
| P8 | Duplicates | A detail line wrapped and rows were three heights. | Fixed | One line, cut in the middle if it must be, whole in the tooltip. |
| P9 | Apps | Protected apps were faded to about 40%. | Fixed | Full color, a lock in place of the box, and the reason in words. |
| P10 | Chat, empty | The first suggestion was cut off. | Fixed | Suggestions wrap onto as many lines as they need. |
| P11 | Chat, empty | The note about the on-device model was squeezed beside its button. | Fixed | The note has its own line; the button keeps its width. |
| P12 | Chat, in use | Suggestions and notes took about 45% of the panel. | Fixed | Shown only while the conversation is empty. |
| P13 | Result | "Undo" and "Done" looked the same. | Fixed | "Done" is the filled button. Confirmed on a window in front. |
| P14 | After undo | One fact worded four ways. | Fixed | One wording in each world: "undone" in the sample world, "put back" in the live app. |
| P15 | History | One row, then more than half the panel empty. | Fixed | See P2. |
| P16 | Schedules | Five lines in four styles; a blue line that was not a link. | Improved | Two text styles; blue only on links. A card still has five lines. |
| P17 | Edit schedule | "Delete schedule" wrapped onto two lines. | Fixed | One line. |
| P18 | Edit schedule | The last row was cut by the footer with nothing to show that the list scrolls. | Fixed | A divider appears where content runs under the footer. |

### Main window

| # | Screen | Issue | Status | What was done |
|---|---|---|---|---|
| W1 | Overview | Two columns ended at different heights. | Fixed in the live app | One column. The sample world keeps two, as designed. |
| W2 | Reviews | The list ran 776 wide, so each amount sat far from its name. | Improved | Capped at 734, the same column as everything else. Amounts stay at the trailing edge, as in Finder. |
| W3 | Reviews | Footer buttons small and tucked in the corner. | Fixed | Two buttons of 124 at the trailing edge, the usual place in a Mac window. The panel shows them full width. |
| W4 | Chat | Suggestions repeated under the conversation. | Fixed | See P12. |
| W5 | Sidebar | The sidebar listed nothing but a name and a clock. | Fixed | The sidebar lists every page, with what each has found beside it. |

### Tool pages (Clean Up, Organize, Duplicates, Installers, Running Apps, Automation)

| # | Screen | Issue | Status | What was done |
|---|---|---|---|---|
| T1 | All | Header, rows and footer followed none of the new sizes. | Fixed | See A1. |
| T2 | All | Meta text at 10 points in a light gray. | Fixed | 11 points, the secondary text color. |
| T3 | All | The main action drawn the same as the secondary one. | Fixed | Filled. Confirmed on a window in front. |
| T4 | Organize | An option wrapped onto two lines in the toolbar. | Fixed | Shorter wording. |
| T5 | Automation | Five tasks did not fit in the window. | Fixed | Five tasks and the start of Schedules fit at the standard size. |
| T6 | Panel | The "Ask" row cut its own subtitle. | Fixed | The row was replaced by the request box. |
| T7 | Panel | The main ways forward were small text links. | Improved | "Review Plan" is a full-width button. "Set Up" is still a link in the footer. |

## Found later

### On worst-case data

| # | Issue | What was done |
|---|---|---|
| N1 | Long names were cut at the end, hiding what tells two files apart. | Cut in the middle, with the whole name in the tooltip. |
| N2 | The idle label on an app was clipped. | It keeps its width; the name gives way. |
| N3 | An installer row ran to two lines. | One line. |
| N4 | Rows that are kept and rows that can be ticked did not line up. | One left line for both. |
| N5 | The overview banner repeated the list under it in the same words. | The banner gives totals; the list gives areas. |
| N6 | The banner's button could not be read in dark appearance or on a window behind another. | It is drawn in the app's blue with white text in every state. |
| N7 | "0 minutes ago". | "Just now". |
| N8 | A white strip stayed pinned under the header while scrolling. | Removed. |
| N9 | The Running Apps list ran the full width of the window. | Capped at the common column. |
| N10 | A busy app showed an idle time. | It shows "busy". |

### On a live window, with presses and typing from outside the app

| # | Issue | What was done |
|---|---|---|
| N11 | In the panel, a passing message covered the text under it. | In the panel the message is a line of its own under the buttons. |
| N12 | Text pasted with a line break left the request box looking empty and sent nothing. | The box holds one line. Tested. |
| N13 | Escape did nothing on the panel's first screen. The panel had never been told how to close itself. | Escape clears what is typed, then goes back, then closes the panel. Passed in front on a packaged build (build B, below). |
| N14 | A caption was cut in the panel while an area was unchecked ("Rebuilt by a…s as needed"). | Shorter caption, and 8 points given back to every row. Every caption was then measured against the widest status a row can show. |
| N15 | A tick box read by VoiceOver could not be ticked by it: the row had lost its press action. | The action is back, and a locked row offers none. Both were tried on a packaged build: rows were ticked and unticked through accessibility, and a click on the locked row changed nothing. |
| N16 | The panel took its look from the menu bar, not from the app, so it could be dark beside a light window. | The panel follows the app. |
| N17 | "today at 9:52 am": a whole time stamp had been lower-cased. | Only the first word changes: "today at 9:52 AM". |
| N18 | While a check ran, the banner said "Nothing waiting". | It says "Checking now" until the check is done. |
| N19 | After files were put back, the result, the history and the activity list still said only "Sorted 20 files". | Each now adds that the files were put back, and so does `otto log`. |
| N20 | The caption of the Activity list said it holds what Otto did "on its own", but it also lists runs you reviewed. | The caption and the help text of `otto log` are reworded. |
| N21 | With the main window open behind the panel, the panel's request box lost the keyboard when the chat screen opened, so typing went nowhere. Both boxes asked for the keyboard and the one behind won. | A box takes the keyboard only while its window has it. Asked at any other time, it waits for its window. Typing was tried in the panel, with and without the window open, and in the window, on a packaged build (build B, below). |
| N22 | After going back to the panel's first screen, from History or from any other screen, the keyboard was with the panel and not in its request box. Typing did nothing there until the box was clicked. | The panel's request box takes the cursor whenever the panel's first screen appears: when the panel opens, and on every way back to it. Tried in front on a development build of build C: what was typed after each way back landed in the box. Not yet tried in front on the packaged build. |
| N23 | In the main window the request box on the Overview has the cursor when Otto starts, and no longer has it once another screen or the panel has been open. | Known, and left as it is. Taking the cursor back on every return would pull it out of the sidebar when moving through the pages with the arrow keys. The box is one click away. |

## How it was checked

Everything below ran on pretend home folders with stand-in apps, or on the sample
data that `--demo` keeps in memory. The app was rebuilt several times while this
list was worked through, so each group of checks names its build. The last three
builds, oldest first:

- **Build A** made a request box wait for its window before taking the keyboard
  (N21).
- **Build B** changed only the command-line tool.
- **Build C**, the last, changed one line of the app: the panel's request box takes
  the cursor whenever the panel's first screen appears (N22).

**All builds.** 220 unit tests pass.

**Build C.**

- The app and the command-line tool are signed and built for both kinds of Mac. The
  disk image verifies, and the app inside it is the same one. The command-line tool
  is byte for byte the one in build B.
- In the background, with no window on screen, a check found the four areas that
  had something in them. Going to the history and back left the first screen
  showing.
- **The cursor (N22), in front, on a development build of the same code.** The
  presses were sent twice: with the panel on its own, and with the main window
  open behind it. Two characters were typed after each way back to the panel's
  first screen: from History with Escape, from History with the Back button, from
  the conversation, from a result and from a cancelled review. Each time they
  landed in the panel's request box. Escape then cleared them, and a second Escape
  closed the panel. Opened again, the panel had the cursor in its box. On build B
  the same presses after History left the box empty.
- **The main window, in front, on development builds.** Two runs in the main
  window, one with the panel never opened and one with it opened and closed, went
  the same with and without the change, line for line. A development build starts
  with the keyboard in the sidebar and a packaged build starts with it in the
  request box. That difference is between the two kinds of build, and the change
  does not cause it.
- **Not done: keys in front on the packaged build.** The presses were sent while
  another app was in use, and macOS did not give the test copy the keyboard. On
  the packaged build they count as neither passed nor failed.

**Build B.**

- `otto log` lists a sorting run, and says so once its files have been put back.
- In the background, a check found the four areas that had something in them, and
  "Quit Dummy Editor and Dummy Notes" opened the review with two apps ticked.
- **Keys, in front.** The same presses were sent twice: with the main window open
  behind the panel, and with the panel on its own. A click on the menu bar icon
  opens the panel with the keyboard in its request box. Escape clears what is
  typed, then goes back a screen, then closes the panel (N13). Text typed on the
  panel's chat screen lands in the panel's box (N21). With the panel closed, it
  lands in the window's. Started straight onto the chat screen, the window's box
  has the keyboard. The right-click menu lists every page. The owner's own copy of
  Otto was open beside the test copy during these presses.

**Build A, in front.**

- **Ticking (N15).** In the plan review, rows were ticked and unticked through the
  accessibility interface and the button followed: "Run 4 Tasks", then "Run 3
  Tasks". The locked row is there to be read and offers no press. A click on it
  changed nothing.
- **"Open Otto window".** Pressed in the panel, it brought the main window to the
  front. One build earlier it was pressed with a review open: the window opened on
  that review with the same rows ticked, and after the window was closed a second
  press brought it back. The panel was in an ordinary window for these presses,
  because the real panel cannot be reached from outside the app.
- **Dark appearance.** Every page in the sidebar, the plan review and both tabs of
  the panel were looked at in dark. Filled buttons, tick boxes and the switch of a
  task that is on are blue, the sidebar icons are in colour, and nothing is cut
  off.
- **Keys on the sample data.** A slash put the keyboard in the request box. Return
  sent "Quit Chrome and Slack" from there and the review opened with those two.
  Escape cleared what was typed, then went back.

**Build A, in the background.**

- **The sample data.** "Quit Chrome and Slack" opened the review with those two.
  Confirming it left a receipt for a simulation. "Quit Chr" opened no review.
- **A run from start to finish.** A plan with only Downloads ticked sorted 20 files
  into folders. Putting them back left all 25 files in the folder at the paths
  they started on. The folder was compared on disk both times.
- **N19.** After that, the result, the history row and the Activity list each said
  that the files were put back.

**Earlier builds, not repeated since.**

- N18: the banner said "Checking now" while a check ran, then listed what was
  ready. Its code has not changed since.
- A request typed with key presses from outside the app opened the review with
  exactly the two apps it named. Cancel left all five stand-in apps running.
- A plan was unticked down to one task with accessibility presses and run from the
  window in front.

## The pictures

The pictures in [screenshots](screenshots) are of the packaged app. All but one
were taken with Otto in front. None was retaken for build C, which moves nothing
on screen.

| Picture | How it was taken |
|---|---|
| `overview-light`, `plan-light`, `result-light`, `clean-up-light`, `running-apps-light`, `automation-light`, `ask-light`, `apps-review-light`, `chat-light`, `first-launch-light` | The window, captured from outside, on an earlier build. The arrow in some of them is the pointer. |
| `overview-dark`, `plan-dark`, `automation-dark`, `result-put-back-light` | The window, captured from outside, on build A. |
| `panel-light`, `panel-dark`, `panel-apps-light`, `panel-apps-dark`, `panel-result-put-back-light` | Drawn by the app itself into a file, on build A. The panel is shown in an ordinary window with a title bar, which the real panel does not have. These files are twice the size of the screen (696 pixels for 348 points). Captures from outside of the first four show the same thing. |
| `checking-light` | The window in the background, on an earlier build. macOS draws filled buttons, switches that are on and sidebar icons gray in a background window. |

The real panel opens with the cursor in its request box, and the box then has a
blue ring. The panel pictures do not show that ring.

## Not judged

- **Dark on a conversation, a result and the history, in front.** These three were
  looked at in dark on background windows only.
- **Light as the system setting.** This Mac is set to dark. Light was forced for
  the app alone, which is not quite the same thing for the menu bar itself.
- **VoiceOver itself.** Presses were sent through the accessibility interface that
  VoiceOver uses. VoiceOver was not switched on, so nothing was listened to. A
  locked row reports its name but no kind of control, and how VoiceOver speaks
  that was not heard.
- **Larger text and Increase Contrast.** Not tried.
- **A hand on the mouse.** Icon clicks and key presses were sent through the app's
  own event queue; nobody clicked the icon in the menu bar by hand.
- **Other languages.** The measurements behind N14 hold for English only.
