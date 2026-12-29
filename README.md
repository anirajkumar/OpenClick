<p align="center">
  <img src="Resources/AppIcon-Source.png" width="128" height="128" alt="OpenClick icon">
</p>

<h1 align="center">OpenClick</h1>

<p align="center">
  A hands-free voice assistant for your Mac. Say what you want; the AI you choose sees your screen and does it.
</p>

## What it does

- **Voice control:** say "Hey Click" and keep giving commands until you say "stop listening" (hides the bar until "Hey Click"; "microphone off" turns the mic off). Or hold Right Option to talk.
- **Instant commands:** "open Notes", "quit WhatsApp", "open a new tab", "open irctc.co.in" run immediately, with no model call.
- **Screen agent:** for anything else ("click the bookmark and copy the hero text"), the AI looks at the screen and clicks, types and presses keys.
- **Answers questions:** "how are you?" or "what's the capital of Japan?" get a short spoken reply.
- **Menu-bar mascot and status bar:** tuck the window away and watch progress in the top-centre bar. Tap it to stop.

## Quick start

1. Build it (needs only the Xcode Command Line Tools):
   ```bash
   make ARCH="$(uname -m)" CODESIGN_IDENTITY=-
   open build/OpenClick.app
   ```
2. Choose your AI in the setup guide: Claude (default, `claude-haiku-5-5`), OpenAI, Gemini, OpenRouter, Ollama on your Mac, or any OpenAI-compatible address. Claude is the best tested; the others are new. Screenshots and your request go to the provider you choose.
3. Grant **Accessibility** and **Screen Recording** (System Settings → Privacy & Security), plus **Microphone** and **Speech Recognition** when asked. Relaunch once.
4. Optional: move OpenClick to Applications and switch on **Open at login** (in the setup guide or Settings). It then starts quietly in the menu bar, without its window, so reminders and the phone remote keep working after a restart. macOS lists it under System Settings → General → Login Items, where you can also turn it off.

Ad-hoc signing (`-`) resets permissions on every rebuild. For stable permissions, sign with a local certificate named `OpenClick Dev` (`CODESIGN_IDENTITY` defaults to that name).

## 3D explanations

Click a part to fly in to it, with the other parts faded and the fuller explanation read out. "360° view" turns the model slowly, round the chosen part if there is one. A downloaded model of your own is one object, so it turns but cannot zoom to named parts.

Say "explain a jet engine" or "show me a heart in 3D" and a labelled model made of simple shapes appears: drag to turn it any way, click a part to read and hear about it, or press "Float on screen" to drop the window background. "Explain this" sends a screenshot along. With Claude this uses `claude-sonnet-5-5`, so it costs more than an everyday task.

Models float on the screen by default; the Background button puts them on a studio, space, sunset or your own picture. For a photorealistic model, put a file such as `heart.usdz` (also OBJ, STL, DAE) into Background › My 3D models folder, then ask for "a heart in 3D". Your file is shown instead of a drawn one.

## Finding and booking

- "Find me the best Indian restaurant in Vijayawada on Google Maps and show me the directions": it picks one by rating and number of reviews, then opens the route.
- "Book me a room for 2 adults at a 3 star hotel in Vijayawada for 29th December, under 3000 rupees a day": it opens Booking.com with those filters, picks the best match and asks before reserving. You fill in your details and pay yourself.
- "Go to a Wikipedia page and click links until you reach Elon Musk": it uses only the links in each page.

Your last five requests and answers from the past hour go along with each new one to your AI provider, so "now find a restaurant" means in the same city. They are kept in memory only.

## Screen walkthroughs

Say "explain this", "walk me through this page" or "show me where …": OpenClick circles things on your screen, points at them and explains each one. Nothing is clicked or typed, and Esc ends it. A screenshot goes to your AI provider.

The last 20 drawn models are kept on your Mac, so asking for the same thing again (or "show the T-Rex again") opens it at once with no AI request. Say "draw a new one …" to redraw. "Forget everything" deletes them.

## The HUD

When the window is tucked away, a small HUD shows what OpenClick is doing, and your words as it hears them. Pick one of four styles in Settings or by right-clicking it: **Aura** (a glow along the top edge, the default), **Island**, **Orbit** or **Buddy**. Drag Orbit and Buddy anywhere.

