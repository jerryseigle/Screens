# How Director works, and why

Read this before changing Director, and when someone asks "why did it do that?". It has the decisions Jerry Seigle made (December 2026) with their reasons, how each part works today, and where to look when something is wrong. [Director plan](director.md) has the full design and [Speech models to try](director-speech-models.md) has the models and their costs.

Each part says **Built** or **Planned**. A rule marked **Jerry's rule** can change, but only after it is discussed with Jerry.

## What it has to do

1. **Know the service before it starts.** Every item in order, every slide's words, what each image says or shows, and every ID. *Built.*
2. **Put up the right slide almost at once.** If a slide comes up after its words were sung, the feature isn't good enough to release. *Not there yet; see [What is known](#what-is-known).*
3. **Stay on the right thing.** Praying, talking and ad-libs don't move the screens. A prayer stays up until its amen. *Built.*
4. **Expect the service to go in order.** When one item is over, the next one needs the least proof, and one further down needs more. *Built.*
5. **Do what it is told.** "Verse three", "back to the chorus" and "our scripture reading is" work when they are said. *Built.*
6. **Move on when a slide's words are all read or sung** and there are more. *Built.*
7. **Work for any church and any service.** Never add a word, title or rule because one service needed it.
8. **Work from one main mix too.** With only the mixer's main feed it matches words to the slides and leaves out words that match none. *Built.*
9. **Show a chosen slide when it is lost.** A church names a default slide, such as a welcome image. It goes up when Director doesn't know where the service is, or has been lost too long, so the screens are never blank. *Planned.*

The AI's answers are only ever a choice from the service's own slides, sections and passages, or a clear. It can't do anything else.

If Apple's AI or Apple's hearing can't meet this, it is taken out, however much work went into it. A small model made for this, as an optional download, is allowed if it is the best fit.

## How a word becomes a slide

```
microphone ─► speech engine ─► words with times ─► rules ─► the gate ─► the slide
                                                     │         ▲
                                                     └─► AI ───┘
```

1. **The speech engine** turns sound into words ([SpeechEngines.swift](../Apple/Director/SpeechEngines.swift)). A microphone is opened for one device, channel, language and engine. When any of those changes it is opened again, in one place, `Director.apply`. Nothing listens until the computer has said which engines are ready.
2. **The rules** act on what is plain, with no wait ([DirectorBrain.swift](../Apple/Show/Director/DirectorBrain.swift)). They follow lyrics, verses and points ([PlaceFinder.swift](../Apple/Show/Director/PlaceFinder.swift)), change a song's slides on its beat ([SongPace.swift](../Apple/Show/Director/SongPace.swift)) and notice what may be starting ([ServiceCues.swift](../Apple/Show/Director/ServiceCues.swift)).
3. **The AI** understands what isn't plain ([DirectorMind.swift](../Apple/Director/DirectorMind.swift)), in one of [two ways](#two-ways-of-asking).
4. **The gate** decides whether the service may move (`refusal` in DirectorBrain). Everything that was heard passes through it, whether a rule or the AI noticed it. A rule about when Director holds still is written there, once, and nowhere else.

### Two ways of asking

