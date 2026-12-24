# What leaves your Mac

Saga has no tracking, needs no account, and has no server of its own that sees what you do. It talks to the companies you choose, and only for the jobs you give them. Once a day it also asks its own website if there is a newer Saga.

| What | Where it goes | When |
|---|---|---|
| Your request, what you said just before, the name of the app or website in front and the names of its buttons, links and fields | The AI that does your thinking | Each time you ask |
| One matching note from Saga’s memory, or the steps that worked last time | The same AI | Only if you turned **Memory** on |
| Parts of the windows you used before, as text: their names, addresses and words | The same AI | Only if you turned on **The windows you use** in **Settings → Memory** |
| What you asked on an earlier day | The same AI | Only if you turned on **What you ask me** there, and you point back to that day |
| The names of the apps that are open, and on which screen | The AI that does your thinking | When you ask something, unless you turned off **Let Saga see the screen** |
| A picture of the front window, or of the whole screen or all your screens when the answer isn’t in that window | The same AI. The quick helper, if you chose one that reads pictures, gets the front window at most | When you ask something, unless you turned off **Let Saga see the screen** |
| Your voice | Nobody. Your Mac writes it down | Unless you choose a company for speech |
| Your voice, and a picture of the front window if you share it | OpenAI or Google | Only in **Native Live**, where that company talks back to you |
| The sound of one call | Nobody. Your Mac writes the captions | Unless you allow a company to do it |
| The words of that call | The AI that does your thinking | When you want them translated, or ask something about the call |
| Nothing about you | Ollama and OpenRouter | When you open their list of models |
| Your email address and the language Saga is in | KontentPlus | Only if you make an account. A copy you build yourself has an email list instead, and only **Join** sends your address |
| The question “Which Saga is the newest?” The website sees your internet address, like any site you visit | Saga’s own website, heysaga.app | Once a day, unless you turned off **Settings → Talk and see → Look for new versions** |

With a model on your Mac, through Ollama, the thinking stays there too. A quick helper from a company still gets the request, so pick one on your Mac as well if nothing may leave.

Seeing the screen is on from the start. Saga says so before macOS asks for the permission, and a single switch in **Settings → Talk and see** turns it off for every AI. It stays off until you turn it on again.

When you pick another AI, the new one gets the same as the last one did: what you ask, what you said in the last 15 minutes, and pictures of your screen unless you turned them off. What you said to a model on your Mac doesn’t go along to a company. Saga’s memory waits for a new yes, and with that yes the new one can use what is in it.

## What Saga covers or skips

Before a picture leaves your Mac, Saga looks for passwords that show, one-time codes, keys and card numbers, and covers them. It stops in a focused password box, a private window, a password app or a window it can’t read. A private window somewhere else on your screen, and an app you told Saga to skip, are left out of the picture. It can miss something, so keep what must stay secret off the screen while you share it.

This is about pictures. If you ask Saga for something while a private window is in front, it doesn’t tell your AI which website is open there, as long as the browser shows that the window is private. A website you asked Saga to open is part of what you said. The names of buttons, links and fields can still go to your AI, like in any other window. The same goes for a browser you told Saga to skip.

## What Saga keeps

| What | Where | How to remove it |
|---|---|---|
| Your keys and your ChatGPT sign-in | Your Mac’s Keychain | **Settings → Brain** |
| What you asked it to remember | `~/Library/Application Support/Saga` | **Settings → Memory**. Remembering is off until you turn it on |
| The windows you use: their names, addresses, the words in them and the time | `~/Library/Application Support/Saga` | **Settings → Memory**. Off until you turn it on. Then it stays until you press **Forget** |
| What you ask, what Saga did and if it worked | `~/Library/Application Support/Saga` | **Settings → Memory**. Off until you turn it on. Then it stays for up to 90 days |
| Spreadsheets it made for you | `~/Library/Application Support/Saga/Workbooks` | Delete the files |

Pictures of your screen, recordings, Saga’s answers and the words of a call are not saved.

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
