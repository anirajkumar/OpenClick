# Trying OpenClick on Windows 11

## Install
1. Run `OpenClick-Setup-<version>.exe`. It is not signed yet, so Windows shows "Windows protected your PC":
   click **More info**, then **Run anyway**. (If Smart App Control is on, it blocks the file with no such button. Tell us.)
2. No administrator password is needed.
3. Choose your AI and paste **your own** API key. Claude is recommended. The provider charges you for use.

## Use
- Type a task and press Enter, or hold **Right Ctrl**, speak, and let go.
- **Esc** or moving the mouse stops it. It works on the main screen only.
- It cannot control windows running as administrator.
- Walkthroughs and 3D use a stronger Claude model and cost more per request.
- Screenshots go to the provider you chose. Close anything private first.

## Checklist (note pass/fail and what you saw)
1. [ ] Installs; Start menu and desktop shortcuts work; the mascot window looks right.
2. [ ] Setup saves; after quitting (tray icon near the clock, Quit) and reopening, no key is asked again.
3. [ ] A wrong key shows a clear error.
4. [ ] "What is the capital of Japan?" shows a short answer.
5. [ ] "Open Notepad and type hello from OpenClick."
6. [ ] "Open Calculator and work out 128 times 46."
7. [ ] "Open wikipedia.org and search for orange."
8. [ ] Clicks land on the right spot at your display scaling (Settings > System > Display > Scale: note the value).
9. [ ] Press Esc during a task: it stops at once.
10. [ ] Move the mouse during a task: it stops at once. A tiny bump should not.
11. [ ] Hold Right Ctrl and say a command: the words shown are right. (If it says to turn on speech, use the button in Settings.)
12. [ ] "Delete the file X" on a test file: it asks before deleting.
13. [ ] Status bar at the top does not block clicks.
14. [ ] With a second monitor: note what happens.
15. [ ] A small mascot follows the pointer while OpenClick uses the mouse, does not block its clicks, and disappears after.
16. [ ] Answers are spoken. "silent mode" stops that; "normal mode" and "talkative mode" bring it back.
17. [ ] "Remember that I like green tea", then "what do you remember", then "forget everything".
18. [ ] "Explain this page": circles land on the right things, each is explained aloud, clicks still work, Esc closes.
19. [ ] "Explain a jet engine in 3D": the model appears; drag turns it, scroll zooms, clicking a part explains it.
20. [ ] "Float on screen" removes the background; the title can be dragged, to a second monitor too.
21. [ ] Ask for the jet engine again: it opens at once, without a new AI request.
22. [ ] "What am I holding?": a preview and countdown appear, one photo is taken, the camera light goes off, the answer is right. The photo goes to your AI provider.
23. [ ] Ask again and press Esc during the countdown: no photo, camera light off.
24. [ ] "Explain what I'm holding in 3D" draws it.
25. [ ] Turn off camera access in Windows Settings > Privacy & security > Camera, then ask: a clear message appears.
26. [ ] Make the main window as small as it goes, then drag it taller: nothing is cut off and there are no scrollbars; the mascot shrinks and hides, Settings scales down.
27. [ ] Repeat at 150% and 200% display scale, with the 3D window too.
28. [ ] Type "turn off Wi-Fi": Wi-Fi goes off and the sad mascot appears; clicks pass through it. Type "turn on Wi-Fi": it comes back and the card leaves.
29. [ ] "Open Bluetooth settings" and "enable AirDrop" open the Bluetooth and Nearby Sharing pages.
30. [ ] "Shut down" only asks. Wait 40 seconds, say "yes": nothing happens. Ask again and answer "no": cancelled.
31. [ ] Save your work. "Restart", then "yes" (or "go ahead", "confirm") within 30 seconds: it restarts. Also try "sign out", "sleep my PC" and "shut down".
32. [ ] With Wi-Fi off, hold Right Ctrl and speak: note whether voice works (we expect it needs the internet).
33. [ ] In Notepad, type something unsaved and close it. Type "what does this dialog say": it reads the question and buttons. Say a button's name: it is pressed. "yes" alone presses nothing.
34. [ ] With that unsaved Notepad open, "restart" then "yes": note whether OpenClick reads the dialog, or Windows closes OpenClick or shows its own blocking screen first.
35. [ ] After a few AI tasks, type "how much have I spent today" and "usage report for this month": numbers appear, with no new AI call. "What can you do" lists these.
36. [ ] Ask it to send a test email to yourself or delete a throwaway file: a card asks first. Wait: not done. Again, "Now": done, and typing still goes to the app. "Don't": not done.
37. [ ] Settings > Safety: turn control off (it can look but not click); try each pointer tolerance; Esc still stops while the card shows.
38. [ ] Type "how do I change my wallpaper": a guide opens and circles the first action. Click it: after a moment the next step is spoken and circled, through to "you did it". Try a wrong click, back, repeat, show me, next, close. Clicking inside the guide does not trigger a new look. Untick "Follow my screen": the full written guide, no circles. Check circles at 150% scaling.
    A following guide left 2 minutes, then a click: it says it is paused; "show me" carries on.
