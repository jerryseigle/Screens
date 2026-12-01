# ProPresenter inspection for Screens

**Installed product:** ProPresenter 21.4 for Mac, build 352583705. The initial inspection was November 27, 2026. The transition and thumbnail controls were revisited November 28.

For a church moving its songs into Screens, the unit to preserve is more than a page of lyrics. A song has an identity, writers and publishers, verse and chorus groups, one or more arrangements, and rules for showing credits. The order of service can refer to that song. Its appearance in a plan, its import into the library, and its use in worship are separate events. ProPresenter exposes this distinction in the operator interface and in the installed program.

## Where to look

| Question | Inspection record |
| --- | --- |
| What can a volunteer do before, during and after a service? | [Workflow inventory, with installed evidence and vendor references](propresenter-capabilities.md) |
| What commands, panels and modes ship in the Mac app? | [Menu and control inventory](propresenter-menus.md) |
| What do the song integrations import, what does the church report, and what should Screens support? | [Song imports, credits and reporting](song-imports-and-reporting.md) |
| What capabilities are represented in the main executable beyond its menu commands? | [Compiled feature map for Intel and Apple silicon](propresenter-binary-feature-map.md) |
| What do the compiled media libraries actually do with audio, video, timecode, projectors and recordings? | [Media engine inspection and rehearsal cases](propresenter-media-binaries.md) |
| What do the other executables contribute? | [Helper inventory, thumbnail generation, Mac search and workspaces](propresenter-helper-binaries.md) |

## Transitions and thumbnail sizing in Show mode

### Slide timing and announcement destinations

