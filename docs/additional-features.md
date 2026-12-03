# Additional features progress

Branch: `additional-features`. This list tracks the features added on this branch. Each one has a native control and a chatbot command. The web remote is on hold until Jerry decides how it should work.

**Status key:** ✅ built and checked by the automated checks · 🧪 also tried in the running app · ⏸ on hold

## Running a service

| # | Feature | Status | Notes |
|---|---|---|---|
| 1 | Timers and service times | 🧪 | Countdown, to a time, to the next service and elapsed; cues at moments; {timer:Name} and linked text. Tried live with a cue and the Coming up strip. |
| 2 | Macros | 🧪 | Buttons with steps, waits, colors, symbols, number keys, groups and moments. Any command can be a step. |
| 3 | Slide actions | 🧪 | A slide ran its step (a stage message) when it went live. |
| 4 | Message templates with blanks | 🧪 | Blanks filled at show time, styles, banner ticker and self-hiding. Shown on Main Auditorium. |
| 5 | Saved overlays | 🧪 | Designed in the theme editor, groups, exclusive overlays and self-clearing. Shown on Live Stream. |
| 6 | Clear to logo | ✅ | Choose a logo; Clear to logo clears every layer and shows it. |
| 7 | Show mode for volunteers | 🧪 | Locked volunteer view with exit code, moments, multiview and number keys. |
| 8 | "Coming up" automation strip | 🧪 | Shows timer cues, timed slides, self-clearing overlays, macro waits, the next service and band timing, with cancel buttons. |

## Songs

| # | Feature | Status | Notes |
|---|---|---|---|
| 9 | Song sections and arrangements | 🧪 | Colored sections, arrangements with repeats, go to section, play order follows the arrangement. |
| 10 | Chord tools: ChordPro, chord editor, transpose, Nashville numbers | 🧪 | ChordPro, charts above the words, transpose, Nashville numbers, playing key. Seen on the Band stage layout. Nashville numbers now count from the key the band plays in (a G chart played in A reads 1, 4, 5). |
| 11 | Formatting part of a line | 🧪 | Select words with the mouse in the slide editor's Text field and format them from the bar beneath it or the Format menu (Command-B, I and U): bold, italic, underline, strikethrough, color, highlight, size and font. Styles combine, and taking one off keeps the rest. Formatting follows typed edits. The song tools can also format every match of chosen words. A chatbot selects words with set_slide_editor and formats them with format_selected_words or format_text. |
| 12 | Text that builds on each Next press | ✅ | Next reveals each build before moving on; one line at a time. |

## Stage displays

| # | Feature | Status | Notes |
|---|---|---|---|
| 13 | Stage layout designer | 🧪 | Band, speaker, lyrics and multiview designs with live text and fills, made in the theme editor. |

## Media and sound

| # | Feature | Status | Notes |
|---|---|---|---|
| 14 | Media editor for background media | ✅ | Fit, zoom, position, flips, color, blur, trim, speed, sound and ending; live displays update. |
| 15 | Smooth loops | ✅ | Crossfaded copy made in the background; not yet watched on a long video. |
| 16 | Mac folders in the media bin and media collections | 🧪 | The Media bin's title is a menu: the service's media or any Mac folder. Folder files show with thumbnails, new files appear by themselves, and a click plays one. Pictures and videos join the service the first time and are reused after that; sounds play as music. Right-click to attach, make a slide or show in Finder. Folders are added from the bin or the Library page. Folder videos play from the folder at any size. |
| 17 | Missing-media check | ✅ | Finds moved folders, music and linked videos, music and videos in temporary places, and very large videos. |
| 18 | Music playlists | 🧪 | Playlists with crossfades, shuffle, loop, fade out and a level meter. Played live. The Music tab is a player: transport, a timeline you can drag, volume, a New playlist form, songs dragged in from Finder and dragged to reorder. Seeking not yet tried with sound. |
| 19 | Sound routing and level meters | ✅ | Output device, music, video, clip and main levels, and ducking. Not tried on a second device. |
| 20 | Live backgrounds: camera, NDI and app windows | ✅ | Cameras, NDI sources and app windows on the Media layer and in fills. NDI and window capture not tried live. |