While Aura or Island only waits, it folds up to a thin line so you can use what is under it; rest the pointer on the line to open it. Clicks beside the HUD go through to the app below.

Click it to make it big: what you said, progress, buttons for the moment, your next event, timer and nudges. Right-click any part to hide it. It leaves the screen while an app is full screen, such as a film, and comes back when you say "Hey Click" or it has something to tell you. "Hide the bar" and "show the bar" work by voice. It isn't in the screenshots sent to the AI.

Click the menu-bar mascot to open the window, and again to tuck it away. Command-M tucks it into the HUD and gives the keyboard back to the app you were in; Command-W closes it and turns listening off. "Minimize yourself" and "show yourself" work by voice.

## Voice modes

Pick Silent, Normal or Talkative in the window, or say "silent mode", "normal mode" or "talkative mode". Silent says and plays nothing. Normal gives short replies. Talkative says when it starts, confirms quick actions and answers at more length.

## System commands

"Shut down", "restart" and "log out" ask first; answer "yes", "confirm" or "go ahead" within 30 seconds, or "no" to cancel. "Put the computer to sleep", "turn Wi-Fi off" or "on", "open AirDrop" and "Bluetooth" act at once. They use no AI and no key. macOS asks once before OpenClick may control System Events. When the network drops, a card shows you are offline until it returns.

## Dialogs

If an app holds up a shut down with a question, OpenClick reads it out and asks which button you want. Any time, say "what does this dialog say?" and then the button's name. It uses no AI.

## AI usage and cost

Ask "how much have I spent today", "tokens used this week", "usage report for this month", "what did the last request cost" or "which model am I using". Only token counts are stored on your Mac, and answering uses no AI. Costs are estimates for OpenClick's own requests, with prices known for Claude and Ollama; usage before this feature was added is not counted.

## Safety

OpenClick shows a card before it clicks something named like Send, Delete, Pay, Confirm, Allow, Install or Reset, presses a sending shortcut, runs a command in a terminal, submits a page that has a payment button, drops something on the Trash, opens an address that passes information to a site you didn't name, or types into a password field. Choose Now, or it is not done when the countdown ends. It goes by what a button is called, so one without a name isn't caught. Settings, under Safety, sets the countdown, turns mouse and keyboard control off, and sets how far the pointer may move before a task pauses. Esc twice always stops.

