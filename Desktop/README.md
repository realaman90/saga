# Saga for Windows and Linux

There is no app to install yet. This is the ground it will stand on: one app in Rust for both
systems, with the same rules as the Mac app.

```
Engine/  (TypeScript)      which step is allowed next, written once
   │
   ├── Mac app             Sources/, in Swift
   └── Desktop/engine      the same script, inside Rust
Desktop/probe              asks real browsers what Saga can see of them
```

## Try it

You need Node 22 and Rust.

```bash
npm ci --ignore-scripts
npm run engine     # makes the script both apps use
npm run talks      # writes down every conversation the engine's tests have with it
cd Desktop
cargo test --release     # holds the same conversations in Rust, and compares each word
cargo run -p saga-probe  # on Windows or Linux: opens your browsers with empty profiles, and looks
```

`npm run same -- <commit>` runs an older engine next to today's in every test. Use it when a change
is not meant to change anything on the Mac.

## Rules for this folder

- **Private windows.** Only what the browser itself says counts, never what a page says. A window
  that doesn't answer in full counts as private. See `probe/src/side.rs`.
- **Passwords.** A field the system calls a password field is never read and never typed into.
- **The engine decides.** Rust carries out one step at a time and reports what happened. It has no
  list of its own of what is allowed.
- **One script.** A rule that differs on Windows or Linux belongs in `Engine/platform.ts`.
