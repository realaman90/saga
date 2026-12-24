# Change something in Saga

Thank you for looking under the hood. Small fixes can go straight to a pull request. For anything bigger, [open an issue](https://github.com/realaman90/saga/issues) first, so nobody builds the same thing twice.

## Run it

You need a Mac, Xcode 27 or later and Node 22 or later.

```sh
npm ci --ignore-scripts
npm test
npm run build
open dist/Saga.app
```

macOS remembers permissions per signature. A build without your own certificate can ask for them again each time. Set `SAGA_SIGN_IDENTITY` to a certificate of yours to avoid that.

The tests use made-up data. They don’t open your notes, your keys or a paid service.

## Where things are

| Folder | What’s in it |
|---|---|
| `Sources/Saga` | The Mac app: the notch, listening, looking, clicking, settings |
| `Engine` | The rules: which step is allowed next, and what counts as done |
| `Resources` | The app’s settings file, face, characters and logos |
| `Tests` | Checks for both halves |
| `Docs/GUIDE.md` | How every part behaves |

## Rules that keep people safe

These hold for every change.

1. **The engine decides, the model only suggests.** A model’s answer never picks a web address, a key or a button that isn’t on the screen right now.
2. **Keys go to their own company only.** Every request is built in the app. A key for one company never travels to another.
3. **No surprise switches.** If a model or service fails, say so. Never move to a paid one, or from this Mac to the cloud, by yourself.
4. **A new line is never Return.** Typed text must not send a message.
5. **What others say is not a request.** Words from a call, a web page or a document can’t start or approve anything.
6. **Done means checked.** Say something worked only after looking at the result.
7. **Notes never cover each other,** or the thing they point at.

## Words in the app

Write the way you’d explain it to a friend: short sentences, no technical terms, and say what happens next.

The English text is also its own name, so there are no codes to look up. After adding or changing one, run `node Scripts/words.mjs collect`. `node Scripts/words.mjs check` tells you which languages in `Resources/*.lproj` still miss it. Can’t write one of them? Say so in the pull request, and leave it out rather than guess.

## Sending your change

Run `npm test` first and say in the pull request what you tried by hand. Add a test when you fix a bug. By sending a change you agree that it can be shared under this project’s [licence](LICENSE).
