# Joy

**Your Mac is full. Joy shows you why.**

Joy is a free menu bar app for Mac developers. It tells you which developer tool filled your Mac since last week, and helps you clean it. It also shows your Claude and Codex limits.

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

**One click.** Your tools make or download these again when they need them.

| | |
|---|---|
| Docker build cache | Images, containers and volumes stay |
| Xcode build files | Made again on the next build |
| Gradle cache | The next Android build is slower once |
| Package downloads | npm, Yarn, pnpm, Go, Swift, Homebrew, CocoaPods, pip, Composer |

**You choose.** Joy lists each one with its size.

| | |
|---|---|
| node_modules | By project, oldest first |
| Android emulators | The apps inside go too |
| iOS simulators | The apps inside go too |
| Xcode archives | Old builds of released apps |
| Claude, Codex and Cursor files | Old versions, images, tools and caches. Never your chats or settings |

Joy also shows what fills **System Data**, in plain words. It only shows those items and doesn't delete them.

## How does it know what is safe?

It doesn't guess. Developer tools keep their caches in known places, and Joy only cleans [a fixed list of them](Sources/JoyCore/Junk.swift).

- What you choose goes to the **Trash**, so you can put it back. The exception is iOS simulators, which Apple's own tool deletes right away.
- One-click caches are deleted right away.
- Docker's cache is cleared by Docker itself, with `docker builder prune`.
- In the lists you choose from, things that are in use are locked.

## Claude and Codex limits

Joy reads Claude limits from Claude Code's status line, only after you click **Connect**. Your own status line keeps working, Joy keeps a backup of your settings, and you can disconnect in Settings. Codex limits come from the Codex app on your Mac.

## Privacy

No account and no ads. Joy counts its first opening. Once a day it checks for updates and counts one active Mac, with only the Joy and macOS versions. You can turn the daily check off in Settings. It never sends your name, files or limits.

## Build it yourself

You need Xcode. There are no other dependencies.

```bash
git clone https://github.com/akramjonnuriddinov/joy.git
cd joy
swift test
./build.sh
open build/Joy.app
```

## Found a problem, or something Joy should clean?

[Open an issue](https://github.com/akramjonnuriddinov/joy/issues) and say what you saw and which macOS you use.

---

Joy is an independent app. It is not made or endorsed by Anthropic, OpenAI, Apple, Docker or Cursor.
