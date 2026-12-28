# What leaves your Mac

Saga has no tracking, needs no account, and has no server of its own that sees what you do. It talks to the companies you choose, and only for the jobs you give them. Once a day it also asks its own website if there is a newer Saga.

| What | Where it goes | When |
|---|---|---|
| Your request, what you and Saga said in the last 15 minutes, the app or website in front, and the names of its buttons, links and fields | The AI that does your thinking | Each time you ask |
| What Saga did so far, and how it went | The same AI | While it works for you |
| The text under your pointer, and the line around it | The same AI | When you point at something and ask about it |
| Which apps are open, on which screen, and how your screens stand | The same AI | When you ask something, unless you turned off **Let Saga see the screen** |
| A picture of the front window, or of the whole screen or all your screens when Saga needs more than that window | The same AI | When you ask something and while Saga works on it, unless you turned off **Let Saga see the screen** |
| How loud or bright your Mac is set | The same AI | When you want that changed |
| What fits from Saga’s memory: one note, or the steps that worked last time | The same AI | Only if you turned **Memory** on |
| Parts of the windows you used before, as text: their names and words | The same AI | Only if you turned on **The windows you use** in **Settings → Memory** |
| What you asked before, with the time, the app, the steps and how it went | The same AI | Only if you turned on **What you ask me** there, and you point back to it, like “the way I did it last time” |
| What kind of pet you gave Saga to draw, like “a dog” | The same AI | When you ask something, once you gave it one |
| Your request, the app in front, the names and places of its buttons and what Saga just did. If the helper reads pictures and Saga may see the screen, the front window too | The quick helper | Only if you chose one |
| Your voice, and anything else the microphone picks up, like people near you | Nobody. Your Mac writes it down | Unless you choose a company for speech |
| All the microphone picks up, also while you’re silent, and a new picture of the front window about every second if you share it | OpenAI or Google | Only in **Native Live**, for as long as you talk with that company’s voice |
| What Saga did, and the answer your thinking AI gave | That same voice | When it hands Saga a task. Answers from Saga’s memory stay on your Mac, but an answer can use words from **The windows you use** if you turned that on |
| The sound of the app your call is in, with all its windows and tabs | Nobody. Your Mac writes the captions | Unless you allow a company to do it |
| The words of that call, when they were said and in which language | The AI that does your thinking | When you want them translated, or ask something about the call |
| The words to search for | Google, or Ollama for its models | When a task needs a search. It opens in your browser |
| Your internet address, and your key where a company wants one | The company whose list of models you look at, or whose key you add | When you open that list or add the key. Ollama also when you open the choices for listening |
| A made-up number for this Mac | OpenAI | When you connect your ChatGPT plan |
| Your email address, the code you type and the language Saga is in | KontentPlus | Only if you ask for a sign-in code, to make an account or to sign in again. A copy you build yourself has an email list instead, and only **Join** sends your address |
| The question “Which Saga is the newest?” The website sees your internet address, like any site you visit | Saga’s own website, heysaga.app | Once a day, unless you turned off **Look for new versions** in **Settings → Talk and see** |

With a model on your Mac, through Ollama, the thinking stays there too. Ollama can also pass a name on to a computer somewhere else. Saga leaves those out of its list, but it can’t promise that for a name you type yourself or change later. A quick helper from a company still gets the request, so pick one on your Mac as well if nothing may leave.

Seeing the screen is on from the start. Saga says so before macOS asks for the permission, and a single switch in **Settings → Talk and see** turns it off for every AI. It stays off until you turn it on again.

When you pick another AI, the new one gets the same as the last one did: what you ask, what you and Saga said in the last 15 minutes, and pictures of your screen unless you turned them off. What you said to a model on your Mac doesn’t go along to a company. Saga’s memory waits for a new yes, and with that yes the new one can use what is in it. **The windows you use** needs a new yes when you go to another company. Another model from the same company goes on with it, except at OpenRouter, where each model can belong to a company of its own.