Passwords, 1Password, Bitwarden, Keychain Access, LastPass and Dashlane are private from the start: blacked out in every screenshot (the phone remote's too), and the AI may not click or type in them. Change the list in Settings, under Safety, and add words from window titles, such as your bank's name, to cover websites. That works by the title of the window, so only while that tab is the one showing. If OpenClick can't read the list of windows, it takes no screenshot. OpenClick's own window, floating bar and mascot are left out of the screenshots it sends to the AI and the phone remote, and the AI's clicks go through them. They do show in your own screenshots, recordings and shared screens; to keep them out of those too, turn on "Hide OpenClick from screen sharing" in Settings, under Safety.

## While it works

- Change the task: say or type "keep the bar chart, but put the legend on the right". It drops what it was about to do and goes on from there. In a conversation you needn't say "Hey Click" again.
- Pause: say "wait" or "pause", or move the mouse. Nothing is clicked, typed or sent until you say "continue", press Continue, or tell it something new. After ten minutes it stops; "resume" still works.
- A card is declined by saying "no". A yes has to be pressed.
- Say "circle the total", "point an arrow at the settings button" or "put a note there saying check this". It draws on top of any app; nothing in the app changes, and the screenshots sent to the AI leave it out. Say "clear the drawings" or press Esc; they go by themselves after two minutes.
- "Open Notes and write…" opens Notes while you are still talking (English speech recognised on your Mac). Opening an app is the only thing done early.
- "Open Notes and click New Note" runs on your Mac with no AI when it knows every part; otherwise the AI carries on from there.
- With several screens it looks at the one you are working on, and the AI can ask to see another. This means any of your screens may be sent to your AI provider during a task, not only the main one.
- Settings, Safety, Action speed: Deliberate, Balanced or Fast.

## Tutorials

Ask "how do I…" about your Mac or a website and OpenClick writes a step-by-step guide in a small window and reads each step. It follows along: it circles the one thing to click, and after your click or Return it looks again and gives the next step, up to 25 looks a guide. It pauses after two minutes without a new step, or three clicks that lead nowhere, until you say "show me". A "how do I" question opens a guide only when it is about the computer or a website. Each look sends a screenshot to your AI provider; untick "Follow my screen" for a written guide with no screenshots. Say "next", "back", "repeat" or "close the guide"; "show me" looks again. Guides come from the model's knowledge, so menus may differ.

Your wording picks who does the work. "Open my usage" just does it. "Guide me…" or "how do I…" points while you click. "Show me how to…" does it for you, saying and circling each step before it acts. In a guide, "you do it" hands over; in a lesson, "let me try" opens a guide. If a task pauses because you touched the mouse, say "continue".

## Offline voice

On Macs with an Apple chip, choose "Offline voice" in Settings, under "Voice for spoken replies". Agree to its licence, download it once (129 MB, 145 MB on disk), then pick Female or Male. After that it works without internet and replies aren't sent anywhere. **The voice is made by a computer.** It reads 31 languages; the system voice reads the others (Telugu, for example), replies that look medical (the licence rules out medical advice), and what Guard mode says to visitors. The first reply after a break takes a moment longer while the voice loads, and it leaves memory again after five idle minutes.

The voices are Supertonic 3 by Supertone, under OpenRAIL-M with limits on use: see [THIRD-PARTY.md](THIRD-PARTY.md).

## Only your voice

Settings, "My voice", "Learn my voice": read three sentences, say "Hey Click" three times, then once more to check it knows you. It waits for you to finish each one. After that, "Hey Click" and commands from other voices are ignored (Guard mode still takes messages from visitors). It runs on this Mac and only encrypted numbers describing your voice are kept. It helps in a noisy room; it is not a password, and it can't remove voices talking over yours.

If it can't tell whether it was you, it asks you to say it again. If your recording can't be used, "Hey Click" answers nobody until you learn your voice again or untick "Answer only to my voice". Say "no, I meant …" to fix the last request instead of repeating it.

**Talking over it.** In a conversation, just start talking while OpenClick speaks: after about three words it stops and takes what you said. At other times say "Hey Click" or "stop". It compares what the microphone hears with what it is saying, so its own voice from the speakers doesn't stop it. A single "yes" doesn't count, and a reply in another language stops only for "Hey Click" or "stop".

**Eye tracking (off by default).** Turn it on in Settings and look at nine dots once. Then say "Hey Click, open this" or "click this" while looking at something on your main screen. A ring shows what it picked. The camera is on from "Hey Click" until OpenClick goes back to sleep; pictures are turned into numbers on your Mac and are never saved or sent. A webcam is not precise, so it picks the nearest clickable thing and works best on larger ones. Send, Delete and Pay buttons still ask first.

OpenClick also pauses while another app is using the microphone, such as during a call (macOS 14.2 or later).

The voice model is `wespeaker_v2`: WeSpeaker's VoxCeleb ResNet34-LM, via [pyannote](https://huggingface.co/pyannote/wespeaker-voxceleb-resnet34-LM), converted and compressed for Core ML by [Fluid Inference](https://huggingface.co/FluidInference/speaker-diarization-coreml), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It is included unchanged from their release.

## Calendar and reminders

Say "remind me to call Sam at 5 pm", "add lunch tomorrow at 1 to my calendar", "what's on my calendar today" or "show my reminders". These stay on your Mac. Tick "Remind me about events and reminders" in Settings to have OpenClick speak up 10 minutes before an event and when a reminder is due, while it is running. Google or Outlook calendars work once added in System Settings, under Internet Accounts.

**Your day ahead.** The first time you use the Mac each day (from 5 am), a small card shows today's events, reminders, pinned notes and anything overdue, and the mascot reads them to you. In Silent mode it only shows them. Say "got it" to close it, or "what's my day like" to see it again. Turn it off in Settings, under Calendar and reminders. It waits while the screen is locked, during calls and in Guard mode, and it isn't in the screenshots sent to the AI.

## Wellbeing

Say "remind me to drink water every 45 minutes" (or tick the nudges in Settings) and "stop reminding me". Nudges count only time you are at the computer, and start again when you open the laptop or come back after half an hour (after five minutes for resting your eyes, standing up and other breaks). For set days, say "remind me to call mom every Monday at 6 pm" (or "every weekday at 9:30", "every day at 22:30"), or add them in Settings; these fire while OpenClick is running. Tick "Track my computer use" to ask "how long have I been on the computer today" and to be warned after more than 5 videos a day. It reads the front browser page's address to spot videos; today's app time and a video count (addresses only as fingerprints) stay on your Mac. Videos in phone apps, desktop apps or autoplaying feeds are not counted, and it does not read Apple's Screen Time.

## Guard mode

Say "guard my laptop" or "keep an eye on my laptop", and after ten seconds OpenClick covers the screen and watches through the camera. It greets whoever turns up, offers to take a message, and warns anyone who touches the keyboard or trackpad or unplugs the charger. "Silent guard" keeps the screen black, says nothing and takes photos. Say "Hey Click, I'm back" (or press "Owner: unlock"), then confirm with Touch ID or your Mac password. If you press Cancel instead, it goes on guarding without raising the alarm; a photo is kept in case it wasn't you, and doing it again within five minutes does raise it.

Faces are detected on your Mac. "Learn my face" in Settings lets it greet you by name and go straight to Touch ID; this is a convenience, not security, and only numbers describing your face are stored, encrypted on this Mac with a key kept in your Keychain. If the AuraFace v1 model (Apache-2.0, about 125 MB) is in OpenClick's Application Support folder as `auraface_v1.mlmodelc`, faces are matched with it, on your Mac; without it they are compared as pictures, which light and background can fool. Learn your face again after adding it. Photos are kept for three days in Pictures › OpenClick Guard. Add your number or Apple ID under Settings › Guard mode to receive them by iMessage, and press "Send test alert" once. It is a watchman, not theft protection: keep the lid open, and note that Force Quit still works: OpenClick then turns the display off and sends the alert. Have macOS ask for your password as soon as the display turns off (System Settings › Lock Screen). Secretly photographing people is restricted in some places.

## Email and messages

"Search my mail for the invoice" or "write an email to Sam about Friday" uses the built-in Mail app (say Gmail or Outlook to use those). It leaves a draft; say "send it" to send, and approve the card. What it reads on screen in your mail goes to your AI provider like any screenshot.

"Text Sam saying I'm running late" or "send an iMessage to Sam" looks the person up in Contacts (macOS asks permission once), drafts in Messages without the AI, and presses Return only when you say "send it".

In Settings, under Email and messages, choose Mail, Gmail or Outlook and list your accounts ("work = me@company.com"; the first is the default), or say "use Gmail for email". "Open my work email" opens that account. The account addresses are part of the instructions sent to your AI provider.

"Send Murali on WhatsApp a message saying I'm on the way" opens the chat with the message typed (the number in Contacts needs its country code; otherwise the agent searches in WhatsApp). If several contacts match, OpenClick asks which and remembers your pick.

With a cloud voice chosen, OpenClick saves a few fixed phrases ("We're offline", "We're back online") in that voice so they sound the same without a network. Replies are never saved.

For WhatsApp, OpenClick opens the app, finds the most recent chat matching the name (the screen goes to your AI provider), asks "Is this the right one?" and types and sends only after you say yes.

Also on WhatsApp: "send the invoice PDF to Murali on WhatsApp" or "send my latest screenshot to …" (newest match in Desktop, Documents, Downloads or Pictures, sent after you confirm the chat), and "read my unread WhatsApp messages", "what did Sam say on WhatsApp", "call Sam on WhatsApp".

"Can you see me?" opens the camera and leaves it open. A picture is taken only when you ask about what it sees (a few, a second apart, when you say "watch me" or "what am I doing"). Say "close the camera" or press ✕; Esc stops everything.

## Troubleshooting log

Off unless you tick "Keep a log on this Mac" in Settings. It records what you said, what OpenClick did and said, in `~/Library/Logs/OpenClick/openclick.log` (at most two 1 MB files). It can contain names and message words; it never contains keys or screenshots and is not uploaded. Lines mentioning passwords or codes, and dictated text, are left out.

If a task is cut off (you pressed Esc, left it paused, the connection or the AI account failed, or OpenClick restarted), say "resume" within 12 hours. The unfinished task and its steps, without the words it typed, are kept on your Mac until it finishes.

With "Remember my recent tasks" on, the first request of each day condenses earlier days into a short summary (one small AI call), so the history stays short.

Say "set a reminder" and OpenClick asks what and when. "My reminders for today" reads only what is due today and counts the overdue ones.

When a reminder or event you added by voice is due, a tone plays and the OpenClick window comes forward, where the mascot shows the whole reminder and says "Hey Boss!" with it (in Silent mode it only shows it). If the window is minimised or closed, the floating mascot says it in a speech bubble instead. OpenClick has to be running.

The popup closes itself after 20 seconds (change it in Settings, "Reminder stays for"). Say "sticky reminder to pay rent" for one that stays until you tap it or say "got it"; "close all reminders" clears them. Sticky reminders are kept by OpenClick on this Mac and are not added to Apple Reminders.

Say "set a timer for 2 minutes" for a countdown to the millisecond under the mascot (in its speech bubble when the window is minimised). It jumps and tells you when time's up; "cancel the timer" stops it. It goes by the clock, so it also survives sleep and a restart of OpenClick.

## Camera

Say "what am I holding?", "how do I look?" or "use the camera …". The preview stays open until you close it (see above); when your question opens it, it counts down from three. Only the photos taken when you ask are sent to your AI provider and are not saved. macOS asks for camera permission the first time.

## Memory

Say "remember …" to save a fact, "forget that" or "forget everything" to remove it. Recent tasks are remembered only if you switch that on in Settings. With it on, OpenClick writes itself a handover note the next day: what is unfinished, plans with their dates, and preferences. Both live in `~/Library/Application Support/OpenClick/memory.json`, readable only by your account, and go along with requests to the AI provider you chose.

## Safety

- Esc twice, saying "stop", tapping the status bar or the Stop button all stop the agent. Moving the mouse pauses it.
- It asks before the actions listed above, and the AI is told to ask before anything else that can't be undone. This is a safety net, not a guarantee: keep an eye on it when money or accounts are involved.
- Hold Right Command to dictate straight into the focused text field; hold Right Option to give a command. Wait for the pop, then speak; pressing another key meanwhile, as for a special character, cancels it.
- Or say "type …": any sentence with "type" in it goes into the focused field ("see you at five, type that here"; "type that" repeats what you just said). Nothing is sent. Sentences that start with "open", "search", "remind", "set", "show me" or "how do I" are handled as usual, and so are questions such as "what type of car is this?".
- Phone remote (off by default, Settings): your iPhone's browser sends commands over your Wi-Fi.
  It uses HTTPS with a certificate made on your Mac, which you install once on the iPhone, and a secret link. You can turn HTTPS off, but then anyone on the same Wi-Fi could copy the link.
- Instant window commands, without Claude: "open irctc.co.in on bottom left and google.com on bottom right",
  "open Downloads and stack it on the right", "maximize this window".
- API keys are encrypted on your Mac with a key kept in your Keychain.
- Voice is recognised on-device. If you choose Telugu or Hindi in Settings, what you say after the wake
  phrase (or while holding Right Option) is sent to Cartesia to be transcribed.
- If you choose a Cartesia or ElevenLabs voice, spoken reply text is sent to that provider.

## Development

```bash
make check        # type-check, run tests, validate plists
git diff --check
```

## License

MIT. See [LICENSE](LICENSE). The offline voices and other third-party parts have their own terms: [THIRD-PARTY.md](THIRD-PARTY.md).

## Credits

OpenClick began from [FreeFlow](https://github.com/zachlatta/freeflow) by Zach Latta and its contributors, used under the MIT License (see [LICENSE](LICENSE)).
