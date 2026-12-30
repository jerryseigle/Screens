# Director plan

Start with [How Director works, and why](director-how-it-works.md): the decisions, the rules for microphones and for whose words to follow, and where to look when it does something wrong.

Status: built, and **not on screen for now** (Jerry, December 29, 2026), because it isn't good enough for churches yet. It is off until it is turned on, and used through its commands (`DirectorSetup.isOnScreen`). What is left is under [Still to settle](#still-to-settle).

Director listens to the service and runs Screens. A person sings, reads or speaks, and the right thing is on the screens. **Speed comes first**: when two designs do the same job, the faster one wins. All of it is built and released together, not in stages.

## What it does

| Moment | What Director does |
|---|---|
| A song starts | Finds its place in the words and follows. The next slide comes as this one ends, timed by the pace of the words. |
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
5. **Rules act first, and the AI is asked one short question.** What is plain, such as the last words of a slide or a title said word for word, is done at once by built-in rules. When the rules spot something that may be starting, the AI is asked about that one thing alone, which takes about a third of the time of asking it to work everything out.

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

The engine is chosen in Settings › Director › Sound Engine, where there are two (Jerry, December 2026): **NVIDIA**, recommended, and **Apple**. [Premium](#premium) has one of its own. NVIDIA was the more accurate and the faster in the comparison below, for singing and talking. It is what a Mac with an M processor starts with. Apple is what an Intel Mac uses, because running NVIDIA there would need a second way to run the model, another download and separate testing for few computers. It is also for anyone who wants no NVIDIA download, such as for a director calling shots, though which is better for that hasn't been measured. iPhone and iPad start with Apple until NVIDIA has been tried on real ones. Apple has two engines, and Screens uses the newer one where the system has it.

**It sets itself up.** Turning Director on downloads what the engine chosen needs, with its progress on the Director page, and Apple listens until NVIDIA is ready. By itself it never downloads over a connection that may charge for data. If the computer can't start NVIDIA's model, Apple listens instead and the page says so. Nothing is downloaded while Director is off, unless someone presses Download. NVIDIA's English model is the one built. For other languages, where Apple listens today, NVIDIA's newer Nemotron 3.5 covers 40 languages and regions and is the plan; Screens would pick it by the church's language, with no choice on screen.

Its files come from their publisher at one exact version, are checked against their fingerprints, and stay out of backups. Screens runs the model with its own code: [NemotronFiles.swift](../Apple/Director/NemotronFiles.swift) downloads it, [NemotronSound.swift](../Apple/Director/NemotronSound.swift) measures the sound the way it was taught, and [NemotronSpeech.swift](../Apple/Director/NemotronSpeech.swift) gives the words. Every microphone is heard by itself and they share one loaded model.

**What a real service showed** (December 2026, first words against the transcript, three runs with the same result): talk, NVIDIA 85 to 88% and Apple Fast 77 to 80%; singing, NVIDIA 27 to 31% and Apple Fast 41 to 42%. NVIDIA went quiet for up to a minute on long sung words, because Screens took its "nobody is saying anything" whenever that scored highest. It now has to win clearly (`doubt` in [NemotronSpeech.swift](../Apple/Director/NemotronSpeech.swift)), which replayed at 49% for the same song with a sermon still at 98%. Volume, clearing its memory and starting it over made little difference. One slow song by many voices stays almost unheard by it, and Apple Fast heard about a third of the part compared. Played live with that change, NVIDIA got 90% of the talk and 47% of the singing, Apple Fast 78% and 39%. NVIDIA gave the same word first 328 times of 469 and Apple Fast 100, NVIDIA usually 0.3 seconds sooner, and NVIDIA changed no words afterward while Apple Fast changed 89. That settled which one is recommended, and the comparison stays for testing other services.

### Premium

**Premium** is one switch on Settings › Director for both the sound and the AI (Jerry, December 29, 2026). It does the same job as choosing engines and typing keys, with everything set up already. ElevenLabs' Scribe v3 Live hears, chosen after trying it against AssemblyAI and OpenAI, and OpenAI's quick model [gets the whole service](director-how-it-works.md#two-ways-of-asking). It is an add-on of Screens Cloud with a free test. An organization that runs out can buy more hours once on the website. The month's hours are used first, and the extra ones stay until they are used ([DirectorPremium.swift](../Apple/Cloud/DirectorPremium.swift), `get_director_premium`, `set_director_premium`).

| What happens | What Director does | What the person sees |
|---|---|---|
| Turned on with no plan, no time left, signed out or without internet | Stays off | What to do first |
| On and working | Premium's sound and AI | The time left. AI Engine and Sound Engine are hidden. |
| The internet goes | The engines chosen underneath take over at once | No message. Settings › Director says there is no internet. |
| The internet is back | Premium again, by itself | Nothing to do |
| No plan, no hours, a late card or signed out | The engines chosen underneath take over | A message in the main window, with buttons to Settings and to billing or signing in. It isn't shown in Show mode or while editing. |
| Only its sound engine is blocked by the network | Another sound engine listens, Premium's AI goes on, and the sound is tried again after 1, 5 and 15 minutes | A sentence in Settings › Director |
| Its AI fails twice | The AI chosen underneath answers for a minute | A sentence in Settings › Director |

Screens never changes the switch by itself, so it is always the way the person left it.

**The sound**

- Screens asks Screens Cloud for a pass, good for one line and a few minutes, and sends the sound straight to ElevenLabs. No sound goes through Screens Cloud.
- A pass's time comes off what is left when it is given out, and ElevenLabs hangs up when it ends. With nothing left there are no more passes, so it can never cost more than was paid for. NVIDIA or Apple goes on listening.
- It gets [one feed](director-how-it-works.md#one-feed-for-premium), and no pass is asked for while the microphones are silent. The next pass takes over between two words.
- If its line drops it is opened again with a short pass. If words stop for 15 seconds of sound, that is tried once. Then the engine on this computer takes over, and Premium's is tried again later.
- Ask AI and the guide track never use it ([ElevenLabsSpeech.swift](../Apple/Director/ElevenLabsSpeech.swift)).

**The AI**

- OpenAI has no passes a computer could use, so the words go to Screens Cloud, which adds the key and sends back the answer. The key is never in the app.
- Screens Cloud chooses the model, asks for the words not to be kept, and keeps or logs none of them itself.
- It answers only while there is time left or the last pass is still open, and there is a ceiling on what the AI may cost for each hour listened. Past that, the AI chosen underneath answers.
- `try_director_words` with `premium` tries it without changing anything.

**What the tries showed** (the same service, words right in the end): AssemblyAI had 73% of the talk and 11% of the singing in a run where ElevenLabs had 93% and 53%. On the slides' own words and the others, ElevenLabs had 86% and 78%, NVIDIA 61% and 72%, Apple 55% and 65%, and OpenAI 48% and 69%.

**What ElevenLabs' first run showed** (December 28, 2026, about seven minutes of the same service, one mixed channel, no words given to expect, scored in the end against a transcript that includes ad-libs):

| Words right | ElevenLabs | NVIDIA | Apple Fast |
|---|---|---|---|
| Talk | 94% | 89% | 80% |
| Singing | 70% | 44% | 46% |
| Both | 85% | 72% | 67% |

- As first given, ElevenLabs had 90% of the talk and 65% of the singing. It corrects itself often, usually 0.4 seconds later. NVIDIA is about 0.1 seconds sooner.
- **The singing score is mostly for hearing the lead.** All three wrote the loudest voice, and none wrote the background's answering line. The transcript was made by a computer and leaves that line out too. The background hasn't been graded, and needs a recording with the lead and the background on separate channels.
- It is one run, so the lead in singing should be seen on another song. It measured words and not whether the slides changed at the right time, which is still being put right.

The others can join the same list once Jerry approves their downloads and licenses.

Sound for following never leaves the computer unless the operator turns on Premium: if an engine can't run on the computer, Director says so and does not listen. Free models on the computer hear every microphone by itself, and ElevenLabs gets one feed.

### Place finder
Follows every song, reading and sermon by itself. The AI is asked when it has lost the voice ([AI Engine](#ai-engine)).

Keeps a running estimate of where the voice is, across the whole song and not only the current slide.

- Close matches count ("love" for "loved", "gonna" for "going to"), and missed or extra words don't lose the place.
- The current slide and what normally follows are the most likely, then the section's start, then the rest of the song. When lines are the same in two places, it stays with the likelier one until the words tell them apart.
- **A song's slides change on the beat** ([SongPace.swift](../Apple/Show/Director/SongPace.swift)). An engine gives sung words most of a second late and mishears many, so waiting for the last word is always late. Lines of a song take about as long as each other, and the engine says when each word was sung. The words that are heard say where the voice is, the length of the last few lines says when the next one begins, and its slide goes up a moment before. A slide stays while the voice is still in the middle of it, whatever the beat says, because one that leaves early is worse than one that comes late. Two slides at most go up on time alone, and only after words of the one that is up were heard, so a break or a prayer isn't taken for singing ([how it is decided](director-how-it-works.md#a-songs-slides)).
- A reading's verse changes after its last word, by the pace of the reader. That is for a range that was asked for. With one verse or a whole chapter up, the next verse comes when it is being read, and after that each follows the last word.
- Singers change words. When a line fits a later section a little better and most of it is also in what comes next, what comes next wins.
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
- **Where the service is.** While someone reads or preaches, naming a book and chapter is enough. In any other part a passage goes up only when people are sent to it, because a leader who names a psalm while people praise is quoting it ([the rule](director-how-it-works.md#when-a-bible-passage-goes-on-the-screens), Jerry, December 2026).
- **A command.** "Put it on the screens for me" shows what was just named or quoted, whatever else is happening.
- **What was prepared.** A passage already in the service or on a sermon slide is much more likely to be meant.
- **What happens next.** If the speaker goes on to read the verse aloud, the card stays ready, but a sermon point is not replaced unless the setting allows it.
- **What the operator does.** Showing or dismissing a card teaches it for the rest of that service.

With an AI ready, going to another item on anything less than plain words is asked about first, below.

**How far Director goes** is one choice: **only this service item**, which never leaves the song, reading or sermon that is up, or **the full service**, which also moves from item to item, for a service with nobody at the computer.

### AI Engine
There is one way of working, rules and AI together (Jerry, December 2026, after trying each alone: rules miss what people mean, and an AI asked about everything was too slow). There is no choice between them on screen.

| What is heard | Who decides |
|---|---|
| Lyrics, verses, the last words of a slide, a title or point said word for word, a Bible reference that is asked for, "next slide" | Rules, at once |
| A title said loosely, a prayer that begins or ends, a song's first words during talk | Rules spot it ([ServiceCues.swift](../Apple/Show/Director/ServiceCues.swift)), and the AI answers yes or no about that one thing |
| Everything else people say | The AI, by itself |
| A song or reading when the rules have lost the voice | The AI, until they find it again |

The computer's AI answers one question at a time. Asked to work out every sentence, it took 2 to 6 seconds an answer, held up the questions that mattered and named places nobody had pointed to. So:

- A yes or no about something that may be starting goes before anything else it was to be asked.
- Talk is only read when it may lead somewhere: it asks, starts or names something, or has a word of a part still to come. A prayer isn't read at all until its amen.
- Where the AI wants to go has to agree with what was said, unless it is the part that comes next.
- **One gate.** Whatever noticed it, a move passes one place that says whether it may happen, and [PrayerWatch.swift](../Apple/Show/Director/PrayerWatch.swift) alone says whether someone is praying ([how it works](director-how-it-works.md#prayer)).
- The next song's words heard twice are enough, whatever the AI said about them.

**With no AI ready the rules work alone.** What they can't be sure of is then offered on a card. Settings › Director › AI Engine chooses which AI. The old `thinking` input is still accepted and changes nothing.

- **A part is what people do in it, and not its kind.** A prayer, a welcome and a sermon are all presentations. Its title says which it is, then its slides, and otherwise the AI is asked once.
- **It doesn't go back to where it has been** because the words were said again. A preacher says the sermon's title all through it. Asking for a slide, a verse or a section still goes anywhere.
- **A verse the church put on a slide** is shown there, and not from the Bible page.
- **The computer's own AI is the default**: Apple Intelligence on a Mac, and whatever Windows has built in on Windows. It is free, needs no account or internet, and nothing leaves the computer. Without one, Director uses the AI chosen for Ask AI. Any other choice there works here with the same sign-in or key, a local model included, and an online service uses its quick model.
- **It finds the place when the rules have lost it.** As words arrive the AI is given the lines around the slide that is up and asked which words come next. When it says only the last word is left, or names the next slide's words, the next slide goes up. Earlier on a slide it is asked which line is being sung, which is how it notices a jump. It needs the same answer twice before it jumps, and a slide it put up too soon is taken back the same way.
- **It stays with the moment it is in** (Jerry, December 2026: in a prayer, "Lord, we give you the praise" jumped to Giving Time). Talk is read when the speaker pauses, in steps. First the AI says what the speaker is doing: praying, preaching, talking, directing the service, starting a song, coming to a point, or naming a passage. For praying, preaching and talking nothing moves. Only for the others is it asked where, from this service's own parts or slides, and a move to another part is asked about once more before it happens ([DirectorTalk.swift](../Apple/Show/Director/DirectorTalk.swift)). It is shown worked examples from a made-up service, because a small model follows those far better than rules.
- **It knows the whole service** (Jerry, December 2026). When Director turns on, and whenever the service changes, every item and slide is read, and the AI says once what each part is for, such as prayer. An AI with room for it, which is any but the computer's own and a local model, gets all of it with every question and answers with one command ([two ways of asking](director-how-it-works.md#two-ways-of-asking)). For the others [ServiceKnowledge.swift](../Apple/Show/Director/ServiceKnowledge.swift) finds the few places the words just heard could be from and the AI is told about those. A presentation's own notes are given too.
- **It looks at images** (Jerry, December 2026: not everything is words). The words on an image are read, and one with hardly any is described by Apple's AI, such as “two hands in a prayer position” (macOS 27 or iOS 27 with Apple Intelligence; elsewhere only words are read). They join their slide's words, so flyers, sermon graphics and lyrics kept as images are followed like typed ones, and a presentation still named IMG_2041 is called by what it says or shows. A video is looked at in one frame from its middle, and a logo behind lyrics is left out. Images are read on the computer whichever AI Director uses, and never sent. `look_at_images` gives any chatbot the same for the whole media library ([PictureReader.swift](../Apple/Director/PictureReader.swift), [SlidePictures.swift](../Apple/Show/Director/SlidePictures.swift)).
- **It remembers** what the speaker has been doing and for how long, in memory only, so a sentence of prayer isn't taken for the time of prayer.
- **Nobody has to announce anything.** When someone has begun to pray and prayer is next, a song's words are sung, a sermon's title is given or a point is said without its number, the AI is asked whether that part has begun. The next part needs little to go on, and one further down needs more. Passing over a part to reach prayer is only offered on a card, once a minute at most. A song quoted in a sermon needs a longer run of its words.
- **The log** (Settings › Director › Keep a log, off by default, only in betas and test versions) writes what was heard, what the AI made of it, what Director did and what the operator did instead to a file for each day, on that computer only, keeping ten days. `get_director_log` reads this session's ([DirectorLog.swift](../Apple/Director/DirectorLog.swift)).
- During a song only the words between the lyrics are read, first as a call to the band (“one more time”) and then as something for the service (“go to prayer”).
- **A guess never moves the service.** What the AI isn't sure of, such as a passage only named in passing, is offered on a card and left alone when nobody answers.
- **New words never cancel a question.** Until 1.4.1 they did, and what was said was lost.
- **A hand sign or a click comes first.** The slide it chose stays until the voice reaches it or is clearly somewhere else.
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
| Place finder, Judge and ServiceCues, and SongAhead, which reads the AI's answers: no equipment, shared with other platforms | `Apple/Show/Director` |
| Listener, gestures, and the running Director | `Apple/Director` |
| Ask AI and its connections | `Apple/Assistant/AskAI` |
| Pages and panels | `Apple/Settings`, `Apple/Workspace` |

`get_band_sync`, `set_band_sync` and the saved settings keep working. New settings get new commands beside them.

## How it is tested

- **A whole service**, spoken as words at the pace of talking, with the computer's own AI answering for real (`Scripts/check-director-service.sh`). It checks what stays on the screens through prayers, stories, points and moves. Add the words of anything that goes wrong in a real service to it, with made-up names.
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
6. Choirs whose parts sing different words ([whose words to follow](director-how-it-works.md#whose-words-to-follow)).
7. The default slide for when Director is lost.

## Setting it up from somewhere else

Director's settings, with its AI Engine, Sound Engine and microphones, belong to one computer and sync with the workspace, so the church's Mac can be set up from home or by a chatbot while it is off. The Computer menu at the top of Settings › Director chooses whose are shown (`set_page_fields` director computer), and `set_up_computer` runs `set_director` and `set_band_sync` for it. Its microphones are listed once it has opened the workspace in 1.4.1 or later; until then its default input and channel numbers can be set. AI keys, sign-ins and macOS permissions are only given on that computer.

## Planned: learning from operators

Jerry's idea, December 2026. Not started.

- A switch on an Advanced page of Settings › Director, **Turn on training**, off until someone turns it on.
- While it is on, Screens records the words that were heard together with what the operator pressed: Next, Previous, a slide, an item, a layer. It also needs what was up at that moment and the service's items, types and slides, because a press means little without them.
- The more churches use it, the more there is to train a model of Screens' own.
- To decide with Jerry first: how people are told and agree, because these are words said in church, prayers included; whether names are taken out; where it is kept and for how long; and how a church deletes its own.
- The same records are the test. Every way of running Director is scored against what the operator did.
- Jerry's rules for a church service are what it learns from as well, such as [when a Bible passage is wanted and when it is only quoted](director-how-it-works.md#when-a-bible-passage-goes-on-the-screens).
