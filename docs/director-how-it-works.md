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
| Paid, over the internet | **Combined into one feed**, because each feed is paid for. Two microphones must not cost twice as much. |

## Who is speaking

*Planned. It is needed by the first branch that hears channels apart. Today every channel is followed by itself, without a name.*

**Jerry's rule:** each channel has a role, chosen beside it in Settings › Director: **Lead**, **Background** or **Preacher**. Its words carry that name everywhere: in what the rules match, in what the AI reads and in the log.

```
Lead: oh I know the river
Background: I know the river is wide
Preacher: yes Lord
```

With one combined feed there are no names, so words are matched to the slides and anything that matches none is left out.

### Who comes first

**Decided by Jerry, December 28, 2026. Only Jerry changes this order.** *Planned, not built yet.* A church can use as many microphones as it wants, and puts each one in one of three categories. The higher one always overrides the lower one.

| Order | Category | What happens |
|---|---|---|
| 1 | **Director / Control Room** | Overrides everybody. Director doesn't move any farther, whatever else it hears, until the control room tells it what to do or releases control. |
| 2 | **Background Vocals** | While they sing, they override the leading microphones, so a lead's ad-libs can't move the slides. |
| 3 | **Leading Mics** | Followed when no background is singing. |

**Why:** a lead singer often ad-libs all through a song, while the background normally sings the words as written. The background is the better guide whenever it sings.

It needs each category heard apart. In a test with everyone on one mixed channel (December 2026), three sound engines wrote mostly the loudest voice, the lead, and none of them wrote the background's answering line. So a paid service would get one feed for each category that needs it, not one feed of everything.

Still to be settled with Jerry:
- The background taking over by its words from the song and not by how loud it is, because its microphones also pick up the lead and the band.
- Whether the control room takes over whenever it talks, or only when it speaks to Director, and the words that release control.
- Whether the preacher is one of the leading microphones, and whether a lead's direction, such as "one more time", counts while the background sings.
- Choirs whose parts sing different words, and how to tell what an ad-lib is.

### Whose words to follow

*The order above comes first. Where a row below disagrees with it, the order wins, and the row is brought in line when this is built.*

Both are always compared with the slide that is up, the one that comes next, and then the rest of the song. **What matches the slides decides, and not who said it.**

| What is heard | What it is | What to do |
|---|---|---|
| The lead's words match a slide | The lead is singing the song | Follow the lead |
| The lead's words match no slide, and the background's do | The lead is ad-libbing | Follow the background |
| Both match the same slide | They are singing together | Follow both; the one further along sets the time |
| The lead sings a line, the background sings it back, and the slide that is up or next has that line | Call and response | One slide. Stay on it for both, and don't go forward for the answer |
| The same, but the slides have the line twice, on two slides | Call and response written out | The lead's line is the first slide and the background's is the second |
| Each matches a different slide | One of them is early, or it is a round | The slide the background is on, because a group sings what is written; the lead only when its match is much longer |
| Neither matches | Ad-libs, a break or talk | Hold the slide |
| The lead calls a part: "verse three", "one more time" | A direction | Do it, whatever the background is singing |
| The preacher speaks during a song | Talk or encouragement | Leave it out, unless it is a direction |
| The preacher speaks during the sermon | The sermon | Follow the preacher. The others are only answering |

**Worked examples**, with a made-up song. The slide that is up says "I know the river is wide" and the next says "I know the river is deep".

1. `Lead: oh I know, I know it` · `Background: I know the river is wide` → the lead's words fit any slide and the background's fit this one. Follow the background and stay.
2. `Lead: I know the river is deep` · `Background: (nothing)` → the lead has gone on. Show the next slide.
3. `Lead: I know the river is wide` · `Background: I know the river is wide` → call and response on one slide. Stay.
4. `Lead: somebody ought to thank him` · `Background: I know the river is deep` → the lead is ad-libbing and the background has gone on. Show the next slide.
5. `Preacher: yes Lord` · `Background: I know the river is wide` → stay.

**How the AI is taught this.** A small model follows worked examples far better than rules, so it is given the names, the slide that is up, the next slide and examples like these, always from a made-up song. The plain rules do the table first, because they take no time, and the AI is asked only when they can't tell. Each row above is a check that a branch must pass.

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
| A card came up | It wasn't sure. A guess never moves the service. |

## What was wrong, and how it was fixed

- **It listened and hardly heard (fixed December 2026).** Screens opened the microphone before the computer had said that the newer engine was ready, so it started on the older one and never changed. The engine wasn't part of what a microphone is opened for. Now it is, and nothing opens until the engine is known.
- **It jumped during prayers (fixed December 2026).** Six different ways of moving the service each decided for themselves whether someone was praying, in slightly different ways, and only when a prayer's slide was up. Now PrayerWatch decides, and one gate asks it.

**How to fix the next one:** find why it happened first. If the fix is one more exception beside the others, the rule is in the wrong place. Add the case to the checks with made-up names, and measure on a recording.

## What is known

- Words are the weak part in a song, and understanding is the weak part in talk. Apple's hearing caught about 40% of one song's words.
- On one recorded service, a song's right slide went from 4 of 46 to 32 of 46 with the beat, and the usual delay from 9.75 to 2.25 seconds. That is still too slow and too often wrong to release.
- Bugs that aren't about one model are fixed on `main`. Nothing on `main` is sacred: when a model's branch finds that something here is in the way, it is fixed here and not worked around there.
