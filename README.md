<p align="center"><img src="Docs/pictures/hello.webp" width="820" alt="Saga’s smiling face in the notch of a Mac, with the words: Hi, I’m Saga"></p>

<h1 align="center">Saga</h1>

<p align="center">A helper that lives in your Mac’s notch. Tell it what you’re stuck on, out loud or typed.<br>It shows you where to click, or does it for you.</p>

<p align="center">
  <a href="CHANGELOG.md"><img alt="Version" src="https://img.shields.io/github/package-json/v/realaman90/saga?label=version&color=0a49e8"></a>
  <a href="https://github.com/realaman90/saga/actions/workflows/engine.yml"><img alt="Engine tests" src="https://github.com/realaman90/saga/actions/workflows/engine.yml/badge.svg"></a>
  <a href="#install"><img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14_or_later-0a49e8"></a>
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-0a49e8"></a>
</p>

<p align="center">
  <a href="#install"><b>Download for Mac</b></a> ·
  <a href="Docs/GUIDE.md">Guide</a> ·
  <a href="PRIVACY.md">Privacy</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="CHANGELOG.md">What’s new</a>
</p>

<p align="center"><img src="Docs/pictures/demo.webp" width="820" alt="Somebody asks how to make a web page dark. Saga answers in the notch, draws a red ring around the setting called Dark, and then clicks it when asked to."></p>

## What it does

- **Shows you where.** Ask how something works, and Saga draws a ring around what to press.
- **Does it for you.** It clicks, types, scrolls, opens apps, puts windows side by side, and changes the sound and the brightness.
- **Explains what’s on your screen.** A letter, an error or a recipe, also in a language you don’t speak.
- **Writes and makes things.** Replies, spreadsheets and diagrams.
- **Puts captions under a call,** with a translation if you want one.
- **Remembers what you were working on,** once you turn that on.

<table>
<tr>
<td width="50%"><b>“Can you say no to Friday’s meeting for me? Like, nicely.”</b><br><br>Saga reads the message that’s open and writes the reply. You decide when to send it.</td>
<td><img src="Docs/pictures/reply.png" width="420" alt="A chat where Saga has typed a friendly reply that turns down a meeting"></td>
</tr>
<tr>
<td><b>“This is from my kid’s school. What do I actually need to do?”</b><br><br>Saga reads the Swedish letter and tells you what to pack, sign and remember.</td>
<td><img src="Docs/pictures/letter.png" width="420" alt="A Swedish letter from a school, and Saga’s short summary in English above it"></td>
</tr>
</table>

## Install

You need a Mac with macOS 14 or later, Apple Silicon or Intel.