Settings › Director › AI Engine chooses which AI. The Sound Engine is chosen apart from it. **Premium** takes the place of both while it is on and working ([how it behaves](director.md#premium)). *Built.*

| AI | How it is asked |
|---|---|
| ChatGPT plan, OpenAI, Anthropic, Gemini, Grok | **It has the whole service**: every part, what it is for, every slide's words and what each image says or shows. It gets the words just heard and answers with one command: stay, next, back, go to a part or a slide, a passage, or clear ([ServiceScript.swift](../Apple/Show/Director/ServiceScript.swift)). |
| The computer's own, or a model on the network | **Small steps**: what the speaker is doing, then where to go ([DirectorTalk.swift](../Apple/Show/Director/DirectorTalk.swift)). |

**Why two.** Apple's AI has room for the whole service, and was tried with it. On 40 lines neither way had seen, it was right on 27 and went to a wrong place on 11. In small steps it was right on 34 and never went to a wrong place. So it does the same job in the way it is good at.

Both pass the same gate, and what is exact is decided by plain code for both, because an AI is good at knowing *what* is happening and slips on *where to go*:

- where a prayer goes ([Prayer](#prayer)),
- a song begins with its own words or when someone calls for it, never from praise before it,
- Next leaves a part only when someone calls for it,
- a part that has been up, or is more than four ahead, has to have been named.

`try_director_words` asks any AI about some words with any slide up, and changes nothing. Use it to compare models. Measured in December 2026 on 160 lines from one real service, the newer small OpenAI model was right on 154 and the one before it on 153, and that one answered in 0.5 seconds against 0.8, so Director uses it.

### A song's slides

The next slide goes up when this one's words have been sung. Three things say when that is, and the **latest** of them counts, because a slide that leaves early is worse than one that comes a moment late:

1. **The beat**: how long each line has lasted in this song. It is trusted only when at least two lines have agreed. A pause in the middle doesn't change it.
2. **The words left on the slide**, at the pace the voice is singing them.
3. **The voice itself.** While it is in the middle of a slide, the slide stays until a couple of seconds after the last word heard.

- The slide goes up a moment before the voice gets there, so where the voice is and which slide is up are kept apart ([PlaceFinder.swift](../Apple/Show/Director/PlaceFinder.swift)). Time alone never runs further ahead of a voice that is still on an earlier slide.
- Time alone moves on only when words of this slide have been heard. A band playing, or a leader talking, moves nothing.
- A jump inside the song needs words of its own there. Words of the slides before it don't count.
- A leader who names the section that is already up isn't asking for it again.
- "One more time" goes on to the repeat when the song as written has one next, and otherwise back to the start of the section.
- The very next song goes up as soon as its first five words are heard in a row, without asking the AI.

### Readings

- A reading comes up only when someone calls for it ("stand for the reading", its title, a book of the Bible) or its own words are read. An AI's wish to go there passes the same test in the gate.
- When a whole chapter or one verse was asked for, the next verse goes up once it is being read, because many people read one verse and talk about it. It takes a few words of its own, since verses often begin alike. In a range that was asked for, and in a whole chapter once they have read on, the next one follows the last word.
- A passage is looked up from the words said since the slide came up, so a verse that was just read isn't put back.

### When a Bible passage goes on the screens

Jerry's rule, December 29, 2026: **a passage goes up when someone sends people to it, and never because someone quoted it.** Otherwise Director follows the order of the service. [ScriptureWatch.swift](../Apple/Show/Director/ScriptureWatch.swift) is the only place that decides it, for the rules and for every AI.

People who read from the Bible say where they are reading. They name the book, and often the chapter and verse a little later.

| What is said | What happens |
|---|---|
| "Open your Bibles to Genesis 1:1", "turn with me to", "stand for the reading of the word", "we'll be reading this morning from", "our scripture comes from", "read with me" | It goes up, in any part of the service |
| "For the Bible says in first Peter 2", or only "Luke chapter 7", while someone preaches or reads | It goes up. Naming the book and chapter is enough then |
| The same words during praise, prayer, announcements or a song | Nothing. The slide that belongs there stays |
| "The Bible says that we are a chosen nation", "if you read your Bible", "oh give thanks unto the Lord" | Nothing, in any part. No book was named, and an AI that knows where a verse is from may not show it |
| "Put it on the screens for me", "pull that scripture up" | A command, in any part. It means the passage named in the last minute, or the verse just quoted, which is looked up |

- **Time for the word** can come before its slide does. "Grab your Bibles", "are you ready for the word" or "it's preaching time" counts for five minutes, because people often praise in between. A song starting ends it.
- The service's own reading, up to three parts ahead, only has to be named.
- "First Peter two and nine" is 2:9. That is how many preachers say it.
- The service's own next verse slide also comes up when its words are heard, without a cue. Whether it should wait for a cue every time is still Jerry's to decide.

**While a verse is being read** (Jerry's rule, December 29, 2026): it stays up until the reader has finished it. [PlaceFinder.swift](../Apple/Show/Director/PlaceFinder.swift) decides it, the same way for a sermon's verses, a Scripture reading and the Bible page.

- The next verse comes with its first words, once the reader is at the last four words or fewer of this one. Before that it takes a long run of the next verse's own words. A line said again, or talk between the words, leaves it up. It is never moved ahead by time, as a song is.
- Naming a chapter puts up its first verse once. Named again, however often, nothing moves. After it was read, only sending people back to it ("turn back to Luke 7") shows it again.
- "Verse thirteen", said alone, goes to that verse's slide.
- An AI can't move a verse on, unless someone said "next".
- The reference written under a verse isn't part of its words.
- What is left alone is in the log as "it was only quoted". The volunteer can still show it, or press Find Scripture.

### Prayer

[PrayerWatch.swift](../Apple/Show/Director/PrayerWatch.swift) is the only place that decides whether someone is praying. It goes by how they talk ("Father, we thank you", "in the name of"), so it works with or without a prayer slide up.

- A prayer's own slide counts as a prayer until its amen. An amen in the middle, with more praying right after, doesn't end it.
- With another slide up, three different signs in the last 30 words begin a prayer. An amen, or talk with no word to God in it, ends it.
- "His father" in a story isn't a prayer.
- An amen is easily missed. When nothing has been said to God for a while the AI is asked. A prayer ends when it says that nobody is praying at least twice in a row, over 25 words or more with no word to God in them. It is given a few words at a time, and a few words of a prayer ("we are here to give you praise") are easily taken for something else.
- "Bow your heads" and "let us pray" are said to the people and not to God. They begin a prayer too, and the AI is asked whether it is starting.
- A blessing on the way out ("may the Lord bless you and keep you") is the dismissal and not a prayer.
- While someone prays, a title that is said and anything the AI wants are left alone. A prayer slide may still go up. So may a passage that is announced ("our scripture reading comes from"), because leaders often go on without an amen. And a long enough run of a song's own words still starts the song, because leaders sing straight out of a prayer.

**When there is no prayer to go to** (Jerry's rule, December 29, 2026). Director goes to a prayer in this part or the next one, and from announcements up to three parts on. If there is none:

1. What is up stays, unless it is an announcement.
2. An announcement gives way to a welcome slide, if the service has one.
3. With no welcome, the **slide is cleared**, and no other layer. When that slide is only an image, the image is on the Media layer, so that image comes down with it. Media that was playing before it, messages, overlays and sound stay.

The service keeps its place, so Next goes on from the announcement, and Undo puts it back. With only this service item followed, nothing changes. What each part is for is read from its title, and the AI is asked once about the ones a title doesn't settle (`ServicePurpose`).

## Microphones

**Jerry's rule:**

| The model that hears | Microphones |
|---|---|
| Free, on the computer | **Kept apart.** Every channel is heard by itself, so it is known who said what. Never combine them. |
| Paid, over the internet | **One feed**, because each feed is paid for. Two microphones must not cost twice as much. Screens chooses which channels go into it ([who comes first](#who-comes-first)). |

## Who comes first

**Decided by Jerry, December 28 and 29, 2026. Only Jerry changes this order.** A church can check as many channels as it wants, and chooses beside each one what it is for. A new one is a leading microphone.

| Order | Category | What happens |
|---|---|---|
| 1 | **Background singers / Choir** | Followed whenever they sing words, even while the lead sings too, because the congregation sings their part. |
| 2 | **Leading** | The worship leader, the preacher and anyone else who speaks. Followed whenever the choir is quiet. |
| – | **Control room** | **Does nothing for now** (Jerry, December 29, 2026). A channel can be marked for it and keeps the mark, and Director neither opens it nor reads a word from it. |

[MicrophoneOrder.swift](../Apple/Show/Director/MicrophoneOrder.swift) is the only place that decides this. It goes by how loud each category is and by the words heard on it, with nothing for the operator to set. If a level ever has to be adjustable, it goes on an Advanced page.

- **The control room is planned.** It will run only on the computer's own AI, never on a paid one, with instructions and commands of its own, such as changing Looks, going to an item or a slide by number, and opening a passage. Jerry will say how it works before it is built.
- **The leader in the choir's microphones.** The choir's microphones hear the leader across the stage. When they are much quieter than the leader's, it isn't the choir.
- **A choir that hums** gives way, after five seconds without a word, to a lead who is singing.
- While the choir sings, what the lead says is left out, a call such as "one more time" too.

### One feed for Premium

Its sound engine, ElevenLabs, is paid for by the minute, so it gets the one category whose turn it is, chosen on this computer ([MicrophoneTurns.swift](../Apple/Director/MicrophoneTurns.swift)). Channels of the same category are combined and two categories never are. The last half second is kept for each, so the first word isn't cut when the turn changes, and each category's words are kept apart.

### Whose words to follow

Within that order, words are compared with the slide that is up, the one that comes next, and then the rest of the song.

| What is heard | What to do |
|---|---|
| Only the lead sings, and the words match a slide | Follow the lead. The slide is up while it is sung. |
| Only the lead is heard, and the words match no slide | It is an ad-lib. Stay. |
| The choir sings, whatever the lead does | Follow the choir |
| The lead sings a line and the choir sings it back, and the slides have it once | Call and response. Stay on the slide for both. |
| The same, but the slides have the line twice | The lead's line is the first slide and the choir's is the second |
| Neither matches | Hold the slide |

Not settled: choirs whose parts sing different words.

## Why did it do that?

In a beta or a test version, turn on Settings › Director › Keep a log, or read `get_director` and `get_director_log`. Each line says what was heard, what was done and why, and what was left alone and why.

| What happened | Look at |
|---|---|
| It says Listening but few words come | `get_sound_engines`: which engine is `in_use`. The older one misses most of a song. |
| It heard the right words and stayed | "left … alone" in the log gives the reason |
| It jumped during a prayer | Whether the log shows a prayer: PrayerWatch's signs. Fix them there and nowhere else. |
| It jumped inside a song | "words from another place were heard" is the rules, and "the AI heard the song go there" is the AI |
| It was early or late in a song | "its line is over" is time: the beat, or the words left at the voice's pace. SongPace decides it. "the next slide's words were heard" is late by as long as the engine takes. |
| It went to another item | The reason names it: a title, a prayer, or the item's own words |
| A verse left before it was read | It shouldn't. The log says "the next slide's words were heard" with the words around it: PlaceFinder decides it. |
| A Bible passage didn't come up | "it was only quoted" in the log: nobody sent people to it, and it wasn't preaching or reading time. ScriptureWatch decides it. |
| It ignored someone | Their channel is marked Control room, which does nothing yet, or the choir was singing |
| It went back after you clicked a slide | It shouldn't: words from before the operator moved don't count (`putUpAt` in DirectorBrain) |
| A card came up | It wasn't sure. A guess never moves the service. |

## What was wrong, and how it was fixed

- **It listened and hardly heard (fixed December 2026).** Screens opened the microphone before the computer had said that the newer engine was ready, so it started on the older one and never changed. The engine wasn't part of what a microphone is opened for. Now it is, and nothing opens until the engine is known.
- **It jumped during prayers (fixed December 2026).** Six different ways of moving the service each decided for themselves whether someone was praying, in slightly different ways, and only when a prayer's slide was up. Now PrayerWatch decides, and one gate asks it.
- **It went back after the operator moved (fixed December 2026).** Words sung before the click still counted as a song starting. Now everything heard before the operator puts a slide up is over.
- **It did things twice (fixed December 2026).** The rules acted on "next slide", and then the AI read the same words and moved again. Now the AI isn't given words that were acted on.

- **Slides left before their words were sung (fixed December 2026).** Three causes. The beat was believed after one line, so a line measured short made every slide after it early. The next line was timed from when the slide went up and not from when the voice got there, so the slides ran further ahead with each one. And one number was used both for the slide that is up and for where the voice is, so words of the slide before pulled the song back.
- **"One more time" went back a chorus (fixed December 2026).** The song was written out with every repeat, so going back left the slides one chorus behind for a minute.
- **A prayer ended in the middle (fixed December 2026).** Two short pieces of it, five words each, were read as talk and singing. What was counted was answers. Now it is words as well.
- **A reading came up during a greeting (fixed December 2026).** An AI with the whole service could go a few parts ahead with nothing said that points there.
- **Two verses changed back and forth (fixed December 2026).** One rule went on after the last word, and another looked up the words just read and went back.
- **A quoted psalm took down the slide that belonged there (fixed December 2026).** A leader quoted it, with its number, while people were praising. Everything an AI wanted passed one gate except a Bible passage, which had no rule of its own. Now it has one, and the rules use the same.
- **Verses left before they were read (fixed December 2026).** Four causes. Naming the chapter chose the first verse that hadn't been up yet, so each "Luke chapter 7" went one further. A line said twice counted as the start of the next verse, with the words of the verses before it as its evidence. The reference under a verse was taken for its last words. And an AI took "will you read it" for "next". The tests had begun after the chapter was named, so they missed the first.
- **A slide went back for half a second (fixed December 2026).** An engine corrects itself by taking its last words back, and for a moment the slide before seemed to be sung. Now a slide goes back only for words sung after the new one came up.

**How to fix the next one:** find why it happened first. If the fix is one more exception beside the others, the rule is in the wrong place. Add the case to the checks with made-up names, and measure on a recording.

## What is known

- Words are the weak part in a song, and understanding is the weak part in talk. Apple's hearing caught about 40% of one song's words.
- On one recorded service, a song's right slide went from 4 of 46 to 32 of 46 with the beat, and the usual delay from 9.75 to 2.25 seconds. That is still too slow and too often wrong to release.
- After the December 2026 fixes to timing, two real songs from one service, followed live by Premium, went from 57% and 55% of the sung words on the screen as they were sung to 74% and 87%. One run differs from the next: the code before them gave 66% and 81% another time. 36 made-up songs, slow, medium and fast, went from 89% to 93%. The settings are ones where a little more or less changes little, so they aren't fitted to those songs. Two songs from one church are still few: measure on another church's service before calling it done.
- A song's first slide waits for the engine to hear its first words, which takes longest when they are sung slowly.
- Bugs that aren't about one model are fixed on `main`. Nothing on `main` is sacred: when a model's branch finds that something here is in the way, it is fixed here and not worked around there.
