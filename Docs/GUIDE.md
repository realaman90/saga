# Guide

Everything Saga does and how it checks itself. New here? Start with the [README](../README.md).

Saga is a native Mac assistant for typed or spoken requests. Drag the floating bar to any point on the active display. Open **Saga Settings** with ⌘, while Saga is active, or right-click the bar. **Stop** ends the active voice session and task.

```text
Standard
Typed request ─────────────────┐
Microphone → Speech → text ────┴→ Task model → Mac checks → action
                                     ↑             ↕           │
                                     │       Decision model    │
                                     └──── fresh evidence ─────┘
Native Live
Voice ⇄ Live provider ⇄ Reasoning ⇄ Saga checks ⇄ Mac action
         ↑
  Optional front window
```

## First launch

1. Install the app in a stable location such as `~/Applications`. Start that copy. The floating guide opens the relevant pane in System Settings. You can reopen it from **Talk and see → Show me**.
2. Drag the whole app row from the guide into the permissions list for device control (Accessibility). If the app is already listed, turn on its switch. This gives Saga broad control over other apps. Confirm any macOS authentication yourself.
3. For screen access, repeat in **Screen & System Audio Recording**. The strip hides when you drop the app into Settings. Saga checks macOS grants for the running copy before acting. These checks take no screenshots. If macOS requests a restart, reopen the same copy. **Talk and see → Show this copy in Finder** reveals it. The guide’s menu also offers **Show in Finder** and a native request if dragging is unavailable.
4. In **Brain**, pick one of the four ready-made setups, or press **Change** beside **Thinks** and pick a brain. Saga asks for a key when it needs one. **Quick decisions**, **Listens** and **Talks back out loud** already work without a choice. In this guide, *task model* is whoever thinks, *decision model* is whoever makes quick decisions, and *Native Live* is OpenAI or Gemini talking out loud. **Do they work?** sends a small, potentially billable test request to whoever thinks or makes the quick decisions. It does not open the microphone, capture the display, or operate other apps.
5. Saga sees your screen from the start: when you ask something, your task model can get a checked picture. The guide says so before macOS asks. Turn it off with **Talk and see → Let Saga see the screen**, and it stays off for every model until you turn it on again. A text-only model works without pictures. When a model’s own list doesn’t say whether it takes pictures and it refuses one, Saga tries one plain grey square, and then goes on without pictures.
6. Start with a low-risk request such as “Make a sample monthly budget with three expenses.” Generated workbooks are kept under `~/Library/Application Support/Saga/Workbooks`. Use **Talk and see → Spreadsheets I made** to find them.

## Talk to it

| What you do | What happens |
|---|---|
| Hold ⌘ and talk | Saga listens while the key is down and starts when you let go. It works in any app, also while a task runs. |
| Hold ⌘ and press another key, click or scroll | It was a shortcut. Nothing you said is used. |
| Tap ⌘ twice | Saga keeps listening. Twice again and it stops. |
| Say “stop” | Everything stops at once, also with the key down. |

Pick another key under **Settings → Shortcuts**. What you say with the key held goes to the speech service you chose, or stays on the Mac with Apple Speech, and is one request however many pauses it has. If a part of it can’t be written down, none of it is used and Saga asks again. A question on the screen is only answered by words said after it appeared.

macOS doesn’t tell an app that another one uses the same key. Saga notices when another app opens the microphone together with the key, tells you and moves to the next free one: left or right ⌘, then ⌃, then ⌥. Shortcuts that belong to macOS itself can’t be picked.

Saga comes to the screen you’re using when you start talking or typing, and goes along to the screen it works on. When it’s done it goes back to the notch, or to the place you dragged it to. Turn off **Talk and see → Follow me to the screen I’m using** to keep it in one place.

Saga listens with the screen on, unless you turned **Let Saga see the screen** off. A company that talks back out loud is asked about once, when you click the microphone. After that Saga starts the same way. Change it in the **⋯** menu, under **Talk and see**, or with an ⌥-click on the microphone.

## Native Live

In **Brain → Talks back out loud → Change**, choose OpenAI or Gemini. Saga asks for the key if it isn’t saved. **Who thinks meanwhile** decides whether your own brain or the voice does the thinking. The microphone stays off until you start a session. Choose **Start voice only** or **Start voice + share front window** from the mic button. Both modes use direct audio with spoken replies. Neither requires Apple Speech or a separate transcription key. Live time, video and reasoning can be billed separately.