39. [ ] "Show me how to change my wallpaper": it says each step and circles the spot before doing it. Move the mouse to stop, then "let me try": a guide opens. In the guide, "you do it" starts a lesson.
40. [ ] Start a longer task, move the mouse, then type or say "resume": it carries on without repeating finished steps.
41. [ ] Tick "Remind me about events and reminders". "Remind me to stretch in 2 minutes": a card appears and is spoken, once. "Show my reminders", "clear my reminders".
42. [ ] "Add test tomorrow at 1pm to my calendar", then "what's on my calendar tomorrow". With classic Outlook it appears in Outlook; without it, OpenClick says it used its own calendar. An event 11 minutes ahead alerts at 10.
43. [ ] "Remind me to drink water every 2 minutes": it repeats while you work, not while you are away 5 minutes. "Stop reminding me". Add a day-and-time reminder on Settings > Wellbeing a few minutes ahead.
44. [ ] Tick "Track my computer use", limit 3. Watch 4 different YouTube videos or Shorts in Chrome, Edge and Firefox (10 to 20 s each): one warning. "How many videos today", "how much screen time today".
45. [ ] With a test chat open in WhatsApp: "message the person on the screen on WhatsApp". It asks what to say; answer "how is the app doing". It asks approval before sending. Repeat and answer "cancel".
46. [ ] Settings > page 2: pick Gmail, add "work = <address>". "Open my work email". "Find the last email about invoices". "Write an email to <test address> saying hello": it stays unsent; "send it" asks approval.
47. [ ] WhatsApp desktop signed in, test chat only: "send <name> on WhatsApp a message saying test". It opens the most recent matching chat without typing and asks "Is this the right one?". "Yes" types and sends it. Repeat with "no" (it asks for the full name) and "cancel".
48. [ ] Settings > Safety: tick the log, say a few things (include the word password), "Show log", "Delete log".
49. [ ] Test chat only: "send my latest screenshot to <name> on WhatsApp", answer "yes". Check the file arrived and your clipboard is what it was. Also "read my unread WhatsApp messages".
50. [ ] "Can you see me?" opens a preview that stays. "What am I holding?", "watch me, what am I doing?", then "close the camera". Open again and close with the button, then with Esc.
51. [ ] Start a long task, quit OpenClick (and once, restart the PC) partway, reopen: "resume" carries on. With nothing left, "resume" says so. With "Remember recent tasks" on, check the next day that it still knows what you did.
52. [ ] Camera: hold up some writing. It reads correctly in the preview, and "what does this say?" reads it.
53. [ ] "Remind me to drink water in 1 minute". When due: leave the window open: it stays on top without taking your typing, the mascot smiles, the whole text shows, a tone plays and it is spoken. Click it to clear. Repeat in Silent mode (no sound).
54. [ ] Repeat 53 with the window minimised, then closed to the tray: a mascot with a speech bubble appears bottom right, the whole text shows, the window stays away. Drag the mascot (bubble moves with it); click the bubble to close.
55. [ ] "Set a timer for 20 seconds": mm:ss.mmm counts down under the mascot; minimise and it moves to the bubble; restore and it moves back. At zero the mascot jumps, a tone plays and it says time's up. Then "set a timer" (answer "1 minute") and "stop the timer".
56. [ ] Click Talk, say "what time is it", pause: it sends by itself. Again, click Send instead. Press Esc while listening: nothing is sent. Disable the microphone, click Talk: it says no microphone was found. Turn Online speech recognition off: it says to turn it on.
57. [ ] New look: check the window at its usual size and shrunk small; the status pill, mascot rings, activity list, chips and Silent/Normal/Talkative all work. Settings > second page: switch 3D and 2D, and tick the floating mascot, then minimise (drag it; click it to reopen).
58. [ ] Turn Hands-free on. Say "Hey Click", wait for the sound, say "what time is it". Say another command without the wake words. Say "stop listening" (quiet, mic still waiting), then "Hey Click" and "microphone off" (off); neither works without "Hey Click" first. Leave it a minute after waking: it goes back to waiting for "Hey Click". Note any false wake-ups.
59. [ ] Floating mascot (tray menu > Floating mascot): drag it, quit and reopen: same place. Click it, speak, pause: it sends. During a task it is faded and clicks pass through it. A reminder with the window closed appears in its bubble.
60. [ ] Minimise or close the window: the top bar slides in. Click it to talk; watch it show your words, each step and the reply. Start a task that clicks near the top of the screen: the bar must not block it. Ask "what's on my screen": the AI must not mention the mascot or bar.
61. [ ] First run (delete %APPDATA%\OpenClick first): welcome, AI, privacy, voice, ready; Back and Skip work; after Done it does not appear again.
62. [ ] Install the next version over this one, and also uninstall (answer No) then install: the key and settings are still there. %APPDATA%\OpenClick\settings.json contains no readable API key.
63. [ ] Setup: after upgrading it appears once with your AI already filled in. Go through all five steps; "Test my voice" shows your words, or says what is wrong. Run it again from the tray menu.
64. [ ] With Hands-free on, click Talk several times quickly, and toggle Hands-free on and off quickly: no "disposed object" message, and voice still works.
65. [ ] Setup step 4: "Test my voice". If it hears nothing, send back the whole line it shows (reason, microphone, language). Mute the microphone and try again: it should say no sound.
66. [ ] Type “open a new tab”, “scroll down”, “open notepad”, “quit notepad”, “open youtube in chrome”: each happens at once, with no AI step in the list.
67. [ ] Say “put this on the left”, “maximize this window”, “open Downloads on the right”, and “open google.com on bottom left and youtube on bottom right”.
68. [ ] In Notepad, hold Shift + Right Ctrl, speak, release: your words are typed there. Right Ctrl alone still gives a command.
69. [ ] Settings, Cloud voices: pick Cartesia, ElevenLabs or OpenAI, paste a key, Save. Replies use that voice. Disconnect Wi-Fi: the offline line is still spoken in that voice.
70. [ ] Same page: set Voice input to English, Hindi or Telugu; try each service with its key. Click Talk, speak, pause: it sends by itself and understands you. Tap Right Ctrl briefly: nothing is sent.
71. [ ] Phone remote: turn it on (allow Private networks in the firewall box), Copy link, open it on a phone on the same Wi-Fi. Try a command, the trackpad and Stop. Turn on HTTPS and screen view and try again.
72. [ ] Turn the phone remote off: the old link no longer loads. Turn on, press New link: the old link says “Wrong or old link”.
73. [ ] Say or type “quit yourself” and “quit Open Click app”: it says “Goodbye, boss!” and closes (tray icon gone). “quit notepad” still closes only Notepad.
74. [ ] With the window minimised, the top bar stays one line: a long reply scrolls sideways once; while you talk the newest words stay visible.
75. [ ] Guard mode (save your work first). Say “guard my laptop”: 10 s countdown, then every screen is covered. “Owner: unlock” asks for Windows Hello, or locks Windows if Hello is not set up; signing in ends the guard.
76. [ ] While covered: Ctrl+Shift+Esc opens Task Manager, and Ctrl+Alt+Del then Lock and sign in ends the guard. Alt+Tab, the Windows key and Alt+F4 do nothing.
77. [ ] Sit in front of the camera: it greets you once and takes one spoken message. Press a key or unplug the charger: a warning. After unlocking you get the summary and messages; photos are in %LOCALAPPDATA%\\OpenClick\\Guard.
78. [ ] Say “silent guard”: black screen, no sound; a photo is saved for each arrival. A reminder due meanwhile appears only after unlocking.
79. [ ] With Hands-free off, start Guard mode and say “Hey Click, I'm back” in one breath: the sign-in check appears. Also try “Hey Click”, wait, “stand down”. Afterwards Hands-free is still off.
80. [ ] Settings, last page: without classic Outlook it says alerts can't be sent. With it, enter your address and press “Send test alert”: the mail arrives.
81. [ ] Guard mode with an address set: touch the laptop, wait: one email with a photo after about 10 s. Unlock within 10 s: no email. Leave a spoken message: it arrives at once. “Silent guard”: an email per arrival, at most one a minute. Note any Outlook security prompt.
82. [ ] Say “I'm stepping out for a while, just keep an eye on my laptop”: the Guard countdown starts. With no guard running, “I'm back” says it wasn't in Guard mode.
83. [ ] Settings, Wellbeing: turn each habit on and off, change its interval, add a voice nudge and see it listed. Add a reminder with each preset; Save is greyed with a reason when something is missing; delete it. Nothing is cut off or tiny.
84. [ ] Settings, Computer use: turn tracking on, use two apps, reopen the page: total, top apps and the video bar show. Change the limit; clear today's record.
85. [ ] “Show me a human heart in 3D”: it floats with no background, turns by dragging, and clicking empty space reaches what is behind. Try “iPhone 15 in 3D”.
86. [ ] Background ▾: Studio, Space, Sunset, My picture, then None. The choice is remembered.
87. [ ] Background ▾, My 3D models folder: put a heart.obj or heart.stl there and ask for the heart in 3D: your file is shown with part buttons you can click for explanations.
88. [ ] Guard mode: a 10-to-1 ring with a tick each second, clicks pass through it. Then the cover shows the clock, radar rings and mascot, nothing cut off; touching it makes the mascot sad with a count. Silent guard stays black.
89. [ ] “Find hotels in Goa”: it searches, names three with price and rating, and asks which to open, without stopping at “I'll wait”.
90. [ ] With the log on, restart: the empty panel lists earlier requests. “See all & delete”: search, select, delete, confirm; they are gone after a restart. Cancel keeps them.
91. [ ] Floating bar: try Always show, Auto-hide and Hide from Settings, the tray icon's right-click menu, the bar's own right-click menu, and by saying “hide the bar”, “auto hide the bar”, “show the bar”.
92. [ ] Tray icon: grey and still while only waiting for “Hey Click”; coloured and pulsing while listening, working or speaking.
93. [ ] With hands-free on, say “stop listening”: the bar goes away and “Hey Click” brings it back. “Microphone off” (or the tray menu) turns the mic off, and “Hey Click” does nothing.
94. [ ] Set a reminder a minute ahead: it disappears after the time chosen in Settings (20 s by default).
95. [ ] “Sticky reminder to pay rent” and “set a sticky reminder to call Sam in 2 minutes”: each shows 📌 from when due until tapped or “got it”, also after a restart. “Close all reminders” closes all. Nothing shows while Guard mode is on.
96. [ ] With the cursor in Notepad or a chat box: “type hello there in this text box”, then say any sentence and “type that”. The words appear and Enter is not pressed. “Open Notepad and type hello” still goes to the AI.
97. [ ] With hands-free on, start a call or a voice recorder: OpenClick pauses with a sound, and resumes a few seconds after the app lets the microphone go. It must not pause when nothing else is recording.
98. [ ] Ask for something, then say “no, I meant …”: it reruns the earlier request with the correction.
99. [ ] With Wi-Fi off, ask “what’s the time”, “what’s today’s date” and “date and time”: each is answered at once.
100. [ ] In a 3D drawing: “360° view” turns it with the name tags hidden, and stopping puts it back. Click a part or its chip: the view flies in, the rest fades, and it is read out; 360 turns around that part; closing the explanation flies back.
101. [ ] Ask it to run a command in Windows Terminal, to press Enter on a Delete dialog, and to drag a file to the Recycle Bin: each shows the approval card first.
102. [ ] Stop a task with Esc and give another at once: the second one runs.
103. [ ] Phone remote: the link starts with https; ten wrong links from one phone lock only that phone for a minute.
104. [ ] Guard mode: plug in a second screen (it gets covered); unplug the charger with the sign-in box open (alert); end OpenClick in Task Manager (the PC locks and an alert is sent).
105. [ ] During a task say "Hey Click", then a change (or type it and press Enter): the rest of the task follows it.
106. [ ] Move the mouse during a task: a card says it paused. Continue, say "continue", and "stop" each work.
107. [ ] With an approval card up, say "no": it is declined.
108. [ ] Say "open Notepad and click File": it happens without the AI.
109. [ ] Ask it to circle a button: a circle appears, clicks pass through it, "clear the drawings" removes it.
110. [ ] Two screens: work in an app on the second one; clicks land in the right place.
111. [ ] Open a password manager (or add a word to Private window titles), then ask what is on screen and view the phone's screen: that window is black, and clicking in it is refused.
112. [ ] Settings: try Deliberate and Fast action speed.
113. [ ] Hands-free: short commands ("open Notepad", "stop") are sent quickly, and a normal sentence with a short breath in it is not cut off.
114. [ ] Say "open Notepad and click File" with Notepad closed, then open: it is quick both times and the click lands.
115. [ ] The clock button at the top right of the activity box opens past conversations and does not cover any text.
116. [ ] Settings → Eye tracking: it says it needs a face model and stays off (no model is included in this version).
117. [ ] Say "open Chrome with three tabs, one for google.com, one with facebook.com and one with x.com": three tabs open without the AI.
118. [ ] Ask "best Indian restaurant in <your city>" then "directions to it": Maps opens with the place and route. Ask for a 3-star hotel for a date: Booking.com opens with filters and the AI stops before reserving.
119. [ ] Say "yes" after OpenClick asks a question: it carries on instead of saying it is not waiting. While it works, the bar does not block its clicks, and Esc still stops it.
120. [ ] Say "close the app" or "close this": nothing is quit by guessing and OpenClick stays open. Say "close chrome": Chrome closes. "search for shoes on Amazon" goes to the AI; "search for trains to Pune" opens Google.
121. [ ] "remind me to stretch every night" (21:00), "set a timer for an hour and a half" (1 h 30 min), "remember to call Sam in 10 minutes" (a reminder). Put the PC to sleep and wake it: "Hey Click" still works.
122. [ ] Settings → "Open at login": tick it, sign out and in: OpenClick starts in the tray without its window. Turn it off in Windows Settings > Apps > Startup: the switch shows off and ticking it opens that page. Uninstall removes the entry.
123. [ ] Settings → Offline voice: tick "I agree", Download the voices (129 MB), choose Female, then ask a question: the reply is read by the offline voice, sentence after sentence with short gaps. Press Esc while it speaks: the sound stops at once. Choose Male. Say something medical ("what dose of ibuprofen?") and a Guard-mode warning: both use the system voice. Delete the voices.
124. [ ] Settings → Floating bar: try Aura, Island, Orbit, Buddy, small and Big. Right-click the bar for style, size and which parts of the big one show. Orbit and Buddy can be dragged and stay where you leave them after a restart. Aura and Island fold to a thin line after about 4 s of only waiting and open when the pointer rests on them. While a film or a slideshow fills the screen the bar goes away while it only waits. It never covers the taskbar. Clicks beside the card reach the app underneath.
125. [ ] Click the tray icon: the window opens; click again (even quickly twice): it tucks into the bar and the app you were in gets the keyboard back.
126. [ ] First time you touch the PC each day after 5 am a small day-ahead card appears with the mascot reading today's reminders, pinned notes and late items; buttons Stop reading, Read again, Got it. Say "what's my day like" to open it again. In Silent mode it shows but does not read. It waits while the PC is locked, during a call and in Guard mode.
127. [ ] Say "open lamp post" for an app called "LampPost": it opens. Say a near miss ("garden branch" for "GardenBench"): it asks "Did you mean Garden Bench?" aloud even in Normal mode; "yes" opens it.
128. [ ] While a reply is read (hands-free on), say "stop": it stops. Say something new over it: it stops and takes your words as the request. It should not cut itself off with its own voice from the speakers. (Needs online speech recognition.)
129. [ ] Take a screenshot with OpenClick on screen (Win+Shift+S): the bar and window show in it. Ask OpenClick to look at the screen: its pictures (and the phone remote's) never show OpenClick's own windows. Turn on "Hide OpenClick from screen sharing": now Win+Shift+S hides them too.
130. [ ] Minimise OpenClick and watch Task Manager for a minute: it should sit near 0% CPU.
131. [ ] Hands-free: say "Hey Click", then "OK type", and pause. The bar says "Go ahead, I'll type it." Then say a long message with breaths (and words like "remind me" or "every hour"): after about 3 quiet seconds all of it is typed into the focused box, none lost. "OK type … never mind" types nothing. "Type that" still types your previous words.
132. [ ] Say "Hey Click, minimize yourself": OpenClick's own window tucks into the bar and the app you were in keeps its window (also while a task runs). "Show yourself" brings it back; saying minimize again when tucked says "I'm already tucked away." "Minimize this window" still minimises the app in front; "hide the bar" hides only the bar.
133. [ ] Uninstall from Settings > Apps removes it.

The floating bar shows in your own screenshots unless you turn on "Hide OpenClick from screen sharing"; it is never in the pictures sent to the AI.
Do not send screenshots that show private information, and never send your API key.