1. Download Saga from **[heysaga.app](https://heysaga.app)**, open the file and drag Saga into **Applications**.
2. Open Saga. It walks you through two permissions: **Accessibility**, so it can click and type, and **Screen Recording**, so it can see what you’re asking about.
3. Choose who does the thinking in **Settings → Brain**.

Saga’s screens come in English, Danish, Finnish, French, Hindi, Spanish and Swedish, and follow the language of your Mac.

## Talk to it

| Do this | And Saga |
|---|---|
| Hold <kbd>⌘</kbd> and talk | listens, and starts when you let go |
| Tap <kbd>⌘</kbd> twice | keeps listening until you tap twice again, or until it has been quiet for a while |
| Press <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>K</kbd> | opens, so you can type |
| Press <kbd>Esc</kbd>, or say “stop” while it listens | stops what it’s doing |
| Click, scroll or type while it moves the mouse or types | lets go, and you’re in charge again |

## Pick your own brain

Saga is free. Connect the AI you already have, or run one on your Mac.

| | What you need | Who gets paid |
|---|---|---|
| **On your Mac** | [Ollama](https://ollama.com) and a model that fits your Mac | Nobody |
| **Your ChatGPT plan** | Sign in with ChatGPT in Settings | Part of your plan |
| **Your Claude plan** | [Claude Code](https://code.claude.com/docs/en/setup) on your Mac, signed in | Part of your plan |
| **Your own key** | A key from OpenAI, Anthropic, Google, OpenRouter, Ollama Cloud or Cloudflare | That company, for what you use |

**Works best with a model that thinks only a little, in fast mode.** Saga takes many small steps, and long thinking makes you wait at each one. In **Settings → Brain**, set **How long it thinks** to **A little** or less, and turn on **Answer faster**. Not every model or plan has both, and fast answers can cost more.

Your Mac writes down what you say, unless you choose a company for that too.

## How it works

```mermaid
%%{init: {"flowchart": {"nodeSpacing": 40, "rankSpacing": 28, "padding": 10}}}%%
flowchart TB
  ask(["You ask"]) --> look["Saga looks at your screen"]
  look --> quick["A quick helper<br>finds the right button"]
  quick -- "not sure" --> ai["Your AI<br>suggests a step"]
  quick -- "sure" --> engine{"Is this step<br>allowed?"}
  ai --> engine
  engine -- "sends, pays<br>or deletes" --> you["Saga asks<br>you first"]
  engine -- "yes" --> act["Saga clicks<br>or types"]
  you -- "you say yes" --> act
  act -- "did it work?" --> look
```

The quick helper is a second, faster model, and it’s optional. You choose it under **Quick decisions** in the settings. Without one, your AI finds the button itself.

Both only suggest. A small engine on your Mac decides whether a step is allowed, and it can’t reach the internet or your files by itself. After each step Saga looks again before it says that something worked.

| Folder | What’s in it |
|---|---|
| [`Sources/Saga`](Sources/Saga) | The Mac app in Swift: the notch, listening, looking, clicking, settings |
| [`Engine`](Engine) | The rules in TypeScript: which step is allowed next, and what counts as done |
| [`Resources`](Resources) | Face, characters and languages |
| [`Tests`](Tests) | Checks for both halves, with made-up data |

The [guide](Docs/GUIDE.md) describes every part.

## Privacy

- **No tracking, and no account needed.** If you want one, it’s only your email, so you can hear about new versions.
- **What you ask goes to the AI you picked**, and to the quick helper if you chose one. None of it goes to us.
- **Your AI can get a picture of your screen when you ask something.** Passwords, card numbers and codes Saga finds are covered first, and one switch turns the pictures off.
- **Password apps, and private windows Saga recognises,** are left out of the picture. It can miss one.
- **Your keys** are stored in your Mac’s Keychain. Each one goes only to the company it belongs to.

[Everything that can leave your Mac](PRIVACY.md), in one table.

## Build it yourself

You need Xcode 27 or later and Node 22 or later.

```sh
git clone https://github.com/realaman90/saga.git
cd saga
npm ci --ignore-scripts
npm run build
open dist/Saga.app
```

`npm test` runs every check. It doesn’t open your notes, your keys or a paid service.

## Questions

<details>
<summary><b>Does it work without internet?</b></summary><br>

Yes, for things on your Mac. Pick a model from Ollama both for thinking and for quick decisions, and let your Mac do the listening.
</details>

<details>
<summary><b>My Mac has no notch. Can I use it?</b></summary><br>

Yes. Saga draws its own at the top of the screen, and you can drag it anywhere you like.
</details>

<details>
<summary><b>Can it send or delete something by accident?</b></summary><br>

Saga asks you first before it presses a button it recognises as Send, Pay or Delete. It can miss one, so keep an eye on it when it matters. A drawing is different: ask Saga to erase something in it, and it does that right away, unless the app itself warns you. Press <kbd>Esc</kbd> to stop it at any time.
</details>

<details>
<summary><b>Is there a version for Windows or Linux?</b></summary><br>

No, Saga is a Mac app.
</details>

## Take part

- **Something broke, or you have an idea?** [Open an issue](https://github.com/realaman90/saga/issues).
- **Want to change something?** Start with [CONTRIBUTING](CONTRIBUTING.md). New languages and better translations are very welcome.
- **Found a security problem?** [Tell us privately](SECURITY.md).

## Licence

The code is free to use, change and share under the [MIT licence](LICENSE). The name Saga, its face and its icon belong to KontentPlus, and the [notices](NOTICES.txt) list what belongs to others.

Made in Sweden by [KontentPlus](https://kontentplus.com).
