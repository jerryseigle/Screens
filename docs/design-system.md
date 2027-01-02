# Screens design system

This is the single guide for how Screens looks, where things go, and how its code is organized. Every person, AI assistant and coding tool that changes Screens follows it. When this guide and older code disagree, follow this guide and bring the code in line when you next touch it.

Read sections 1 to 3 before any interface change, section 7 before any new command, and section 8 before adding files.

**Contents**
1. Principles
2. Where things go
3. Visual foundations
4. Components
5. Patterns
6. Writing
7. Commands
8. Code organization
9. Checklists

---

## 1. Principles

1. **Calm and clear during a live service.** A volunteer should always see what is on the screens, what comes next, and how to clear it. Nothing in the main window competes with that.
2. **Set up once, run simply.** Things a church sets up once or rarely live in the Settings window. The main window is for preparing and running a service. This one rule keeps the main window uncluttered. Turning something on should be the whole setup: Screens gets what it needs and chooses the best settings itself, and only fine-tuning, which few people need, goes on an Advanced page.
3. **One home for every action.** Each action has exactly one place on screen. Do not add a second button for something that already has one. The menu bar may list an on-screen action when it gives it a keyboard shortcut, because the menu bar is where Mac users find shortcuts.
4. **Like things live with like things.** Group by what the operator is doing, not by how the code works. Everything about one feature sits together on screen and in code.
5. **Native first.** Use the platform's own controls, materials and conventions: Liquid Glass and the System Settings look on Mac, with an opaque alternative for older systems and operators who prefer it.
6. **Premium, quiet and consistent.** Use the shared styles in section 3 and the components in section 4. Never hand-make a one-off color, font size, corner or button.
7. **Every control has a command.** Anything a person can see or change, a chatbot can read or change through the command layer (section 7). A screen is not finished until its commands are.
8. **Undo is safe; live is protected.** Edits can be taken back. Clearing or replacing what is live is one deliberate click, and red always means live.

---

## 2. Where things go

Before adding anything, decide which of these homes it belongs to. If an action seems to belong in two places, pick one.

### 2.1 The main window (Mac)