## Outputs and screens

| # | Feature | Status | Notes |
|---|---|---|---|
| 21 | NDI output and input | ✅ | Senders and receivers, built into the app when the NDI SDK is installed. Needs the NDI SDK to try. |
| 22 | Blackmagic SDI output | ✅ | Settings, commands and frame pipeline. Needs Blackmagic's Desktop Video SDK and a device. |
| 23 | Canvases across several screens | ✅ | Canvases split across displays; media drawn per slice. |
| 24 | Screen shaping: masks, edge blending, corners | 🧪 | Region, soft edges with gamma, rounded corners, mask picture and flips. Seen on Live Stream. |
| 25 | Test patterns | 🧪 | Bars, grid, crosshatch, ramp, solid, display name, motion and edge check. |
| 26 | Per-screen transitions | ✅ | A display's own slide and media transitions win. |
| 27 | Lower-third designer | ✅ | Bar, card and clean designs; words only during songs. |
| 28 | Streaming to several destinations | ✅ | Extra RTMP destinations stream alongside the main one; not tried against real servers. |

## Control from other equipment

| # | Feature | Status | Notes |
|---|---|---|---|
| 29 | MIDI in, note map and MIDI out | ✅ | Mappings, learn, note map in ProPresenter's layout, MIDI out and clock. No MIDI device was connected to try. |
| 30 | Network control: RossTalk, TCP, UDP, OSC, HTTP | 🧪 | TCP and HTTP commands tried live; UDP, OSC and RossTalk use the same path. Allow-list for other computers. |
| 31 | Web remote for phones | ⏸ | On hold at Jerry's request |
| 32 | ProPresenter-compatible network API | 🧪 | Version and slide status answered live; next, slides, groups, macros, Looks, clears, timers, messages and props. |
| 33 | Follow ProPresenter | ✅ | Reads ProPresenter's live slide and shows it on chosen displays. Needs ProPresenter's network port to try. |
| 34 | Commands to other equipment, including Lightkey | ✅ | TCP, UDP, OSC, HTTP, RossTalk and Lightkey cues as commands and steps. |

## Sync (following the music)

| # | Feature | Status | Notes |
|---|---|---|---|
| 35 | Slides that follow a playback app | ✅ | Screens Sync messages for song, playhead, sections and commands, advertised with Bonjour. |
| 36 | MIDI section markers and MIDI clock | ✅ | Section map and MIDI clock tempo. |
| 37 | Listening to the guide track | ✅ | On-device speech on a chosen input channel. Needs a guide track to try. |
| 38 | Following the singer | ✅ | Follows the vocal and moves early by a chosen number of words. Needs a vocal mic to try. |
| 39 | Song timing and slides from audio | ✅ | Record timing, nudge, time from a recording and make slides from audio. |

## Importing

| # | Feature | Status | Notes |
|---|---|---|---|
| 40 | ProPresenter 7 and 6 files, libraries and playlists | ✅ | ProPresenter 7 and 6 files, libraries, and bringing a church over from a running ProPresenter. |
| 41 | Keynote, OpenLyrics and ChordPro | 🧪 | ChordPro tried live; OpenLyrics and Keynote read by the checks and code. |
| 42 | Pictures, zip files and PDFs as slides | ✅ | Pictures, folders, zip files and PDFs as slides. |
| 43 | PraiseCharts | ✅ | Sign-in, search and import with chords. Needs PraiseCharts developer access to try. |
| 44 | More from Planning Center: lyrics, chords, keys, song order | ✅ | Fills plan songs with lyrics, chords, key and song order. Needs a Planning Center account to try. |

## AI