## What Saga covers or skips

Before a picture leaves your Mac, Saga looks for passwords that show, one-time codes, keys and card numbers, and covers them. It stops in a focused password box, a password app, a window it can’t read, or a window your browser shows as private. A private window somewhere else on your screen, and an app you told Saga to skip, are left out of the picture. If the browser is too slow to say what a window is, Saga takes no picture until it knows. It can miss something, so keep what must stay secret off the screen while you share it.

This is about pictures. If you ask Saga for something while a private window is in front, it doesn’t tell your AI which website is open there, as long as the browser shows that the window is private. A website you asked Saga to open is part of what you said. The names of buttons, links and fields can still go to your AI, like in any other window. The same goes for a browser you told Saga to skip.

## What Saga keeps

| What | Where | How to remove it |
|---|---|---|
| Your keys and your ChatGPT sign-in | Your Mac’s Keychain | **Settings → Brain**. After you sign out of ChatGPT, the made-up number for this Mac and OpenAI’s number for your account stay |
| Your account, if you made one: your email address and the sign-in | Your Mac’s Keychain | **Settings → Account** |
| What you asked it to remember, and which app or website you mean when you keep asking for the same one or correct it | `~/Library/Application Support/Saga` | **Settings → Memory**. Remembering is off until you turn it on. Habits go after 90 days without use, the rest stays until you remove it |
| How you say things: words that opened or scrolled something before, so that they work without an AI the next time. Never what you say in a private window, and nothing that comes close to a password or a key | `~/Library/Application Support/Saga` | **Settings → Memory**. **Learn my words** is on from the start, and you can turn it off there. **Forget** takes out one. They go after 90 days without use |
| The windows you use: their names, the words in them and the time. Of a link only the website | `~/Library/Application Support/Saga` | **Settings → Memory**. Off until you turn it on. Then it stays until you press **Forget** |
| What you ask, what Saga did and if it worked | `~/Library/Application Support/Saga` | **Settings → Memory**. Off until you turn it on. Then it stays for up to 90 days |
| Spreadsheets it made for you | `~/Library/Application Support/Saga/Workbooks` | Delete the files |
| A picture of a diagram, when you ask Saga to save one | Your Desktop | Delete the file |
| Your choices in Settings, the apps you skip, and the kind and name of the pet you gave Saga | Saga’s settings file on your Mac | Change them in Saga |
| Short technical lines about what Saga did, which can name a button or a website | Your Mac’s own log | macOS clears it by itself |

Saga doesn’t save other pictures of your screen, recordings, its answers or the words of a call.

## If you make an account

You don’t need one. Saga works the same without. An account is only your email address, so you can hear about new versions.

| What we keep | Why |
|---|---|
| Your email address | To sign you in with a code, and to say hello once |
| The day you made the account and the day you last used it | To know which accounts are still used |
| Your language, when you said yes and which versions we told you about | Only if you turn on **Tell me about new versions** |
| How many tries came from an internet address, scrambled, for a few days at most | So nobody can guess your code |

It is kept on Amazon’s servers in Stockholm, which also send the emails. What you ask, your keys and your screen never go there. Each email about a new version has a link to stop.

**Settings → Account → Delete my account** removes it. If you were on the news list, a scrambled mark without your address stays, so nobody writes to you again. KontentPlus AB in Stockholm is responsible, and [info@kontentplus.com](mailto:info@kontentplus.com) answers questions.

## The companies you choose

Each has its own rules for what you send. Read them where you got your key or plan: [OpenAI](https://openai.com/policies/), [Anthropic](https://www.anthropic.com/legal), [Google](https://ai.google.dev/gemini-api/terms), [OpenRouter](https://openrouter.ai/privacy), [Ollama](https://ollama.com/privacy), [Cloudflare](https://www.cloudflare.com/privacypolicy/), [Soniox](https://soniox.com) and [Fish Audio](https://fish.audio).

A longer description of each check is in the [guide](Docs/GUIDE.md#scope-and-privacy).
