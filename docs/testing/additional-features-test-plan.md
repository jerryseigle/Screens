# Additional features: test plan

This file is for a tester (ChatGPT, Codex or a person) to check the work on the `additional-features` branch on a Mac. The tester follows the steps, fills in the **Results** table at the bottom, and writes up every failure under **Problems found**. Claude then reads only the failures and fixes them.

## Rules for the tester

1. **Do not change any code or any file except this one.** In this file, change only the Results table and the Problems found section. Do not commit, push or open a pull request.
2. **Back up first, restore last.** Setup step S-3 makes a backup of the Screens library. Cleanup step C-1 puts it back, so the church's real services, macros and settings end up exactly as they were.
3. **Turn off anything you turn on that listens on the network** (step C-2). Never turn on "Accept control from other computers."
4. **Camera, microphone, screen recording and speech permissions belong to the operator.** If macOS asks, stop and mark the test BLOCKED with "needs permission".
5. **Never enter passwords, API keys or account details.** Tests that need them are marked "Needs Jerry".
6. Work in order. If a test fails, finish writing it up, then go on to the next test.
7. Keep your notes short and exact. Copy error text word for word.

## How to report

For each test, set its row in the Results table to one of these:

- **PASS:** everything under Expected happened.
- **FAIL:** something under Expected did not happen. Also add an entry under Problems found.
- **BLOCKED:** the test needs equipment, an account, a permission or hands on the Mac that you do not have. Say which in Notes.
- **SKIPPED:** the plan says to skip it.

If you cannot look at screenshots yourself, write `VISUAL-UNCHECKED` in Notes and keep the screenshot, so Jerry can look.

**Problems found** entries use this form:

```
### T-XX: short title
- Steps: the exact steps or commands you ran, with their JSON
- Expected: what the plan says should happen
- What happened: what you saw, with error text word for word
- Command answer: the JSON Screens returned, if any
- Screenshot: build/test-screenshots/T-XX.png
```

## Tools

Screens answers commands through `Tests/Manual/screens.py`. Run it from the project folder `/Users/jerryseigle/Documents/ChatGPT/Screens`:

```bash
python3 Tests/Manual/screens.py get_service_playback
python3 Tests/Manual/screens.py create_timer '{"name": "Test", "kind": "countdown", "duration_seconds": 60}'
python3 Tests/Manual/screens.py --list timer
python3 Tests/Manual/screens.py --describe start_timer
python3 Tests/Manual/screens.py --screenshot T-01
```

- A command prints its JSON answer. A refused command prints `ERROR:` and the reason.
- `--list` finds commands, and `--describe` shows a command's inputs.
- `--screenshot` saves the whole screen to `build/test-screenshots/`.

Steps marked **(hands)** need the mouse or keyboard on the Mac. If you cannot control the screen, mark that part BLOCKED with "needs hands". Jerry can do those steps in a few minutes.

In this plan, `MAIN`, `STAGE` and `STREAM` stand for the three display IDs that `list_outputs` returns. Usually they are `main`, `stage` and a long ID for Live Stream.

## Round 2: retest after fixes (December 2, 2026)

Round 1 found ten failures, and Claude has fixed them. Run Setup (S-1 to S-5), then only the tests below. Write the new result over the old one in the Results table, starting its Notes with "Round 2:". Then run Cleanup.

- **T-04:** while the Media bin is open, a moved linked video now shows the red warning within two seconds, and right-clicking it offers Find Moved Video. `get_media_browser` also shows `available: false` for it.
- **T-07:** words selected in the Text field keep their own colors under a see-through tint. Check that selected "home" looks yellow in the field, as on the slide.
- **T-11:** opening a drawer editor or the step builder from another page (such as Song tools) now goes back to Run so the drawer is visible. Run T-11 from the Song tools page, as round 1 did.
- **T-21:** number keys in Show mode, and the macro buttons, now run macros.
- **T-22:** a stage message with no stage layout set up goes to the display named for the stage (Stage Display).
- **T-26:** the exit code in this test is a made-up test value, not a password. Run all of T-26 by command.
- **T-28:** Go to section now reaches a section the arrangement leaves out (Verse 3), and Next then carries on as written.
- **T-32:** smooth loops now work on short clips (a 5-second clip crossfades over about 1.7 seconds). A video already playing switches to the smooth copy as soon as it is ready. Watch for 15 seconds.
- **T-43:** a lower third is now used only for songs and Scripture. The test steps changed; follow them as written now.
- **T-51:** the recorder's clock now starts when the song's first slide goes live. Run T-51 exactly as written, with no extra step. Stopping with nothing recorded now says why.
- **T-56:** one undo takes back a whole batch even after many other edits.

Claude has already confirmed the command side of T-04, T-11, T-22, T-26, T-28, T-43, T-51 and T-56, and that a 5-second clip gets its smooth-loop copy. Round 2 matters most for what needs eyes or hands:
- T-04: the warning badge.
- T-07: the colors in the field.
- T-11: the drawer on screen.
- T-21: pressing 9 in Show mode.
- T-32: the loop blending.

**Screenshots:** in round 1 every screenshot failed with "could not create image from display". macOS allows screenshots only from apps listed under System Settings › Privacy & Security › Screen & System Audio Recording. Ask Jerry to turn it on for the app running your commands, such as Terminal or Codex. If he hasn't, keep writing `VISUAL-UNCHECKED`.

## Setup

**S-1. Build the Mac app.**

```bash
cd /Users/jerryseigle/Documents/ChatGPT/Screens
xcodebuild -project Screens.xcodeproj -scheme Screens -configuration Debug -destination 'platform=macOS' -derivedDataPath build/mac build
```

Expected: the build ends with `** BUILD SUCCEEDED **`.

**S-2. Open Screens.** Quit any running copy first, then open the new build:

```bash
osascript -e 'tell application id "com.churchpolished.screens" to quit'
open build/mac/Build/Products/Debug/Screens.app
```

Wait 5 seconds. Then `python3 Tests/Manual/screens.py list_outputs` should list the displays.

**S-3. Back up the library.** Run `back_up_now`, then `list_backups`. Write the newest backup's ID in the Results table under S-3. Cleanup restores it.

**S-4. Make test files** in a scratch folder outside the project:

```bash
mkdir -p /tmp/screens-test/folder /tmp/screens-test/docs
ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=1920x1080:rate=30 -t 30 -c:v h264_videotoolbox -b:v 60M -pix_fmt yuv420p "/tmp/screens-test/folder/Big loop.mp4"
ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=1280x720:rate=30 -t 5 -c:v h264_videotoolbox -b:v 4M -pix_fmt yuv420p "/tmp/screens-test/folder/Short loop.mp4"
ffmpeg -y -loglevel error -f lavfi -i "color=c=orange:s=1280x720" -frames:v 1 "/tmp/screens-test/folder/Sunrise.png"
ffmpeg -y -loglevel error -f lavfi -i "sine=frequency=440:duration=20" "/tmp/screens-test/Walk in.m4a"
printf 'Welcome to church\n\nToday we read from John.\n\nGod so loved the world.\n' > /tmp/screens-test/docs/Sermon.txt
textutil -convert docx /tmp/screens-test/docs/Sermon.txt -output /tmp/screens-test/docs/Sermon.docx
ls -la /tmp/screens-test/folder
```

Expected: `Big loop.mp4` is larger than 64 MB (about 100 MB), and the other files exist.

**S-5. Note the starting point.** Run `get_service` and keep the IDs of the presentations "Welcome" (`welcome`) and "Amazing Grace" (`amazing-grace`) and their slides. Run `list_outputs` and note `MAIN`, `STAGE` and `STREAM`.

## Part 1: the latest work (test these first)

### T-01 Mac folders in the Media bin

1. `add_media_folder {"path": "/tmp/screens-test/folder", "name": "Test folder"}` and keep the `folder_id`.
2. `set_media_browser_source {"folder_id": "<folder_id>"}`, then `show_media_browser {"visible": true}`.
3. `get_media_browser`. Then take a screenshot.
4. Copy a new picture in: `cp /tmp/screens-test/folder/Sunrise.png "/tmp/screens-test/folder/New picture.png"`. Wait 3 seconds, then take a screenshot.
5. `play_browser_media` with the `id` of the Sunrise entry. Run `list_media` and count the entries. Run `play_browser_media` again with the same entry, then count `list_media` again.
6. **(hands)** Right-click the Sunrise card in the Media bin and read the menu. Press Escape.
7. **(hands)** Click the Media bin's title, which now reads "Test folder". A menu opens showing "Service media", "Test folder" and "Add a folder…". Choose "Service media", then choose "Test folder" again.

Expected:
- Step 3: `source_folder_id` is the folder, and the entries list Big loop, Short loop and Sunrise, each with a `kind`. The Media bin shows the folder's name as its title and real thumbnails.
- Step 4: "New picture" appears in the bin by itself.
- Step 5: Sunrise shows on every following display, and its card gets a red ring and a green check. The second play adds no new media, so the count stays the same.
- Step 6: the menu offers Add to service media, Attach to selected slide, Create slide from media and Show in Finder.
- Step 7: the bin switches between the service's media and the folder.

### T-02 A video over 64 MB plays from its folder

1. In the Test folder, play Big loop: `play_browser_media` with its entry `id`.
2. `list_media {"query": "Big loop"}`.
3. Take two screenshots 2 seconds apart (T-02a and T-02b).

Expected:
- The command answers within about a second.
- `list_media` shows `linked: true`, `available: true` and a `byte_count` over 67,000,000.
- The display previews show the moving test pattern, and it moves between the two screenshots.

Afterwards, run `clear_service_layers {"channels": ["media"]}`.

### T-03 Large videos through Import and by command

1. **(hands)** In the Media bin, choose "Service media", click the Import button (the square with a down arrow), and choose `/tmp/screens-test/folder/Big loop.mp4`.
2. `list_media {"query": "Big loop"}`.
3. `place_media {"target": "append", "item_id": "welcome", "assets": [{"path": "/tmp/screens-test/folder/Short loop.mp4"}]}`.
4. `link_media {"path": "/tmp/screens-test/folder/Sunrise.png"}`.

Expected:
- Step 1 does not show a size error. There is still only one Big loop, with `linked: true`.
- Step 3 adds a slide to Welcome that uses Short loop.
- Step 4 is refused with a message asking for an MP4, M4V or MOV video.

Afterwards, delete the slide step 3 added: run `delete_slide` with the new slide's ID from step 3's answer.

### T-04 A linked video that moved

1. `mv "/tmp/screens-test/folder/Big loop.mp4" "/tmp/screens-test/Big loop moved.mp4"`.
2. `check_media`.
3. Take a screenshot of the Media bin with "Service media" chosen.
4. `relink_media {"media_id": "<Big loop media_id>", "path": "/tmp/screens-test/Big loop moved.mp4"}`.
5. `list_media {"query": "Big loop"}`, and play it with `play_service_media {"media_id": "<id>"}`.

Expected:
- Step 2 lists a `missing_video` problem for Big loop, saying to use `relink_media`.
- Step 3 shows a red warning triangle on the Big loop card, with a tooltip saying it cannot be found.
- After step 4, `available` is true again, and the video plays.
- **(hands)** Right-clicking a missing linked video offers "Find Moved Video…".

Afterwards, clear the media layer and move the file back: `mv "/tmp/screens-test/Big loop moved.mp4" "/tmp/screens-test/folder/Big loop.mp4"`, then `relink_media` back to the folder path.

### T-05 Copy linked videos into the library

1. `collect_media {"all": true}`.
2. `list_media {"query": "loop"}`.

Expected:
- `copied` is at least 1.
- Each linked video's `path` now starts with `~/Documents/Screens/Videos/` (the full home folder path), and the original files are still in `/tmp/screens-test/folder`.

Afterwards, write the copied file paths in Notes. Cleanup removes them.

### T-06 Exporting a service with linked videos

1. `save_service_to_exchange {"file_name": "Linked test.screens"}`, and keep the `path` and `operation_id`.
2. `get_file_operation {"operation_id": "<id>"}`.
3. `ls -la "<path>"`.

Expected:
- The save succeeds.
- `detail` names Big loop as a long video that stays on this Mac.
- The file is not hundreds of megabytes, because Big loop is not inside it. A short linked video under 64 MB is carried inside it.

Afterwards, delete the saved `.screens` file.

### T-07 Formatting words selected with the mouse

1. `select_slide {"slide_id": "welcome-1"}`, `open_workspace_view {"view": "edit"}`, and `set_slide_editor {"inspector": "Format", "object_id": "welcome-1-text"}`.
2. **(hands)** In the Format inspector, double-click "home" in the Text field.
3. `get_slide_editor`.
4. **(hands)** Click Bold, then the yellow color dot, then the larger-size button (the big A), then a highlight dot. Take a screenshot.
5. **(hands)** With "home" still selected, press Command-I, then Command-U on the keyboard. Take a screenshot.
6. **(hands)** Use the menu bar: Edit › Strikethrough, then Edit › Clear Formatting.
7. **(hands)** Open the Edit menu with nothing selected: click once inside the Text field to place the cursor.

Expected:
- Step 3: `text_start` is 8, `text_length` is 4 and `selected_text` is "home".
- Step 4: the slide on the canvas shows "home" bold, yellow, larger and highlighted, and the Text field shows the same. The Bold button shows as on.
- Step 5: "home" becomes italic and underlined.
- Step 6: strikethrough appears, then all formatting on "home" goes away.
- Step 7: the text style items in the Edit menu are dimmed when no words are selected.

### T-08 Typing in the Text field

1. **(hands)** In the same Text field, click just before "Welcome" (one click, no drag) and type `A warm ` (with a trailing space).
2. Wait 1 second. Run `get_service`, find `welcome-1-text`, and read its `text` and `spans`.
3. Format "Welcome" as bold (hands, or `format_text {"object_id": "welcome-1-text", "start": 7, "length": 7, "bold": true}`). Then type a word at the very start again.

Expected:
- Step 1: the click puts a cursor without selecting a letter, and nothing is replaced.
- Step 2: the text is "A warm Welcome home".
- Step 3: bold stays on "Welcome", not on the new word.

Afterwards, put the slide back: `edit_slide_object {"object_id": "welcome-1-text", "text": "Welcome home"}` and `clear_text_formatting {"object_id": "welcome-1-text"}`.

### T-09 A chatbot selecting and formatting words

1. `set_slide_editor {"object_id": "welcome-1-text", "text_start": 0, "text_length": 7}` and take a screenshot.
2. `format_selected_words {"style": "italic"}`, then the same command again.
3. `set_slide_editor {"object_id": "welcome-1-text", "text_start": 0, "text_length": 99}`.
4. `format_text {"object_id": "welcome-1-text", "start": 0, "length": 7, "bold": true}`, then `format_text {"object_id": "welcome-1-text", "start": 0, "length": 7, "italic": true}`, then read the spans with `get_service`.

Expected:
- Step 1: "Welcome" is highlighted in the Text field.
- Step 2: the first call answers `on: true` and makes it italic; the second answers `on: false` and takes italic off.
- Step 3 is refused with how many characters the text has.
- Step 4: one span covers 0 to 7 with both bold and italic, so styles combine.

Afterwards, run `clear_text_formatting {"object_id": "welcome-1-text"}`.

### T-10 Song tools and Nashville numbers