| Voice model | System 2 | Typed requests outside a call |
| --- | --- | --- |
| [Gemini Live Duplex 1](https://aistudio.google.com/docs/live-api/duplex) | Built-in reasoning and tools | Gemini Helium |
| [OpenAI GPT-Live-1.2](https://developers.openai.com/api/docs/guides/live-delegation) · Automatic | GPT-6 Luna through Responses delegation | GPT-6 Luna |
| OpenAI GPT-Live-1.2 · My Standard task model | Saga runs your selected task model, including its thinking and Fast options | Same task model |

GPT-Live voice-only sessions use an [OpenAI WebSocket](https://developers.openai.com/api/docs/guides/voice-websockets?api=live) and the Mac’s current input and output devices. Streaming starts only after the connection is ready. The bar shows **Listening** or **Speaking**, and the level meter reflects audio sent from your mic. On an interface with separate input channels, connect your mic to the first channel. Without system echo cancellation, Saga sends silence during its spoken replies and for 350 ms afterward so it won’t act on its own voice. Wait for a reply to finish before giving the next command. Use **Stop** to interrupt immediately. GPT-Live with window sharing and Gemini Duplex use WebRTC. A failed connection ends the session. Saga won’t silently reconnect or change providers.

For **Gemini Live Duplex 1**, choose [**How long it thinks**](https://aistudio.google.com/docs/live-api/duplex#async-tools) for the next live session. **Low** is Saga’s starting setting for fast tool calls. **Medium** balances speed and planning depth. **High** allows deeper planning and may take more time or cost more. The choice stays separate from Standard, typed requests and OpenAI. Removing or replacing the Gemini key resets it to Low.

Speak naturally to Duplex. Saga asks it to call the Mac tool immediately for “Open Calculator” and explain the steps for “How do I open Calculator?” You don’t need to name the tool. [Duplex can skip or delay a call](https://aistudio.google.com/docs/live-api/duplex#async-tools), so check the result before repeating a command.

With **My Standard task model**, OpenAI receives live audio and any optional video. The task provider receives delegated request text, recent task context and relevant controls. When you select window sharing, compatible task models can also receive checked front-window images on demand. A short result returns to OpenAI. Changing the task model here also changes your Standard choice. Typed requests in Native Live exclude screen images. Clef can use the same checked window when selected.

Live tools use Saga’s existing policy, local target checks and action verification. **My Standard task model** uses the decision model and memory settings you chose in Standard. The automatic backends skip both. Replies that use saved memory appear locally. Saga uses the live provider’s user transcript for a delegated request. An ambiguous, missing or late transcript can prevent an action. Confirm sensitive actions using the local prompt. A spoken acknowledgement alone cannot verify a change. New speech can interrupt work, but cannot undo completed actions.

On multiple displays, Native Live follows the focused window across monitors. Clicking another window can switch what you share. Moving the pointer alone does not. When a window spans displays or Saga cannot identify a single eligible window, video goes blank and voice stays connected. There is no monitor lock.

During window sharing, Saga samples the focused window about once a second. Saga checks the isolated window and blanks the stream when a check fails. Earlier images can remain in the provider’s context. Local checks can miss sensitive data. Use voice only around private information. **Stop**, opening Settings or the five-minute limit ends both streams. The Standard display-sharing switch never starts live video. Provider dashboards show live charges.

**Preparing view** means Saga is waiting for its first checked image. **View paused** means the voice connection is still open but the current image is unavailable. **The last task** shows the last window check and planning route. Automatic shows planning steps inside the live session. **My Standard task model** counts task calls, decision calls, generated control maps and checked task images. Live video samples have their own stream and stay outside those counts.

For a menu request, Saga asks the current window for fresh controls. The model picks a button by ID or a unique full label. If a partial caption or keyboard hint makes the name unclear, Saga can ask the task model once more for a current ID. That extra planning step may incur a charge. It sends no additional image and repeats no action. A menu opening alone cannot verify a drawing was cleared.

## Captions for a call

Open the call, then say or type “Translate this call” or “Captions for this call”. You can also turn on **Listen to this app** in the notch’s **…** menu. Saga hears that one app and draws the words under the notch, with a translation if you asked for one. Say “Stop the captions” or press **Stop** to end them.

- **What they say never becomes a request.** Words from the call can only become a caption, a translation or an answer to your own question. They can’t start a task, answer an approval or stop Saga.
- **Your own voice still works.** On speakers the microphone hears the others too, so Saga checks who spoke. When it isn’t sure, it asks “Was that you?” Approvals then need a typed yes. Headphones avoid this.
- **Where the words go.** The Mac writes the captions on the device when it can. Translations and answers use your task model. A cloud speech provider only hears the call after you allow it, and **Settings → Talk and see** can take that back.
- **Ask about it** with “What did they just say?” or “Sum up this call”. Saga keeps nothing from the call once captions stop.

Captions end when the call app closes, when the Mac locks, when a private window opens in a browser that is being heard, or after two hours. They can’t run together with Native Live.

## New versions

Once a day Saga asks its website, [heysaga.app](https://heysaga.app), which version is the newest. When there is a newer one, it says so once, and **Download** opens that page. After that it stays in the **…** menu and in Settings. Quit Saga before you drag the new one into **Applications** and replace the old one. Your settings, keys and memory stay.

The website sees your internet address and nothing else about you. **Settings → Talk and see → Look for new versions** turns it off. A copy you build yourself under another bundle ID doesn’t ask, unless you build it with `SAGA_NEW_VERSIONS=1`. `SAGA_NEW_VERSIONS=0 npm run build` leaves it out of any copy.

## Accounts

An account is optional. It is an email address and nothing more, so Saga can write when there is a new version. The first start asks once, and **Go on without an account** is always there. You sign in with a six-digit code by email. **Tell me about new versions** in **Settings → Account** is off until you turn it on, and **Delete my account** is on the same page. [PRIVACY.md](../PRIVACY.md) says what is kept.

The code is in `Sources/Saga/Account.swift`. Your own build has no Account page and never contacts the sign-in server, because it lacks the `SagaAccounts` key. It shows **Settings → Emails about new versions** instead, an older list at `id.kontentplus.com/saga`: only **Join** submits your email there, and you confirm through a link. Build with `SAGA_RELEASE_EMAILS=0 npm run build` to leave that out too.

## Providers and billing

| Connection | Decision Models | Task Models | Speech |
| --- | --- | --- | --- |
| OpenAI | Decisions API | Responses API, with a key or your own ChatGPT plan | Transcription and Native Live |
| Gemini | [Decisions API](https://aistudio.google.com/docs/decisions-api) | [Interactions API](https://aistudio.google.com/docs/interactions-overview) | Native Live |
| Anthropic | With your own Claude plan | Messages API, or your own Claude plan through Claude Code | — |
| Cloudflare | Workers AI | Workers AI | — |
| Ollama Cloud | Decision models | Chat models | Compatible audio models when listed |
| OpenRouter | Decisions | Chat models | Transcription |
| Soniox | — | — | Real-time transcription models |
| Fish Audio | — | — | Recording transcription |
| On this Mac | — | — | Apple Speech or compatible local Ollama models |

Each provider bills its own API usage. Account subscriptions and chat balances do not automatically fund this app. Two plans can think for Saga once you choose them: Claude’s through Claude Code on your Mac, and ChatGPT’s through **Continue with ChatGPT**, [OpenAI’s sign-in for open source and local apps](https://developers.openai.com/siwc/token-sharing-open-source). Saga keeps that sign-in in your Keychain, sends it only to OpenAI, and never pays with a key when a plan can’t answer. Cloudflare needs both an account ID and an API token. OpenRouter can forward requests to upstream providers. Provider credentials are stored per provider in the local macOS Keychain. Model IDs and preferences are stored separately. **Last task** counts attempted planning and decision requests, excluding speech. Consult provider dashboards for charges.

- For Gemini in Standard, save the [Google AI Studio API key](https://aistudio.google.com/apikey) in **Brain → Your keys**. Choose Gemini Decision 2 or 1 for label matching, and a Gemini task model such as Helium, Hydrogen, Neon or Carbon for planning. Documented IDs can appear even when omitted by Google’s generation catalog. Use **Do they work?** to check account access.
- The model picker discovers models from provider catalogs. Public Ollama and OpenRouter listings can be browsed before connecting. Availability can vary by account. OpenAI may return names without capability details. Test an unfamiliar choice before using it. Image input is useful for visual tasks. Dedicated media generators, voice and realtime services are excluded from task choices.
- **Brain → Thinks → Change → Change model** offers a **Can go faster** filter for known [OpenAI](https://developers.openai.com/api/docs/guides/fast-mode), [Anthropic](https://platform.claude.com/docs/en/build-with-claude/fast-mode) and [OpenRouter](https://openrouter.ai/docs/guides/features/service-tiers) tiers. The [OpenRouter list](../Sources/Saga/OpenRouterFast.swift) uses exact model IDs from public endpoint listings. Saga does not probe each endpoint on your Mac. Access, capacity and prices can change.
- Saga works best with a model that thinks only a little, in fast mode, because it takes many small steps. Under the selected task model, set **How long it thinks** and **Answer faster** where supported. Default effort lets the model decide. Fast starts off and uses standard processing, including an explicit standard tier on supported OpenRouter and OpenAI models. Higher effort may use more tokens. Fast can cost more per token. Choices apply to task requests and the manual task test only. Saga remembers them separately for each provider and model, and clears them when you remove or replace that provider’s key.
- When Fast is on, **Do they work?** and **The last task** show whether the provider reported Fast or standard processing. An unconfirmed result means the provider supplied no recognized speed. Saga does not retry the request. The test allows 256 output tokens including reasoning, so a high effort can leave too few tokens for the sample answer.
- Soniox uses its [authenticated speech catalog](https://docs.soniox.com/api-reference/stt/get_models) and a secure WebSocket for each spoken clip. A short, fixed [description of the context](https://docs.soniox.com/stt/concepts/context) helps Soniox recognize short Mac commands. It includes no window contents, custom vocabulary or task history.
- Fish’s [model search](https://docs.fish.audio/api-reference/endpoint/model/list-models) lists voices, so its picker uses [documented recording IDs](https://docs.fish.audio/features/speech-to-text) and accepts newer recording IDs. Streaming-only Fish models use a different endpoint and are excluded.
- In Standard, Apple Speech is the default and requires an on-device recognizer for the current language. Local Ollama uses the loopback server on port 11434. Only installed models advertising audio input are offered, and the tag is checked again for remote hosting before each upload. Use a trusted local server. An empty list means no compatible models are advertised.
- Choosing Standard cloud speech requires confirmation. Starting voice separately opens the microphone. Speech detection segments audio in memory, then sends short clips to the chosen service. Pauses can split a request and background speech may be picked up. A clip longer than 25 seconds is rejected. Voice stops after five quiet minutes, and after half an hour at the latest. A sentence the service can’t write down is asked for again; after three in a row the microphone closes. Stop, mute and opening Settings cancel pending recognition. A failed provider never silently routes audio to another one.

## Languages

Saga’s screens follow your Mac. To pick another language for Saga alone, click the globe at the bottom left of Saga’s settings: English, Danish, Finnish, French, Hindi, Spanish or Swedish. Saga asks once, closes and comes right back. **System Settings → General → Language & Region → Applications** shows the same choice. Names of companies and models stay as they are.

What you hear and read can be two languages. If your Mac only understands another language than the one on the screen, **Talk and see → Listen to me** says so, and somebody else can listen.

You can answer yes or no, say stop, say “remember …” and say “like yesterday” in all seven. Saga also asks first before it presses a button that says Send, Delete or Pay in any of them. Everything else you say goes to the task model, which usually knows many more languages. Saga opens an app, one of your folders or a well-known website you type by itself, without a model, in all seven, and also scrolls, copies or goes back. A website you say goes to the task model first, because names are easy to mishear. Once it has worked, it opens without a model, too, as long as **Learn my words** is on. A few others, such as “page down” or “save”, are quick only in English.

## Computer controls

```text
Voice or text → Clef → current controls → task model → Mac action → verify
                  └── no useful match ────────↑                       │
                          fresh controls ←───────────────────────────┘
```

Choose Clef on Ollama Cloud under **Models → Standard** to pair it with your task model. This also applies to requests GPT-Live delegates to **My Standard task model**. Other decision routes match labels. **GPT-6 Luna · Automatic** handles its own planning.

For eligible requests with a usable foreground window, Clef goes first. It receives the request and a choice of inspections. It can ask the Mac to find buttons, mouse and keyboard options, or drawing tools. If that works, the task model gets the controls on its first call and chooses the action. If Clef declines, fails or finds no match, the task model plans from the request. A precise click or press chosen by the task model can run as soon as the Mac finds one ordinary matching control.

For each eligible set of controls, Clef gets the current request, app name when available, control choices, positions and the last verified effect. Saga can generate a layout with temporary IDs from control positions. With sharing on, both models can also receive the same checked front-window image. Opening a menu or dialog gives the models a fresh view. Clef never receives a full display, saved memories or conversation history. With sharing off, control layouts contain no screen pixels.

On subsequent views, Clef can suggest a button, mouse action, keyboard shortcut, drawing tool or scroll. The task model can choose a different step. Saga rechecks the target and verifies the result. Private browsing and memory writes exclude next-action suggestions. Simple launches, window commands and direct scrolls can finish without a decision call.

The first decision and later suggestions can each cost a request. A successful first inspection skips the second Clef call for those controls. **The last task** shows the counts. If Clef is unavailable, the task model continues without retrying that call. An unreadable image or a timeout during an inspection can leave the models with freshly checked controls only. A visual answer still requires an image. Saga never repeats an action to recover a missing result.

At startup Saga tests the Mac’s text reader on two generated cards, one light and one dark. The separate check uses no screen capture, audio or model calls. If the default reader fails, Saga can use a previous Apple Vision revision with the same accuracy setting and language support. It tests that reader again in the app before use. To reduce startup time, Saga remembers a working fallback for one day using only the OS version, reader revisions and test date. Every launch checks both cards, and each shared image still needs its own privacy check. If the check fails, that image stays local.

For “Open” requests, Saga checks the full app name on this Mac before considering any window title. Dictation can split a name into words. Only a matching name from the request is included in the model’s app hint. The local inventory stays on this Mac. A single named app launch or minimize request can finish on a verified local result without another model call.

For a public homepage, the task model interprets what you mean, including dictation errors and corrections. A difference in spelling alone does not trigger a card. A site you name, or plainly ask to open, opens. When the address differs from the one you said, or your words don’t name a site, Saga shows the address and asks first. It refuses when you said not to open it. A page can only lead to a question, never open the next site. A model can still misunderstand a name. Stop the task or give a correction if needed. When the destination is unclear Saga can ask a question or show the proposed site. You can cancel, say the replacement name or choose **Open website**. A simple visit works with display sharing off. Saga checks that the browser shows an HTTPS page of that site, or of the site it was sent on to, and then goes on with the rest of the request. A site that is slow to load gets another look. What a page says never chooses the next website.

Ask for a **private window** to open a fresh one. Saga uses the browser you name, the foreground browser if eligible, or the default. It offers the task model actual commands from the native menu. The optional decision model gets the window role and menu labels alone. The task model selects a command and the Mac rechecks it, verifies a new window with a private toolbar indicator, checks the focused address field and confirms the destination. The URL never falls back to an ordinary tab. This needs a supported English menu command and verifiable browser controls. Other languages and browsers can expose different controls. The private opening steps send no screen image. The task model still receives the request and can receive recent conversation as usual.

Within a session, Saga keeps up to eight recent exchanges in memory for up to 15 minutes. The task model can receive recent wording, including failed attempts, short conversational replies and the public hostname of a verified visit. This lets you correct a name, continue after switching apps or ask what you said. What Saga said about your screen, and the names of the last things it clicked or moved there, can be part of it while you share the screen, so "open the second one" and "make the next move" work. A request you stopped halfway stays as an explanation and permits nothing. A failed one comes with a fixed reason such as "The active window changed". Those replies are marked, never permit a step, and are left out when sharing is off. Replies from private windows and excluded apps, images and control lists stay out of this history. A new Live voice session gets only what that service heard itself, without anything read from the screen. A new task needs its own permission and fresh checks. On-device dictation can use recently verified names as temporary recognition hints. When you choose another provider or model, the conversation goes along, so a game or a task can carry on. What you said to a model on this Mac does not go along to one online. Another account for the same provider, or turning sharing off, starts a new conversation.

If you speak again while a plan is pending, Saga can pause the first request before it acts and use the newer words to resolve it. It processes follow-ups one at a time. If the second request goes stale, Saga asks you to repeat it.

In Standard, sharing allows checked images during a task, including the display containing the task window. It does not start a continuous feed. A request can start with a checked picture of the front window. For “Can you see my screen?” it requests a fresh view, reports the actual scope to the task model and can fall back to the foreground window if the full display cannot be shared. The task model also hears which apps are open on which screen, by name only, without the titles of their windows. When you ask about something that isn’t in the front window, such as a call on your other screen, it can ask for a picture of all screens, at most twice for one request. Each screen is checked by itself. One that can’t be shared is grey in that picture. A password that shows, a one-time code, a key or a card number is covered with a grey block before the picture leaves the Mac. A page that only mentions a password or has a **Log In** button is an ordinary page. A focused password box, a private window, a password app, a recovery phrase or an unreadable window still stops the task. A private window that lies elsewhere on the screen, and every window of an app you told Saga to skip, is left out of the picture.

Name a running app for a window action, or use the current window. For mouse and keyboard tasks, keep the target visible. The task model can inspect available actions without an image. Saga binds each offer to the current process, window, focus and control. A fresh inspection is required for the next input.

**Voice confirmation** applies only to Standard throughout the examples below. In Native Live, use the local prompt to approve a sensitive action.

On a web page, Saga can focus a named field, move between fields, toggle a checkbox or radio button and adjust a horizontal slider. It checks the current document, the control under the pointer and the resulting state. If the browser initially exposes only its toolbar, Saga can temporarily request more accessibility detail from that process. It restores the prior setting at task end. This does not grant system permissions. The form controls do not submit forms or enter text. Nested frames and missing or duplicate labels can prevent an action.

| Example request | What Saga checks locally |
| --- | --- |
| “Minimize this window” or “Press Command-M” | If the window is full screen, Saga verifies that the same window leaves full screen and settles before minimizing it. |
| “Put it back” or “Bring the app back” | For two minutes, Saga can recognize the window it minimized and return it to its previous full-screen state. Say “in windowed mode” to keep it on the desktop. Saga checks that the same window is visible and focused. |
| “Restore” followed by the app name | When there’s no recent match, Saga needs one minimized window in that running app. It won’t open a new window or guess among several. |
| “Put Safari on the left and Notes on the right” | Saga moves both windows and measures where they ended up. It can use halves, quarters, thirds, two thirds, the whole screen or the middle. A window that can’t get that small stays at its side of the screen. |
| “Move this to my other screen” or “Tile my windows” | The window goes to that screen, or everything that is open is laid out side by side, up to twelve windows on each screen. Private windows and apps you told Saga to skip stay where they are. |
| “Turn the volume down”, “Mute the sound” or “Set the brightness to 60%” | Saga changes the Mac itself, without opening a menu, and reads back how it is now. Plainly said, it needs no model. Many external screens and some speakers can only be set with their own buttons, and then Saga says so. |
| “Enter full screen” or “Exit full screen” | The focused window enters or leaves full screen. Maximize and tiling use window bounds. |
| “Show the tools” | A menu opens or a new set of visible controls appears in the same window. |
| “Draw a circle in Excalidraw” | Saga locates the canvas, selects the requested tool, drags with equal width and height, and checks for changed pixels in that area. |
| “Remove the selected shape” | An identifiable single object must be selected. Saga checks that it disappeared and that the other objects remain. |
| “Clear the drawing” | Saga clears the current drawing directly, handles an ordinary editor dialog and verifies the result. A warning about lasting or shared changes needs review. |
| “Zoom out a little bit” or “Zoom in” | The task model selects one available zoom control. Saga checks the new percentage or measured scale twice. |
| “Screenshot this diagram” | Saga isolates the front window, crops the visible diagram, then writes and reopens a new PNG on your Desktop. |
| “Zoom out and then screenshot this diagram” | Saga verifies the zoom first. The screenshot must come from the same document. |
| “Click Title” or “Check Preview” | A unique named field gains focus, a switch changes in the requested direction, or a named item becomes selected. |
| “Move the pointer to Title” | The pointer ends over the verified control. |
| “Scroll down” or “Go up” | Saga locates the front pane and checks the direction of movement locally. A simple scroll needs no image sent to a model. |
| “Go down to the table and read the total” | The model can select a pane from the current view. With display sharing on, it receives a fresh, checked image of the focused window after verified motion. |
| “Double-click Title” or “Right-click Preview” | The field gains a word selection or a context menu opens beside the target. No menu command is selected. |
| “Drag Zoom to 65%” | Saga drags a native slider or presses the requested position on a web slider. It checks that the value settles within two percentage points of the goal. |
| “Press Command+A” or “Press Shift+Right” | The selected range or caret changes in the focused editor. Tab and Shift+Tab move between controls from a single-line field. A web field must remain in the same document. |
| “Press Command+F” or “Show Sidebar” | An enabled app menu shortcut focuses a search field or changes the matching panel state. Available shortcuts vary by app and keyboard layout. |
| `Append "Sample line" to Draft` | The focused multiline editor must have a writable caret at the end. Saga checks the inserted range locally. |

Icon-only pop-up menus can appear by role and relative position when they have no accessible name. Saga verifies the same control and window before each press. For a requested drawing clear, the model can reveal a menu, choose the matching clear or reset command, and continue through the editor’s confirmation. Saga checks that the original drawing changed to a stable, blank area. A menu opening alone cannot verify a clear. If the editor leaves visible marks, obscures the target or replaces the page, Saga can stop even after an action was sent.

Routine, clearly requested changes proceed without a separate Saga prompt. The task model can request review for high-impact actions. If the editor warns of irreversible loss or a change affecting others, or if the proposed removal extends beyond the identified selection, Saga names the target in a local prompt. Choose **Cancel** or the specific action. If voice is already running, you can say the matching phrase shown, such as “Yes, clear this drawing.” A bare “yes” does not authorize removal. The prompt expires in 30 seconds. The target must still match. An editor confirmation applies only to the same requested operation. A missing selection, an inaccessible canvas, a different dialog or an indistinct visual result can stop the edit. The app never sends a general Select All and Delete sequence. Check a change reported as unverified before asking again.

The blue Saga pointer shows where an action takes place. For a scroll, it moves over the pane while your own mouse stays in place. A visible scrollbar is optional. Saga sends one vertical wheel event to the verified process. It checks the scrollbar value or the position of the document. When neither is available, it compares two successive views of the pane against the original for movement in the requested direction. Local samples are discarded. If the view stays still or the movement is unclear, Saga stops without repeating the action or treating the old view as a new one.

These controls depend on what the app exposes through macOS Accessibility. The model cannot send raw coordinates, key codes, arbitrary input sequences or text to submit. A switch of window, an ambiguous layout, an overlay or secure input can block the action. Saga checks the result again after the model responds. If verification fails, check the last action before asking again. Saga does not repeat an uncertain input.

## One long task

```text
Original request ──┐
Verified progress ─┼→ task model → one action → Mac checks → next step
Current controls ──┘                     ↑             │
                     Stop or take over   └─────────────┘
```

A desktop task has no fixed total timer or step count. The original request stays in each planning turn. The Mac keeps the latest eight steps and condenses earlier outcomes as it goes. The summary includes verified targets named in the request and outstanding checks. The task model can track unfinished parts using short quotes from that request. For comparisons it can keep up to eight short readings from earlier views. These can be wrong and cannot authorize an action. Saga sends the latest permitted view and temporary progress to the task model. Old screenshots and expired button IDs are left out of the history. Decision requests omit the conversation and the long-task summary.

The task can continue with **Memory** off. Its working state ends with the task and cannot resume after quitting. Voice shuts off after five quiet minutes while the job can continue. If speech recognition fails for good, only the microphone closes. Watch the bar and use **Stop** to end it. **Esc** or opening Settings also interrupts the job, and so does taking over with the keyboard or mouse while Saga points, presses or types. While it only thinks or looks, you can keep using your Mac. Each step still needs a supported control and a verifiable result. Model requests, individual checks and approval prompts have their own timeouts. When a page changes or another window comes to the front, Saga takes a fresh look and goes on, up to ten times in a task. It stops in a private window, when it still can’t tell what is there, or on a detected loop. The task can use many paid requests. **Models → Last task** shows the actual attempt counts and how many earlier steps were condensed on the last task-model call.

## Scope and privacy

Browser navigation and drawing depend on exposed controls. A shape request can edit the current web canvas. If you name an editor, Saga uses its matching foreground document or opens its public homepage. An existing document may autosave or sync changes. Drafts with text labels use an isolated session on supported Chromium browsers.

Saga checks the tool, document and drag path, then compares local samples before and after drawing. Those samples stay in memory on the Mac. With image sharing off, the models can use the tool names and canvas dimensions. A pixel change alone cannot establish the exact shape or placement.

Zoom and diagram capture need Device Control and Screen Recording access. They work with task image sharing off. The task model sees your request and, for zoom, the available zoom controls. When there are two choices, an enabled decision model can suggest a match. The editor’s controls take priority over an app’s View menu. When an editor puts zoom inside a percentage menu, Saga opens the labeled zoom menu, verifies its choices and checks the new percentage twice after activating the chosen item. Arbitrary keyboard shortcuts and coordinates are excluded.

For a diagram PNG, keep one drawing visible with some space around it. Saga checks two local captures for a stable layout and checks nearby control labels and uses fast local text recognition to screen the crop for sensitive text. This scan can miss words. If a high-resolution capture arrives only partially filled, Saga retries the same isolated window at one pixel per point. Complex backgrounds, multiple separate drawings, overlapping toolbars or hidden portions can prevent a complete crop. Check the result before sharing it. The file is called **Saga Diagram** followed by a unique suffix. Desktop sync settings on your Mac still apply. The image and filename stay out of task requests. Native Live window sharing, if you separately start it, continues sending its own video.

For an app switch, Saga confirms the same visible window and foreground process twice. An initial focus-only step needs no screenshot. A later interaction requires a fresh observation. For a list or sidebar, name the exact item in your request. Saga checks its enclosing control, ownership, visibility, selection state and hit target before a single accessibility press. It verifies selection locally without opening other items or capturing the selected document. A duplicate, an incomplete collection or a label without a verifiable action can prevent selection. The app’s own bundled navigation can use a same-document link. External web links stay outside this selection path.

Open **Models → Standard → Last task** for attempted requests, image counts and the outcome. For scrolls and button presses, it shows how many were requested, sent to the app and verified. It distinguishes exact matches from suggestions that went to the task model. This in-memory summary uses counters and fixed status values. It excludes prompts, model output, editable model IDs, URLs and screen content. A failed response never triggers an automatic repeat of the task request.

| Status | Meaning |
| --- | --- |
| `payment-required`, `rateLimit` | The provider requested payment (402) or rate-limited the request (429). |
| `provider-rejected`, `provider-refused` | The provider rejected the request or the model declined it. |
| `provider-incomplete`, `provider-envelope`, `provider-json` | The response was unfinished, ambiguous or unreadable. |
| `invalid-json`, `invalid-instruction` | The model did not supply one valid instruction. |
| `zoom-control`, `zoom-unverified` | The zoom command was unavailable or Saga could not verify the scale after one attempt. |
| `diagram-target`, `diagram-save` | Saga could not isolate one diagram or verify the new Desktop PNG. |
| `unreadable` | Saga could not read the view. On an almost full disk macOS can’t keep its text reader ready. Free up a few GB and ask again. |
| `scroll-area`, `scroll-ambiguous` | Saga needs one visible pane. If several are available, specify the pane. |
| `scroll-request` | The proposed action didn’t match the scroll request. |
| `scroll-limit`, `scroll-unverified` | The pane is already at its limit or Saga could not confirm movement. |
| `edit-unverified` | Saga pressed a drawing control once and could not confirm the intended effect. |
| `blocked-action`, `missing-target` | The step failed a safety check or no unique control matched. |
| `app-target`, `app-ambiguous`, `app-unavailable` | The name didn’t match, multiple apps matched or the Mac app was unavailable. |
| `window-scope`, `window-instruction` | The request was ambiguous or the model added an extra window step. |
| `unsafe-request`, `unsafe-response` | The input or reply failed local privacy checks. |
| `left-full-screen` | Leaving full screen succeeded. Minimization remains unverified. |
| `app-route`, `window-request`, `site-name` | Saga stopped an unrelated action, an unclear window request or an unverified site name. |
| `private-window`, `private-address`, `private-unverified` | Saga could not verify the private window, its focused address field or the resulting page. Check the browser before retrying. |
| `site-unverified` | Saga sent the site to the browser but could not see it there. Check the browser before retrying. |
| `input-unavailable`, `already-set`, `full-screen-window` | A verified input is unavailable, the requested state is already set, or the full-screen state couldn’t be verified. |
| `unconfirmed`, `changed` | The expected result could not be verified or the active target changed. |
| `no-progress` | Recent steps were repeating without evidence of progress. |
| `bridge` | Saga could not process a local policy event. |

Typed commands, final transcripts, app names, the name of the website in front and visible control labels can reach configured providers. Saga keeps the website of a recognized private window, or of a browser you told it to skip, on the Mac. With display sharing on, checked frames of the front window, the active display or all displays, and the names of open apps, can go to the task provider. A selected Ollama Cloud Clef model can also receive checked images of the front window. Local filters cannot guarantee that all sensitive content is detected. Saga leaves recognized private windows out of those frames. Keep anything else that must stay secret off your screens. Sharing is one switch for every task model, on from the start. A company that talks back out loud is asked about separately, because it gets a picture every second. The microphone stays off until you start it.

## Optional memory

```text
Remember a preference ─┐
Verified correction ───┼─→ Mac library → one relevant hint → task model
3 consistent choices ──┤       ↓
Verified method ───────┘   Markdown wiki
```

**Settings → Memory → Remember things** starts off. Enable it for the task model shown. Changing that model, its provider, or its key turns memory off. Entries stay on the Mac until you forget them or they expire. Turning memory back on lets the newly selected task model receive relevant hints from the same library.

- **Save a preference** by saying or typing “Remember I use the Paper app for sketches.” The task model extracts two short labels from your words in one ordinary task request. The Mac validates both before saving. For direct local entry, use **Add** in Settings. You can give an entry a nickname.
- **Recall it** with “Which app do I use for sketches?” For an entry of type **App**, try “Open sketches.” Use a real installed app name as the choice. A literal app name takes priority over a nickname. An exact remembered app name still needs a current match, a task model choice and a fresh focus check. A remembered website name can help resolve an ordinary public homepage.
- **Corrections and habits** come from verified single app openings or public homepage visits. An immediate “No, I mean …” naming the verified destination can correct the previous opening. Three distinct matching tasks establish a tentative choice. A conflicting result withdraws it. Explicitly saved preferences take priority. Pending counts use salted matching codes and expire after 30 days of inactivity. Learned habits expire after 90 days without fresh evidence. Saga cleans up when it next uses the library. Verified corrections and manual entries stay until changed or forgotten.
- **Tasks → Save verified tasks and reuse methods** starts off. This optional history shows short action names, time and outcome. For example, “Cleared the drawing” can show the menu and dialog steps. A matching request in the same foreground app can receive a short method of two to eight action types. Saga matches a salted code locally, requires agreement between matching methods and checks the current controls afresh. A prior confirmation cannot carry over.
- **Include stopped attempts and why they stopped** is a second opt-in. The summary can include a fixed reason such as “The active window changed” and earlier verified steps. A stopped task never supplies a method. Sensitive, private and cancelled tasks are excluded. Certain actions such as inserting text also exclude the task. This history is a brief record of supported desktop effects, so it leaves out ordinary conversation.
- **Select a task** to read its steps or forget it. The library keeps at most 200 recent tasks for up to 90 days, with up to 36 recent action names per record. Long records show how many earlier steps were omitted. **… → Forget task history** removes task records and their methods while preserving choices.
- **Manage it** with **Edit**, **Forget**, or **… → Forget all**. The last option also clears pending counts. Turning memory off pauses learning and recall. The short conversation is gone after 15 minutes, or when you quit Saga. Saved memories stay. **Models → Last task** shows whether a hint was sent without showing its contents.

**Learn my words** is a switch of its own, on from the start. When the model had to find out what you meant, one step was enough and Saga saw that it worked, Saga keeps your wording. The next time it does the same without a model. After “whisk me to Amazon” and “whisk me to Slack”, “whisk me to …” works with every name Saga knows. Words that don’t name what they open need to work twice. Only opening something and scrolling are learned, never anything in a private window, and never a request that came close to a password or a key. An immediate “No, not that” takes the last one back. **How you say things** lists them, each with **Forget**, and **… → Forget all** clears them too. No wording is sent to a model from this list. At most 300 are kept, each for 90 days after you last used it.

The local library is in `~/Library/Application Support/Saga/Memory.noindex`. SQLite stores the short labels and their sources. Exact matches come first, followed by local full-text ranking with BM25 for reordered words. Saga withholds ambiguous matches. The first task plan may include one matching preference (topic, choice, type, evidence category and any matched nickname) or one short sequence of action types. A relevant preference takes priority over a method. A remote task provider can see that hint alongside the usual request. Memory adds no separate background model requests. Decision requests receive no memory field. The short conversation and display sharing have their own rules above.

**… → Show Markdown wiki in Finder** opens the readable copy. Saga coalesces updates after tasks and recovers pending changes on restart. Edit memories in Settings. Saga regenerates the pages and never follows instructions written into them. The database and pages are ordinary files restricted to your Mac account, without separate encryption. Keep personal details and secrets out of the labels. Saga excludes private browsing requests, screenshots, audio, full transcripts and model replies from saved entries. Between tasks it notes nothing, unless you turn on **The windows you use**. Then it writes down the names and words of the windows you work in, never a picture, and of a link only the website, and your AI can get parts of them with a request. Those notes stay until you press **Forget**. Password apps, private windows the browser labels and apps you skip are left out.

## Build and test

Use macOS with Xcode 27 or later (Swift 6.4) and Node 22 or newer. The deployment target is macOS 14. The app is separate from other desktop installations. This repository contains the Mac build only.

```sh
npm ci --ignore-scripts --no-audit --no-fund
npm test
npm run build
```

- `npm test` type-checks and bundles the TypeScript policy, then exercises the policy and native Mac adapters with synthetic fixtures. It does not require saved credentials or live user input. The tests stop with a message before they could open your own notes or keys.
- `.build/saga-tests --levels-live` changes the volume and the brightness of this Mac for a moment and puts both back.
- `.build/saga-tests --first-half` and `--second-half` split the standard suite in two parts that can run side by side. On a locked Mac two checks need the desktop. They are left out and say so.
- `.build/saga-tests --reader-check` exercises the installed Apple Vision framework on generated light and dark cards. Clean cards and cards that only mention passwords must stay readable, and 18 real values must be covered. It uses no windows or provider requests.
- `.build/saga-tests --long-task` runs one paced 90-step simulation across the former 70-second cutoff. It uses synthetic receipts, a fixture provider and an inactive microphone. The standard test suite runs the same sequence without the delay.
- `.build/saga-tests --words` checks spoken answers in seven languages, and measures every text that has to fit in a fixed place. To look at the screens in one language, copy `.build/saga-tests` next to the `Resources/*.lproj` folders and run it with `--settings-pictures -AppleLanguages "(fi)"`.
- `.build/saga-tests --memory-benchmark` times the local index and wiki updates using 10,000 invented entries in an isolated temporary directory. Compile the native tests with `-O` for realistic timings. No models are contacted.
- After tests, `.build/saga-tests --peer` exercises two local WebRTC peers with synthetic audio and colored frames in a small test panel. It verifies receipt of both streams and checks that Stop releases them. `.build/saga-tests --preview` renders light and dark previews offscreen. `.build/saga-tests --catalogs` additionally checks current public Ollama and OpenRouter catalogs with unsigned GET requests.
- To refresh Fast support for a release, run `node Scripts/openrouter-fast.mjs` from the repository root. It makes one unsigned [endpoint lookup](https://openrouter.ai/docs/guides/features/service-tiers#finding-tier-endpoints) per eligible OpenRouter model. Review the proposed `.build/OpenRouterFast.swift` against `Sources/Saga/OpenRouterFast.swift` before updating the snapshot. Check direct model support separately against provider docs.
- `npm run build` produces `dist/Saga.app` for Apple Silicon and Intel. The default signature is local and ad hoc. Rebuilding may cause macOS to request access again. For stable development builds, use your own signing identity via `SAGA_SIGN_IDENTITY`. No release or notarization is performed. Every build runs with macOS’s hardened runtime, like the download does. `SAGA_CLAUDE_PLAN=0` or `SAGA_CHATGPT_PLAN=0` leaves out thinking with that plan. `Scripts/release-mac.sh` makes the download itself and needs a Developer ID certificate.
- For builds 17 and later, run the following check on the specific app bundle you plan to use. It reports Accessibility, Screen Recording and input event access, then exits without opening the bar or requesting permission. Keep the report outside the Desktop folder so Launch Services can open it.

```sh
report=$(mktemp /private/tmp/saga-access.XXXXXX)
open -g -n -W --stdout "$report" dist/Saga.app --args --check-access
cat "$report"
```

- The policy runs in JavaScriptCore with no filesystem, network or Keychain bindings. Native Swift handles the bar, permission guide, microphone, desktop operations and provider requests. See [third-party notices](../NOTICES.txt).