| # | Feature | Status | Notes |
|---|---|---|---|
| 45 | Reading sermon notes from Pages, Word, PDF and Google Docs | 🧪 | Sermon notes from a text file made three slides live; Pages, Word, PDF and Google links are read by the same code. |
| 46 | Graphics: OpenAI images and on-Mac designs | 🧪 | Title card and moving background made live. OpenAI, Gemini, Grok and Meta Muse Image need keys to try. |
| 47 | Changes list and batch commands | 🧪 | Changes list with who made each edit and taking back; batches tried live as one undo step. |

## Reliability and library

| # | Feature | Status | Notes |
|---|---|---|---|
| 48 | Screens stay up if the app crashes | 🧪 | Forced quit: the guardian reopened Screens and every display came back on the same slide. |
| 49 | Freeze log | ✅ | Records what the app was doing after 8 seconds without answering. |
| 50 | Automatic daily backups | 🧪 | Automatic backup made at launch; restore and keep count. |
| 51 | Library management, service folders and placeholders | ✅ | Move or open a library, service folders, placeholders and filling them. |

## Decisions from Jerry (December 2, 2026)

- Keep every feature on the list. Nothing is dropped.
- **NDI is built into Screens**, as ProPresenter does, so a church installs nothing extra. The build copies the NDI library from the NDI SDK for Apple into the app, the About window carries NDI's trademark notice and link, and the library itself stays out of the public repository. A separately installed NDI runtime is still used when present.
- **Image generation offers a choice of providers**: OpenAI, Google Gemini and xAI's Grok, each with the church's own key, plus the on-Mac designer that needs no account. Jerry also wants Meta AI's image generator. Check whether Meta offers a developer API for it before coding; add it as another provider if it does.
- Blackmagic DeckLink output uses Blackmagic's Desktop Video SDK, compiled into Screens. Churches only need Blackmagic's Desktop Video driver, which every app using these cards requires.
- The web remote stays on hold.

## What Jerry needs to provide for testing

- **The NDI SDK for Apple** from ndi.video (free; Jerry accepts its license), so the build can include NDI in the app.
- **Blackmagic Desktop Video SDK** from blackmagicdesign.com (free download with a form), for SDI output. A DeckLink or UltraStudio device is needed to test it.
- **API keys for image generation** (feature 46): OpenAI, Google Gemini and xAI Grok, entered in the app when testing. Each is optional.
- **PraiseCharts developer (API) access** for feature 43, if you want that integration.
- **ProPresenter's network port** (Settings › Network in ProPresenter) when testing following ProPresenter and the import.

## Where things stand

- Every feature except the web remote is built, for the Mac. iPhone and iPad compile but were not worked on.
- Automated checks: the six existing core checks, the show feature checks, the workspace and editor interaction checks and the command coverage audit all pass. Screens now has 529 commands; all 300 earlier commands are still there.
- Most features are reached from the Controls button in the live bar, the More menu (Show mode, Song and slide tools, Control and MIDI, Sync, Library), Display setup and Display looks.
- Choices on the show pages that are not saved (the song tools' slide and Nashville preview, a step being built, the selected message, the service times editor, displays chosen for a canvas, words typed into a page before its button, and each page's last result) live in ScreenChoices, each with a command; get_screen_choices reads them all. Only secrets typed on screen, the Show mode exit code and a stream key, stay off the command layer; the commands that use them take them directly.
- **Videos of any size.** A video too large to keep inside the service (over 64 MB), and every video from a media folder, stays where it is on the Mac and plays from there. The Media bin marks these videos with a link symbol, and a red warning when the file has moved; right-click it and choose Find Moved Video. check_media reports a moved video, and relink_media points Screens at its new place. collect_media copies linked videos into the library's Videos folder (Library page › Copy linked videos). An exported service file carries linked videos up to 64 MB; longer ones stay on this Mac and the export says which.
- Nothing is left from the list except the web remote, which is on hold. What remains untried needs equipment or accounts, as listed above.
- **Testing with another assistant:** [the test plan](testing/additional-features-test-plan.md) gives a tester (ChatGPT, Codex or a person) exact steps, expected results and a results table to fill in. `Tests/Manual/screens.py` calls any Screens command from a terminal.