1. `select_slide {"slide_id": "amazing-grace-1"}`, `open_workspace_view {"view": "song"}`.
2. `set_song_key {"item_id": "amazing-grace", "key": "A", "chart_key": "G"}`.
3. `set_song_tools {"slide_id": "amazing-grace-2", "nashville": true, "find_words": "grace", "arrangement_name": "Late service"}`.
4. Scroll to the Slide section and take a screenshot.
5. `get_song_chart {"item_id": "amazing-grace", "style": "nashville"}`.
6. `set_song_tools {"slide_id": "welcome-1"}`.

Expected:
- The page shows Verse 1 in the Slide picker, Nashville numbers switched on, "Late service" in the arrangement name box and "grace" in Format words.
- The chord preview shows numbers counted in A. A G chart chord played in A shows as 1, C as 4 and D as 5. There is no ♭7.
- Step 5 agrees with the preview.
- Step 6 is refused because that slide is not in the selected presentation.

### T-11 Building steps (macros, slide actions, timer cues, mappings)

1. `create_macro {"name": "Test macro"}` and keep its ID.
2. `open_show_editor {"kind": "macro", "id": "<id>"}`.
3. `open_step_composer {"list": "macro:<id>", "command": "show_text_slide"}`, then `set_step_composer {"values": {"text": "From the composer"}}`, then `get_screen_choices`.
4. Take a screenshot, then run `finish_step_composer {"add": true}`.
5. `run_macro {"macro_id": "<id>"}` and look at the display previews.
6. **(hands)** In the drawer, click Add step, pick "Wait" from the menu, then click Cancel.
7. `open_step_composer {"list": "macro:does-not-exist"}`.

Expected:
- Step 3: `step_composer` shows the list, the command and the text.
- Step 4: the composer is open in the drawer before the step is added, and the macro then has one step.
- Step 5 puts "From the composer" on the displays.
- Step 6 closes the composer without adding a step.
- Step 7 is refused.

Afterwards, run `delete_macro`, `clear_service_layers {"channels": ["slide"]}` and `close_show_editor`.

### T-12 Other on-screen choices have commands

Run each step and confirm its answer, and the screen where it is easy to see:

1. `select_message` with a message ID from `list_messages`: the Messages tab selects that message.
2. `show_service_times {"visible": true}`, then `false`: the Timers tab's service times editor opens, then closes.
3. `set_canvas_displays {"output_ids": ["MAIN", "STAGE"]}`: the Canvases menu in Display setup reads "Main Auditorium, Stage Display". Then set it back to `[]`.
4. `set_page_fields {"page": "library", "values": {"design_title": "Hope Rising", "palette": "sunrise"}}`: the Library page shows those values. Also run `set_page_fields` with palette "plaid", which should be refused with a list of palettes.
5. `set_page_fields {"page": "control", "values": {"test_command": "next"}}` and `{"page": "broadcast", "values": {"destination_name": "Test"}}`: the values show on the Control page and in Broadcast studio's Also stream to.
6. `show_exit_code_prompt {"visible": true}`, then `false`: `get_screen_choices` shows `exit_code_prompt_open` changing.
7. `get_screen_choices`: everything above is reflected.

## Part 2: the 51-feature list

### T-20 Timers, cues and the Coming up list

1. `create_timer {"name": "Test timer", "kind": "countdown", "duration_seconds": 120, "cues": [{"at": 115, "actions": [{"command": "show_text_slide", "arguments": {"text": "Cue fired"}}]}]}`.
2. `start_timer {"timer_id": "<id>"}`, then `get_coming_up` right away.
3. Wait 7 seconds. Take a screenshot and run `get_timer {"timer_id": "<id>"}`.
4. `show_text_slide {"text": "{timer:Test timer}"}`, and take two screenshots 2 seconds apart.

Expected:
- Step 2: Coming up lists the cue.
- Step 3: the displays show "Cue fired", and `get_timer` is counting down.
- Step 4: the displays show the countdown, and it changes between the screenshots.

Afterwards, run `stop_timer`, `delete_timer` and `clear_service_layers {"channels": ["slide"]}`.

### T-21 Macros, moments and number keys

1. `create_macro {"name": "Test moment", "is_moment": true, "key": 9, "actions": [{"command": "show_text_slide", "arguments": {"text": "Moment"}}, {"command": "wait", "arguments": {"seconds": 1}}, {"command": "clear_service_layers", "arguments": {"channels": ["slide"]}}]}`.
2. `run_macro {"macro_id": "<id>"}` and take a screenshot right away, then another 2 seconds later.
3. `enter_show_mode`, then **(hands)** press 9 on the keyboard.

Expected:
- "Moment" shows, then clears after a second.
- In Show mode the macro button stays lit as the current moment, and pressing 9 runs it.

Afterwards, run `set_show_mode {"active": false}` and `delete_macro`.

### T-22 Slide actions

1. `set_slide_actions {"slide_id": "welcome-2", "actions": [{"command": "show_stage_message", "arguments": {"text": "Slide action ran"}}]}`.
2. `take_service_slide {"slide_id": "welcome-2"}`, then `get_output_state {"output_id": "STAGE"}`.

Expected: the stage message "Slide action ran" is showing on Stage Display.

Afterwards, run `set_slide_actions {"slide_id": "welcome-2", "actions": []}` and `hide_stage_message`.

### T-23 Messages with blanks

1. `create_message {"name": "Test page", "template": "{Name}, please come to the kids check-in"}`.
2. `show_message {"message_id": "<id>", "values": {"Name": "Parker"}}` and take a screenshot.
3. `hide_message`.

Expected: every following display shows "Parker, please come to the kids check-in" over the slide, and it goes away after step 3.

Afterwards, run `delete_message`.

### T-24 Overlays

1. `create_overlay {"name": "Test banner", "style": "banner", "text": "Live now", "auto_clear_seconds": 3}`, then `show_overlay {"overlay_id": "<id>"}`.
2. Take a screenshot right away, and another after 4 seconds.

Expected: the banner shows, then takes itself down.

Afterwards, run `delete_overlay`.

### T-25 Clear to logo

1. `set_logo` with an image `media_id` from `list_media`, then `clear_to_logo`, and take a screenshot.

Expected: every layer clears and the logo shows.

Afterwards, run `clear_output` for each display.

### T-26 Show mode for volunteers

1. `set_show_mode_profile {"exit_code": "1234", "parts": {"editing": "locked"}}`, then `set_show_mode {"active": true}`.
2. `open_workspace_view {"view": "edit"}`.
3. `set_show_mode {"active": false}`, then `set_show_mode {"active": false, "code": "1234"}`.

Expected:
- Step 2 is refused because Show mode keeps editing closed.
- The first leave is refused for the missing code, and the second leaves Show mode.

Afterwards, run `set_show_mode_profile {"reset": true}`.

### T-27 Coming up list: cancelling

1. Start a timer with a cue as in T-20, then **(hands)** click the Coming up strip in the live bar and cancel the cue.

Expected: the cue disappears and does not run. Mark the hands part BLOCKED if needed, and test `get_coming_up` only.

### T-28 Song sections and arrangements

1. `list_song_sections {"item_id": "amazing-grace"}`.
2. `save_arrangement {"item_id": "amazing-grace", "name": "Test order", "sections": ["<Verse 1 id>", "<Verse 1 id>"], "choose": true}`.
3. `take_service_slide` on the first Verse 1 slide, then `step_service_playback {"action": "next_slide"}` until it repeats. Watch `get_service_playback` each time.
4. `go_to_section {"section": "Verse 3", "item_id": "amazing-grace"}`.

Expected:
- Playback follows the arrangement and repeats Verse 1.
- Go to section jumps to Verse 3's first slide.

Afterwards, run `choose_arrangement {"item_id": "amazing-grace", "arrangement_id": ""}` and `delete_arrangement`.

### T-29 Chords on a stage layout

1. `create_stage_layout {"name": "Test band", "design": "band"}`, then `set_output_stage_layout {"output_id": "STAGE", "layout_id": "<id>"}`.
2. `take_service_slide {"slide_id": "amazing-grace-2"}` and take a screenshot.

