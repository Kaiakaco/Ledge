# Ledge

The edges of your MacBook's trackpad as controls. Slide the right edge for volume, the left for
brightness, the top for the keyboard light, and tap or drag the bottom for music and video.
Everything else on the trackpad works as before.

**Everything Brink's edges do, in a download about nine times smaller, and it does almost nothing
while you don't use it.** For macOS 13 or later, on Apple silicon and Intel. Free and open source.

**[Try it in your browser](https://getsadze.work/tools/Ledge/)**: the trackpad on the website works, and
you can practise the install there.

## Why Ledge instead of Brink?

[Brink](https://zerowing.in/brink/) by MuhammadaliMS had the idea, and Ledge is a rewrite of it. Both have the
same edge gestures. Ledge is made to be lighter and easier:

| | Ledge | Brink |
|---|---|---|
| Download | **0.8 MB** | 7.0 MB |
| Built with | Native Mac code only | A web engine, with three web pages kept loaded |
| While you aren't using it | Looks once a minute whether the trackpad still answers | Wakes up 20 times a second |
| Your mouse and keyboard | Listens to the mouse only during a gesture, never to the keyboard | Every mouse move, click, scroll and key press passes through it |
| First start | Lets you try each gesture, and notices when you get it right | A short setup guide |
| Left and right edge | Each can be volume, brightness or off: click it on a picture of your trackpad | Can be swapped |
| Screenshot from a corner | The Mac's toolbar, or straight to drawing an area | The Mac's toolbar |

The comparison is with the source code of Brink 1.0.11 and the download of Brink 1.0.12. Brink also has
glass backdrops, which Ledge leaves out.

## Private and open

- **Ledge collects nothing about you.** No account, no ads, no tracking, no statistics.
- **It never sees what you type**, and your settings stay on your Mac.
- **It goes online for one thing:** once a day it asks GitHub for the newest version, and downloads it if
  you click Update. Like any website, GitHub sees your internet address then. You can switch this off
  under Settings → Look for updates.
- **You can check all of this.** The whole source code is here, and every release is built from it in
  public by GitHub.

## Install

1. Open `Ledge.dmg` and drag **Ledge** onto **Applications**.
2. Open Ledge from your Applications folder. The first time, your Mac says that it can't check Ledge.
   Click **Done** (not Move to Trash).
3. Open **System Settings → Privacy & Security**, scroll down to Security and click **Open Anyway**
   next to Ledge. The button is there for about an hour after step 2.

Steps 2 and 3 are needed once. macOS asks this of every app whose maker doesn't pay for an Apple
developer account.

Ledge then shows you the rest: one permission to switch on (**Accessibility**), and each gesture to
try once. It needs the permission to hold the pointer still, keep a tap from clicking, press media
keys and move windows. It never sees what you type. It goes online only to look for updates: once a day it asks GitHub for the latest
version and sends nothing about you. Settings → Look for updates switches that off.

If you have Brink, quit it, or every slide counts twice.

**To update**, click Update when Ledge offers it. By hand: quit Ledge, drag the new one onto
Applications and choose Replace. macOS ties the permission to one exact build, so Ledge asks for it again.

**To remove it**, quit Ledge from its panel and drag it from Applications to the Trash. It leaves
behind a small folder, `~/Library/Application Support/Ledge`.

## What it does

| Where | What |
|---|---|
| Right edge | Volume, with the exact percentage |
| Left edge | Brightness of the screen the pointer is on, external monitors included (Apple silicon) |
| Top edge | Keyboard light |
| Bottom edge | Tap the middle to play or pause, the sides for the previous or next song. Drag to move through a song or video |
| Corners | Double-tap for one of twelve actions, such as mute, a screenshot of an area you draw, or lock the screen. Top right mutes, the others are free |
| Title bar of a window | Off at first. Swipe with two fingers: up fills the screen, left or right a half, diagonals a quarter, down goes back or minimizes |
| Dock | Off at first. Swipe on an app with two fingers: up shows its windows, down hides it, left or right goes to its next window |

Ledge lives in the menu bar. Click its trackpad icon, then click any part of the trackpad picture to
change what it does. **How to Use Ledge** shows the gestures again. Hold Shift-Option while sliding
for quarter steps.

## How it stays light

- Ledge draws its panel, level display and window preview itself, and only while you can see them.
- It listens to the mouse only while a finger is on an edge or a gesture is under way.
- The helper that reads what's playing starts when you touch the bottom edge and ends 30 seconds after
  you last used it.

## If something doesn't work

Settings → More Options → Copy Diagnostics copies a few lines on what Ledge could reach: the
permission, the trackpad, and how it last changed each level. Nothing in them identifies you.

If the permission is switched on and nothing happens, switch Ledge off and on again under System
Settings → Privacy & Security → Accessibility.

## Change it

The source is inside the app: right-click Ledge, choose Show Package Contents, and open
`Contents/Resources/Source.zip`. `./build.sh` builds the app with Apple's command line tools
(`xcode-select --install`), `./install.sh` puts it in Applications, and `./build.sh test` runs the
gesture tests.

| File in `Sources` | What's there |
|---|---|
| `engine.c`, `windowgesture.c` | What counts as a gesture. Plain C, and the thresholds are at the top |
| `input.m` | The trackpad, and who does what when a gesture happens |
| `output.m` | Pointer, clicks, scrolling, haptics and keys |
| `levels.m`, `ddc.m`, `betterdisplay.m` | Volume, brightness, keyboard light, external monitors |
| `media.m`, `nowplaying.m` | Scrubbing and the player buttons |
| `windows.m`, `actions.m` | Window and Dock gestures, corner actions |
| `guide.m`, `panel.m`, `trackpad.m`, `ui.m` | The first steps, the panel, and the trackpad picture both use |
| `hud.m` | The level display and the window preview |
| `updates.m` | Looking for a newer version on GitHub and installing it |
| `settings.c`, `store.m`, `main.m` | Defaults, saving, starting up and installing |

The website is in `docs`. The page on getsadze.work is a copy of it, with that site's cookie question and
links.

Ledge uses a few private parts of macOS, as Brink does. They are looked up while it runs, so if Apple
changes one, that feature stops and the rest carries on.

## Publish a new version

Raise both versions in `Resources/Info.plist`, say what changed in `Resources/News.txt` (Ledge shows it
after updating, and the release page too), then make a release with the same number, such as
`v1.4`, under Releases → Draft a new release. A few minutes later its files appear: GitHub builds and tests it on a Mac and publishes `Ledge.dmg`, plus `Ledge-update.zip`, which is what
the Update button fetches. The repository has to be public for others to get it.

## Licence

[GPL-3.0](LICENSE), like Brink, whose gesture rules and ways of talking to macOS it builds on. Use it
and change it freely; if you pass it on, pass on the source too (it is in the app). It comes with no
warranty, and it is not made or endorsed by Brink's author.
