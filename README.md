# Joy

**Track your AI limits. Reclaim your disk space.**

A free Mac menu bar app for developers using Claude Code, Codex, Docker and Xcode. It tells you which tool filled your Mac since last week, and helps you clean it.

![Joy showing free space, what grew since last week, Claude and Codex limits, and a list of things to clean up](docs/readme.png)

## Install

```bash
curl -fsSL https://joyap.netlify.app/install.sh | bash
```

You can [read the script](docs/install.sh) first. It never asks for a password. Joy needs macOS 14 or newer, and is built for Apple silicon and Intel.

You can also [download the DMG](https://joyap.netlify.app/Joy.dmg). Joy isn't notarized by Apple yet, so macOS stops it the first time: go to **System Settings → Privacy & Security** and click **Open Anyway**. The Terminal command doesn't need this step.

## What filled my Mac?

Joy saves the size of each developer tool once a day and shows which ones grew since last week, such as `Docker build cache +12 GB`. When space gets low, the notification names the tool that grew most, if Joy knows it.

On the first day Joy shows what takes space now. It can compare from the second day. The sizes stay on your Mac.

## Caught in the act

When 5 GB or more disappears within an hour, Joy measures your tools again and tells you which one did it. You get a police poster of the suspect, which you can copy as a picture.

Joy names a tool only when it explains at least half of the missing space. Otherwise the suspect is unknown. You get at most two messages a day, and you can turn them off in Settings.

## What it cleans

**One click.** Your tools make or download these again when they need them. Before you confirm, Joy shows each folder, its size, and what you will notice afterwards.

| | |
|---|---|
| Docker build cache | Images, containers and volumes stay |
| Xcode build files | Made again on the next build |
| Gradle cache | The next Android build is slower once |
| Package downloads | npm, Yarn, pnpm, Bun, Deno, Go, Rust, Swift, Homebrew, CocoaPods, pip, uv, Composer |

**You choose.** Joy lists each one with its size.

| | |
|---|---|
| node_modules | By project, oldest first |
| Android emulators | The apps inside go too |
| iOS simulators | The apps inside go too |
| iOS simulator systems | Old iOS versions, about 8 GB each. The newest one is locked, because Xcode needs it |
| Rust build files | By project, only folders that Cargo marked as its own |
| JetBrains and Android Studio | Search indexes and downloads. Your Local History stays |
| Xcode device files | For iPhones you connected before |
| Xcode archives | Old builds of released apps |
| Claude, Codex and Cursor files | Old versions, images, tools and caches. Never your chats or settings |

Joy also shows what fills **System Data**, in plain words. It only shows those items and doesn't delete them.

## More tools

These open in their own window.

- **Disk map.** Your folders as boxes or rings. Click to go inside. It only shows them.
- **Biggest files.** The 100 biggest files. It only shows them.
- **Duplicates.** Your own files over 1 MB with exactly the same contents. Joy doesn't look inside apps, code projects, the Library or hidden folders, because copies there are often needed. One file of each group always stays, and every copy is compared again just before it goes.
- **Remove apps.** Shows the files an app leaves behind. Joy ticks only what carries the app's own ID. Things that only have the same name are yours to check.
- **Cleaned so far.** What you cleaned with Joy, with a **Put back** button for things that are still in the Trash.
- **What Joy can see.** Folders that macOS keeps private, and how to allow them if you want.

## Ask Claude about your disk

Turn on **Let Claude Code ask Joy about my disk** in Settings. Then ask in a new session: "What filled my Mac?" Joy runs as a local MCP server that can only read. It has no way to delete anything.

When you ask, the folder names and sizes in the answer go to Claude, like everything else in your chat.

## How does it know what is safe?

It doesn't guess. Developer tools keep their caches in known places, and the panel only cleans [a fixed list of them](Sources/JoyCore/Junk.swift). Duplicates and apps are the exception: there you choose the files yourself.

- What you choose goes to the **Trash**, so you can put it back. The exceptions are iOS simulators and their systems, which Apple's own tool deletes right away.
- One-click caches are deleted right away.
- Docker's cache is cleared by Docker itself, with `docker builder prune`.
- In the lists you choose from, things that are in use are locked.

## Claude and Codex limits

Joy reads Claude limits from Claude Code's status line, only after you click **Connect**. Your own status line keeps working, Joy keeps a backup of your settings, and you can disconnect in Settings. Codex limits come from the Codex app on your Mac.

## Privacy

No account and no ads. Joy counts its first opening. Once a day it checks for updates and counts one active Mac, with only the Joy and macOS versions. You can turn the daily check off in Settings. Joy itself never sends your name, files or limits anywhere. If you connect Claude Code, your questions and Joy's answers go to Claude.

## Build it yourself

You need Xcode. There are no other dependencies.

```bash
git clone https://github.com/akramjonnuriddinov/joy.git
cd joy
swift test
./build.sh
open build/Joy.app
```

## Languages

English, Russian and Uzbek. Joy follows your Mac, or you can choose in Settings. The texts are in [Languages](Languages), and `python3 Tools/languages.py` checks that none is missing.

## Found a problem, or something Joy should clean?

[Open an issue](https://github.com/akramjonnuriddinov/joy/issues) and say what you saw and which macOS you use.

---

Joy is an independent app. It is not made or endorsed by Anthropic, OpenAI, Apple, Docker or Cursor.
