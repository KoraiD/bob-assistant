# Demo video script (under 3:00)
Voice-over text, what is on screen, and what to do, scene by scene. About 330 spoken words, which fits 2:45 at a
calm pace. Read it aloud once with a timer and trim sentences, not scenes, if you run over. Judges are not required
to watch past 3:00, so the strongest material comes first.
## Setup (do this before pressing record)
- Install **BOB 0.5.0-beta.2 from the DMG** and run it from Applications. Do not show a development build.
- Focus mode on, notifications off, desktop icons hidden, Dock hidden or small. Quit Kiro, Slack, browsers and
  anything with personal content.
- Use only Apple apps on screen (TextEdit or Notes, Mail with no real account). No third-party logos or brand names
  in the picture. No music, or music you made.
- Prepare a TextEdit document with this text, typed fresh during the take: nothing pre-filled except scene 4.
- In BOB: Personalize profile cleared or sample data, Ghost memory cleared (Ghost Text > Remembered phrases).
- Scene 4 text, pasted into TextEdit before the take: `hey, just wanna say the report is kinda late bc the data was messy, sorry, will send asap`
- Record 1080p or more with ⌘⇧5 (Record Selected Portion). Turn the microphone on for scenes 5 and the voice-over.
- Do a full dry run. BOB's first suggestion after launch can be slower while the model warms up; open BOB 30 s before.
## Script
**Scene 1, the problem (0:00 to 0:15).** Screen: a blank TextEdit window.
> "AI writing help usually means leaving the app you are in, pasting your text into a chat window, and sending it to
> someone else's server. I wanted it everywhere I type, on my own Mac, with the model I choose."

**Scene 2, meet BOB (0:15 to 0:30).** Screen: the BOB window, Overview. Move the mouse over the ghost so its eyes
follow.
> "This is BOB, Bring Your Own Brain. A friendly ghost that lives in the menu bar and brings three things to every
> app: Ghost Text, Selection Actions and Voice Dictation."

**Scene 3, Ghost Text (0:30 to 1:05).** Screen: TextEdit. Type "Thanks for your message, I will" and pause.
> "Ghost Text. I pause, and BOB suggests the next words, right at the cursor."

Press `Tab` twice, then `⇧Tab`. Then type "I will recieve" and pause; the fix appears; press `Tab`.
> "Tab takes a word, Shift-Tab takes the rest. It fixes typos too, and fills a gap when I edit the middle of a
> sentence."

Click inside a sentence, pause, show the gap suggestion.
> "It runs on a small model on this Mac. No network."

**Scene 4, Selection Actions (1:05 to 1:35).** Screen: the pre-pasted rough text. Select it, press `⌘⇧J`.
> "Selection Actions. I select a rough message and press Command Shift J."

Choose **Make professional**; the text is replaced. Press `⌘Z`.
> "It is replaced in place, and Command Z gives me my original back. I can add my own actions with their own shortcuts."

**Scene 5, Voice Dictation (1:35 to 2:05).** Screen: TextEdit, new paragraph. Hold `⌥Space`, say: "Please move our meeting
to Thursday afternoon." Release.
> "Voice Dictation. I hold Option Space and speak."

Select the sentence, hold `⌥Space`, say: "make this friendlier".
> "If I speak over a selection, BOB edits it. Speech is recognized on this Mac, and audio is never saved."

**Scene 6, bring your own brain (2:05 to 2:25).** Screen: BOB, Brains, then Personalize.
> "BOB is brain-agnostic. The built-in model runs locally. I can add Ollama, LM Studio or a cloud model, which is
> clearly labeled, and personal context only goes to brains I allow."

**Scene 7, privacy, shortcuts and agents (2:25 to 2:40).** Screen: Settings > Shortcuts, then Settings > Activity
(sizes only, no text).
> "Every shortcut can be changed or turned off. The activity list shows what was sent, as sizes, never my text. And
> Kiro can use BOB's models through MCP."

**Scene 8, close (2:40 to 2:50).** Screen: the README or the repository page, URL visible.
> "BOB, Bring Your Own Brain. A Rust core, a Swift helper, llama.cpp, whisper.cpp and a React interface, stitched
> together for the Frankenstein category, and built with Kiro. Link below."

## Shots to cut if you run long
Scene 6's Personalize part, the gap suggestion in scene 3, the "own actions" sentence in scene 4.
## Kiro in the video (optional 10 seconds, strong for the judges)
Show `.kiro` in the repository: specs, steering, hooks. One sentence: "Nine specs, seven steering files, seven
hooks and two custom agents drove the build; every step is in the repository."
## After recording
Trim under 3:00, upload to YouTube as **Public**, title "BOB: Bring Your Own Brain (Kiroween 2026)", add the
repository link in the description, and check it plays while logged out.