| Area | What belongs there | What never does |
|---|---|---|
| **Toolbar** (top) | Where you work: Run, Edit, Bible, Media, Themes. Live tools as two buttons: Live (streaming and recording), Ask AI, which is the first to go into the overflow menu. The clock. Operators can rearrange, remove and restore these with Customize Toolbar. | Setup, settings, rarely used actions. There is no More button on Mac. |
| **Action bar** (under the toolbar) | Two matching glass bars, each only as wide as its controls: playback (Prev, the first slide of the previous service item; Next; Fwd, the first slide of the next service item), then the target display, Clear All and its layer buttons (Slide, Media, Video, Overlays, Messages, Announcements, Audio). The Controls button. The stage message is not a layer, so it has no button here. | Anything that is not used while running a service. |
| **Service panel** (left) | The workspace switcher (once there is a workspace besides This Mac), the service order, the library and service browsing. | Settings. |
| **Slide workspace** (center) | Slides of the selected presentation, the arrangement bar (the song's sections and the arrangement that plays, shown with the Arrangements button), the Timeline (cues in time with the music, with its own play and record controls, shown with the Timeline button), the Flow Editor column on the left (every slide's words, shown with the Flow Editor button), the slide-size slider, transitions for the selection. | Panels of settings. |
| **Display panel** (right) | Which Mac is being run, once another one can be, and who is running this one, with Stop. Then one preview card per display, its Look, and sending content to it. A card's menu (or right-click) opens its Look, or a stage screen's layout, its display settings and Sound meters. The selected display's preview has the sound meters up its left side, which audience screens never show. Send to (all following displays or only one) pinned at its foot with the Audience button, which turns the audience screens on and off, and Ask AI beside it when an operator has taken Ask AI out of the toolbar. Command-dragging it onto the toolbar, or its Move to toolbar item, puts it back. Dragging the panel out by its heading puts it in a window of its own, and dragging that window back over its place attaches it. | Display setup, which is in Settings. |
| **Media bin** (on demand) | Service media and Mac folders to play or place. | Media settings. |
| **Controls drawer** (bottom, on demand) | Running show items: macros, timers, messages, the Stage tab (the stage message with Show, Hide, Flash and quick phrases, and each stage screen's layout), overlays, music, and the Video tab's cameras and audio inputs (Live Preview off by default). Quick creation: quick message, New macro, New overlay, New playlist. | Deep setup such as service times or Show mode rules. |
| **Ask AI panel** (left or right of the Display panel and as tall, on demand) | The conversation, what it did, Allow or Don't allow for serious commands, talking and Stop. Dragging its heading swaps it with the Display panel or puts it in a window of its own, and its ••• menu does the same. | Choosing the AI, which is in Settings › AI. |
| **Editor bar** (replaces the action bar while editing) | The live pill, the tools of the editor that is open, Undo, Redo, the panel button and Done. | Live controls other than the live pill. |

### 2.2 The Settings window (Mac)

Opened from the app menu › Settings… (Command-comma). It looks like macOS System Settings: a searchable sidebar of grouped pages with colored icon tiles, the page on the right, and back and forward arrows before the page title. It is built in `Apple/Settings/SettingsWindow.swift`.

| Group | Pages |
|---|---|
| (top) | The Screens row, which opens About |
| 1 | General, Appearance, Sections & Labels, Key Mappings |
| 2 | Displays, Inputs, Audio, Streaming, Network, Devices |
| 3 | Media, Import, Integrations, Cloud, Remote Control |
| 4 | AI, Show Mode, Library & Backups |

Rules:
- Anything set once or rarely goes on a Settings page: outputs, devices, ports, accounts, keys, folders, backups, profiles, defaults.
- Lay a page out by what the operator does first. When one page holds two jobs, split it with native tabs at the top (Settings › Cloud has Account and Workspaces) rather than adding sections below. Put a follow-on step right after the step it depends on, never at the bottom of the page. What a person does rarely and away from the service, such as adding people to the account, belongs on the Screens Cloud website.
- Control from another Mac, a browser or a phone goes on the Remote Control page, not with Cloud setup. **Screens Web** is the full app in a browser, never a remote; "remote" means running another computer from this one.
- A page that manages a list of things (Settings › Inputs) shows the list in a well with Add and Remove under it, and the chosen item's settings below, each row a name on the left and its control on the right.
- A page whose settings belong to one computer can set up another: a Computer menu at its top, shown once another is signed in to a cloud workspace, runs the same settings through `set_up_computer` (Settings › Director, `DirectorComputerPicker`).
- Moving everything from another app is one button at the top of Settings › Import (Move from ProPresenter), with its progress, Cancel, result and what couldn't be moved in the same card. Importing single files is the section under it.
- A few settings that belong to a page but are rarely touched go on a subpage, opened from a row with an icon tile and a chevron (`SettingsLinkRow`), with Back to return, as NDI Input Discovery and Timecode open from Settings › Inputs, AI Engine, Sound Engine and Playback Apps & Timing from Director and Permissions opens from General. A subpage has a `parent` so its page stays highlighted in the sidebar.
- Add a new page only when an existing page cannot hold the setting. Give it a symbol, a tile color, search keywords and a place in `SettingsPage.groups`.
- **Director is hidden for now** (Jerry, December 29, 2026; `DirectorSetup.isOnScreen`). Its page and subpages, its strip at the foot of the Display panel, its menu items and its icon on iPhone are kept in the code and shown nowhere. When it is on again its page goes after Remote Control, and its strip above Send to.
- The main window may show a small "Set up…" link that opens the right Settings page. It never repeats the setting itself.

### 2.3 The menu bar (Mac)

The menu bar holds actions with keyboard shortcuts, and opens windows. It never holds setup, except **Settings…** in the app menu.

| Menu | Holds |
|---|---|
| **Screens** | About, Check for Updates…, Settings… (Command-comma), Quit |
| **File** | Open service, Export service, Import Lyrics, Open Workspace |
| **Edit** | Undo, Redo, copy and paste of slides and styles. After a divider, text styles for words selected in the slide editor (Command-B, I, U). For objects in every editor: Duplicate Objects (Command-D), Group (Command-G), Ungroup (Shift-Command-G), order and Lock |
| **View** | Where you work: Run, Edit, Bible, Media Browser, Themes. Then the sidebar, Arrangements (Shift-Command-A), Timeline (Option-Command-T) and Flow Editor (Shift-Command-F), Show Mode, Customize Toolbar… and full screen |
| **Presentation** | Shortcuts used during a service: next and previous slide or item, go to a song section, clear layers (F1 to F6), clear to logo, clear the selected display. Find Scripture (Option-Command-F). Then Transitions and Song and Slide Tools |
| **Displays** | Edit Looks…, Stage Layouts… (the stage designer), Audience Screens (Option-Command-A), Identify Displays (Option-Command-I), the target display, preview, close outputs |
| **Window** | Standard, with Detach or Attach Display Panel, and the same for Ask AI while it is open |
| **Help** | Welcome to Screens, What's New in Screens, then the standard items |

### 2.4 Separate windows, sheets and popovers

- **Windows:** the operator window, the Display panel and Ask AI when they are detached, Settings, About, Welcome to Screens, updates and What's New, audience outputs. Add a window only for something that is used beside the main window for a long time.
- **Sheets:** a short task that must finish or be cancelled, such as editing service times.
- **Popovers:** a small choice tied to the control that opened it, such as choosing a starting design for a new overlay.
- **Full editors** (the slide editor and the theme editor) take over the slide workspace and replace the action bar with the editor bar.

### 2.5 iPhone and iPad

**iPad** has the Mac's one layout at every window size. It keeps a More (•••) menu that holds the Mac's menu bar, menu for menu (`MenuBarItems.swift`), then Settings, and nothing else. Mac is built first.

**iPhone** has a layout of its own over the same app, the **small device remote** (Jerry, December 2026), in `Apple/Workspace/Phone`. It is chosen by the kind of device (`PhoneLayout.isPhone`), never by window size.

| Area | What belongs there |
|---|---|
| **Top** | The service's name, which opens the service page; the Audience button; Settings, the one button to every Settings page |
| **Display** | One display across the whole width, as a video player shows it. The button under it chooses which display, and opens all displays and Send to. Show display on remote, on an iPhone's Settings › Remote Control page and on by default, hides both; a Displays button then joins the top |
| **Tabs** | Slides, Bible, Media (the media bin, with larger cards), Controls and Live (streaming and recording, with Record and Start stream at its top, right under the display). Five is all Apple's tab bar holds. Controls has a row of icons at its top (`PhoneControlPicker`), one for each of the Controls drawer's tabs and Looks, and shows only the one chosen under it. Most things there are one tap. Whatever is on is red and puts a red dot on its icon, and the Look in use has a blue checkmark. Those with nothing set up come last, and Order puts them in the operator's order; anything new gets an icon there |
| **Floating at the bottom right** | The Clear button, on every tab. There are no Previous or Next buttons; slides and verses are tapped. Clear shows how many layers are showing and opens a pop-up with the display, each layer and Clear All, which stays open until a tap outside it |

Slides and verses are one large card across, and two sideways or where each still has 300 points (`PhoneLayout.slideColumns`). Slides are edited on iPad or Mac. Pages shared with the Mac and iPad stack their controls where an iPhone is too narrow. Never add another small-screen or narrow-window layout unless Jerry asks for one.

---

## 3. Visual foundations

All of these come from `Apple/Workspace/WorkspaceStyle.swift` (the `Desk` namespace) and the operator's Appearance settings in `Apple/Workspace/OperatorAppearance.swift`. Operators can change colors, corner sizes, spacing, glow and glass, so **never hard-code a value that Desk provides**.

### 3.1 Color

| Name in code | Default | Means | Use it for |
|---|---|---|---|
| `Desk.live` | red `#FF5F57` | On air, active, clears what is live | Live badges, active layer buttons, Clear All when something is showing, destructive actions on live content |
| `Desk.next` | green `#4FD6A0` | Up next, ready, done | Next badges, "in this service" checks, success |
| `Desk.warning` | yellow `#FFC53D` | Needs fixing before a service | The signed-out icon beside the workspace menu |
| `Desk.accent` | blue `#5CB0FF` | Selected, primary action, link | Selection, primary buttons, toggles that are on, links |
| `Desk.selected` | blue, 19% | Selected background | Selected rows and tiles |
| `Desk.primary` | `#F5F5F7` | Main text | Titles and body text |
| `Desk.secondary` | `#A9ACB4` | Supporting text | Details, captions, labels |
| `Desk.quiet` | `#7F828B` | Least important text | Placeholders, hints |
| `Desk.canvas`, `Desk.panel`, `Desk.header`, `Desk.inset` | dark surfaces | Layers of the window | Backgrounds, from back to front |
| `Desk.edge` | white, 10% | Hairline edges | Borders and dividers |
| `Desk.guide` and the other guide colors | yellow, red, green, pink | Editor guides only | Alignment and spacing guides on the canvas |

Rules:
- Red appears only for live and for actions that clear or remove what is live. Never use red for decoration. Sound meters are the one exception, as on a digital mixer: their clip light at the top is red only when sound reaches 0 dBFS and distorts, never as a warning, so an operator can run hot without being told it is broken (Jerry, December 2026). The slim meters over a display's preview fade to red at the very top instead. The other exception is the icon of a Mac in the menu at the top of the Display panel: green while that Mac is on and red while it is off, with its name in the usual text color (Jerry, December 2026). The Audience button's icon at the foot of that panel is green while the audience screens are on and red while they are off, the same way.
- Green appears only for next, ready and success.
- Yellow (`Desk.warning`) appears only for something the operator must fix, such as this Mac being signed out of Screens Cloud while it has workspaces besides This Mac. That icon keeps pulsing until someone signs in, because it is there to be noticed (Jerry, December 2026), holds still when motion is off, and opens Settings › Cloud when clicked.
- Use `Desk.label(on:)` or `Desk.onAccent` for text on colored fills, so it stays readable when the operator changes colors.
- Slide and media colors chosen by the church (hex strings in presentations) are content, not interface, and are allowed anywhere on a slide.
- Welcome to Screens gives each page a color of its own for its headline, labels and glow (blue, red for Run, green, violet, gold), so the tour reads like a set of posters. Those colors stay in that window, in `WelcomeLook`.
- The Settings window follows macOS system colors. Its sidebar tile colors, defined on `SettingsPage.tint`, and the streaming services' tile colors in `StreamServices.swift` are the only fixed palettes in the interface. Service tiles use a symbol or letters, never a service's logo.

### 3.2 Type

Always use `Desk.font(size:weight:)`. It follows the operator's chosen typeface. In the Settings window, native controls use system fonts.

| Size (pt) | Weight | Use |
|---|---|---|
| 9–10 | bold, letter-spaced, capitals | Pills and badges (LIVE, NEXT, ON) |
| 10.5–11 | regular | Details under a title, captions, hints |
| 11.5–12.5 | regular or medium | Body text, rows, fields, buttons |
| 13–14 | semibold | Section titles, panel titles |
| 20 | semibold | Page titles in the main window |
| 22 | semibold, rounded | The clock in Show mode |

### 3.3 Spacing

A 4-point rhythm: 2, 4, 6, 8, 10, 12, 14, 16, 20, 24.

- Between a section title and its card: 10.
- Between sections on a page: 16 to 18.
- Inside a card: 16 (`deskCard()`), or 14 by 10 inside the Settings window.
- Between rows in a card: 4 to 6.
- Around floating panels: `Desk.panelInset` (the operator's setting, 8 by default).
- Bars: `Desk.barHeight` (36 on Mac).

### 3.4 Corners

Always use the shapes Desk provides. They follow the operator's settings.

| Shape | Default | Use |
|---|---|---|
| `Desk.panelShape` | 16 | Floating panels |
| `Desk.cardShape` | 12 | Cards of grouped settings, display cards |
| `Desk.slideShape` | 8 | Slide and media previews (audience output stays square) |
| `Desk.controlShape` | 8 | Fields, rows and small controls inside cards |
| `Capsule()` | round | Bars, buttons, pills, tab tracks |

### 3.5 Materials and depth

- **Floating layer** (bars, panels, clusters over the slides): `deskGlass()` or `deskPanel()`. It is Liquid Glass where macOS provides it, and an opaque surface with a soft shadow otherwise (`Desk.usesGlass`).
- **Content layer** (settings, lists, pages): `deskCard()`. Never put glass on content cards.
- One level of floating above content. Do not stack glass on glass.

### 3.6 Icons

- SF Symbols only, at the size of the text beside them.
- One meaning per symbol across the app. For example, `bolt` is a macro, `timer` a timer, `text.bubble` a message, `square.2.layers.3d` an overlay, `music.note` music, `video` the Video layer and video inputs, `slider.vertical.3` an audio input, `rectangle.3.group` sections, `tag` a slide label, `text.justify.left` the Flow Editor, `timeline.selection` the Timeline, `clock.arrow.2.circlepath` timecode, `cloud` a workspace in the cloud and on this computer, `icloud.and.arrow.down` one that downloads when opened, `eye.slash` a disabled slide, `person.wave.2` the stage (a stage-only slide, the Stage tab), `gearshape` settings, `hand.raised` permissions, `power` the Audience button, `eraser` clearing layers on iPhone, `sparkles` AI, `waveform.and.mic` Director, `mic` Find Scripture on the Bible page, `keyboard` key mappings.
- Menus show pictures of their choices: use `MenuPictureLabel` and the helpers in `Apple/Editor/MenuPictures.swift`. Show a current choice with a toggle, not a checkmark icon.

### 3.7 Motion

- Respect Reduce Motion and the operator's motion setting (`operatorMotionEnabled`).
- Short and quiet: 0.15 to 0.45 seconds, ease in and out.
- Slides being dragged among push apart, glide to their new places and settle with a small spring (`SlideMotion`, Jerry, December 2026). Nothing moves or is marked while a slide is over its own place, where dropping it would change nothing. Use it wherever slides are reordered; Slide insertion spacing in Settings › Appearance sets how far they push.
- Animate to show that something is happening, such as Fade out flashing until the music is silent. Do not animate for decoration.
- Never animate anything on an audience display that the operator did not ask for.

---

## 4. Components

Use these before writing new interface code. If a new one is needed, add it to `WorkspaceStyle.swift` (or `ShowParts.swift` for show pages) and to this list.

### Buttons

| Component | Use | Example |
|---|---|---|
| `DeskControl()` | A text button | `Button("Hide") { … }.buttonStyle(DeskControl())` |
| `DeskControl(primary: true)` | The one main action in a group | `Button("Show") { … }.buttonStyle(DeskControl(primary: true))` |
| `DeskControl(floating: true)` | A button on the glass layer | Done in a heading |
| `DeskIconButton()` | An icon-only button. Always add `.deskIcon("What it does")` for its tooltip and accessibility | `Button { … } label: { Image(systemName: "trash") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Delete macro")` |
| `DeskIconButton(active:)` | A toggle drawn as an icon, such as Bold | |
| `DeskRowButton(selected:)` | A full-width selectable row in a list | Saved messages list |
| `DeskTileButton()` | A tile with a picture, such as media cards | Media bin |
| `ClearAllButton` | Only for Clear All | Action bar |

System actions on a file, such as Show in Finder and Share, use the system's own buttons (`.buttonStyle(.bordered)`), icon only with the words shown on hover, and the system menu opens from the button that was pressed (`RecordingRow`). Menus spell the words out (Jerry, December 2026).

At most one primary button per group. Destructive icon buttons are tinted `Desk.live`.

### Structure

| Component | Use |
|---|---|
| `DeskHeading` | The title row of a main-window page, with Done. It hides itself inside the Settings window. |
| `DeskPageColumn` | The scrolling, centered column of a page. |
| `DeskSection(title:detail:)` | A titled group on a page. The title says what it is; the detail says why it matters, in one line. |
| `.deskCard()` | The box around a section's controls. It takes the System Settings look inside the Settings window. |
| `SettingRow(title:detail:) { control }` | One setting: name and help on the left, the control on the right. This is the default row for any setting. |
| `DeskRule()` | A divider inside a card. |
| `SectionCaption(label:)` | A small caps label above a group of rows. |
| `ShowPage` | Heading and column together, for show pages. |
| `DeskEmpty` | What a list shows before it has anything, with one sentence saying how to start. |

### Status

| Component | Use |
|---|---|
| `DeskPill(text:color:)` | A short status: LIVE, NEXT, CUED, ON, Showing. Red for live, green for next or ready, secondary for neutral. |
| `DeskSymbolTile` | The icon tile beside a page title. |

### Input

| Component | Use |
|---|---|
| `CommitField` | A text field that saves on Return or leaving, so typing is one undo step. |
| `NumberField` | The same, for numbers. |
| `.deskField()` | The look of any custom field. |
| `DeskSearchField` | Search in a panel or bin. |
| `SwatchPicker` | A row of color choices. |
| `SoundMeter`, `PeakReadout`, `.soundMeterBelow(_:)` | Real peak meters on the standard meter scale: green to -12 dBFS, yellow up to full scale, and a red clip light that comes on only at 0 dBFS and holds for a moment, falling back 20 dB a second with a held peak segment. They read a `PeakMeter` themselves 30 times a second. A volume slider shows its meter under the track with a gap so it never touches the knob. In `SoundControls.swift`. `DisplayMeterOverlay` puts one for each Screens channel over the selected display's preview, drawn with `smooth`: slim bars with no box, a little see-through so the picture shows behind them, with quiet gray numbers, nearly black until something plays, fading from green through yellow to red at the top as on ProPresenter's preview (Jerry, December 2026). |
| `CommitSlider` | A slider that shows its value while dragged and saves once when let go, so one drag is one undo step. In `SoundControls.swift`. |
| `FormTextField`, `StepperField` | A Settings row's text, or a number with its unit and arrows, saving on Return or leaving. In `SettingsControls.swift`. |
| `StreamServiceTile`, `StreamDestinationRow` | A streaming service's tile, and a destination with its state, switch and any key it needs. In `StreamDestinationViews.swift`. |
| `StreamDetailFields` | What viewers see about a stream, the same in Settings and in the New broadcast sheet. |
| `SavedKeyControl` | An API key: a field until one is saved, then dots with Update…. Use it for every key, and never show the key. In `AskAIPanel.swift`. |
| `SettingsLinkRow` | A row with an icon tile and a chevron that opens a Settings subpage. |
| `DeskTab` with `.deskTabTrack()` | Switching between a few views in one place, such as the drawer tabs and the tabs at the top of a Settings page (Settings › Cloud). The chosen tab is a gray capsule on a gray track, never the accent color; inside the Settings window it takes system colors and a larger size. |
| `Toggle` | On and off. Inside `SettingRow`, toggles show as switches. |
| `Picker` and `Menu` | Choices. Menus picture their choices (section 3.6). |

### Previews

| Component | Use |
|---|---|
| `.deskPreviewFrame(ring:emphasized:)` | The frame around a slide or media preview. Red ring while live. |
| `SlideCanvas`, `MediaBackdrop` | Drawing slides and media in previews. Displays use `OutputSurface`. |

---

## 5. Patterns

### Live and prepared
- What is live is always marked red and labeled (LIVE, ON, Showing). What is next is green (NEXT).
- A display card shows exactly what its screen shows, through the same drawing path as the screen (`OutputSurface`). Cards are 16:9; on a screen of another shape, media and background colors extend past the slide to fill it.
- Clearing a layer is one click on its red layer button. Clear All clears every layer on that display. Gray buttons mean there is nothing to clear.
- The stage message is a private note to the stage, not a layer. Only stage screens show it, Clear All and Clear to Logo leave it up, and only Hide takes it down. A stage screen is set once in Settings › Displays (Used for: Audience or Stage screen).
- Everything about one display is one click from wherever the operator starts (Jerry, December 2026). Settings › Displays wires a display once and shows a Look… button, or a stage screen's layout, under Used for. The Looks page says what each display shows, with a stage screen's layout in place of playback, theme and layers. The display's card opens both.
- With one screen, turning the audience on covers the operator's window. Moving the mouse shows a round white X at the top right that brings it back, as Escape does, and the X hides again by itself so it isn't part of the picture.
- The Display panel shows the displays of the Mac chosen at its top, and only those. A Mac that is off can be chosen to prepare its displays, which says Preparing; what is shown then is a preview and goes nowhere.
- While the operator runs another Mac, the main window shows what is live there and says so in blue at the top of the Display panel. Settings stay this Mac's. A live picture from there never opens a camera here.
- Music is one sound for the room. It sits on the Audio layer of the displays following the service, and clearing Audio on any of them stops it.
- Streaming is set up in Settings › Streaming and run from the Live page, which shows the picture, the stream's left and right meters, each destination with its switch and state, YouTube, what is coming up there and the chat. Destinations are added once from a sheet of service tiles. Start stream opens a sheet filled in with the usual details, or starts at once when nothing needs asking; changes there are for that stream only. Ending on YouTube and deleting a scheduled broadcast ask first, because they can't be undone. The chat can sit in its own window beside the slides.
- A video plays its own sound when it is by itself and stays quiet behind words (Jerry, January 2027). Its Sound menu in the Media bin changes that for one video, and a small speaker with a line through it marks one that is off. It stops when it ends, on its last frame, and loops behind words. The round Loop button on its card in the Media bin, blue while on, and Loop in the right-click menus of that card and its slide make it always loop. Keep slide cards clear of buttons.
- Audio inputs (mixers, interfaces) are on no layer. Their mode turns them on and off, so Clear All never cuts a mixer feed. A new one starts on Auto Off, which fades it out while a video with sound plays. Cameras are on the Video layer, under Media.

- When something the operator turned on can't work and only a person can put it right, a bar above the slides says so, with buttons to where it is fixed and an X (`PremiumMessage` in `DirectorViews.swift`, Jerry, December 2026). The switch stays as they left it. It isn't shown for a lost internet connection, which comes back by itself, or in Show mode.
- Director's suggestion is one card over the slides at a time, with its countdown, Show now and Not this time. Nothing about Director or Ask AI ever appears on an audience or stage screen, a stream or a recording.
- While signed out of Screens Cloud, the Bible pop-up shows one Sign In button in place of its list (Jerry, December 2026).
- On the Bible page, Bible, Book, Options and Find Scripture sit together. The first three open pop-ups of one style.

### Creating things
- A **New** button or a dashed placeholder tile sits at the end of a list or grid. A new item opens its editor right away, named uniquely ("New message 2"), never a fixed sample name.
- Quick creation (a quick message, a starting design) lives where it is used. The full editor is one click away.

### Editing
- Edits are draft edits: they go on the Undo list and the Changes list.
- Double-click a text box on the canvas to type in it where it stands, looking as it will on the slide. Escape or a click elsewhere finishes.
- One drag, or one typing burst, is one undo step. Show the change live while dragging (for example, the music volume), then save once when it ends.
- Selections and other unsaved screen choices live in `ScreenChoices` or the editor's state, never in a view's private state when a person can change them, so a chatbot can read and change them too.

### Removing things
- Removing a layout, a gallery or media asks first and says what goes with it or where it is still used. In a cloud workspace, media is deleted on every computer at once and waits in Recently Deleted (on the Screens Cloud website) for 30 days.
- Other deletions can be undone and do not ask.

### Empty, loading and errors
- An empty list says in one sentence what goes there and how to start.
- Work that takes time shows progress where it was started.
- A question or a problem shows in the window it came from. Anything asked from the Settings window is never shown behind it: give `request_operator_removal` its place, and run commands through the page's `run`.
- macOS closes an alert before it runs the button that was pressed. Every button in an alert, Cancel included, answers it with a command, and the alert's binding does nothing when it closes. Otherwise the answer is forgotten before it is read.
- An error says what happened and how to fix it, in a plain sentence. When an action someone started fails (signing in, setting up, syncing), show it in a native alert titled with what failed, such as "Couldn't sign in", and give the alert's OK a command. A problem with what was typed into a field shows next to that field (Jerry, December 2026).

### Windows that open by themselves
- Only Welcome to Screens and a new version do. An update waits until nothing is live, streaming or recording and Show mode is off, and never takes the keyboard, so a key meant for the slides can't answer it.

### Keyboard
- Every repeated live action has a shortcut, listed in the Presentation menu.
- Shortcuts that would clash with typing use a modifier (Control plus a letter for song sections by default). The exceptions are a slide's hot key and a section set to its letter alone, plain letters as in ProPresenter, which work only in Run and never while a field being typed in has the keyboard. A slide's own letter comes before a section's.
- Every key is listed and can be changed in Settings › Key Mappings. Menu items take their key with `mappedShortcut(id)` and a new menu command with a key is added to `KeyMappings.menuCommands`, never given a fixed `keyboardShortcut`. Macros and overlays get keys there too. Keys other than a slide's letter need Command, Control or Option, or a function key.
- In the editors, Delete alone removes the selected objects, as in other Mac apps. It never does while a field or a text box is being typed in, and it does nothing outside the editors. The arrows, Return, Escape and Command with A, C, X and V follow the same rule. A slide in the strip under the canvas keeps Copy and Paste for itself while it has the keyboard, and Escape first releases a display covering the window. Add an editor key in `EditorKeys`, never with a listener of its own.
- In a field where the operator types, text keys win: Shift-Return splits a slide in the Flow Editor because Command-Return is Next, and Option or Command with an arrow moves the cursor there rather than the live slide.
- Every drag has a button or menu alternative.
- A file, media or slide can be dropped anywhere on the slides page, not only on a slide or a marked strip (Jerry, December 2026). It goes to the nearest place, and the slides move apart to show where. With an arrangement chosen, a dropped file goes to the end and the page is outlined.

### Permissions and accounts
- Camera, microphone, screen recording and speech permissions stay the operator's decision. Explain why before asking.
- Settings › General › Permissions shows every permission with its status. Where a feature needs one, show one button beside it: **Allow…** before macOS has asked (`request_permission`), and **Open Privacy Settings** after the operator has said no (`open_privacy_settings`), because macOS never asks twice. Never leave a button that does nothing.
- Keys and tokens are stored with `Keychain` ([Keychain.swift](../Apple/Application/Keychain.swift)), which uses the data protection keychain so macOS never asks for the Mac's password, typed into secure fields, and never shown or returned by a command.
- Anything that listens on the network or to devices is off until the operator turns it on.

---

## 6. Writing

- Write for a volunteer on a Sunday morning: plain words, full sentences in help text, no jargon.
- **Buttons:** a verb, short: Show, Hide, Add step, New macro, Clear All. An ellipsis (…) means it opens a window, sheet or chooser.
- **Media:** say media, or images, videos and audio when it helps to be specific. Not photos and videos, because audio is media too.
- **Capitalization:** sentence case in the workspace and Settings ("New overlay"). Title case in the Mac menu bar ("Import Lyrics…"), as macOS does.
- **Help under a setting:** one sentence saying what it does or why, such as "Lower the music while a video speaks."
- **Errors:** say what to do: "Enter the exit code to leave Show mode."
- **Names on screen** match names in commands and code where possible: Director, Show mode, Clear to Logo.
- Never mention another company's product as the source of an idea.

---

## 7. Commands

Every action and every piece of state a person can change has a command, defined once beside its implementation. Full rules are in `AGENTS.md` ("Direct AI control") and [the command layer plan](command-layer.md).

### Naming
- Snake case, verb first: `get_`, `list_`, `set_`, `create_`, `update_`, `delete_`, `show_`, `hide_`, `toggle_`, `open_`, `close_`, `start_`, `stop_`, `play_`, `clear_`.
- One `get_` command per screen or feature that returns everything that screen shows (for example `get_settings`, `get_screen_choices`, `get_music_status`).
- IDs are named for their thing: `output_id`, `macro_id`, `media_id`.
- Inputs are snake case, with choices and ranges declared so a chatbot can discover them.

### Where commands live
- **Saved data** (presentations, show setup): a `CommandDefinition` in `Apple/Core` or `Apple/Show`, marked `draftEdit` so it joins undo and the Changes list.
- **App services, windows and screen state:** a native tool registered with `store.registerNativeTool` (or `registerNativeAsyncTool` when it waits), in the feature's own file.
- **Unsaved page choices:** `ScreenChoices` (`Apple/Workspace/Show/ScreenChoices.swift`).
- **Running state that is never saved:** `ShowLive`.

### From the interface
- Views call commands through `run(name, args)`. The workspace's `run` uses `store.dispatch`, which handles commands that answer at once and commands that wait. Views never change saved data directly.
- A control and its command behave the same and show the same result.
- Descriptions are plain sentences saying what the command does and how it relates to the on-screen control.

### Checking
- `bash Scripts/check-command-coverage.sh` must pass after any command or interface change. It also finds controls that run no command and sheets, popovers or tabs held open by a view's private state.
- File panels open with `open_file_chooser`; a prompt that asks for one thing over the slides uses `WorkspacePrompt`. Never make an `NSOpenPanel` or `NSAlert` in a view.

---

## 8. Code organization

### Folders

| Folder | Holds |
|---|---|
| `Apple/Application` | The app, its windows and scenes, launch, the crash guardian, the library manager |
| `Apple/Core` | Presentation models, playback, displays, Looks, styles and their commands. No interface code. |
| `Apple/Show` | Saved show features (timers, macros, messages, overlays, songs, output setup, control setup, media and sound) with their commands. No interface code. |
| `Apple/Live` | Things that run during a service: automation, music, audio, live sources, media folders, services |
| `Apple/Output` | Audience windows and the single drawing path for every display (`OutputSurface`) |
| `Apple/Rendering` | Drawing slides, media, objects and transitions |
| `Apple/Editor` | The slide and theme editors and their tools |
| `Apple/Workspace` | The main window: toolbar, panels, pages, shared styles. `Workspace/Show` holds the Controls drawer and show pages; `Workspace/Media` the Media bin |
| `Apple/Settings` | The Settings window and its own pages |
| `Apple/Control` | Control from and to other equipment: MIDI, network, OSC, HTTP |
| `Apple/Director` | Director while it runs: listening, following, Find Scripture, hand signs and the playback app. Its rules are in `Apple/Show/Director` |
| `Apple/Broadcast` | Recording and streaming |
| `Apple/Integrations` | Imports and outside services: Planning Center, PraiseCharts, lyrics, Scripture, other presentation apps |
| `Apple/Assistant` | The chatbot connection and AI features. `Assistant/AskAI` is the Ask AI panel and the AIs that can answer it |
| `Apple/Cloud` | Screens Cloud on the Mac: the account, workspaces, sync, media, screens and their commands. The service itself is a separate private project |
| `CloudEngine` | Builds `Core`, `Show` and a few other files for Screens Cloud, so they never import anything only a computer has |
| `Apple/Files`, `Apple/ServiceLibrary` | Service files and the service library |
| `Tests/…` | Checks, by area. `Tests/Manual` holds helpers for testing by hand |
| `docs/` | Guides like this one. `docs/testing` holds test plans |

### Rules
1. **One feature, one file**, named for the feature (`MusicPlayer.swift`, `ScreenChoices.swift`). A feature's model, its commands and its rules live together; its interface lives in `Workspace` or `Settings`.
2. **Keep layers apart.** `Core` and `Show` never import interface code. Views hold no business rules; they read state and run commands.
3. **Reuse before adding.** Extend an existing component, page or command before making a new one.
4. **Names describe the work** in plain words, following Swift conventions: types in UpperCamelCase, everything else lowerCamelCase.
5. **Comments explain why,** in a full sentence, above the code they explain. Every type starts with a one-line `///` comment saying what it is for.
6. **Files stay readable.** When a file passes about 800 lines, split it by responsibility.
7. **Platform code is marked** with `#if os(macOS)` or `#if os(iOS)`, and kept small.
8. **No secrets, accounts or build output** in the repository.
9. **Keep changes focused.** One change does one thing, with its commands and checks.

---

## 9. Checklists

### Before adding something to the interface
- [ ] It has one home (section 2), and nothing else on screen already does it.
- [ ] Setup goes in Settings, and running goes in the main window.
- [ ] It uses Desk colors, fonts, shapes and components only.
- [ ] Red only for live, green only for next or ready.
- [ ] Icon buttons have tooltips; menus picture their choices.
- [ ] It works with Liquid Glass and with solid panels.
- [ ] It works by keyboard or button as well as by dragging.
- [ ] Help text and errors are plain sentences.

### Before calling a feature finished
- [ ] Every action has a command, and every visible state can be read.
- [ ] The control and the command give the same result.
- [ ] Edits go on the Undo and Changes lists where they change saved data.
- [ ] `bash Scripts/check-command-coverage.sh` passes, and the Mac app builds.
- [ ] It was tried in the running app, and live output was checked when it affects displays.
- [ ] `AGENTS.md`, this guide and the README are updated when a rule or a place changes.

### Do and don't

| Do | Don't |
|---|---|
| Put setup in Settings | Add setup to the toolbar, action bar or menu bar |
| Give each action one home | Add a second button for an existing action |
| Use `Desk.*` and the shared components | Hard-code colors, font sizes or corners |
| Use red only for live | Use red for decoration or warnings that are not about live content |
| Open a new item's editor right away with a unique name | Create items with a fixed sample name |
| Save a drag or typing burst as one undo step | Save on every movement |
| Keep unsaved choices in `ScreenChoices` | Hide changeable state in a view's private `@State` |
| Ask before removing layouts, galleries or media | Ask before every small deletion that can be undone |
| Explain errors with how to fix them | Show codes or technical messages |
