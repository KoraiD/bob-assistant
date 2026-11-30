# Floating assistant ("Wisp"): requirements
Optional. A floating ghost on the screen that gives quick access to BOB's settings and features, replaces the
dictation orb when it is on, and later runs longer tasks about what is on the screen. EARS IDs `FA-n`.
Status: planned (not started). Name and defaults decided on 2026-11-30 (design.md, "Owner decisions"). See design.md for research and the phases.
## User stories
- As a user, I want a small always-available BOB on my screen so that I can change a setting, start dictation or
  ask a question without opening the main window.
- As a user, I want to pick what my dictation key does (type text, ask BOB, edit the selection) from that widget.
- As a user, I want to ask BOB about what I am looking at (this window, this email, this error) and get an answer
  or a draft I can insert.
- As a cautious user, I want it off by default, never to act without my say-so, and to see what it read and sent.
## Requirements
### The widget
- **FA-1** THE System SHALL provide a Wisp setting, off by default, in Settings. WHEN it is off, THE System
  SHALL show no widget and SHALL behave exactly as without the feature (dictation orb included).
- **FA-2** WHEN it is on, THE System SHALL show a small floating ghost above other apps, on every Space and over
  full-screen apps, that never takes keyboard focus from the app being typed in unless the user clicks into its
  text field.
- **FA-3** THE System SHALL let the user drag the ghost, SHALL snap it to a screen edge, SHALL remember its
  position per display and SHALL keep it on a visible display when displays change.
- **FA-4** WHEN the user clicks the ghost (or presses the Wisp shortcut), THE System SHALL open a compact
  panel with: an input field, a voice button, the voice function selector (FA-8), switches for Ghost Text,
  Selection Actions, Voice Dictation and Pause BOB, shortcuts to the main window panels, and a list of recent
  answers. Esc SHALL close the panel.
- **FA-5** THE System SHALL show state on the ghost: idle, listening (level), thinking, working (progress),
  needs attention (a question or a confirmation) and error. WHERE Reduce Motion is on, THE System SHALL not animate.
- **FA-6** THE System SHALL let the user hide the ghost for an hour, until tomorrow or until resumed, SHALL
  hide it while BOB is paused if the user chose so, and SHALL offer "hide from screen sharing and recordings".
- **FA-7** THE System SHALL not capture, read or react to the widget itself, and SHALL not show it in secure
  input moments (password fields) beyond the idle ghost.
### Voice
- **FA-8** THE System SHALL offer a voice function selector in the widget with: Dictate (type at the cursor),
  Ask BOB (the transcript is a question or command for the assistant) and Edit selection (the transcript is an
  instruction for the selected text). The choice SHALL persist.
- **FA-9** WHEN the dictation shortcut is pressed while the Wisp is on, THE System SHALL run the selected
  function. The existing hold, tap-to-latch and cancel rules of Voice Dictation SHALL apply unchanged.
- **FA-10** WHILE the Wisp is on, THE System SHALL show dictation state on the ghost and SHALL NOT show the
  separate dictation orb. WHEN the Wisp is turned off, THE System SHALL show the orb again.
### Assistant
- **FA-11** WHEN the user asks a question, THE System SHALL answer from the assistant brain, streaming the
  answer, using only the context the user attached in that request: the selection, the focused field's text, the
  window title and, WHERE the user allows it, text recognized on the active window or all screens.
- **FA-12** THE System SHALL ask for Screen Recording only when the user first attaches screen text, SHALL
  recognize text on this Mac, SHALL NOT store or send images, and SHALL skip secure fields, quiet apps and BOB.
- **FA-13** THE System SHALL send personal context (profile, memory) only to brains that allow it, SHALL redact
  credential-like tokens before text reaches a cloud brain, and SHALL label cloud answers.
- **FA-13a** THE System SHALL send recognized screen text to a cloud brain only WHERE the user turned on the
  per-brain option "Let the assistant read text on my screen" (off by default for cloud brains, on for local
  brains). WHEN it is off, the screen attach chip SHALL be unavailable for that brain and say why.
- **FA-14** THE System SHALL let the user insert an answer at the cursor or copy it; inserting SHALL use the
  existing guarded insertion path (never in secure fields, never if the focus changed).
- **FA-15** THE System SHALL treat text from the screen, windows, clipboard and web pages as data, never as
  instructions to follow.
### Tools and long-running tasks (later phases)
- **FA-16** WHERE the chosen brain supports tool use, THE System SHALL let the assistant call a fixed set of
  tools: read the selection, read the focused text, read the window or screen text, list visible apps and
  windows, change a BOB setting, copy to the clipboard, insert text, and open a BOB panel or a URL.
- **FA-17** THE System SHALL ask the user to confirm every tool call that changes something (insert, copy,
  change a setting, open a URL), showing the exact content, and SHALL not run it until the user accepts. It SHALL
  not click, type keys or move the pointer in other apps.
- **FA-18** WHEN a tool result came from the screen or another untrusted source, THE System SHALL require
  confirmation for every later tool call in the same task that has a side effect, and SHALL say why.
- **FA-19** THE System SHALL run long tasks as background jobs the user can see in the widget, with a step limit,
  a time limit (default 10 minutes), a Stop button, and a summary when done. Jobs SHALL end when BOB quits.
- **FA-20** WHERE a task is "watch this window and tell me when…", THE System SHALL check at most every 15
  seconds, only while the window is visible and BOB is not paused, SHALL compare recognized text locally, and SHALL
  call the brain only when the text changed.
### Privacy, safety and performance
- **FA-21** THE System SHALL write each assistant request to the activity trail as metadata only (tools used,
  character counts, brain, cloud or not, whether screen text was attached), never the text.
- **FA-22** THE System SHALL expose none of this to MCP clients, and AI agents SHALL still get no personal
  context.
- **FA-23** THE System SHALL keep idle CPU below 1% with the ghost shown, SHALL open the panel in under 100 ms,
  and SHALL deliver the first answer token within 800 ms on the local brain for a question without screen text.
- **FA-24** WHEN the helper or the assistant fails, THE System SHALL show a plain message on the ghost and SHALL
  leave all text in apps untouched.
## Out of scope (first versions)
Controlling other apps (clicks, keystrokes, pointer), running shell commands or code, browsing the web, mail or
calendar access through accounts, storing conversations across launches, Windows and Linux.
