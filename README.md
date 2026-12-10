# HabitGate

**Do your habits first. Then your distracting apps and sites open.**

HabitGate is a native macOS app that keeps chosen apps and websites locked until you've done the habits you pick. Read 10 pages, do 30 minutes of focused work, or clean your room, and Reddit, YouTube or whatever pulls you in unlocks.

Built with SwiftUI for macOS 14 and later. On macOS 26 and later it uses Liquid Glass.

## Features

**Habits**
- Five kinds: yes/no, count (pages, reps, cards), focus timer, time in an app, and time on a website.
- App and website habits fill themselves in from macOS Screen Time.
- Today shows one plain sentence ("Two habits until social media unlocks."), a gate bar with one segment per habit, and each habit as a row with one button.
- A history grid for each habit shows how much of the goal you reached each day.

**Blocks**
- Block apps, websites, or both. Sites are matched by domain, and you can add exceptions, such as allowing music.youtube.com inside a YouTube block.
- Choose which habits open a block: all of them, or any one.
- Unlock modes: open for the rest of the day, or earn timed keys you spend when you need them.
- Optional daily free minutes, a schedule (days and hours), and **lock-in commitments** that can't be undone until their end date.

**Vacation mode**
- Pick a home city, and locks pause while your Mac is far from it, or turn vacation mode on by hand.
- Locked-in commitments stay locked even on vacation.

**On your Mac**
- Lives in the menu bar and shows your completed habits as emoji. It leaves the Dock when its window is closed.
- Keyboard-first lists: arrow keys to move, Return or Space to log, Delete to remove, ⌘Z to undo.
- Shortcuts and Spotlight actions (Log Habit, Mark Habit Done, Start or Pause Timer, Habits Left Today) and a `habitgate://` URL scheme.
- Follows light and dark mode, your accent colour, Increase Contrast, Reduce Motion and a text-size setting.

### Supported browsers
Safari, Chrome, Arc, Brave, Edge, Vivaldi, Opera and Chromium. Other Chromium browsers that support AppleScript, such as Helium, are detected automatically. Firefox can't be scripted, so block it as an app instead.

## Build and run

You need Xcode (with its command-line tools) on an Apple silicon Mac.

```bash
git clone https://github.com/<your-username>/HabitGate.git
cd HabitGate
./build.sh
open build/HabitGate.app
```

`build.sh` builds a Release copy with `xcodebuild`, generates the App Intents metadata for Shortcuts, and puts together `build/HabitGate.app`. To install it, copy the app to `/Applications`:

```bash
ditto build/HabitGate.app /Applications/HabitGate.app
```

## Permissions

HabitGate asks for these the first time each is needed:

| Permission | Why |
|---|---|
| **Full Disk Access** | To read macOS Screen Time for app-usage habits and the Screen Time page. |
| **Automation** (one prompt per browser) | To read the current tab and redirect blocked sites. |
| **Location** (only if you turn on vacation mode) | To tell whether you're away from your home city, at city-level accuracy. |

The app is signed ad hoc, so macOS treats each rebuild as a new app. You may need to grant Full Disk Access and Automation again after rebuilding.

## Privacy

Everything stays on your Mac. Habits, logs and blocks are saved in `~/Library/Application Support/HabitGate/`. HabitGate has no account, no server and no analytics. Your location is checked only for vacation mode and isn't stored. Only your chosen home city is saved. City search and city names come from Apple Maps.

## Project layout

```
Sources/HabitGate/
  App.swift            App, windows, menu bar, Dock behaviour
  MainViews.swift      Window, sidebar, Today, rows, menu bar panel, lock overlay
  EditorViews.swift    Habits and Blocks pages, habit and block editors
  ScreenTimeViews.swift Screen Time page and Settings
  Store.swift          Data, progress, block states
  Models.swift         Habit, Block and their states
  Tracking.swift       Browser bridge, app and site enforcement
  Vacation.swift       Vacation mode (location, home city)
  Navigation.swift     Commands, menus, keyboard lists
  Intents.swift        Shortcuts / Spotlight actions
  Theme.swift, Sky.swift  Colours, type, buttons, cards
Design/minimal-mockup.html  The design reference
Icon/                       App icon
```