On November 29, the presentation header in ProPresenter 21.4 offered a **Slide Show** menu with None, 5, 10, 15, 20 and Custom. Its separate destination button offered **Presentation** and **Announcements**. Both menus were inspected on this Mac. Renewed Vision also describes a per-slide Go To Next Timer and looping back to the beginning for a repeating announcement deck. [The Announcement Layer](https://support.renewedvision.com/hc/en-us/articles/360041809953-The-Announcement-Layer)

### Transitions and grid size

The Nov. 28 check used the installed Mac app. The slide and media controls each offered Cut, Dissolve and an advanced effect picker. On this installation both initially showed Cut. Choosing Dissolve revealed a seconds field and slider. Changing the media duration from 0.6 to 1.2 seconds updated its field while the slide control stayed on Cut. The media duration and original selections were restored after the check.

The advanced picker had search, a filter, favorites, recent choices and an effect grid. Visible examples included Color Push, Cross Hatch and Cube. Opening the transition control in a presentation header exposed a **Use Default Transition** choice.

The Show grid has a size slider immediately to the right of its view buttons, separate from the Media bin’s slider. In the installed Mac app, the rightmost setting (6) displayed two slides across. Moving left to 5 displayed three across, and 4 displayed four across. At each setting, numbered slides filled the row with a small gap between them. I restored the slider to 6 after checking.

Renewed Vision also documents duration from 0.1 to 5 seconds for the global dissolve, a slide’s contextual transition menu, separate media-file and cue settings, a draggable preview, named favorites, and entrance and exit effects for individual objects. The operator can also set transitions for props, Bibles and messages in their respective controls. These additional details come from the vendor’s guide. [ProPresenter transition guide](https://support.renewedvision.com/hc/en-us/articles/360041342354-Guide-to-Using-Transitions-in-ProPresenter)

The vendor’s Media Bin guide says the media transition also plays when an operator clears a media cue. Its output guide distinguishes the Media layer from a color attached to a slide or presentation, which can cover that media. In Screens, the operator’s lower picture control is named **Media**. [Media Bin overview](https://support.renewedvision.com/hc/en-us/articles/54342607234451-Media-Bin-Overview) · [Output layers](https://support.renewedvision.com/hc/en-us/articles/13634000690323-ProPresenter-Output-Layers)

## What I verified in the running app

In the supplied screenshot of the Mac operator window, Show, Edit, Reflow and Bible each have an icon and a caption in the same group near the left window controls. Media, Live, Audience and Stage sit on the right. The gap between the groups grows across a wide window. This was the spacing reference for the Screens operator toolbar.

I opened the installed 21.4 app and used its option to skip activation. I inspected the main menus in Show mode and the additional menus that appear in the editor, lyric reflow workspace and calendar. I also visited all 14 named settings pages and the four provider detail pages under Integrations. A visible or enabled command below is evidence of the control. The individual checks describe what happened when I used it.

| Area | Observed on this Mac |
| --- | --- |
| Preparing and running a service | The operator window exposed libraries, playlists, arrangements, notes and timeline controls. It offered grid, simplified and table views. The side panels exposed audio playlists and shuffle, stage displays, timer start/reset, messages, props and macros. Calendar offered scheduling controls. |
| Editing slides and scripture | The editor offered text, shapes, drawings, media, camera input and web objects. Its menu exposed alignment, stacking, locking, guides, typography and zoom. Lyric reflow had a separate workspace. Bible mode offered free and purchased translations. |
| Import and export | The live File menu offered files, libraries, media, clipboard text, MultiTracks, SongSelect and three PowerPoint paths. Export choices included a presentation, portable bundle, text, slide images, playlist and themes. Availability varied with the selection. |
| Actual lyric file | I opened a temporary, original plain-text song through File → Import. The first dialog offered slide breaks by paragraph, a break count, slide dimensions, theme, library and optional playlist. Choosing Edit displayed the sample lyrics alongside title, artist, author, publisher, CCLI number, copyright year and a switch to display the credits. I cancelled the preview before adding the sample to the church library. |
| Licensed song import | File → Import → SongSelect opened CCLI’s own sign-in page. The unsigned-in integrations screen also exposed Planning Center and MultiTracks login and Resi registration. The Planning Center pane described matching presentations, attachments and live timing. |
| Copyright reporting | General settings offered a copyright display control and a separate usage-report screen. I opened the report. It showed an automatic-reporting switch, date used, CCLI song number, title, author, publisher and reported status, plus export and clear commands. I did not submit or clear a report. |
| Configuring displays | The Screens menu was populated at runtime with separate audience and stage sections, looks, stage layouts, configuration and capture. The screen-layout selector offered single, mirrored, grouped and edge-blended displays. The Window menu offered a separate window for a configured output. |
| Media, audio and recovery | Settings exposed import scaling, image duration, foreground/background and playback behavior, managed media, missing-file search paths, and selective folder sync. Audio and Inputs had channel, monitoring, device and delay controls. Devices exposed MIDI and DMX mapping for external equipment. |
| Recording, streaming and remote control | Capture Settings listed disk, RTMP streaming and Resi destinations. Network settings exposed the remote control app, stage viewer, network link and control interface. This was a settings inspection without starting a live transmission. |

On November 28, a read-only check of the installed 21.4 build’s English interface resources confirmed separate **Enable Audience** and **Enable Stage** controls. Its hardware configuration also offers a **System** output and a choice to reassign a device already in use. Renewed Vision documents Command–1 and Command–2 for toggling the audience and stage outputs respectively. Jerry chose a separate Escape rule for Screens based on which physical monitor macOS designates as main. [ProPresenter keyboard shortcuts](https://support.renewedvision.com/hc/en-us/articles/360042123293-Keyboard-Shortcuts-in-ProPresenter)

## Themes and per-display Looks

On November 28, 2026, I opened **Screens → Edit Looks** in ProPresenter 21.4 (build 352583705). The installed Default Look showed three screen columns, each with its own Slide and Media checkboxes. The Presentation control in a screen column opened a menu of theme slides, an editor action and a choice to apply the theme’s media actions. The sidebar identified the live Look separately from the saved presets.

**More → Theme Editor** opened a workspace with a theme-slide list, an object list and a canvas. The selected theme slide had a Text object. Its inspector offered a screen size, an optional background and a media action. Renewed Vision documents that assigning an alternate theme in a Look reformats that screen while preserving the presentation. Screens uses this separation for its screen previews, per-content theme choices and independent playback. [Themes in ProPresenter](https://support.renewedvision.com/hc/en-us/articles/11910559859603-Themes-in-ProPresenter) · [Audience Looks](https://support.renewedvision.com/hc/en-us/articles/360041407174-Using-Looks-to-Show-Different-Screen-Content-in-ProPresenter)

### Themes in a slide's context menu

On November 30, 2026, Jerry supplied a screenshot of a slide's context menu in ProPresenter 21.4. Its **Themes** item opened a submenu headed **Recents**. Each theme had a thumbnail, its name and an arrow to a further menu. Below the themes were a checked **Apply Media Actions with Theme Slide** option, **New Theme from Selection** and **New Theme…**.

I opened the toolbar’s **Theme** button in the installed ProPresenter 21.4 (build 352583705). Both named themes in the menu had a submenu containing a **Theme Slide** layout, **Edit Theme…** and **Delete Theme**. The parent menu offered **New Theme…** and showed **Apply Media Actions with Theme Slide** checked. I closed the menu after inspecting it without applying a layout.

In Screens, a gallery holds named layouts. A slide or service item’s **Themes** menu groups the available layouts by gallery. The operator can also browse galleries from the theme editor and the per-display Looks workspace. Each display assignment identifies a specific layout, so moving it to another gallery preserves the assignment.

### The Theme pop-up and theme editor

On December 1, 2026, I opened the toolbar’s **Theme** button in ProPresenter 21.4 (build 352583705) and browsed the **CMG - Worship 1** theme. The button now opens a pop-up rather than a menu. Its first page, titled **Themes**, shows a **Recents** row and then every theme as a three-column grid of thumbnails with names. A **+** creates a theme, and the header also has a button for **Apply Media Actions with Theme Slide**. Right-clicking a theme offers only **Delete Theme**.

Choosing CMG - Worship 1 replaced the grid with that theme’s slides, under a back arrow and the theme’s name. Its 24 slides included Medium, Bold, Heavy, their Zoom and CAPS variants, Bold Extended, Line Frame, Double Bar Dark, Double Bar Light, Dark Box, Dark Translucent Box and Light Box. Right-clicking a theme slide offers **Rename Theme Slide** and **Delete Theme Slide**. The header’s pencil opens the theme editor on that theme.

The theme editor replaced the slide area. Its left column has a theme pop-up button over a numbered list of theme slides, with an **Objects** list beneath. The center has rulers, a floating bar for adding text, shapes, a path, an image, video and web content, and a canvas. The status bar reads the selected object’s X, Y, W and H and offers transparency, guides, grid, snapping and zoom controls. With no object selected, the right-hand inspector shows the theme slide’s name, screen size, an optional background and a media action. Selecting the Lyrics text shows three tabs:

- **Shape** has alignment buttons, X and Y position, width and height with a lock, flip and rotation, opacity, and Fill, Stroke, Shadow, Feathering and Visibility sections.
- **Text** has Copy and Paste Style, font family, typeface and size, bold, italic, underline and strikethrough, capitalization, text color, scaling, a line transform, horizontal and vertical alignment, and Stroke, Shadow, Lines Only, Scrolling, List and Linked Text options.
- **Build** has Build In, Build Out and a build order with a start trigger and delay.

Right-clicking a theme slide in the editor offers Copy, Paste, Duplicate, Delete, Rename and Copy or Paste Text Style. The theme pop-up button lists the themes and **New Theme…**. I returned ProPresenter to Show and cleared the preview the editor had filled, without changing the theme.

Later that day I reopened the Lyrics object in the same theme to read the menus I had not opened. **Scaling** offers None, Container up or down, Text up, Text down and Text up or down. **Line Transform** offers None, Remove line returns, Replace line returns, One word per line and One character per line. **Capitalization** offers None, All Caps, Title Case and Start Case. The gear beside the font size opens Text Background, Baseline, Character Spacing, Line Height, Line Spacing, Paragraph Spacing and left, top, bottom and right Margins. The add bar's Shape menu offers Rounded Rect, Rectangle, Ellipse, Triangle, Right Triangle, Rhombus, Polygon, Star, Double Arrow and Arrow. I opened and closed each menu without choosing anything and returned ProPresenter to Show. I did not tick the Fill, Stroke, Shadow, Feathering, Lines Only, Scrolling, List or Linked Text boxes, because that would have changed the theme.

Screens follows this arrangement. A **Themes** button joins Run, Edit, Bible and Media. Its pop-up lists galleries, then a gallery’s layouts, and choosing a layout formats the selected slide or every slide of the selected presentation. The pencil opens the **Theme Editor**, with the gallery’s numbered layouts and the object list on the left, a floating add bar over the canvas, an X, Y, W and H status bar, and an inspector with Gallery, Layout, Shape, Text and Build sections. Screens also deletes a theme slide or a whole gallery after asking for confirmation. Deleting a gallery that still holds layouts says how many will be deleted and offers to keep them in General instead. ProPresenter offers no confirmation when deleting a theme.

Both Screens editors share one set of object settings, each with the same name in the edit commands. **Shape** has slide alignment; solid, linear and radial fills; dashed, dotted or solid outlines; shadow color, opacity, angle, distance and blur; corner radius and feathering; polygon sides and star points; flips; lock; and keep proportions. **Text** has italic, underline, strikethrough, superscript and subscript; the four capitalization choices plus lowercase; ProPresenter’s scaling and line transform choices; vertical alignment; character spacing, line height, line spacing and paragraph spacing; margins; a text background or a fill behind each line only; a character outline; a custom, standard or absent text shadow; bullet, number, letter and dash lists; scrolling in four directions; and linked text for the time, date, slide label, presentation or service title and song credits. **Build** adds an entrance delay and a timed exit effect. Copy Style, Paste Style and Reset Style work across slides and layouts. Slides and layouts can have a background color, and a layout can carry a media action that applies when the Themes pop-up’s media switch is on. The pop-up also shows recently applied layouts. Both canvases offer a grid, snapping to the grid and center, and center guides. Shape kinds match ProPresenter’s list, with a straight line added.

## What I verified in the compiled program

I compared the system and user Applications copies by relative path, SHA-256 digest for every regular file, and symbolic-link target. Both contained **1,374 regular files**, **288 subdirectories** and **18 symbolic links** with zero differences in those checks. The main executable’s SHA-256 digest was `3d9829bc522bcd1e807174c8a803029bfa09cb222a7e64a692c266113a11f0e8`. The package had 42 Mac executables and libraries, plus compiled interface and graphics resources. All 42 contained both Intel and Apple silicon code.

For the main executable, I inspected both processor versions and decoded the linker’s table of function starts, which marked 248,302 entries on Apple silicon and 250,731 on Intel. I scanned the entire 45,461,836-byte main Apple silicon machine-code section for direct calls and jumps to Objective-C message stubs. These small routines dispatch an operation by name. I resolved 143,694 such instruction sites to 9,107 distinct names, then followed selected calls within named method boundaries. Apple’s `dyld_info` independently identified the selected method entries, and LLDB disassembly cross-checked instructions in the SongSelect path. The counts measure inspection coverage. They include framework calls and give no count of distinct features.

| Operator workflow | What the machine instructions establish | Implication for Screens |
| --- | --- | --- |
| Legacy SongSelect text import | The presentation importer's delimiter-based parsing method calls the SongSelect USR text processor with a delimiter and document metadata. That processor contains text-splitting, pattern matching, trimming and metadata-setting calls. A separate import method that rebuilds the document calls the copyright parser. | Test older church song exports separately from online SongSelect search. Compatibility with a particular historical file still needs a representative example. |
| Preparing a text song | Choosing Edit in the import controller calls parsing, binds metadata to a presentation, and moves to its first slide. That matches the test-file preview observed above. | Let the volunteer correct slide breaks and credits together before the library changes. |
| Recognizing credits | The copyright parser calls a more specific parser with title and artist hints. The compiled path splits and matches text, then populates fields. | Retain supplied attribution and let the operator resolve uncertain fields. A parsed notice alone cannot establish the church’s rights. |
| Changing an arrangement | The new-arrangement action checks existing names, obtains song groups, inserts an arrangement and records its identifier. The reflow editor associates its text views with the slide index, label and group. | Test the same song with two running orders and check that editing a slide break preserves the verse or chorus it belongs to. |
| Extending a scripture passage | The next-verse action looks up the selected Bible, chapter and next verse and can update the ending chapter as well as the ending verse. There is a corresponding previous-verse action. | Include a passage that crosses a chapter boundary when testing scripture slides. |
| Sending live media | Selected instructions in the media bridge call separate NDI audio and video send operations. Other compiled paths pass incoming audio to a timecode decoder, update a hardware keyer, and query free storage while recording. | Verify picture and sound at the receiving device, timing against a real source, and disk behavior independently of the operator preview. [Media evidence](propresenter-media-binaries.md) |

The main-executable scan resolves one kind of call. Swift and C++ calls, indirect dispatch, third-party code and dormant code make a complete behavioral specification impossible from a count or a disassembly alone. The feature map distinguishes names found in the binary from traced instructions. The media and helper appendices identify the individual routines that received a closer examination.

For a repeat check on this build, the main program is at `Contents/MacOS/ProPresenter` inside the app. In its Apple silicon slice, the presentation importer's `parseWithDelimiter:` method starts at file virtual address `0x10004ec44`, the metadata-aware SongSelect text processor at `0x10004c928`, and the plain-text import Edit action at `0x10004961c`. The two latter addresses lead to different workflows. Only the ordinary text-file path was exercised in the running app. To repeat that interface check, open a plain-text file containing two original verses separated by a blank line, choose paragraph breaks, then choose Edit before saving. The preview should expose both the lyric sections and editable credits.

## Decisions and verification still open

- **Scope for Screens.** The workflows in the inventory are the capability baseline. The coverage table records which a team can use today and where implementation or a real-world test remains. Jerry’s direct display controls and optional AI commands are part of the Screens design. [Feature comparison](propresenter-capabilities.md) · [Project instructions](../AGENTS.md)
- **Provider tests.** Direct catalog access and automatic reporting for Screens need a supported provider connection. With authorized test access, verify a search, an import, a duplicate, an expired entitlement, and a report acknowledgement. Include a church already using Planning Center for reporting. The report records differences between providers’ counting rules. [Song import verification cases](song-imports-and-reporting.md)
- **Live production tests.** Compare operator, audience, stage and stream outputs on actual equipment. Verify loss and return of a display, audio device or network sender and test recording interruptions in rehearsal. This inspection did not establish live performance or hardware compatibility.
- **Version boundary.** This feature inventory applies to Mac 21.4. Renewed Vision documents cloud collaboration and other changes in version 22. The inventory labels newer features separately. Windows and companion apps have their own testing needs. [Vendor release notes](https://renewedvision.com/propresenter/download)