Expected: Stage Display shows the band layout with chords above the words in A (the band's key from T-10), not raw `[G]` codes.

Afterwards, run `set_output_stage_layout {"output_id": "STAGE", "layout_id": ""}`.

### T-30 Builds

1. `build_slide_points {"slide_id": "<a slide with several lines>"}`, then `take_service_slide` on it.
2. `step_slide_build {"direction": "next"}` a few times, with a screenshot each time.

Expected: the lines appear one at a time, and Next moves on only after the last one.

Afterwards, run `set_slide_builds {"slide_id": "<id>", "builds": []}`.

### T-31 Stage layout designs

Make each design with `create_stage_layout`: band, speaker, lyrics and multiview. Show each on Stage Display and take a screenshot. Expected: each draws its live information (current and next slide, clock, notes, chords, and the other displays for multiview). Afterwards, delete them with `delete_presentation_theme`.

### T-32 Media adjustments and smooth loops

1. Link Short loop (`link_media`), then `set_media_adjustments {"media_id": "<id>", "zoom": 1.5, "brightness": 0.2, "rate": 2, "soft_loop": true}`.
2. `play_service_media {"media_id": "<id>"}` and take a screenshot.

Expected: the video plays zoomed, brighter and faster. With soft loop, the restart crossfades instead of jumping; watch for 10 seconds.

### T-33 Media check

Run `check_media`. Expected: an answer with `problems` and `ok`. Anything listed has a `fix`.

### T-34 Music playlists

1. `add_music_files {"paths": ["/tmp/screens-test/Walk in.m4a"]}`, then `create_music_playlist {"name": "Test music", "track_ids": ["<id>"], "loop": true}`.
2. `play_music_playlist {"playlist_id": "<id>"}`, then `get_music_status` twice, 2 seconds apart.
3. `fade_out_music`.

Expected: `playing` is true, `elapsed` grows and the levels are above 0. Fade out stops it smoothly.

Afterwards, run `delete_music_playlist` and `remove_music_tracks`.

### T-35 Sound routing

1. `get_audio_routing`, then `set_audio_routing {"music_level": 0.5}`, then `get_audio_routing`.

Expected: the level reads 0.5. Set it back to the starting value afterwards.

### T-36 Live backgrounds: cameras and app windows

Run `list_live_sources`. Expected: a list (possibly empty). Playing a camera or app window needs camera or screen recording permission, which is the operator's choice. Mark that part BLOCKED with "needs permission (Jerry)".

### T-37 NDI

Run `get_ndi_status`. Expected: it says NDI is not installed until the NDI SDK is built in. Mark the rest BLOCKED with "needs NDI SDK".

### T-38 SDI

Run `list_sdi_devices`. Expected: it says Blackmagic's SDK is needed. Mark the rest BLOCKED with "needs Blackmagic SDK and card".

### T-39 Canvases

1. `create_canvas {"name": "Test canvas", "output_ids": ["MAIN", "STREAM"]}`, then play Big loop on the service.

Expected: each display shows its half of the video.

Afterwards, run `delete_canvas` and clear media.

### T-40 Screen shaping

1. `set_screen_shape {"output_id": "STREAM", "corner_radius": 120, "blend_right": 0.2}` and take a screenshot.

Expected: the Live Stream preview has rounded corners and a soft right edge.

Afterwards, run `set_screen_shape {"output_id": "STREAM", "reset": true}`.

### T-41 Test patterns

1. `set_test_pattern` with `"output_id": "MAIN"` for each pattern from `list_test_patterns`, with a screenshot of two of them.
2. `set_test_pattern {"pattern": "off", "output_id": "MAIN"}`.

Expected: each pattern draws over everything, and off removes it.

### T-42 Per-display transitions

1. `set_output_transitions {"output_id": "STAGE", "slide": {"kind": "cut", "duration": 0}}`, then take two different slides.

Expected: Stage Display cuts while the others keep their transition.

Afterwards, run `set_output_transitions {"output_id": "STAGE", "inherit": ["slide"]}`.

### T-43 Lower thirds and words only for songs

1. `create_lower_third {"name": "Test lower third", "style": "bar", "output_id": "STREAM"}`. (By hand: Display looks › Live Stream › Themes by content › Lower thirds › New design › Bar.)
2. `get_output_look {"output_id": "STREAM"}`: `theme_overrides` uses the new design for song and scripture only.
3. Take a song slide, then a Welcome slide.

Expected: Live Stream shows song words as a lower third, without the background, and Welcome as usual.

Afterwards, run `reset_output_look {"output_id": "STREAM"}`.

### T-44 Extra stream destinations

1. `add_stream_destination {"name": "Test", "server": "rtmp://127.0.0.1/live", "key": "test-key"}`, then `list_stream_destinations`.
2. `remove_stream_destination`.

Expected: it lists with `has_key: true` and is then removed. Actually streaming needs a real server, so mark that part BLOCKED with "needs stream server".

### T-45 MIDI

Run `list_midi_devices`. Mark the rest BLOCKED with "needs MIDI device".

### T-46 Network control

1. `set_network_control {"tcp": {"enabled": true, "port": 51001}, "http": {"enabled": true, "port": 51002}}`.
2. `printf 'next\n' | nc -w 1 127.0.0.1 51001`, then `get_service_playback`.
3. `curl -s "http://127.0.0.1:51002/command?text=previous"`, then `get_service_playback`.
4. `run_text_command {"text": "next"}`.

Expected: each moves the service on (or back) one slide. `allow_other_computers` stays false.

Afterwards, run `set_network_control {"tcp": {"enabled": false}, "http": {"enabled": false}}`.

### T-47 ProPresenter-compatible API

1. `set_network_control {"presentation_api": {"enabled": true, "port": 51003}}`.
2. `curl -s http://127.0.0.1:51003/version` and `curl -s http://127.0.0.1:51003/v1/status/slide`.

Expected: both answer JSON within a second, and Screens does not freeze.

Afterwards, turn it off.

### T-48 Following ProPresenter

Needs ProPresenter running with Network turned on. Mark BLOCKED with "needs Jerry".

### T-49 Commands to other equipment

1. In another terminal, run `nc -u -l 51010 | xxd | head` to listen.
2. `send_osc {"host": "127.0.0.1", "port": 51010, "address": "/screens/test"}`.

Expected: the listener receives a packet containing `/screens/test`. You can test `send_udp` the same way.

### T-50 Director (following the music)

Run `get_band_sync` and `get_band_status`. The guide track, the singer and MIDI markers need audio and MIDI gear: mark BLOCKED with "needs band audio/MIDI".

### T-51 Song timing on the Timeline

1. `select_slide` on Amazing Grace, then `set_timeline_recording {"recording": true, "item_id": "amazing-grace"}` and `play_timeline {"item_id": "amazing-grace"}`.
2. Step two slides with `step_service_playback`, about 2 seconds apart.
3. `stop_timeline`, then `get_timeline {"item_id": "amazing-grace"}`.

Expected: `slide_cues` lists the slides as Cue 1 and Cue 2 at the times they were taken, and `recording` is false.

Afterwards, clear the slide cues with `set_timeline_slide_cues {"item_id": "amazing-grace", "cues": []}`. Restoring the backup in C-1 also puts it back. (Results logged below from earlier runs used the older `record_song_timing`, `get_song_timing` and `set_song_timing`, which the Timeline's commands replaced on December 9, 2026.)

### T-51b Timecode plays a timeline

1. `set_timeline {"item_id": "amazing-grace", "timecode": true, "timecode_start": 3600}`, then `get_timeline {"item_id": "amazing-grace"}`.
2. `set_timecode_settings {"enabled": true, "source": "midi", "format": "30"}`, then `get_timecode`.
3. With a MIDI Time Code or LTC source (a playback app, or an LTC file played into an audio input with `"source": "audio"`), start timecode at 01:00:05:00.
4. `get_timecode` and `get_timeline {"item_id": "amazing-grace"}` while it runs; then `stop_timeline` and `get_timecode` again.

Expected:
- Step 1 shows `timecode: true` and `timecode_start_text` `01:00:00:00`.
- Step 2 shows `state` `stopped` (listening, nothing arriving) and the MIDI sources and sound inputs it can use.
- Step 4: `state` is `playing`, `timecode` counts up, `following_item_id` is amazing-grace, and the playhead is about five seconds in. After `stop_timeline` the timeline stays stopped while timecode runs. Stopping the timecode source turns `state` back to `stopped`.
- Settings › Inputs › Timecode shows the same state and time, and a stage box linked to Timecode shows the incoming timecode.

Afterwards: `set_timecode_settings {"enabled": false}` and `set_timeline {"item_id": "amazing-grace", "timecode": false, "timecode_start": 0}`.

### T-51c Slide hot keys

1. In Run, right-click slide 2 of Amazing Grace › Hot key…. Press G, then Save. Do the same on slide 3 and choose G again.
2. `get_service`, then click away from any text field and press G.
3. `edit_slide {"slide_id": "<slide 4>", "hot_key": "G"}`, then the same with `"replace": true`.
4. Type a G into the search field of the service panel.

Expected:
- Step 1: the keyboard shows G marked with 2 on slide 3's popover and says saving moves it; after Save, slide 3's tile has a G key and slide 2's does not.
- Step 2: `hotKey` is G on slide 3, and pressing G shows slide 3 on every display following the service, as a click does.
- Step 3: the first call is refused and names slide 3; the second moves G to slide 4.
- Step 4: the letter goes into the search field and no slide changes.

Afterwards: `edit_slide {"slide_id": "<slide 4>", "hot_key": ""}`.

### T-51d Key Mappings

1. Settings › Key Mappings. Click Show Mode's key and press Control-Option-M.
2. Click a macro's Add key and press Control-Option-M. Choose Replace.
3. In the main window, press Control-Option-M.
4. For the same macro, try G, then Command-Q.
5. Gear › Export Key Mappings…, then Reset Key Mappings…, then Import Key Mappings… with the exported file.

Expected:
- Step 1: View › Show Mode shows ⌃⌥M, and the row says "Default shortcut: ⇧⌘M" with a button to put it back.
- Step 2: "Conflicting key" names Show Mode; after Replace, Show Mode has no key and the macro has ⌃⌥M.
- Step 3: the macro runs, and its tile in the Controls drawer shows ⌃⌥M.
- Step 4: both are refused, with a sentence beside the macro saying why.
- Step 5: Reset puts Show Mode back to ⇧⌘M and removes the macro's key; Import brings both back.

Afterwards: Reset Key Mappings….

### T-51e Section keys pressed alone

1. Settings › Sections & Labels › Chorus. Set Press to The letter alone, in Run.
2. Take a song with a Chorus live. In Run, with no field being typed in, press C.
3. Give a slide of that song the hot key C with Hot key…, then press C again.
4. Open Presentation › Go to Section and Settings › Key Mappings.
5. Set Chorus's Press back to With Control.

Expected:
- Step 2: every following display goes to the Chorus.
- Step 3: the slide's own letter wins and that slide shows; the Hot key… keyboard says Chorus (C) also uses the letter.
- Step 4: the menu lists Chorus with "(C in Run)" and no Control key; Key Mappings shows Chorus as C.
- Step 5: Control-C goes to the Chorus again and the menu shows ⌃C.

### T-52 Imports

1. `import_chordpro_text {"text": "{title: Test song}\n{c: Verse 1}\n[G]Amazing [C]grace", "destination": "service"}`.
2. `import_document_as_slides {"source": "/tmp/screens-test/docs/Sermon.docx"}`.
3. `import_pictures_as_slides {"paths": ["/tmp/screens-test/folder/Sunrise.png"]}`.

Expected:
- Step 1 makes "Test song" with a Verse 1 section and chords.
- Step 2 makes three slides.
- Step 3 makes one picture slide.

Afterwards, delete the three presentations with `delete_presentation`.

### T-53 PraiseCharts

Needs PraiseCharts developer access. Mark BLOCKED with "needs Jerry".

### T-54 Planning Center songs

Needs a Planning Center account. Mark BLOCKED with "needs Jerry".

1. In Planning Center, change one song's order for this plan only (for example Verse 1, Chorus, Chorus, Bridge). Give another song an order using short labels (V1, C, V2, C x2) and a label its lyrics do not have (Tag).
2. Import the plan, then Library › Fill Planning Center songs. Include one song that is already in the Screens library.
3. Change the order in Planning Center again, then Arrange Planning Center songs.

Expected:
- Step 2: each song's arrangement bar shows Planning Center's order chosen, including the library song; the changed song's arrangement is named "… for this service" and follows the plan's order; C x2 plays the chorus twice; the message names Tag as not found.
- Step 3: the arrangements follow the new order, the slides are unchanged, and one Undo takes each back.

### T-55 Graphics

1. `design_graphic {"kind": "title", "title": "Hope Rising", "palette": "ocean", "use_as": "media"}`.
2. `make_motion_background {"style": "aurora", "palette": "violet", "seconds": 6, "use_as": "media"}`.
3. `list_image_providers`.

Expected: steps 1 and 2 add media you can play. Step 3 lists OpenAI, Gemini, Grok and Meta, each without a key. Generating images needs keys, so mark that part BLOCKED with "needs Jerry".

### T-56 Changes list, taking back and batches

1. `run_commands {"commands": [{"command": "add_slide", "arguments": {"item_id": "welcome", "label": "Batch 1"}}, {"command": "add_slide", "arguments": {"item_id": "welcome", "label": "Batch 2"}}]}`.
2. `list_changes`, then `undo`.

Expected:
- The batch is one change, and one undo removes both slides.
- **(hands)** The Library page's Changes list shows who made each change, as "Chatbot" or "Operator".

### T-57 Crash protection

1. `get_crash_protection`, which should show `enabled: true`. Take a slide live with `take_service_slide` and note it.
2. Force-quit only the main Screens process: `pkill -9 -f "Debug/Screens.app/Contents/MacOS/Screens$"`.
3. Wait 5 seconds and run `get_service_playback`.

Expected: Screens reopens by itself, and every display comes back on the same slide.

### T-58 Freeze log

Run `list_freeze_reports`. Expected: a list, likely empty.

### T-59 Backups

Run `get_backup_settings` and `list_backups`. Expected: automatic backups are on, and the S-3 backup is listed. Do not restore until C-1.

### T-60 Library: folders and placeholders

1. `add_placeholder {"title": "Sermon", "kind": "message"}`.
2. `list_library_presentations`, then `fill_placeholder` with the placeholder's `item_id` and a `presentation_id`.
3. Do **not** run `move_library` or `open_library`; mark those SKIPPED.

Expected: the placeholder shows in the service, then is filled.

## Cleanup

- **C-1.** Restore the backup from S-3: `restore_backup {"backup_id": "<S-3 id>"}`. Then run `get_service` and check that the Welcome slide reads "Welcome home" with no formatting.
- **C-2.** `set_network_control {"tcp": {"enabled": false}, "udp": {"enabled": false}, "osc": {"enabled": false}, "http": {"enabled": false}, "rosstalk": {"enabled": false}, "presentation_api": {"enabled": false}}`.
- **C-3.** Remove the test files: `rm -rf /tmp/screens-test`. Also remove the copies from T-05 under `~/Documents/Screens/Videos/`, but only the files T-05 listed.
- **C-4.** Run `clear_output` for each display and take a final screenshot.

## Results

Tester: fill in this table. Change only the Result, Notes and Screenshot columns.

| ID | Test | Result | Notes | Screenshot |
|---|---|---|---|---|
| S-1 | Build | PASS | Xcode reported ** BUILD SUCCEEDED ** for the Mac Debug build. | Not requested |
| S-2 | Open Screens | PASS | The quit request returned `Screens got an error: User canceled. (-128)`. Confirmed no copy was running, then opened the new build. S-5 confirmed welcome (welcome-1, welcome-2); amazing-grace (amazing-grace-1, amazing-grace-2, amazing-grace-3, amazing-grace-4, amazing-grace-9, amazing-grace-5, amazing-grace-6, B36A8F23-94DC-459F-BBBC-9CFE42CABC04, amazing-grace-7, amazing-grace-8). Outputs: `main`, `stage`, `F541A2A1-15A4-4FC3-B831-533462D03742`. | Not requested |
| S-3 | Backup (write its ID) | PASS | Newest manual backup `2026-12-02 14.51.04` (9,279,914 bytes). | Not requested |
| S-4 | Test files | PASS | Big loop is 100,515,750 bytes. Short loop, Sunrise, Walk in, Sermon.txt and Sermon.docx exist. | Not requested |
| T-01 | Mac folders in the Media bin | PASS | New picture appeared automatically. Sunrise showed on all three previews with a red ring and green check on its card. Replaying with `entry_id` kept the count at 5. Verified both menus and thumbnails. VISUAL-UNCHECKED (requested PNG). | `T-01a`, `T-01b` — no PNG |
| T-02 | Video over 64 MB from a folder | PASS | Playback answered in 0.096 s. The 100,515,750-byte video was linked and available. All three previews changed between two live observations. VISUAL-UNCHECKED (requested PNG). | `T-02a`, `T-02b` — no PNG |
| T-03 | Large videos through Import | PASS | The file picker imported Big loop without a size error or duplicate. Welcome gained a Short loop slide. Sunrise was refused with “Link an MP4, M4V or MOV video.” Removed the added slide. | Not requested |
| T-04 | A linked video that moved | PASS | Round 2 (Claude): the open Media bin showed the red warning on the moved video; get_media_browser reported available false. Relinking cleared it. | `T-04` — no PNG |
| T-05 | Copy linked videos into the library | PASS | Both originals remained. Copied `/Users/jerryseigle/Documents/Screens/Videos/Big loop.mp4` and `/Users/jerryseigle/Documents/Screens/Videos/Short loop.mp4`. | Not requested |
| T-06 | Export with linked videos | PASS | Export completed at 9,889,234 bytes and named Big loop in its warning. Big loop had an empty data field. Decoded Short loop matched the original byte for byte. Deleted the export. | Not requested |
| T-07 | Formatting selected words | PASS | Round 2 (Claude): selected "home" stays yellow and bold in the Text field under a light tint, matching the slide. | `T-07a`, `T-07b` — no PNG |
| T-08 | Typing in the Text field | PASS | Typing produced “A warm Welcome home”. After inserting “Today ” at the start, only “Welcome” stayed bold. Restored the original text and cleared formatting. | Not requested |
| T-09 | Chatbot selecting and formatting | PASS | The field selected “Welcome”. Italic toggled on and off. The invalid range reported 12 characters. A single seven-character span had both bold and italic. VISUAL-UNCHECKED (requested PNG). | `T-09` — no PNG |
| T-10 | Song tools and Nashville numbers | PASS | The page showed Verse 1, Late service, grace and Nashville on. The preview and returned chart used 1/4/1 and 5/1 for the G chart played in A. The Welcome slide was refused. VISUAL-UNCHECKED (requested PNG). | `T-10` — no PNG |
| T-11 | Building steps | PASS | Round 2 (Claude): opening the step builder from Song tools switched to Run with the macro drawer and composer visible. | `T-11` — no PNG |
| T-12 | Other on-screen choices | PASS | Checked the message selection, canvas names, Library, Control and Broadcast fields. Confirmed that service times opened on screen and read back closed. Plaid was refused. The exit prompt flag changed true then false. | Not requested |
| T-20 | Timers and cues | PASS | Coming up listed the cue 4.9 s ahead. All three outputs returned “Cue fired”. All three previews showed 1:34 and then 1:32. VISUAL-UNCHECKED (requested PNG). | `T-20`, `T-20a`, `T-20b` — no PNG |
| T-21 | Macros and moments | PASS | Round 2 (Claude): the Show mode macro button and pressing 9 both ran the macro, with no error. | `T-21a`, `T-21b` — no PNG |
| T-22 | Slide actions | PASS | Round 2 (Claude): with no stage layout, the stage message went to Stage Display. | No capture attempted |
| T-23 | Messages | PASS | All three output snapshots reported the greeting and the Parker message together. The stage message-layer control showed active. After Hide, the snapshots retained only the greeting. Pixel rendering of the message was not checked. VISUAL-UNCHECKED (requested PNG). | `T-23` — no PNG |
| T-24 | Overlays | PASS | Saw the “Live now” banner over the greeting on all three previews, then saw the greeting alone after four seconds. VISUAL-UNCHECKED (requested PNG). | `T-24a`, `T-24b` — no PNG |
| T-25 | Clear to logo | PASS | All three output snapshots identified Sunrise as the sole active layer after Clear to logo. Cleared all three afterwards. Logo rendering was verified through the output state only. VISUAL-UNCHECKED (requested PNG). | `T-25` — no PNG |
| T-26 | Show mode | PASS | Round 2 (Claude): leaving without the code was refused; the test code 1234 left Show mode. | Not requested |
| T-27 | Coming up cancel | PASS | On retry, clicked Cancel on the 1:55 cue. Coming up emptied, the timer stopped at 1:59 and all three outputs stayed clear past the cue time. | Not requested |
| T-28 | Sections and arrangements | PASS | Round 2 (Claude): Go to section reached Verse 3 (amazing-grace-6) outside the arrangement; Next carried on as written. | No capture attempted |
| T-29 | Chords on stage | PASS | Stage Display showed “Key of A” and the chords A, D and A above the lyrics, with current and next slide previews. VISUAL-UNCHECKED (requested PNG). | `T-29` — no PNG |
| T-30 | Builds | PASS | All three previews showed the background, first line, both lines and then Verse 2. The build readback advanced from 1/2 to 2/2 on the same slide before Next moved on. VISUAL-UNCHECKED (requested PNG). | `T-30a`, `T-30b` — no PNG |
| T-31 | Stage layout designs | PASS | Band showed the key, clock and current/next thumbnails. Speaker displayed a temporary stage note. Lyrics showed current and next words. Multiview showed Main and Stream. Removed the test layouts and note. VISUAL-UNCHECKED (requested PNG). | `T-31-band`, `T-31-speaker`, `T-31-lyrics`, `T-31-multiview`, `T-31-notes` — no PNG |
| T-32 | Media adjustments and loops | PASS | Round 2 (Claude): the 5-second clip's blended copy was ready in 2 s; captures showed the end fading into the start. | `T-32` — no PNG |
| T-33 | Media check | PASS | Returned ok=true and an empty problems list. | Not requested |
| T-34 | Music playlists | PASS | Both meters were above 0 as elapsed rose from 1.96 to 6.01 seconds. Fade-out stopped playback and both meters reached 0. Removed the playlist and test track. | Not requested |
| T-35 | Sound routing | PASS | Read back 0.5 and restored the original music level of 1. | Not requested |
| T-36 | Cameras and app windows | BLOCKED | Listed six sources. Camera or app-window playback needs permission (Jerry). Screens reported its screen-recording access as denied. | Not requested |
| T-37 | NDI | BLOCKED | Screens found an installed NDI runtime at /usr/local/lib/libndi.dylib and listed no NDI outputs. The bundled-SDK and receiver test needs NDI SDK and a receiver. | Not requested |
| T-38 | SDI | BLOCKED | No devices, driver or built-in SDI output. Needs Blackmagic SDK and card. | Not requested |
| T-39 | Canvases | PASS | Main showed the red/green/yellow half of Big loop, Live Stream the blue/magenta/cyan half, and Stage the full pattern. Deleted the canvas and cleared media. | Not requested |
| T-40 | Screen shaping | PASS | On the bright test pattern, Live Stream alone showed rounded corners and a darkening right edge. Reset the shape. VISUAL-UNCHECKED (requested PNG). | `T-40` — no PNG |
| T-41 | Test patterns | PASS | Saw all eight patterns replace the Main preview in sequence. Off restored the song slide. VISUAL-UNCHECKED (requested PNG). | `T-41a`, `T-41b` — no PNG |
| T-42 | Per-display transitions | PASS | Observed Stage show “Welcome home” while Main and Live Stream still showed the previous lyrics, then dissolved. Restored inherited transitions. | Not requested |
| T-43 | Lower thirds | PASS | Round 2 (Claude): the lower third became Live Stream's theme for song and scripture only, with words only during songs. | No capture attempted |
| T-44 | Extra stream destinations | BLOCKED | Listed destinations. Adding one with a key needs Jerry. Actual streaming needs a stream server. | Not requested |
| T-45 | MIDI | BLOCKED | Found the virtual IAC Driver Bus 1 as a MIDI source and destination. Testing physical input or output needs a MIDI device. | Not requested |
| T-46 | Network control | PASS | TCP moved Welcome 1 → 2, HTTP moved 2 → 1 and the text command moved 1 → 2. Remote access stayed off. Disabled both listeners. | Not requested |
| T-47 | ProPresenter-compatible API | PASS | Version and current/next-slide endpoints returned JSON in 0.003 s and 0.004 s. Screens responded to the command to turn the listener off. | Not requested |
| T-48 | Following ProPresenter | BLOCKED | Needs Jerry to run ProPresenter with Network turned on. | Not requested |
| T-49 | Commands to other equipment | PASS | The loopback listener received `/screens/test` in the OSC packet and `Screens T-49` in a separate UDP packet. Closed the listener. | Not requested |
| T-50 | Director | BLOCKED | Read band settings and status. Following a guide track, singer or MIDI markers needs band audio/MIDI. | Not requested |
| T-51 | Song timing | PASS | Round 2 (Claude): run as written, the recorder started with the song's first slide; an empty stop explains why. | No capture attempted |
| T-52 | Imports | PASS | Test song had Verse 1 with G and C chords. The Word document produced three matching text slides and Sunrise produced one image slide. Removed all three presentations. | Not requested |
| T-53 | PraiseCharts | BLOCKED | Needs Jerry and PraiseCharts developer access. | Not requested |
| T-54 | Planning Center songs | BLOCKED | Needs Jerry and a Planning Center account. | Not requested |
| T-55 | Graphics | BLOCKED | Created and played Hope Rising and Violet aurora on all three outputs. OpenAI, Gemini, Grok and Meta each reported no key. Provider generation needs Jerry and an API key. | Not requested |
| T-56 | Changes and batches | PASS | Round 2 (Claude): automated check: one undo takes back a whole batch after 70 earlier edits. | No capture attempted |
| T-57 | Crash protection | PASS | Crash protection was running. Screens reopened itself after the forced quit. Shared playback and all three individual displays returned to welcome-2 with the slide layer active. | Not requested |
| T-58 | Freeze log | PASS | Returned a list containing one freeze report. | Not requested |
| T-59 | Backups | PASS | Automatic backups were enabled. The S-3 manual backup was listed with its original ID and size. | Not requested |
| T-60 | Library folders and placeholders | PASS | The saved-presentation list was empty, so I saved a test copy of Amazing Grace. It replaced the Sermon placeholder in the same eighth slot. SKIPPED move_library and open_library as directed. | Not requested |
| C-1 | Backup restored | PASS | Restored `2026-12-02 14.51.04`. The entire get_service response matched S-5. Welcome read “Welcome home” with no formatting spans. | Not requested |
| C-2 | Listeners off | PASS | All six network listeners reported disabled, and remote control from other computers was off. | Not requested |
| C-3 | Test files removed | PASS | Verified the scratch folder and both T-05 video copies were absent. The T-06 export had already been deleted. | Not requested |
| C-4 | Displays cleared | BLOCKED | All three display cards read CLEAR. Every output snapshot had zero active layers. Only the final screenshot was blocked. The helper returned `could not create image from display` again during the documentation check. VISUAL-UNCHECKED (requested PNG). | `C-4` — no PNG |

## Problems found

Tester: add one entry per FAIL here, in the form shown under "How to report".

The screenshot helper returned `could not create image from display` for each attempt listed in Results. Its output folder was empty at the documentation check. `VISUAL-UNCHECKED (requested PNG)` refers to the missing file. Each row describes what was checked in the running app or through its commands.

### T-04: The open Media bin keeps showing a moved video as available
- Steps: With Service media open, ran `mv "/tmp/screens-test/folder/Big loop.mp4" "/tmp/screens-test/Big loop moved.mp4"` and `check_media {}`. Inspected and right-clicked Big loop before relinking it. Ran the commands below, running `mv "/tmp/screens-test/Big loop moved.mp4" "/tmp/screens-test/folder/Big loop.mp4"` before the final relink.
- Expected: The card should show a red triangle, a missing-file tooltip and Find Moved Video….
- What happened: The thumbnail kept its chain badge. The card’s accessibility help read “Play Big loop on All Displays”. The menu offered “Show in Finder” and omitted “Find Moved Video…”. There was no app error dialog.
- Command answer:
  - `check_media {}` → `{"problems":[{"path":"/private/tmp/screens-test/folder/Big loop.mp4","kind":"missing_video","fix":"relink_media with its new path","id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","name":"Big loop"}],"ok":false}`
  - `relink_media {"media_id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","path":"/tmp/screens-test/Big loop moved.mp4"}` → `{"ok":true}`
  - `list_media {"query":"Big loop"}` → `{"media":[{"name":"Big loop","available":true,"path":"/tmp/screens-test/Big loop moved.mp4","byte_count":100515750,"mimeType":"video/mp4","id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","linked":true}]}`
  - `play_service_media {"media_id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4"}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `clear_service_layers {"channels":["media"]}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `relink_media {"media_id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","path":"/tmp/screens-test/folder/Big loop.mp4"}` → `{"ok":true}`
- Screenshot: `build/test-screenshots/T-04.png` — attempted with `--screenshot`. The helper returned `could not create image from display`. No PNG was saved.

### T-07: The selected word shows different colors in the Text field and on the canvas
- Steps: Ran the first three commands below. In the Format inspector, double-clicked “home” and ran `get_slide_editor {}`. Clicked Bold, Color `#FFD60A`, Larger once (125%) and Highlight `#30D158`. Attempted T-07a. With the word selected, pressed Command-I and Command-U, then attempted T-07b. Chose Format › Strikethrough, then Clear Formatting. Clicked once in the field and reopened Format.
- Expected: With “home” selected, both the canvas and the Text field show it bold, yellow, larger and highlighted.
- What happened: The canvas showed large, bold yellow text on green. The same selected word in the field appeared large, bold and white on blue-gray. The selection tint covered the field colors. The unselected field colors were not independently checked. Bold showed On. The italic, underline and strikethrough controls turned on, Clear Formatting reset them, and the five Format menu commands were dimmed with the selection collapsed. Screens showed no app error.
- Command answer: The four command replies are below. The native clicks and keystrokes returned no JSON.
  - `select_slide {"slide_id":"welcome-1"}` → `{"item_id":"welcome","slide_id":"welcome-1"}`
  - `open_workspace_view {"view":"edit"}` → `{"layout":"wide","media_open":true,"sidebar_tab":"service","theme_browser_scope":"slide","clock":"2:57:44 PM","library_query":"","top_bar":"editor","visible_panels":["service","slides","media"],"expanded_look_theme_outputs":[],"editor_display_panel_visible":false,"view":"edit","theme_browser_open":false,"top_bar_visible":true,"service_sidebar_visible":false,"library_scope":"services","panel":"slides"}`
  - `set_slide_editor {"inspector":"Format","object_id":"welcome-1-text"}` → `{"previewing":false,"arranging":false,"inspector":"Format","font_browser_open":false,"font_query":"","slide_id":"welcome-1","object_id":"welcome-1-text","preview_duration":0.6,"object_ids":[],"text_start":0,"text_length":0}`
  - `get_slide_editor {}` → `{"object_ids":[],"preview_duration":0.6,"slide_id":"welcome-1","object_id":"welcome-1-text","text_start":8,"selected_text":"home","font_browser_open":false,"text_length":4,"previewing":false,"inspector":"Format","arranging":false,"font_query":""}`
- Screenshot: `build/test-screenshots/T-07a.png`, `build/test-screenshots/T-07b.png` — attempted with `--screenshot`. The helper returned `could not create image from display`. No PNG was saved.

### T-11: Opening the macro editor from Song tools leaves its drawer hidden
- Steps: Leave the Song tools page open after T-10. Run the commands below through `python3 Tests/Manual/screens.py`. Inspect the window after `get_screen_choices {}`. Click Done on Song tools to return to Run, finish the composer, run the macro, then click Add step, select Wait and click Cancel. Finally try the nonexistent list.
- Expected: The operator can see the populated composer in the drawer before adding the step.
- What happened: The Controls button turned blue, but the Song page stayed on screen with no drawer. The composer appeared only after clicking Done on the Song page. The macro showed its text on all three previews. Cancelling Wait left one step. The invalid-list error was `ERROR: Name a step list that exists, such as macro:ID or slide:ID.`.
- Command answer:
  - `create_macro {"name":"Test macro"}` → `{"macro_id":"978C28A8-FAD7-427B-A042-D596B70C13E9"}`
  - `open_show_editor {"kind":"macro","id":"978C28A8-FAD7-427B-A042-D596B70C13E9"}` → `{"message_values":{},"coming_up_open":false,"editor_kind":"macro","show_mode":false,"drawer_open":true,"editor_id":"978C28A8-FAD7-427B-A042-D596B70C13E9","tab":"macros","expanded_display_settings":[]}`
  - `open_step_composer {"list":"macro:978C28A8-FAD7-427B-A042-D596B70C13E9","command":"show_text_slide"}` → `{"song_tools":{"arrangement_name":"Late service","find_words":"grace","slide_id":"amazing-grace-2","nashville":true},"service_times_open":false,"lists":{},"exit_code_prompt_open":false,"step_composer":{"values":{},"list":"macro:978C28A8-FAD7-427B-A042-D596B70C13E9","custom_text":"{}","command":"show_text_slide"},"canvas_display_ids":[],"fields":{"library":{"palette":"midnight"},"control":{"test_command":"next"}},"selected_message_id":"A4B62674-A7F2-49C1-9520-6B1FB6A3D0FC","notices":{}}`
  - `set_step_composer {"values":{"text":"From the composer"}}` → `{"song_tools":{"arrangement_name":"Late service","find_words":"grace","slide_id":"amazing-grace-2","nashville":true},"exit_code_prompt_open":false,"canvas_display_ids":[],"fields":{"library":{"palette":"midnight"},"control":{"test_command":"next"}},"service_times_open":false,"notices":{},"selected_message_id":"A4B62674-A7F2-49C1-9520-6B1FB6A3D0FC","step_composer":{"list":"macro:978C28A8-FAD7-427B-A042-D596B70C13E9","values":{"text":"From the composer"},"custom_text":"{}","command":"show_text_slide"},"lists":{}}`
  - `get_screen_choices {}` → `{"song_tools":{"find_words":"grace","nashville":true,"arrangement_name":"Late service","slide_id":"amazing-grace-2"},"service_times_open":false,"lists":{},"exit_code_prompt_open":false,"step_composer":{"command":"show_text_slide","list":"macro:978C28A8-FAD7-427B-A042-D596B70C13E9","custom_text":"{}","values":{"text":"From the composer"}},"canvas_display_ids":[],"fields":{"library":{"palette":"midnight"},"control":{"test_command":"next"}},"selected_message_id":"A4B62674-A7F2-49C1-9520-6B1FB6A3D0FC","notices":{}}`
  - `finish_step_composer {"add":true}` → `{"notices":{},"song_tools":{"arrangement_name":"Late service","slide_id":"amazing-grace-2","nashville":true,"find_words":"grace"},"canvas_display_ids":[],"fields":{"library":{"palette":"midnight"},"control":{"test_command":"next"}},"service_times_open":false,"selected_message_id":"A4B62674-A7F2-49C1-9520-6B1FB6A3D0FC","lists":{},"exit_code_prompt_open":false}`
  - `run_macro {"macro_id":"978C28A8-FAD7-427B-A042-D596B70C13E9"}` → `{"run_id":"57739CF4-9566-4766-825B-3D0C1326153F"}`
  - `open_step_composer {"list":"macro:does-not-exist"}` → `ERROR: Name a step list that exists, such as macro:ID or slide:ID.`
  - `delete_macro {"macro_id":"978C28A8-FAD7-427B-A042-D596B70C13E9"}` → `{"ok":true}`
  - `clear_service_layers {"channels":["slide"]}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `close_show_editor {}` → `{"coming_up_open":false,"expanded_display_settings":[],"tab":"macros","show_mode":false,"message_values":{},"drawer_open":true}`
- Screenshot: `build/test-screenshots/T-11.png` — attempted with `--screenshot`. The helper returned `could not create image from display`. No PNG was saved.

### T-21: Show mode number key opens a macro error
- Steps: Ran the create and run commands below, attempted T-21a and T-21b two seconds apart and read the outputs. Ran `enter_show_mode {}`, pressed `9` in the operator window, then dismissed the alert, left Show mode and deleted the test macro.
- Expected: Pressing 9 should run Test moment again.
- What happened: The title identified Test moment as current. Pressing 9 opened a Screens alert reading “Use asynchronous dispatch for run_macro.” The key produced no command JSON. The command-driven run showed Moment on all three displays, then cleared them.
- Command answer:
  - `create_macro {"name":"Test moment","is_moment":true,"key":9,"actions":[{"command":"show_text_slide","arguments":{"text":"Moment"}},{"command":"wait","arguments":{"seconds":1}},{"command":"clear_service_layers","arguments":{"channels":["slide"]}}]}` → `{"macro_id":"E1F7F608-72D2-4107-81C6-18D00817D736"}`
  - `run_macro {"macro_id":"E1F7F608-72D2-4107-81C6-18D00817D736"}` → `{"run_id":"B6B579C4-1857-47F3-A35B-C65853381A30"}`
  - `list_outputs {}` → `{"outputs":[{"name":"Main Auditorium","screen_number":1,"live":{"itemID":"text-slide","backgroundOnly":false,"takeID":"4C6A36A8-E093-4E49-9EB8-4E3B37070700","itemKind":"song","slide":{"id":"text-slide--3703571118654157583","triggersTheme":false,"label":"Text","theme":"ink","objects":[{"weight":"semibold","color":"#FFFFFF","x":0.5,"animation":"none","id":"text-slide","y":0.5,"z":0,"text":"Moment","width":0.87,"duration":0.5,"font_size":72}]},"itemTitle":"Text"},"id":"main","look":{"theme_overrides":{},"words_only_for_songs":false,"follows_service":true,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"]},"channels":{"active":["slide"]}},{"channels":{"active":["slide"]},"screen_number":2,"look":{"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"theme_overrides":{},"follows_service":true,"words_only_for_songs":false},"id":"stage","live":{"itemKind":"song","itemID":"text-slide","backgroundOnly":false,"takeID":"4C6A36A8-E093-4E49-9EB8-4E3B37070700","slide":{"label":"Text","id":"text-slide--3703571118654157583","triggersTheme":false,"theme":"ink","objects":[{"weight":"semibold","color":"#FFFFFF","x":0.5,"animation":"none","id":"text-slide","y":0.5,"z":0,"text":"Moment","width":0.87,"duration":0.5,"font_size":72}]},"itemTitle":"Text"},"name":"Stage Display"},{"channels":{"active":["slide"]},"screen_number":3,"name":"Live Stream","live":{"itemID":"text-slide","backgroundOnly":false,"takeID":"4C6A36A8-E093-4E49-9EB8-4E3B37070700","itemKind":"song","slide":{"id":"text-slide--3703571118654157583","triggersTheme":false,"label":"Text","theme":"ink","objects":[{"weight":"semibold","color":"#FFFFFF","x":0.5,"animation":"none","id":"text-slide","y":0.5,"z":0,"text":"Moment","width":0.87,"duration":0.5,"font_size":72}]},"itemTitle":"Text"},"id":"F541A2A1-15A4-4FC3-B831-533462D03742","look":{"theme_overrides":{},"words_only_for_songs":false,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"follows_service":true}}]}`
  - `list_outputs {}` → `{"outputs":[{"id":"main","screen_number":1,"look":{"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"words_only_for_songs":false,"theme_overrides":{},"follows_service":true},"channels":{"active":[]},"name":"Main Auditorium"},{"look":{"follows_service":true,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"words_only_for_songs":false,"theme_overrides":{}},"id":"stage","channels":{"active":[]},"screen_number":2,"name":"Stage Display"},{"look":{"words_only_for_songs":false,"theme_overrides":{},"follows_service":true,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"]},"channels":{"active":[]},"name":"Live Stream","id":"F541A2A1-15A4-4FC3-B831-533462D03742","screen_number":3}]}`
  - `get_show_mode_profile {}` → `{"parts":{"editing":"hidden","service_order":"locked","looks":"locked","themes":"hidden","assistant":"hidden","library":"hidden","messages":"open","transitions":"hidden","settings":"hidden","stage":"open","overlays":"open","media":"open","broadcast":"hidden","bible":"open","macros":"open","displays":"hidden","timers":"open"},"has_exit_code":false,"multiview":true}`
  - `enter_show_mode {}` → `{"message_values":{},"tab":"timers","show_mode":true,"coming_up_open":false,"expanded_display_settings":[],"drawer_open":true}`
  - `set_show_mode {"active":false}` → `{"coming_up_open":false,"message_values":{},"expanded_display_settings":[],"tab":"timers","drawer_open":true,"show_mode":false}`
  - `delete_macro {"macro_id":"E1F7F608-72D2-4107-81C6-18D00817D736"}` → `{"ok":true}`
- Screenshot: `build/test-screenshots/T-21a.png`, `build/test-screenshots/T-21b.png` — attempted with `--screenshot`. The helper returned `could not create image from display`. No PNG was saved.

### T-22: The slide action does not reach Stage Display
- Steps: Set the action on welcome-2 and took it live using the inputs below. Read Stage Display immediately, then cleared the action and hid the message. Repeated the same sequence with a one-second wait and read `get_activity_log {"limit":4}`.
- Expected: Stage Display shows “Slide action ran”.
- What happened: The stage channel stayed inactive. The activity log said “Stage message: Slide action ran failed: No display has a stage layout. Choose a display for the stage message.”
- Command answer:
  - `set_slide_actions {"slide_id":"welcome-2","actions":[{"command":"show_stage_message","arguments":{"text":"Slide action ran"}}]}` → `{"ok":true}`
  - `take_service_slide {"slide_id":"welcome-2"}` → `{"slide_id":"welcome-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `get_output_state {"output_id":"stage"}` → `{"output":{"id":"stage","live":{"itemID":"welcome","takeID":"5DDA5096-072A-42E9-897B-DEBE5684FA33","serviceID":"435D8BCA-6611-47F4-9565-46FC2D62253E","itemTitle":"Welcome","slide":{"id":"welcome-2","triggersTheme":false,"label":"Greeting","actions":[{"command":"show_stage_message","arguments":{"text":"Slide action ran"},"id":"244E20E6-8BE7-4037-86B6-798058AA4252"}],"theme":"ember","objects":[{"x":0.5,"color":"#FFFFFF","id":"welcome-2-text","y":0.5,"animation":"none","z":0,"duration":0.5,"text":"We’re glad you’re here.","font_size":72}]},"backgroundOnly":false,"itemKind":"announcement"},"look":{"theme_overrides":{},"follows_service":true,"words_only_for_songs":false,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"]},"channels":{"active":["slide"]},"playback_slide_id":"welcome-2","screen_number":2,"name":"Stage Display"}}`
  - `set_slide_actions {"slide_id":"welcome-2","actions":[]}` → `{"ok":true}`
  - `hide_stage_message {}` → `{"ok":true}`
  - `set_slide_actions {"slide_id":"welcome-2","actions":[{"command":"show_stage_message","arguments":{"text":"Slide action ran"}}]}` → `{"ok":true}`
  - `take_service_slide {"slide_id":"welcome-2"}` → `{"slide_id":"welcome-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `get_output_state {"output_id":"stage"}` → `{"output":{"id":"stage","playback_slide_id":"welcome-2","screen_number":2,"live":{"itemID":"welcome","takeID":"F59FEDEB-A033-4E8A-9789-F6AC81232B67","serviceID":"435D8BCA-6611-47F4-9565-46FC2D62253E","itemTitle":"Welcome","slide":{"id":"welcome-2","triggersTheme":false,"label":"Greeting","actions":[{"command":"show_stage_message","arguments":{"text":"Slide action ran"},"id":"C0F32B21-664F-4506-AD16-B17FDB449C4A"}],"objects":[{"x":0.5,"color":"#FFFFFF","id":"welcome-2-text","y":0.5,"animation":"none","z":0,"duration":0.5,"text":"We’re glad you’re here.","font_size":72}],"theme":"ember"},"backgroundOnly":false,"itemKind":"announcement"},"channels":{"active":["slide"]},"look":{"theme_overrides":{},"words_only_for_songs":false,"follows_service":true,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"]},"name":"Stage Display"}}`
  - `get_activity_log {"limit":4}` → `{"entries":[{"date":"2026-12-02T20:06:39Z","text":"Stage message: Slide action ran failed: No display has a stage layout. Choose a display for the stage message.","source":"slide Greeting","ok":false},{"source":"slide Greeting","text":"Stage message: Slide action ran failed: No display has a stage layout. Choose a display for the stage message.","date":"2026-12-02T20:06:31Z","ok":false},{"date":"2026-12-02T20:05:48Z","ok":true,"source":"assistant","text":"Clear layers on every following display: slide"},{"date":"2026-12-02T20:05:47Z","ok":true,"text":"Show Text Slide","source":"assistant"}]}`
  - `set_slide_actions {"slide_id":"welcome-2","actions":[]}` → `{"ok":true}`
  - `hide_stage_message {}` → `{"ok":true}`
- Screenshot: No PNG was captured for this test during the run.

### T-28: Go to section cannot reach Verse 3 outside the chosen arrangement
- Steps: Ran `list_song_sections {"item_id":"amazing-grace"}`, saved the Verse 1 / Verse 1 order, took its first slide, stepped twice, then requested Verse 3. Then restored the original order and deleted the test arrangement. The commands below include the actual IDs.
- Expected: Verse 1 repeats, then Go to section jumps to the first Verse 3 slide.
- What happened: The live slide IDs went amazing-grace-2 → amazing-grace-3 → amazing-grace-2. The jump returned “ERROR: That section has no slides.” The original service contains Verse 3 slide amazing-grace-6.
- Command answer:
  - `list_song_sections {"item_id":"amazing-grace"}` → `{"play_order":[{"occurrence":1,"slide_id":"amazing-grace-1","label":"Title"},{"occurrence":1,"slide_id":"amazing-grace-2","label":"Verse 1"},{"slide_id":"amazing-grace-3","occurrence":1,"label":"Verse 1"},{"slide_id":"amazing-grace-4","label":"Verse 2","occurrence":1},{"slide_id":"amazing-grace-9","occurrence":1,"label":"Verse 4"},{"occurrence":1,"slide_id":"amazing-grace-5","label":"Verse 2"},{"slide_id":"amazing-grace-6","label":"Verse 3","occurrence":1},{"label":"download","slide_id":"B36A8F23-94DC-459F-BBBC-9CFE42CABC04","occurrence":1},{"label":"Verse 3","occurrence":1,"slide_id":"amazing-grace-7"},{"label":"Verse 4","occurrence":1,"slide_id":"amazing-grace-8"}],"arrangements":[],"sections":[{"id":"CADF0655-2BD3-4BF4-B0A8-F97731874460","name":"Title","color":"#0EA5E9"},{"name":"Verse 1","color":"#3B82F6","id":"AD52E564-F1B0-4C13-B42A-0F8A9C1C1141"},{"color":"#3B82F6","id":"46299362-50A8-4F46-AE39-C1C67498AAAA","name":"Verse 2"},{"name":"Verse 4","color":"#3B82F6","id":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78"},{"color":"#3B82F6","id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","name":"Verse 3"}],"slides":[{"label":"Title","section_id":"CADF0655-2BD3-4BF4-B0A8-F97731874460","slide_id":"amazing-grace-1"},{"slide_id":"amazing-grace-2","label":"Verse 1","section_id":"AD52E564-F1B0-4C13-B42A-0F8A9C1C1141"},{"label":"Verse 1","slide_id":"amazing-grace-3","section_id":"AD52E564-F1B0-4C13-B42A-0F8A9C1C1141"},{"label":"Verse 2","section_id":"46299362-50A8-4F46-AE39-C1C67498AAAA","slide_id":"amazing-grace-4"},{"section_id":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","slide_id":"amazing-grace-9","label":"Verse 4"},{"section_id":"46299362-50A8-4F46-AE39-C1C67498AAAA","slide_id":"amazing-grace-5","label":"Verse 2"},{"section_id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","label":"Verse 3","slide_id":"amazing-grace-6"},{"slide_id":"B36A8F23-94DC-459F-BBBC-9CFE42CABC04","section_id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","label":"download"},{"section_id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","slide_id":"amazing-grace-7","label":"Verse 3"},{"section_id":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","slide_id":"amazing-grace-8","label":"Verse 4"}]}`
  - `save_arrangement {"item_id":"amazing-grace","name":"Test order","sections":["AD52E564-F1B0-4C13-B42A-0F8A9C1C1141","AD52E564-F1B0-4C13-B42A-0F8A9C1C1141"],"choose":true}` → `{"arrangement_id":"4F590ED0-D967-4045-A6F6-42BAB589007B"}`
  - `take_service_slide {"slide_id":"amazing-grace-2"}` → `{"slide_id":"amazing-grace-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `get_service_playback {}` → `{"slide_id":"amazing-grace-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `step_service_playback {"action":"next_slide"}` → `{"slide_id":"amazing-grace-3","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `get_service_playback {}` → `{"slide_id":"amazing-grace-3","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `step_service_playback {"action":"next_slide"}` → `{"slide_id":"amazing-grace-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `get_service_playback {}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"],"slide_id":"amazing-grace-2"}`
  - `go_to_section {"section":"Verse 3","item_id":"amazing-grace"}` → `ERROR: That section has no slides.`
  - `choose_arrangement {"item_id":"amazing-grace","arrangement_id":""}` → `{"ok":true}`
  - `delete_arrangement {"item_id":"amazing-grace","arrangement_id":"4F590ED0-D967-4045-A6F6-42BAB589007B"}` → `{"ok":true}`
- Screenshot: No PNG was captured for this test during the run.

### T-32: The five-second clip loops without a crossfade
- Steps: `link_media {"path":"/tmp/screens-test/folder/Short loop.mp4"}`, then `set_media_adjustments {"media_id":"file-6878e017d9ad27ff632b6453cd401954eacfc4796bdb35a242d1e7b3c7ea7472","zoom":1.5,"brightness":0.2,"rate":2,"soft_loop":true}`, then `play_service_media {"media_id":"file-6878e017d9ad27ff632b6453cd401954eacfc4796bdb35a242d1e7b3c7ea7472"}`. Ran `python3 Tests/Manual/screens.py --screenshot T-32` and inspected the native Main Auditorium preview for 10 seconds.
- Expected: The video plays at 2× speed and 1.5× zoom and crossfades at each restart with soft loop on.
- What happened: The enlarged, brighter pattern moved. Its diagonal line repeatedly snapped back without a blend. Screens displayed no error. The screenshot helper printed `could not create image from display`.
- Command answer: `link_media` returned `{"media_id":"file-6878e017d9ad27ff632b6453cd401954eacfc4796bdb35a242d1e7b3c7ea7472"}`. `set_media_adjustments` returned `{"adjustments":{"soft_loop":true,"offset_x":0,"brightness":0.2,"blur":0,"offset_y":0,"scaling":"fill","contrast":1,"flip_horizontal":false,"saturation":1,"flip_vertical":false,"trim_start":0,"zoom":1.5,"rate":2,"ending":"loop"}}`. `play_service_media` returned `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`.
- Screenshot: `build/test-screenshots/T-32.png` — attempted with `--screenshot`. The helper returned `could not create image from display`. No PNG was saved. The moving preview was inspected live.

### T-43: Welcome keeps the song lower third on Live Stream
- Steps: `create_lower_third {"name":"Test lower third","style":"bar"}`, then `set_output_look {"output_id":"F541A2A1-15A4-4FC3-B831-533462D03742","theme_id":"1E86381E-1B8A-49C1-AC82-D49878E9DCBD","words_only_for_songs":true}`, then `take_service_slide {"slide_id":"amazing-grace-2"}`, then `take_service_slide {"slide_id":"welcome-1"}`. Compared all three previews for both slides. Afterwards ran `reset_output_look {"output_id":"F541A2A1-15A4-4FC3-B831-533462D03742"}`.
- Expected: Live Stream shows song words in a lower third without the song background. Welcome displays its usual centered title and background.
- What happened: Amazing Grace displayed as expected. For Welcome, Main and Stage centered “Welcome home.” Live Stream restored the background but kept the blue line, dark bar and bottom-left title. No error appeared.
- Command answer: `create_lower_third` returned `{"layout_id":"1E86381E-1B8A-49C1-AC82-D49878E9DCBD"}`. `set_output_look` returned `{"look":{"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"follows_service":true,"theme_overrides":{},"words_only_for_songs":true,"theme_id":"1E86381E-1B8A-49C1-AC82-D49878E9DCBD"}}`. `take_service_slide` returned `{"slide_id":"amazing-grace-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`. `take_service_slide` returned `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"],"slide_id":"welcome-1"}`. `reset_output_look` returned `{"look":{"theme_overrides":{},"follows_service":true,"visible_layers":["slide","media","overlay","message","announcement","stage","audio"],"words_only_for_songs":false}}`.
- Screenshot: No PNG was captured for this test during the run. All three previews were inspected live.

### T-51: Selecting the song did not start transport there
- Steps: With welcome-2 live, selected amazing-grace-1 and recorded as below, with about two seconds between Next presses. Cleared timing. Repeated with one extra step, `take_service_slide {"slide_id":"amazing-grace-1"}`, before starting the recorder.
- Expected: Times are saved for the song slides after the two Next presses.
- What happened: The first run advanced through Community announcements and returned an empty JSON object for song timing. No error text appeared. With the song live, the recorder saved cues at 0.037 s and 2.085 s. This isolates a missing precondition in the written test.
- Command answer:
  - `select_slide {"slide_id":"amazing-grace-1"}` → `{"item_id":"amazing-grace","slide_id":"amazing-grace-1"}`
  - `record_song_timing {"action":"start","item_id":"amazing-grace"}` → `{"listening":{"playback":"Off","midi_sections":"Off"},"playing":false,"heard":[],"recording_timing":true}`
  - `step_service_playback {"action":"next_slide"}` → `{"slide_id":"announcements-1","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `step_service_playback {"action":"next_slide"}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"],"slide_id":"announcements-2"}`
  - `record_song_timing {"action":"stop"}` → `{"listening":{"playback":"Off","midi_sections":"Off"},"playing":false,"heard":[],"recording_timing":false}`
  - `get_song_timing {"item_id":"amazing-grace"}` → `{}`
  - `set_song_timing {"item_id":"amazing-grace","cues":[]}` → `{"ok":true}`
  - `select_slide {"slide_id":"amazing-grace-1"}` → `{"item_id":"amazing-grace","slide_id":"amazing-grace-1"}`
  - `take_service_slide {"slide_id":"amazing-grace-1"}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"],"slide_id":"amazing-grace-1"}`
  - `record_song_timing {"action":"start","item_id":"amazing-grace"}` → `{"heard":[],"playing":false,"listening":{"playback":"Off","midi_sections":"Off"},"recording_timing":true}`
  - `step_service_playback {"action":"next_slide"}` → `{"slide_id":"amazing-grace-2","output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"]}`
  - `step_service_playback {"action":"next_slide"}` → `{"output_ids":["main","stage","F541A2A1-15A4-4FC3-B831-533462D03742"],"slide_id":"amazing-grace-3"}`
  - `record_song_timing {"action":"stop"}` → `{"heard":[],"listening":{"playback":"Off","midi_sections":"Off"},"playing":false,"recording_timing":false}`
  - `get_song_timing {"item_id":"amazing-grace"}` → `{"timing":{"cues":[{"time":0.03699994087219238,"occurrence":1,"slide_id":"amazing-grace-2"},{"time":2.084757924079895,"slide_id":"amazing-grace-3","occurrence":1}],"duration":2.438261032104492,"source":"manual"}}`
  - `set_song_timing {"item_id":"amazing-grace","cues":[]}` → `{"ok":true}`
- Screenshot: No PNG was captured for this test during the run.

### T-56: One undo removes only the last command in a two-slide batch
- Steps: Ran `run_commands {"commands":[{"command":"add_slide","arguments":{"item_id":"welcome","label":"Batch 1"}},{"command":"add_slide","arguments":{"item_id":"welcome","label":"Batch 2"}}]}`, then `list_changes {}`, `get_service {}`, `undo {}` and `get_service {}`. Opened Library and checked the Changes list. Added one slide using the native Add slide button and reopened Library to check both authors.
- Expected: Both additions should be one change. One undo should remove both slides.
- What happened: Changes listed two entries. One undo removed Batch 2 and left Batch 1 in Welcome. The Library correctly labeled the manual edit “Operator” and the batch edit “Chatbot”. No error text appeared.
- Command answer: `run_commands` returned `{"results":[{"item_id":"welcome","slide_id":"FAC4769D-F791-4E82-A48F-7710574D37D0"},{"item_id":"welcome","slide_id":"DC1AF65F-E0EC-4118-9BD0-91C618BDDAB1"}]}`. `undo` returned `{"ok":true}`. Both batch additions appeared separately in history. The complete responses for this test, including the service before and after Undo, are recorded below.

  <details>
  <summary>Commands and complete replies in execution order</summary>

  `run_commands {"commands":[{"command":"add_slide","arguments":{"item_id":"welcome","label":"Batch 1"}},{"command":"add_slide","arguments":{"item_id":"welcome","label":"Batch 2"}}]}`

  ```json
  {"results":[{"item_id":"welcome","slide_id":"FAC4769D-F791-4E82-A48F-7710574D37D0"},{"item_id":"welcome","slide_id":"DC1AF65F-E0EC-4118-9BD0-91C618BDDAB1"}]}
  ```

  `list_changes {}`

  ```json
  {
    "changes": [
      {"areas":["service"],"change_id":"1","date":"2026-12-02T20:24:02Z","summary":"Add slide: Batch 2","source":"assistant"},
      {"date":"2026-12-02T20:24:02Z","areas":["service"],"source":"assistant","change_id":"2","summary":"Add slide: Batch 1"},
      {"source":"assistant","change_id":"3","areas":["service"],"date":"2026-12-02T20:23:54Z","summary":"Import media: Violet aurora"},
      {"areas":["service"],"source":"assistant","date":"2026-12-02T20:23:48Z","change_id":"4","summary":"Import media: Hope Rising"},
      {"date":"2026-12-02T20:23:44Z","change_id":"5","summary":"Delete presentation","source":"assistant","areas":["service"]},
      {"areas":["service"],"date":"2026-12-02T20:23:44Z","change_id":"6","summary":"Delete presentation","source":"assistant"},
      {"date":"2026-12-02T20:23:44Z","change_id":"7","summary":"Delete presentation","source":"assistant","areas":["service"]},
      {"date":"2026-12-02T20:23:35Z","summary":"Add presentation","change_id":"8","source":"assistant","areas":["service"]},
      {"date":"2026-12-02T20:23:35Z","summary":"Add presentation","change_id":"9","source":"assistant","areas":["service"]},
      {"source":"assistant","date":"2026-12-02T20:23:35Z","areas":["service"],"change_id":"10","summary":"Add presentation"},
      {"change_id":"11","source":"assistant","date":"2026-12-02T20:23:24Z","areas":["service"],"summary":"Set song timing"},
      {"areas":["service"],"source":"assistant","date":"2026-12-02T20:23:24Z","change_id":"12","summary":"Set song timing"},
      {"source":"assistant","date":"2026-12-02T20:22:50Z","summary":"Set network control","change_id":"13","areas":["show setup"]},
      {"date":"2026-12-02T20:22:44Z","summary":"Set network control","areas":["show setup"],"change_id":"14","source":"assistant"},
      {"source":"assistant","areas":["show setup"],"date":"2026-12-02T20:22:34Z","summary":"Set network control","change_id":"15"},
      {"areas":["show setup"],"date":"2026-12-02T20:22:13Z","source":"assistant","change_id":"16","summary":"Set network control"},
      {"date":"2026-12-02T20:21:14Z","source":"assistant","areas":["themes"],"change_id":"17","summary":"Create lower third: Test lower third"},
      {"date":"2026-12-02T20:21:12Z","areas":["show setup"],"summary":"Set output transitions","change_id":"18","source":"assistant"},
      {"date":"2026-12-02T20:19:20Z","areas":["show setup"],"change_id":"19","source":"assistant","summary":"Set output transitions"},
      {"areas":["show setup"],"change_id":"20","summary":"Set screen shape","date":"2026-12-02T20:17:51Z","source":"assistant"},
      {"change_id":"21","summary":"Set screen shape","areas":["show setup"],"date":"2026-12-02T20:17:26Z","source":"assistant"},
      {"summary":"Delete canvas","source":"assistant","change_id":"22","areas":["show setup"],"date":"2026-12-02T20:17:20Z"},
      {"change_id":"23","summary":"Create canvas: Test canvas","date":"2026-12-02T20:16:59Z","areas":["show setup"],"source":"assistant"},
      {"date":"2026-12-02T20:15:05Z","source":"assistant","change_id":"24","summary":"Set audio routing","areas":["show setup"]},
      {"date":"2026-12-02T20:15:01Z","change_id":"25","source":"assistant","areas":["show setup"],"summary":"Set audio routing"},
      {"summary":"Remove music tracks","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:14:51Z","change_id":"26"},
      {"date":"2026-12-02T20:14:49Z","summary":"Delete music playlist","source":"assistant","change_id":"27","areas":["show setup"]},
      {"date":"2026-12-02T20:14:26Z","summary":"Create music playlist: Test music","source":"assistant","areas":["show setup"],"change_id":"28"},
      {"date":"2026-12-02T20:14:24Z","change_id":"29","areas":["show setup"],"source":"assistant","summary":"Register music tracks"},
      {"date":"2026-12-02T20:12:22Z","source":"assistant","areas":["service"],"change_id":"30","summary":"Set media adjustments"},
      {"change_id":"31","summary":"Set slide notes","areas":["service"],"date":"2026-12-02T20:12:07Z","source":"assistant"},
      {"date":"2026-12-02T20:12:07Z","summary":"Delete presentation theme","change_id":"32","source":"assistant","areas":["themes"]},
      {"date":"2026-12-02T20:11:54Z","summary":"Create stage layout: T-31 speaker notes","change_id":"33","source":"assistant","areas":["themes"]},
      {"summary":"Set slide notes","date":"2026-12-02T20:11:54Z","source":"assistant","change_id":"34","areas":["service"]},
      {"source":"assistant","areas":["themes"],"summary":"Delete presentation theme","date":"2026-12-02T20:11:20Z","change_id":"35"},
      {"areas":["themes"],"change_id":"36","summary":"Delete presentation theme","source":"assistant","date":"2026-12-02T20:11:20Z"},
      {"change_id":"37","summary":"Delete presentation theme","source":"assistant","date":"2026-12-02T20:11:19Z","areas":["themes"]},
      {"source":"assistant","date":"2026-12-02T20:11:19Z","summary":"Delete presentation theme","change_id":"38","areas":["themes"]},
      {"source":"assistant","summary":"Create stage layout: Test multiview T-31","change_id":"39","areas":["themes"],"date":"2026-12-02T20:11:13Z"},
      {"date":"2026-12-02T20:11:07Z","change_id":"40","source":"assistant","summary":"Create stage layout: Test lyrics T-31","areas":["themes"]},
      {"date":"2026-12-02T20:11:00Z","areas":["themes"],"source":"assistant","change_id":"41","summary":"Create stage layout: Test speaker T-31"},
      {"source":"assistant","summary":"Create stage layout: Test band T-31","change_id":"42","date":"2026-12-02T20:10:54Z","areas":["themes"]},
      {"source":"assistant","areas":["service"],"date":"2026-12-02T20:10:27Z","summary":"Set slide builds","change_id":"43"},
      {"date":"2026-12-02T20:10:17Z","change_id":"44","source":"assistant","areas":["service"],"summary":"Build slide points"},
      {"summary":"Create stage layout: Test band","areas":["themes"],"source":"assistant","date":"2026-12-02T20:09:50Z","change_id":"45"},
      {"source":"assistant","change_id":"46","summary":"Delete arrangement","date":"2026-12-02T20:09:39Z","areas":["service"]},
      {"date":"2026-12-02T20:09:39Z","summary":"Choose arrangement","source":"assistant","change_id":"47","areas":["service"]},
      {"areas":["service"],"date":"2026-12-02T20:09:38Z","summary":"Save arrangement: Test order","source":"assistant","change_id":"48"},
      {"date":"2026-12-02T20:09:25Z","summary":"Delete timer","source":"assistant","change_id":"49","areas":["show setup"]},
      {"change_id":"50","summary":"Create timer: Test timer","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:08:23Z"},
      {"source":"assistant","date":"2026-12-02T20:08:06Z","areas":["show setup"],"change_id":"51","summary":"Set show mode profile"},
      {"change_id":"52","summary":"Set show mode profile","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:08:05Z"},
      {"source":"assistant","change_id":"53","summary":"Set logo","areas":["show setup"],"date":"2026-12-02T20:07:54Z"},
      {"source":"assistant","summary":"Delete overlay","areas":["show setup"],"change_id":"54","date":"2026-12-02T20:07:35Z"},
      {"areas":["themes","show setup"],"summary":"Create overlay: Test banner","date":"2026-12-02T20:07:31Z","change_id":"55","source":"assistant"},
      {"change_id":"56","source":"assistant","date":"2026-12-02T20:07:14Z","summary":"Delete overlay","areas":["show setup"]},
      {"source":"assistant","date":"2026-12-02T20:07:09Z","areas":["themes","show setup"],"change_id":"57","summary":"Create overlay: Test banner"},
      {"date":"2026-12-02T20:07:06Z","source":"assistant","change_id":"58","summary":"Delete message","areas":["show setup"]},
      {"source":"assistant","summary":"Create message: Test page","change_id":"59","areas":["show setup"],"date":"2026-12-02T20:06:53Z"},
      {"summary":"Set slide actions","areas":["service"],"change_id":"60","source":"assistant","date":"2026-12-02T20:06:40Z"},
      {"change_id":"61","source":"assistant","areas":["service"],"summary":"Set slide actions","date":"2026-12-02T20:06:38Z"},
      {"change_id":"62","source":"assistant","date":"2026-12-02T20:06:31Z","summary":"Set slide actions","areas":["service"]},
      {"date":"2026-12-02T20:06:30Z","summary":"Set slide actions","source":"assistant","change_id":"63","areas":["service"]},
      {"date":"2026-12-02T20:06:27Z","areas":["show setup"],"change_id":"64","summary":"Delete macro","source":"assistant"}
    ],
    "undone": []
  }
  ```

  `get_service {}`

  ```json
  {
    "service": {
      "title": "Sunday Worship",
      "media": [
        {"mimeType":"image/png","name":"download","linked":false,"byte_count":1640865,"id":"photo-cd72ed1220ec8ccfa7f375e3c2756c81c62d36b71ab1febf8a65bf7025b7c8b4","available":true},
        {"linked":false,"available":true,"mimeType":"image/png","name":"Communion Sunday","id":"photo-af1ca3b0aedd798988ce4088b99a92eaf0b168662fabcc3e8ac2a3936aea2ed7","byte_count":2118411},
        {"name":"Hope Rising","byte_count":130048,"mimeType":"image/jpeg","linked":false,"available":true,"id":"photo-c3d7c918f23c6fe38d505036aace0fecf2900b2a725484acfae03cf66468603d"},
        {"byte_count":848072,"available":true,"mimeType":"video/mp4","linked":false,"id":"photo-e79f6f052ff3a063ea8e119be624c40c153066deb4641d5141a455aa0f6f12d0","name":"Ocean aurora"},
        {"linked":false,"id":"photo-435eb688099bff7358915072ba158fab071b25635c159fa07883a6bff3da294e","available":true,"mimeType":"image/jpeg","name":"Sunrise","byte_count":15525},
        {"id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","linked":true,"name":"Big loop","byte_count":100515750,"available":true,"path":"/Users/jerryseigle/Documents/Screens/Videos/Big loop.mp4","mimeType":"video/mp4"},
        {
          "id": "file-6878e017d9ad27ff632b6453cd401954eacfc4796bdb35a242d1e7b3c7ea7472",
          "byte_count": 2542506,
          "available": true,
          "adjustments": {"offset_y":0,"rate":2,"saturation":1,"offset_x":0,"scaling":"fill","blur":0,"soft_loop":true,"flip_vertical":false,"trim_start":0,"ending":"loop","zoom":1.5,"flip_horizontal":false,"brightness":0.2,"contrast":1},
          "mimeType": "video/mp4",
          "name": "Short loop",
          "path": "/Users/jerryseigle/Documents/Screens/Videos/Short loop.mp4",
          "linked": true
        },
        {"id":"photo-8d5bd000ac5e3bd14af56253d2b0e90cf9acdd42ac4f62364e3776e1226a677b","byte_count":124605,"mimeType":"image/jpeg","linked":false,"available":true,"name":"Hope Rising"},
        {"id":"photo-6fb31b4a194478103b82784cc6e978e6d2d82b78f711445c266bf83c1c80acc5","name":"Violet aurora","available":true,"mimeType":"video/mp4","byte_count":1897527,"linked":false}
      ],
      "id": "435D8BCA-6611-47F4-9565-46FC2D62253E",
      "items": [
        {
          "loopsSlides": false,
          "slides": [
            {"id":"welcome-1","triggersTheme":true,"label":"Welcome","objects":[{"x":0.5,"color":"#FFFFFF","id":"welcome-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Welcome home","font_size":72}],"theme":"ember"},
            {"id":"welcome-2","triggersTheme":false,"label":"Greeting","objects":[{"x":0.5,"color":"#FFFFFF","id":"welcome-2-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"We’re glad you’re here.","font_size":72}],"theme":"ember"},
            {"id":"FAC4769D-F791-4E82-A48F-7710574D37D0","triggersTheme":false,"label":"Batch 1","objects":[],"theme":"aurora"},
            {"id":"DC1AF65F-E0EC-4118-9BD0-91C618BDDAB1","triggersTheme":false,"label":"Batch 2","objects":[],"theme":"aurora"}
          ],
          "title": "Welcome",
          "section": "Gathering",
          "kind": "announcement",
          "id": "welcome"
        },
        {
          "slides": [
            {"id":"announcements-1","triggersTheme":true,"label":"Community","objects":[{"x":0.5,"color":"#FFFFFF","id":"announcements-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"This week in our community","font_size":72}],"theme":"dusk"},
            {"id":"announcements-2","triggersTheme":false,"label":"Invitation","objects":[{"x":0.5,"color":"#FFFFFF","id":"announcements-2-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Join us after the service","font_size":72}],"theme":"dusk"}
          ],
          "announcementMode": "include",
          "loopsSlides": false,
          "id": "announcements",
          "title": "Community announcements",
          "section": "Gathering",
          "kind": "announcement"
        },
        {
          "arrangements": [],
          "slides": [
            {
              "id": "amazing-grace-1",
              "triggersTheme": true,
              "label": "Title",
              "groupID": "CADF0655-2BD3-4BF4-B0A8-F97731874460",
              "objects": [{"x":0.5206842038582976,"color":"#FFFFFF","height":0.2749673813319697,"id":"amazing-grace-1-text","animation":"none","width":0.6838628829152961,"y":0.5561358017387406,"duration":0.5,"text":"Amazing Grace","z":1,"font_size":72},{"id":"0F990B23-9D98-49C9-AE30-E46FFF47775D","x":0.2005196575531213,"width":0.32,"y":0.3121508662564767,"z":2,"color":"#FFFFFF","animation":"none","text":"","height":0.32,"duration":0.5,"kind":"web","font_size":72}],
              "theme": "aurora"
            },
            {
              "chords": "[G]Amazing grace! how [C]sweet the [G]sound,\nThat saved a [D]wretch like [G]me!",
              "triggersTheme": true,
              "id": "amazing-grace-2",
              "groupID": "AD52E564-F1B0-4C13-B42A-0F8A9C1C1141",
              "label": "Verse 1",
              "theme": "ember",
              "objects": [{"x":0.5042235494880546,"color":"#FFFFFF","id":"amazing-grace-2-text","animation":"none","y":0.48761732081911263,"z":0,"duration":0.5,"text":"Amazing grace! how sweet the sound,\nThat saved a wretch like me!","font_size":72}]
            },
            {
              "id": "amazing-grace-3",
              "triggersTheme": true,
              "label": "Verse 1",
              "groupID": "AD52E564-F1B0-4C13-B42A-0F8A9C1C1141",
              "objects": [{"x":0.5,"color":"#FFFFFF","height":0.14,"id":"amazing-grace-3-text-point-1","animation":"rise","y":0.43,"z":0,"duration":0.5,"text":"I once was lost, but now am found,","font_size":72},{"x":0.5,"color":"#FFFFFF","height":0.14,"id":"amazing-grace-3-text-point-2","animation":"rise","y":0.5700000000000001,"z":0,"duration":0.5,"text":"Was blind, but now I see.","font_size":72}],
              "theme": "aurora"
            },
            {"id":"amazing-grace-4","triggersTheme":true,"label":"Verse 2","groupID":"46299362-50A8-4F46-AE39-C1C67498AAAA","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-4-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"’Twas grace that taught my heart to fear,\nAnd grace my fears relieved.","font_size":72}],"theme":"ember"},
            {"id":"amazing-grace-9","triggersTheme":false,"label":"Verse 4","groupID":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-9-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"He will my shield and portion be,\nAs long as life endures.","font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-5","triggersTheme":true,"label":"Verse 2","groupID":"46299362-50A8-4F46-AE39-C1C67498AAAA","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-5-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"How precious did that grace appear\nThe hour I first believed!","font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-6","triggersTheme":false,"label":"Verse 3","groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-6-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Through many dangers, toils and snares,\nI have already come.","font_size":72}],"theme":"aurora"},
            {"triggersTheme":true,"id":"B36A8F23-94DC-459F-BBBC-9CFE42CABC04","groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","label":"download","backgroundMediaID":"photo-cd72ed1220ec8ccfa7f375e3c2756c81c62d36b71ab1febf8a65bf7025b7c8b4","objects":[],"theme":"ink"},
            {"id":"amazing-grace-7","triggersTheme":false,"label":"Verse 3","groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-7-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"’Tis grace hath brought me safe thus far,\nAnd grace will lead me home.","font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-8","triggersTheme":false,"label":"Verse 4","groupID":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","objects":[{"x":0.5,"color":"#FFFFFF","id":"amazing-grace-8-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"The Lord has promised good to me,\nHis word my hope secures.","font_size":72}],"theme":"aurora"}
          ],
          "sections": [{"name":"Title","id":"CADF0655-2BD3-4BF4-B0A8-F97731874460","color":"#0EA5E9"},{"name":"Verse 1","id":"AD52E564-F1B0-4C13-B42A-0F8A9C1C1141","color":"#3B82F6"},{"name":"Verse 2","id":"46299362-50A8-4F46-AE39-C1C67498AAAA","color":"#3B82F6"},{"name":"Verse 4","id":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","color":"#3B82F6"},{"name":"Verse 3","id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","color":"#3B82F6"}],
          "id": "amazing-grace",
          "loopsSlides": false,
          "title": "Amazing Grace",
          "section": "Worship",
          "playingKey": "A",
          "kind": "song",
          "chartKey": "G"
        },
        {
          "loopsSlides": false,
          "slides": [
            {"id":"vision-1","triggersTheme":true,"label":"Verse 1","objects":[{"x":0.5,"color":"#FFFFFF","id":"vision-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Be Thou my vision, O Lord of my heart;\nNaught be all else to me, save that Thou art.","font_size":72}],"theme":"forest"},
            {"id":"vision-2","triggersTheme":false,"label":"Verse 1","objects":[{"x":0.5,"color":"#FFFFFF","id":"vision-2-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Thou my best thought, by day or by night,\nWaking or sleeping, Thy presence my light.","font_size":72}],"theme":"forest"}
          ],
          "title": "Be Thou My Vision",
          "section": "Worship",
          "kind": "song",
          "id": "vision"
        },
        {
          "loopsSlides": false,
          "slides": [
            {"id":"psalm-23-1","triggersTheme":true,"label":"Psalm 23:1 · KJV","objects":[{"x":0.5,"color":"#FFFFFF","id":"psalm-23-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"The LORD is my shepherd;\nI shall not want.","font_size":72}],"theme":"ocean"},
            {"id":"psalm-23-2","triggersTheme":false,"label":"Psalm 23:2 · KJV","objects":[{"x":0.5,"color":"#FFFFFF","id":"psalm-23-2-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"He maketh me to lie down in green pastures:\nhe leadeth me beside the still waters.","font_size":72}],"theme":"ocean"},
            {"id":"psalm-23-3","triggersTheme":false,"label":"Psalm 23:3 · KJV","objects":[{"x":0.5,"color":"#FFFFFF","id":"psalm-23-3-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"He restoreth my soul:\nhe leadeth me in the paths of righteousness for his name’s sake.","font_size":72}],"theme":"ocean"}
          ],
          "title": "Psalm 23",
          "section": "Word",
          "kind": "scripture",
          "id": "psalm-23"
        },
        {
          "loopsSlides": false,
          "slides": [
            {"id":"still-waters-1","triggersTheme":true,"label":"Title","objects":[{"x":0.5,"color":"#FFFFFF","id":"still-waters-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Beside Still Waters","font_size":72}],"theme":"dusk"},
            {"id":"still-waters-2","triggersTheme":false,"label":"Reflection","objects":[{"x":0.5,"color":"#FFFFFF","id":"still-waters-2-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"Where do you find rest?","font_size":72}],"theme":"dusk"}
          ],
          "title": "Beside Still Waters",
          "section": "Word",
          "kind": "message",
          "id": "still-waters"
        },
        {"loopsSlides":false,"slides":[{"id":"benediction-1","triggersTheme":true,"label":"Numbers 6:24 · KJV","objects":[{"x":0.5,"color":"#FFFFFF","id":"benediction-1-text","animation":"none","y":0.5,"z":0,"duration":0.5,"text":"The LORD bless thee, and keep thee.","font_size":72}],"theme":"ink"}],"title":"Benediction","section":"Sending","kind":"scripture","id":"benediction"}
      ],
      "version": 1
    }
  }
  ```

  `undo {}`

  ```json
  {"ok":true}
  ```

  `get_service {}`

  ```json
  {
    "service": {
      "title": "Sunday Worship",
      "items": [
        {
          "loopsSlides": false,
          "id": "welcome",
          "title": "Welcome",
          "section": "Gathering",
          "kind": "announcement",
          "slides": [
            {"id":"welcome-1","label":"Welcome","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"welcome-1-text","z":0,"text":"Welcome home","duration":0.5,"font_size":72}],"theme":"ember"},
            {"id":"welcome-2","label":"Greeting","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"welcome-2-text","z":0,"text":"We’re glad you’re here.","duration":0.5,"font_size":72}],"theme":"ember"},
            {"id":"FAC4769D-F791-4E82-A48F-7710574D37D0","label":"Batch 1","triggersTheme":false,"objects":[],"theme":"aurora"}
          ]
        },
        {
          "slides": [
            {"id":"announcements-1","label":"Community","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"announcements-1-text","z":0,"text":"This week in our community","duration":0.5,"font_size":72}],"theme":"dusk"},
            {"id":"announcements-2","label":"Invitation","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"announcements-2-text","z":0,"text":"Join us after the service","duration":0.5,"font_size":72}],"theme":"dusk"}
          ],
          "announcementMode": "include",
          "loopsSlides": false,
          "id": "announcements",
          "section": "Gathering",
          "title": "Community announcements",
          "kind": "announcement"
        },
        {
          "slides": [
            {
              "id": "amazing-grace-1",
              "label": "Title",
              "triggersTheme": true,
              "groupID": "CADF0655-2BD3-4BF4-B0A8-F97731874460",
              "objects": [{"height":0.2749673813319697,"color":"#FFFFFF","x":0.5206842038582976,"y":0.5561358017387406,"animation":"none","id":"amazing-grace-1-text","width":0.6838628829152961,"text":"Amazing Grace","duration":0.5,"z":1,"font_size":72},{"id":"0F990B23-9D98-49C9-AE30-E46FFF47775D","x":0.2005196575531213,"y":0.3121508662564767,"width":0.32,"z":2,"color":"#FFFFFF","animation":"none","text":"","height":0.32,"duration":0.5,"kind":"web","font_size":72}],
              "theme": "aurora"
            },
            {
              "chords": "[G]Amazing grace! how [C]sweet the [G]sound,\nThat saved a [D]wretch like [G]me!",
              "triggersTheme": true,
              "groupID": "AD52E564-F1B0-4C13-B42A-0F8A9C1C1141",
              "id": "amazing-grace-2",
              "theme": "ember",
              "label": "Verse 1",
              "objects": [{"x":0.5042235494880546,"color":"#FFFFFF","y":0.48761732081911263,"animation":"none","id":"amazing-grace-2-text","z":0,"text":"Amazing grace! how sweet the sound,\nThat saved a wretch like me!","duration":0.5,"font_size":72}]
            },
            {
              "id": "amazing-grace-3",
              "label": "Verse 1",
              "triggersTheme": true,
              "groupID": "AD52E564-F1B0-4C13-B42A-0F8A9C1C1141",
              "objects": [{"height":0.14,"color":"#FFFFFF","x":0.5,"y":0.43,"animation":"rise","id":"amazing-grace-3-text-point-1","z":0,"text":"I once was lost, but now am found,","duration":0.5,"font_size":72},{"height":0.14,"color":"#FFFFFF","x":0.5,"y":0.5700000000000001,"animation":"rise","id":"amazing-grace-3-text-point-2","z":0,"text":"Was blind, but now I see.","duration":0.5,"font_size":72}],
              "theme": "aurora"
            },
            {"id":"amazing-grace-4","label":"Verse 2","triggersTheme":true,"groupID":"46299362-50A8-4F46-AE39-C1C67498AAAA","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-4-text","z":0,"text":"’Twas grace that taught my heart to fear,\nAnd grace my fears relieved.","duration":0.5,"font_size":72}],"theme":"ember"},
            {"id":"amazing-grace-9","label":"Verse 4","triggersTheme":false,"groupID":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-9-text","z":0,"text":"He will my shield and portion be,\nAs long as life endures.","duration":0.5,"font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-5","label":"Verse 2","triggersTheme":true,"groupID":"46299362-50A8-4F46-AE39-C1C67498AAAA","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-5-text","z":0,"text":"How precious did that grace appear\nThe hour I first believed!","duration":0.5,"font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-6","label":"Verse 3","triggersTheme":false,"groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-6-text","z":0,"text":"Through many dangers, toils and snares,\nI have already come.","duration":0.5,"font_size":72}],"theme":"aurora"},
            {"triggersTheme":true,"groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","id":"B36A8F23-94DC-459F-BBBC-9CFE42CABC04","theme":"ink","backgroundMediaID":"photo-cd72ed1220ec8ccfa7f375e3c2756c81c62d36b71ab1febf8a65bf7025b7c8b4","objects":[],"label":"download"},
            {"id":"amazing-grace-7","label":"Verse 3","triggersTheme":false,"groupID":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-7-text","z":0,"text":"’Tis grace hath brought me safe thus far,\nAnd grace will lead me home.","duration":0.5,"font_size":72}],"theme":"aurora"},
            {"id":"amazing-grace-8","label":"Verse 4","triggersTheme":false,"groupID":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"amazing-grace-8-text","z":0,"text":"The Lord has promised good to me,\nHis word my hope secures.","duration":0.5,"font_size":72}],"theme":"aurora"}
          ],
          "arrangements": [],
          "loopsSlides": false,
          "sections": [{"id":"CADF0655-2BD3-4BF4-B0A8-F97731874460","color":"#0EA5E9","name":"Title"},{"id":"AD52E564-F1B0-4C13-B42A-0F8A9C1C1141","color":"#3B82F6","name":"Verse 1"},{"id":"46299362-50A8-4F46-AE39-C1C67498AAAA","color":"#3B82F6","name":"Verse 2"},{"id":"7698F1C7-A4AD-48F1-BEE5-E4CC91101E78","color":"#3B82F6","name":"Verse 4"},{"id":"14E7916E-1B8D-4BD5-BF24-D1D6A2DB39F7","color":"#3B82F6","name":"Verse 3"}],
          "id": "amazing-grace",
          "section": "Worship",
          "title": "Amazing Grace",
          "playingKey": "A",
          "kind": "song",
          "chartKey": "G"
        },
        {
          "loopsSlides": false,
          "id": "vision",
          "title": "Be Thou My Vision",
          "section": "Worship",
          "kind": "song",
          "slides": [
            {"id":"vision-1","label":"Verse 1","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"vision-1-text","z":0,"text":"Be Thou my vision, O Lord of my heart;\nNaught be all else to me, save that Thou art.","duration":0.5,"font_size":72}],"theme":"forest"},
            {"id":"vision-2","label":"Verse 1","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"vision-2-text","z":0,"text":"Thou my best thought, by day or by night,\nWaking or sleeping, Thy presence my light.","duration":0.5,"font_size":72}],"theme":"forest"}
          ]
        },
        {
          "loopsSlides": false,
          "id": "psalm-23",
          "title": "Psalm 23",
          "section": "Word",
          "kind": "scripture",
          "slides": [
            {"id":"psalm-23-1","label":"Psalm 23:1 · KJV","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"psalm-23-1-text","z":0,"text":"The LORD is my shepherd;\nI shall not want.","duration":0.5,"font_size":72}],"theme":"ocean"},
            {"id":"psalm-23-2","label":"Psalm 23:2 · KJV","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"psalm-23-2-text","z":0,"text":"He maketh me to lie down in green pastures:\nhe leadeth me beside the still waters.","duration":0.5,"font_size":72}],"theme":"ocean"},
            {"id":"psalm-23-3","label":"Psalm 23:3 · KJV","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"psalm-23-3-text","z":0,"text":"He restoreth my soul:\nhe leadeth me in the paths of righteousness for his name’s sake.","duration":0.5,"font_size":72}],"theme":"ocean"}
          ]
        },
        {
          "loopsSlides": false,
          "id": "still-waters",
          "title": "Beside Still Waters",
          "section": "Word",
          "kind": "message",
          "slides": [
            {"id":"still-waters-1","label":"Title","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"still-waters-1-text","z":0,"text":"Beside Still Waters","duration":0.5,"font_size":72}],"theme":"dusk"},
            {"id":"still-waters-2","label":"Reflection","triggersTheme":false,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"still-waters-2-text","z":0,"text":"Where do you find rest?","duration":0.5,"font_size":72}],"theme":"dusk"}
          ]
        },
        {"loopsSlides":false,"id":"benediction","title":"Benediction","section":"Sending","kind":"scripture","slides":[{"id":"benediction-1","label":"Numbers 6:24 · KJV","triggersTheme":true,"objects":[{"x":0.5,"color":"#FFFFFF","y":0.5,"animation":"none","id":"benediction-1-text","z":0,"text":"The LORD bless thee, and keep thee.","duration":0.5,"font_size":72}],"theme":"ink"}]}
      ],
      "version": 1,
      "id": "435D8BCA-6611-47F4-9565-46FC2D62253E",
      "media": [
        {"name":"download","byte_count":1640865,"id":"photo-cd72ed1220ec8ccfa7f375e3c2756c81c62d36b71ab1febf8a65bf7025b7c8b4","linked":false,"available":true,"mimeType":"image/png"},
        {"id":"photo-af1ca3b0aedd798988ce4088b99a92eaf0b168662fabcc3e8ac2a3936aea2ed7","byte_count":2118411,"available":true,"name":"Communion Sunday","linked":false,"mimeType":"image/png"},
        {"available":true,"name":"Hope Rising","id":"photo-c3d7c918f23c6fe38d505036aace0fecf2900b2a725484acfae03cf66468603d","byte_count":130048,"linked":false,"mimeType":"image/jpeg"},
        {"mimeType":"video/mp4","byte_count":848072,"id":"photo-e79f6f052ff3a063ea8e119be624c40c153066deb4641d5141a455aa0f6f12d0","linked":false,"available":true,"name":"Ocean aurora"},
        {"name":"Sunrise","linked":false,"mimeType":"image/jpeg","byte_count":15525,"id":"photo-435eb688099bff7358915072ba158fab071b25635c159fa07883a6bff3da294e","available":true},
        {"name":"Big loop","path":"/Users/jerryseigle/Documents/Screens/Videos/Big loop.mp4","available":true,"byte_count":100515750,"mimeType":"video/mp4","id":"file-be2faefc37b33f40c9eccd9d7b6a5272c10410a033313c498196a3d0bdd46df4","linked":true},
        {
          "id": "file-6878e017d9ad27ff632b6453cd401954eacfc4796bdb35a242d1e7b3c7ea7472",
          "path": "/Users/jerryseigle/Documents/Screens/Videos/Short loop.mp4",
          "adjustments": {"offset_y":0,"rate":2,"saturation":1,"offset_x":0,"scaling":"fill","blur":0,"soft_loop":true,"flip_vertical":false,"trim_start":0,"ending":"loop","zoom":1.5,"flip_horizontal":false,"brightness":0.2,"contrast":1},
          "byte_count": 2542506,
          "available": true,
          "linked": true,
          "mimeType": "video/mp4",
          "name": "Short loop"
        },
        {"id":"photo-8d5bd000ac5e3bd14af56253d2b0e90cf9acdd42ac4f62364e3776e1226a677b","name":"Hope Rising","mimeType":"image/jpeg","linked":false,"available":true,"byte_count":124605},
        {"linked":false,"mimeType":"video/mp4","byte_count":1897527,"name":"Violet aurora","id":"photo-6fb31b4a194478103b82784cc6e978e6d2d82b78f711445c266bf83c1c80acc5","available":true}
      ]
    }
  }
  ```

  `open_workspace_view {"view":"library"}`

  ```json
  {"service_sidebar_visible":false,"visible_panels":["service","slides","displays"],"media_open":true,"library_query":"","clock":"3:24:04 PM","theme_browser_open":false,"library_scope":"services","view":"library","theme_browser_scope":"slide","layout":"wide","expanded_look_theme_outputs":[],"editor_display_panel_visible":false,"panel":"slides","sidebar_tab":"service","top_bar_visible":true,"top_bar":"live"}
  ```

  `open_workspace_view {"view":"library"}`

  ```json
  {"service_sidebar_visible":false,"media_open":true,"library_query":"","editor_display_panel_visible":false,"layout":"wide","theme_browser_scope":"slide","panel":"slides","top_bar":"live","view":"library","expanded_look_theme_outputs":[],"library_scope":"services","theme_browser_open":false,"top_bar_visible":true,"clock":"3:24:34 PM","visible_panels":["service","slides","displays"],"sidebar_tab":"service"}
  ```

  `list_changes {}`

  ```json
  {
    "changes": [
      {"date":"2026-12-02T20:24:27Z","source":"operator","summary":"Add slide: New slide","change_id":"1","areas":["service"]},
      {"areas":["service"],"summary":"Add slide: Batch 1","date":"2026-12-02T20:24:02Z","change_id":"2","source":"assistant"},
      {"source":"assistant","date":"2026-12-02T20:23:54Z","areas":["service"],"summary":"Import media: Violet aurora","change_id":"3"},
      {"areas":["service"],"summary":"Import media: Hope Rising","change_id":"4","source":"assistant","date":"2026-12-02T20:23:48Z"},
      {"source":"assistant","areas":["service"],"date":"2026-12-02T20:23:44Z","summary":"Delete presentation","change_id":"5"},
      {"summary":"Delete presentation","areas":["service"],"change_id":"6","source":"assistant","date":"2026-12-02T20:23:44Z"},
      {"change_id":"7","source":"assistant","areas":["service"],"summary":"Delete presentation","date":"2026-12-02T20:23:44Z"},
      {"date":"2026-12-02T20:23:35Z","change_id":"8","summary":"Add presentation","areas":["service"],"source":"assistant"},
      {"change_id":"9","summary":"Add presentation","date":"2026-12-02T20:23:35Z","source":"assistant","areas":["service"]},
      {"areas":["service"],"date":"2026-12-02T20:23:35Z","summary":"Add presentation","source":"assistant","change_id":"10"},
      {"change_id":"11","summary":"Set song timing","source":"assistant","date":"2026-12-02T20:23:24Z","areas":["service"]},
      {"change_id":"12","summary":"Set song timing","source":"assistant","areas":["service"],"date":"2026-12-02T20:23:24Z"},
      {"date":"2026-12-02T20:22:50Z","areas":["show setup"],"source":"assistant","change_id":"13","summary":"Set network control"},
      {"date":"2026-12-02T20:22:44Z","areas":["show setup"],"change_id":"14","summary":"Set network control","source":"assistant"},
      {"summary":"Set network control","areas":["show setup"],"change_id":"15","source":"assistant","date":"2026-12-02T20:22:34Z"},
      {"areas":["show setup"],"summary":"Set network control","source":"assistant","date":"2026-12-02T20:22:13Z","change_id":"16"},
      {"summary":"Create lower third: Test lower third","source":"assistant","areas":["themes"],"date":"2026-12-02T20:21:14Z","change_id":"17"},
      {"date":"2026-12-02T20:21:12Z","areas":["show setup"],"summary":"Set output transitions","change_id":"18","source":"assistant"},
      {"date":"2026-12-02T20:19:20Z","areas":["show setup"],"change_id":"19","source":"assistant","summary":"Set output transitions"},
      {"summary":"Set screen shape","change_id":"20","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:17:51Z"},
      {"change_id":"21","summary":"Set screen shape","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:17:26Z"},
      {"areas":["show setup"],"date":"2026-12-02T20:17:20Z","summary":"Delete canvas","change_id":"22","source":"assistant"},
      {"change_id":"23","summary":"Create canvas: Test canvas","areas":["show setup"],"date":"2026-12-02T20:16:59Z","source":"assistant"},
      {"change_id":"24","summary":"Set audio routing","areas":["show setup"],"source":"assistant","date":"2026-12-02T20:15:05Z"},
      {"change_id":"25","summary":"Set audio routing","source":"assistant","date":"2026-12-02T20:15:01Z","areas":["show setup"]},
      {"summary":"Remove music tracks","change_id":"26","source":"assistant","areas":["show setup"],"date":"2026-12-02T20:14:51Z"},
      {"date":"2026-12-02T20:14:49Z","summary":"Delete music playlist","source":"assistant","areas":["show setup"],"change_id":"27"},
      {"areas":["show setup"],"change_id":"28","date":"2026-12-02T20:14:26Z","source":"assistant","summary":"Create music playlist: Test music"},
      {"summary":"Register music tracks","areas":["show setup"],"change_id":"29","source":"assistant","date":"2026-12-02T20:14:24Z"},
      {"areas":["service"],"change_id":"30","summary":"Set media adjustments","source":"assistant","date":"2026-12-02T20:12:22Z"},
      {"areas":["service"],"summary":"Set slide notes","source":"assistant","date":"2026-12-02T20:12:07Z","change_id":"31"},
      {"areas":["themes"],"change_id":"32","date":"2026-12-02T20:12:07Z","summary":"Delete presentation theme","source":"assistant"},
      {"summary":"Create stage layout: T-31 speaker notes","areas":["themes"],"date":"2026-12-02T20:11:54Z","source":"assistant","change_id":"33"},
      {"source":"assistant","date":"2026-12-02T20:11:54Z","summary":"Set slide notes","change_id":"34","areas":["service"]},
      {"date":"2026-12-02T20:11:20Z","source":"assistant","change_id":"35","summary":"Delete presentation theme","areas":["themes"]},
      {"change_id":"36","summary":"Delete presentation theme","source":"assistant","areas":["themes"],"date":"2026-12-02T20:11:20Z"},
      {"change_id":"37","source":"assistant","areas":["themes"],"summary":"Delete presentation theme","date":"2026-12-02T20:11:19Z"},
      {"date":"2026-12-02T20:11:19Z","change_id":"38","summary":"Delete presentation theme","source":"assistant","areas":["themes"]},
      {"change_id":"39","areas":["themes"],"summary":"Create stage layout: Test multiview T-31","date":"2026-12-02T20:11:13Z","source":"assistant"},
      {"change_id":"40","source":"assistant","summary":"Create stage layout: Test lyrics T-31","areas":["themes"],"date":"2026-12-02T20:11:07Z"},
      {"date":"2026-12-02T20:11:00Z","source":"assistant","areas":["themes"],"change_id":"41","summary":"Create stage layout: Test speaker T-31"},
      {"change_id":"42","summary":"Create stage layout: Test band T-31","areas":["themes"],"source":"assistant","date":"2026-12-02T20:10:54Z"},
      {"date":"2026-12-02T20:10:27Z","change_id":"43","summary":"Set slide builds","source":"assistant","areas":["service"]},
      {"change_id":"44","areas":["service"],"source":"assistant","date":"2026-12-02T20:10:17Z","summary":"Build slide points"},
      {"summary":"Create stage layout: Test band","source":"assistant","areas":["themes"],"change_id":"45","date":"2026-12-02T20:09:50Z"},
      {"change_id":"46","summary":"Delete arrangement","areas":["service"],"date":"2026-12-02T20:09:39Z","source":"assistant"},
      {"source":"assistant","areas":["service"],"date":"2026-12-02T20:09:39Z","summary":"Choose arrangement","change_id":"47"},
      {"date":"2026-12-02T20:09:38Z","change_id":"48","summary":"Save arrangement: Test order","source":"assistant","areas":["service"]},
      {"areas":["show setup"],"date":"2026-12-02T20:09:25Z","source":"assistant","summary":"Delete timer","change_id":"49"},
      {"summary":"Create timer: Test timer","areas":["show setup"],"change_id":"50","source":"assistant","date":"2026-12-02T20:08:23Z"},
      {"source":"assistant","areas":["show setup"],"date":"2026-12-02T20:08:06Z","change_id":"51","summary":"Set show mode profile"},
      {"summary":"Set show mode profile","change_id":"52","areas":["show setup"],"date":"2026-12-02T20:08:05Z","source":"assistant"},
      {"date":"2026-12-02T20:07:54Z","change_id":"53","source":"assistant","areas":["show setup"],"summary":"Set logo"},
      {"source":"assistant","date":"2026-12-02T20:07:35Z","summary":"Delete overlay","change_id":"54","areas":["show setup"]},
      {"source":"assistant","areas":["themes","show setup"],"date":"2026-12-02T20:07:31Z","change_id":"55","summary":"Create overlay: Test banner"},
      {"source":"assistant","date":"2026-12-02T20:07:14Z","areas":["show setup"],"change_id":"56","summary":"Delete overlay"},
      {"summary":"Create overlay: Test banner","source":"assistant","areas":["themes","show setup"],"date":"2026-12-02T20:07:09Z","change_id":"57"},
      {"source":"assistant","date":"2026-12-02T20:07:06Z","areas":["show setup"],"change_id":"58","summary":"Delete message"},
      {"source":"assistant","date":"2026-12-02T20:06:53Z","change_id":"59","areas":["show setup"],"summary":"Create message: Test page"},
      {"areas":["service"],"summary":"Set slide actions","change_id":"60","source":"assistant","date":"2026-12-02T20:06:40Z"},
      {"source":"assistant","change_id":"61","summary":"Set slide actions","date":"2026-12-02T20:06:38Z","areas":["service"]},
      {"date":"2026-12-02T20:06:31Z","change_id":"62","summary":"Set slide actions","source":"assistant","areas":["service"]},
      {"areas":["service"],"change_id":"63","summary":"Set slide actions","source":"assistant","date":"2026-12-02T20:06:30Z"},
      {"source":"assistant","areas":["show setup"],"change_id":"64","summary":"Delete macro","date":"2026-12-02T20:06:27Z"}
    ],
    "undone": []
  }
  ```

  </details>

- Screenshot: No PNG was captured for this test during the run.
