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
3. **The AI** answers short questions about what isn't plain ([DirectorMind.swift](../Apple/Director/DirectorMind.swift)).
4. **The gate** decides whether the service may move (`refusal` in DirectorBrain). Everything that was heard passes through it, whether a rule or the AI noticed it. A rule about when Director holds still is written there, once, and nowhere else.

### Prayer

[PrayerWatch.swift](../Apple/Show/Director/PrayerWatch.swift) is the only place that decides whether someone is praying. It goes by how they talk ("Father, we thank you", "in the name of"), so it works with or without a prayer slide up.

- A prayer's own slide counts as a prayer until its amen. An amen in the middle, with more praying right after, doesn't end it.
- With another slide up, three different signs in the last 30 words begin a prayer. An amen, or talk with no word to God in it, ends it.
- "His father" in a story isn't a prayer.
- While someone prays, a title that is said and anything the AI wants are left alone. A prayer slide may still go up. So may a passage that is announced ("our scripture reading comes from"), because leaders often go on without an amen. And a long enough run of a song's own words still starts the song, because leaders sing straight out of a prayer.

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
| 1 | **Control room** | Talking there takes over from everyone, and keeps control through any amount of singing or preaching, until whoever is there gives it back. |
| 2 | **Background singers / Choir** | Followed whenever they sing words, even while the lead sings too, because the congregation sings their part. |
| 3 | **Leading** | The worship leader, the preacher and anyone else who speaks. Followed whenever the two above are quiet. |

[MicrophoneOrder.swift](../Apple/Show/Director/MicrophoneOrder.swift) is the only place that decides this. It goes by how loud each category is and by the words heard on it, with nothing for the operator to set. If a level ever has to be adjustable, it goes on an Advanced page.

- **Taking over.** The control room has to talk at a normal level for almost half a second, and say two words. Soft talk, a knock and a noisy talkback don't take over.
- **Giving it back** can be said in any words. The plain ones ("follow the service", "release control", "give control to the background singers") are read by rules, so they work with no AI. For the rest, the AI chosen in AI Engine says each time they pause whether they are showing something, waiting, talking to the crew or letting go, and plain code reads whom they named. Asked everything at once, the computer's own AI gave control away on "go back to verse two", so a change here is judged on wrong releases first (`Scripts/check-ask-ai.sh`).
- **To whom.** With nobody named, and for "follow the service", everyone is followed in the usual order. "The leading microphones", "the pastor", "the background singers" or "the choir" gives it to them alone, until the control room talks again or someone presses **Release** in Director's strip (`give_director_control`).
- **The leader in the choir's microphones.** The choir's microphones hear the leader across the stage. When they are much quieter than the leader's, it isn't the choir.
- **A choir that hums** gives way, after five seconds without a word, to a lead who is singing.
- While the choir sings, what the lead says is left out, a call such as "one more time" too. The control room's call is always heard.

### One feed for ElevenLabs

It is paid for by the minute, so it gets the one category whose turn it is, chosen on this computer ([MicrophoneTurns.swift](../Apple/Director/MicrophoneTurns.swift)). Channels of the same category are combined and two categories never are. The last half second is kept for each, so the first word isn't cut when the turn changes, and each category's words are kept apart.

### Whose words to follow

Within that order, words are compared with the slide that is up, the one that comes next, and then the rest of the song.

| What is heard | What to do |
|---|---|
| Only the lead sings, and the words match a slide | Follow the lead. The slide is up while it is sung. |
| Only the lead is heard, and the words match no slide | It is an ad-lib. Stay. |
| The choir sings, whatever the lead does | Follow the choir |
| The lead sings a line and the choir sings it back, and the slides have it once | Call and response. Stay on the slide for both. |
| The same, but the slides have the line twice | The lead's line is the first slide and the choir's is the second |
| The control room says "go to the chorus" | Do it, whatever anyone is singing |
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
| It was late in a song | "its line is over" is the beat, and is on time. "the next slide's words were heard" is late by as long as the engine takes. |
| It went to another item | The reason names it: a title, a prayer, or the item's own words |
| It ignored someone | Who has control, in Director's strip, `get_director` or the log's "the control room took over" and "control went to" |
| A card came up | It wasn't sure. A guess never moves the service. |

## What was wrong, and how it was fixed

- **It listened and hardly heard (fixed December 2026).** Screens opened the microphone before the computer had said that the newer engine was ready, so it started on the older one and never changed. The engine wasn't part of what a microphone is opened for. Now it is, and nothing opens until the engine is known.
- **It jumped during prayers (fixed December 2026).** Six different ways of moving the service each decided for themselves whether someone was praying, in slightly different ways, and only when a prayer's slide was up. Now PrayerWatch decides, and one gate asks it.

**How to fix the next one:** find why it happened first. If the fix is one more exception beside the others, the rule is in the wrong place. Add the case to the checks with made-up names, and measure on a recording.

## What is known

- Words are the weak part in a song, and understanding is the weak part in talk. Apple's hearing caught about 40% of one song's words.
- On one recorded service, a song's right slide went from 4 of 46 to 32 of 46 with the beat, and the usual delay from 9.75 to 2.25 seconds. That is still too slow and too often wrong to release.
- Bugs that aren't about one model are fixed on `main`. Nothing on `main` is sacred: when a model's branch finds that something here is in the way, it is fixed here and not worked around there.
