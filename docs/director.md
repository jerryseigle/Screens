# Director plan

Status: built on the branch `director` (December 2026), checked with words and prepared answers, and not yet tried with a real voice, camera or AI account. What is left is under [Still to settle](#still-to-settle).

Director listens to the service and runs Screens. A person sings, reads or speaks, and the right thing is on the screens. **Speed comes first**: when two designs do the same job, the faster one wins. All of it is built and released together, not in stages.

## What it does

| Moment | What Director does |
|---|---|
| A song starts | Finds its place in the words and follows. The next slide comes as this one ends, and with Autonomous a little ahead. |
| A section is repeated, skipped or jumped to | Hears which section is being sung and goes there: chorus to bridge, back to verse 1, a vamp as many times as it is sung. |
| "Our scripture reading comes from Genesis 1, verse 2" | Opens the Bible at that passage and shows it, with nobody saying the word Bible. |
| Someone reads a passage | Stays with the reader. It moves to the next verse when they reach it, or when they say "the next verse says". Given a range ("verses 1 through 5"), it follows to the end and stops. |
| The preacher reaches a point | Shows that point's slide when its words are spoken or it is announced ("number one"). |
| "We're about to have altar call" | Goes to that item in the service. |
| A volunteer missed the reference and presses Find Scripture | Finds the verse and selects it, ready for the volunteer to show. |
| "Put the camera on the side screens" | Runs the command, as Ask AI does. |
| A hand circles, or taps the top of the head | Repeats the section, or goes back to the top. |

## Why it can be fast

Nothing waits for a pause, and nothing that can be decided on the computer goes to the internet.

1. **Words arrive while they are spoken.** The listening engine gives words as they come and corrects them as it hears more. Director acts on them right away and does not wait for a sentence to end.
2. **It knows what to expect.** Before anyone speaks, Director has loaded the current song, the next item, the service's titles and points, and the names of the Bible's books. Matching against those takes almost no time.
3. **The next thing is ready.** The likely next slides, the passage being announced ("Genesis…" loads Genesis before the chapter is said) and their media are prepared before they are needed.
4. **Commands run directly.** Screens has a command for everything, so Director never looks at the screen or moves a pointer.
5. **The AI is asked short questions.** With Autonomous it decides everything, so each question is a few words long and answered on the computer, and it is asked what comes next rather than what just happened.

### Speed targets

Measured from the end of the word that decides it to the change on the audience screen. They are goals to test against, not results.

| Action | Goal |
|---|---|
| Next slide in a song or reading | Within 0.2 seconds of the last word. In a steady song, the pace of the words is used to land on it. |
| Jump to another section | Within 1 second of the first words that belong only to that section |
| A spoken command Screens knows, or a Bible reference | Within 0.4 seconds |
| A request that needs AI | First change within 3 seconds, the target already set for Screens |

Every action is logged with its times (heard, decided, shown), so a slow one can be found. A change that makes these slower does not go in.

## How it is made

```
Microphone ─► Listener ─► Place finder ─► Judge ─► Screens commands ─► displays
Camera ────► Gestures ─────────────────────┘
Ask AI (typed or spoken) ─► AI model ─────────────► Screens commands
```

### Listener
Takes a microphone or a channel of the mixer, chosen on the Director page, and gives words with times. Several channels can be chosen, up to eight, and each is heard by itself, so two singers or a singer and a speaker can both be followed.

The engine sits behind one small interface so Windows, Android and Screens Web can use the same rules with another engine. Candidates, to be tested side by side on real singing and preaching before one is chosen:

| Engine | For | Against |
|---|---|---|
| Apple SpeechAnalyzer | Built in, nothing to download, gives early words | macOS 26 or later, Apple only |
| Streaming Parakeet or Nemotron through FluidAudio | Made for live speech, runs on Apple's Neural Engine | A download; each model has its own license |
| sherpa-onnx | Runs on every platform Screens plans | A download; needs tuning on each one |

The engine is chosen in Settings › Director › Sound Engine. Apple's engines are built. The newer one is faster and uses language files from Apple, which the operator installs with one click there. The others can join the same list once Jerry approves their downloads and licenses.

**Next (Jerry, December 2026): add Whisper as a choice, and look at other ways of hearing, including ChatGPT's.** Try each on the same singing and preaching beside Apple Fast and Apple Standard, for words misheard and for delay. Whisper works on finished clips, so it may lag behind a singer, and its model is a download with a license to check. ChatGPT's would send sound over the internet, which Screens doesn't do today, so Jerry decides that before it is built. The current Apple recognizer stays for Macs that can't run the chosen engine. Sound for following never leaves the computer: if an engine can't run on the computer, Director says so and does not listen. Today's Voice Follow can use Apple's servers for some languages, and that is fixed here.

### Place finder
Used by Super Fast. Autonomous follows with an AI instead ([AI Engine](#ai-engine)).

Keeps a running estimate of where the voice is, across the whole song and not only the current slide.

- Close matches count ("love" for "loved", "gonna" for "going to"), and missed or extra words don't lose the place.
- The current slide and what normally follows are the most likely, then the section's start, then the rest of the song. When lines are the same in two places, it stays with the likelier one until the words tell them apart.
- A slide changes after its last word. The old setting for a number of words early goes away.
- Instrumental breaks, spoken encouragement and ad libs hold the slide.
- It uses the song's chosen arrangement through `SongPosition`, but the voice wins when the two disagree.
- The same code follows Bible verses and sermon points.

### Judge
Decides whether words are an instruction or only talk. This is what keeps a cross reference off the screen.

| How sure | Example | What happens |
|---|---|---|
| Clear | "Turn with me to Genesis 1." "Let's go to altar call." | It acts. |
| Maybe | "That reminds me of Genesis, about creation." | The screens stay as they are. A small card on the operator's window offers it, and one click shows it. If nobody answers, Director decides (below). |
| Talk | Everything else | Nothing. |

It weighs these signals:
- **How it was said.** "Turn to", "our scripture is" and "let's read" point to showing it. "Reminds me of", "like when" and "you know in" point to a mention.
- **Where the service is.** During Scripture reading a reference is expected. In the middle of a sermon point it needs clear words.
- **What was prepared.** A passage already in the service or on a sermon slide is much more likely to be meant.
- **What happens next.** If the speaker goes on to read the verse aloud, the card stays ready, but a sermon point is not replaced unless the setting allows it.
- **What the operator does.** Showing or dismissing a card teaches it for the rest of that service.

These rules are Super Fast's. With Autonomous an AI decides, below, and none of them are used.

**How far Director goes** is one choice: **only this service item**, which never leaves the song, reading or sermon that is up, or **the full service**, which also moves from item to item, for a service with nobody at the computer.

### AI Engine
Director understands talk with AI (Jerry, December 2026), chosen in Settings › Director › AI Engine.

| Choice | What it does |
|---|---|
| Super Fast | Built-in rules only. Acts at once, and may miss an unusual way of saying something. |
| Autonomous (the default) | An AI decides everything: songs, readings, points, passages, moving through the service and what a leader calls for. None of the built-in rules act. |

- **The computer's own AI is the default**: Apple Intelligence on a Mac, and whatever Windows has built in on Windows. It is free, needs no account or internet, and nothing leaves the computer. Without one, Director uses the AI chosen for Ask AI. Any other choice there works here with the same sign-in or key, a local model included, and an online service uses its quick model.
- **It works ahead in songs and readings.** As words arrive the AI is given the lines around the slide that is up and asked which words come next. When it says only the last word is left, or names the next slide's words, the next slide goes up. Earlier on a slide it is asked which line is being sung, which is how it notices a jump. It needs the same answer twice before it jumps, and a slide it put up too soon is taken back the same way.
- **Talk is read when the speaker pauses.** The AI picks from a list made of this service's own items, slides and sections, so its answer always fits something real. During a song only the words between the lyrics are read, first as a call to the band (“one more time”) and then as something for the service (“go to prayer”).
- **A hand sign or a click comes first.** The slide it chose stays until the voice reaches it or is clearly somewhere else.
- **It never falls back to the rules.** With no AI ready, Director holds what is up and says why. Super Fast is one click away.
- Measured with typed words on Jerry's Mac (December 2026): 0.3 to 0.5 seconds for each question in a song, and about 0.9 seconds for talk. At 100 words a minute the next slide came between the last two words of the slide before it and the first word of its own in 7 of 8 changes. A section repeated without warning was picked up after 6 to 9 words. It has not been tried with a real singer.
- Only words are sent, never sound. Nothing said in the room can make it do anything outside the list.
- Apple Intelligence took 2.9 seconds to understand "let's go to the Bible, we're in Genesis chapter four, starting at verse four" the first time it was asked (December 2026).

**When nobody answers a card** (Jerry, December 2026), Director makes the decision itself after a few seconds. The card counts down, with **Show now** and **Not this time**. The time starts at 6 seconds and can be set from 2 to 30.
- It keeps listening during the countdown. "Let's read it" or the first words of the verse settle it at once, and so does the speaker moving on.
- When the time is up it takes the better of the two choices, show it or leave the screens alone, from everything it has heard. When they are about even it leaves the screens alone, because a missing verse is easier to live with than a wrong one.
- What it decided and why is in the log, and one click takes it back.
- A decision made this way is only ever to show something, never one of the actions listed under Safety.

### Find Scripture, for a volunteer running the service
Director is also a helper for a person who likes to run Screens. When a preacher gives a passage the volunteer missed or doesn't know, they press **Find Scripture**, the microphone beside Options on the Bible page, with a key of its own (Jerry, December 2026). It works with the rest of Director turned off.

| How it is used | What happens |
|---|---|
| Pressed after "Genesis 4:4" was said and missed | Finds it in the last minute of what was heard |
| Pressed or held while someone is reading: "In the beginning God created the heaven…" | Recognizes the words, finds Genesis 1:1, and keeps up with the reader from there |
| Pressed while the preacher talks around a passage | Offers the most likely few, best first, with the reason ("Cain and Abel's offerings, Genesis 4:4") |

- **It selects, and the volunteer makes it live.** The Bible page opens with the verse selected and ready, moving along with the reader, and nothing changes on the screens. One click or the usual key sends it to the display they choose, already on the verse being read. A setting, off at first, lets it go live by itself.
- **Holding or clicking.** Hold the button and it listens until it is let go, or click it and it listens until it has an answer or is clicked again.
- **Reaching back** needs the microphone to have been listening already. Only words are kept, only the last minute, only in memory, and they are gone when Screens closes. If the operator doesn't want that, it listens from the press onward.
- **Finding a verse from its words** searches every Bible on the computer at once, close matches included, because the reader may use a different translation from the one on screen. The volunteer's chosen Bible is the one shown. It uses no internet and no AI.
- **Finding a passage from its subject** is a guess, so it is always a list to choose from. Names, places and well-known stories are looked up on the computer; the AI chosen for Ask AI can add to the list if there is one.

Goals: a spoken reference is selected within 0.4 seconds of the press, and a verse being read within about five or six of its distinctive words.

### Safety during a service
- The operator always wins. A click, key or remote takes over at once, and Director picks up from there.
- One **Director** button turns it off, and Hold keeps what is up until it is released.
- It never clears everything, ends a stream or recording, deletes, changes settings or edits slides because of something it overheard. Those need a request made to Ask AI.
- "Undo that" and "go back" work by voice.
- If listening stops, the screens stay as they are and the operator is told.

### Gestures
A video input chosen on the Director page, usually a wide shot, is read on the computer and no picture is saved or sent. Director finds the person by itself and keeps to that one, so a congregation's raised hands do nothing.

| Gesture | Meaning |
|---|---|
| Hand circling | Repeat this section |
| Hand tapping the top of the head | Back to the top |

A gesture must be held briefly and must fit the moment: it is read only while a song is up. It is on or off. This is the least proven part, and distance, light and robes will affect it.

## Ask AI, built in

Ask AI opens a panel inside Screens instead of another app. A person types or talks, sees what it is doing, and can stop it. It uses the same commands as every chatbot, in the same process, through the same rules, undo and permissions.

- **Choices of AI:** ChatGPT sign-in, an API key (OpenAI, Google Gemini, Anthropic and others that use the same form), or a model on this computer with no account.
- **Fast commands first.** Requests Screens already understands run at once without any AI.
- **The model sees only the commands it needs.** Sending all 780 with every request would be slow, so Screens picks the likely ones and lets the model look up more.
- **Talk without pausing.** Finished instructions run while the person is still speaking.
- **Images.** Ask for an image and it is made, added to Media and placed where it was asked for, through `generate_image`. Whether a ChatGPT plan can make images here is not settled: OpenAI's sign-in for other apps doesn't list it as supported. Otherwise it uses a church's own key, or the on-Mac designer.
- **Local model.** Apple's own model needs no account or download from Screens, and suits short requests. A larger one runs in an app such as Ollama or LM Studio, on this computer or another on the network, and Screens connects to its address.
- **Before anything serious.** Deleting, ending a stream and similar actions ask first, as they do today.

**The chatbot connections stay exactly as they are.** The local server on the Mac and the one through Screens Cloud keep their switches, addresses and commands. The built-in panel is another way in, not a replacement.

### ChatGPT sign-in
OpenAI has a documented way for an app to use a person's ChatGPT plan ([Sign in with ChatGPT](https://developers.openai.com/siwc/llms-full.txt)). It is offered to open-source apps and selected others, so Screens needs OpenAI's answer before this is released. It takes text and images but not sound, so speech becomes text on the computer first. Screens would use that way, never a copied web session, and keeps the sign-in in the Keychain. API keys and the local model don't depend on it.

## What the operator sees

- **Settings › Director:** on or off, this item or the full service, the seconds before it decides, the voice input and its channels, and hand signs with their camera. AI Engine, Sound Engine, and Playback Apps & Timing are pages of their own.
- **Main window:** a Director button that shows when it is listening, the last thing it heard, and Hold. Suggestions appear as one card at a time beside the slides, with their countdown. Find Scripture sits beside Options on the Bible page.
- **Ask AI panel:** opened by the Ask AI button, left or right of the Display panel or in its own window on Mac and iPad, and as a page on iPhone.

Nothing about Director ever appears on an audience or stage screen, a stream or a recording. Every control has a command, and `get_director` returns what it hears, where it thinks the service is, how sure it is and why it did or didn't act.

## Code from others

[Opensky](https://github.com/saadkamal/opensky) is a voice assistant under the MIT license, which allows its code in Screens as long as its notice is included. It is written in JavaScript for controlling a whole computer, so Screens writes its own in Swift and borrows the parts that fit, such as detecting the end of a command, the ChatGPT connection and running a local model. Anything taken is listed with its notice.

Every engine and model gets its license checked before it ships, separately from the app that runs it. Nothing is copied from a closed app.

## Where the code goes

| Part | Place |
|---|---|
| Place finder and Judge (Super Fast), and SongAhead, which reads the AI's answers: no equipment, shared with other platforms | `Apple/Show/Director` |
| Listener, gestures, and the running Director | `Apple/Director` |
| Ask AI and its connections | `Apple/Assistant/AskAI` |
| Pages and panels | `Apple/Settings`, `Apple/Workspace` |

`get_band_sync`, `set_band_sync` and the saved settings keep working. New settings get new commands beside them.

## How it is tested

- **Written tests** feed words with times into the place finder and Judge: missed words, wrong words, repeats, skips, ad libs, two sections that start alike, a mention against an announcement, a card nobody answers, a verse read from another translation. They play no sound.
- **Recordings** Jerry supplies or approves, read from files with no sound played, compare the engines and measure speed. Church recordings stay out of the repository.
- **A real service**, first with the audience screens off, then live.

It is ready when it meets the speed targets on Jerry's Mac, follows a full worship set with its repeats, and gets through a sermon without showing a passage that was only mentioned.

## Still to settle

1. OpenAI's answer about ChatGPT sign-in.
2. The measured speeds, and which listening engine is best, after a comparison on real singing and preaching.
3. Whether Screens should download a larger local model itself, and which one.
4. The name Director, which should be checked before release.
5. Gestures from a real camera at a real distance.
6. Hearing: add Whisper to the Sound Engine page, and compare other methods, including ChatGPT's (see [Listener](#listener)).

## Setting it up from somewhere else

Director's settings, with its AI Engine, Sound Engine and microphones, belong to one computer and sync with the workspace, so the church's Mac can be set up from home or by a chatbot while it is off. The Computer menu at the top of Settings › Director chooses whose are shown (`set_page_fields` director computer), and `set_up_computer` runs `set_director` and `set_band_sync` for it. Its microphones are listed once it has opened the workspace in 1.4.1 or later; until then its default input and channel numbers can be set. AI keys, sign-ins and macOS permissions are only given on that computer.
