<p align="center"><img src="Resources/HoverIcon.png" width="160" alt="Hover app icon: a purple octopus"></p>

<h1 align="center">Hover</h1>

<p align="center"><strong>Ask your Mac or your PC, by voice or text. It looks at the screen and does it.</strong></p>

<p align="center">
  <a href="https://github.com/hcompai/hover/releases/latest"><strong>Download Hover</strong></a> ·
  <a href="#on-windows">Windows preview</a> ·
  <a href="#on-linux">Linux</a> ·
  <a href="docs/usage.md">User guide</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="docs/development.md">Build from source</a>
</p>

https://github.com/user-attachments/assets/08329759-a9ab-4cc5-8fff-41ee554b4a2c

<p align="center"><sub>The launch film, with sound. Its scenes are drawn, not recorded.</sub></p>

Hover sees your screen as you do, as a picture, and works it with the mouse and the keyboard. It runs on Holo 4, H's model for
operating a computer. **No recorded script, no list of phrases to learn**: each step is decided from what is on the screen at that moment.

- **Any app, any site.** The picture is enough. When an app describes its controls to macOS, Hover uses that too, to check its clicks.
- **You can talk while it works.** Correct it, or ask it something else: it goes on.
- **It asks before what cannot be undone.** Send, delete, buy, publish: it waits for your yes.
- **It can stay on your Mac.** With [your own model server](docs/models.md#your-own-server) there, nothing Hover sends leaves it.

## Get started

You need an **Apple Silicon Mac running macOS 14 or later** and an [H account](https://platform.hcompany.ai) with access to H Models, or [your own model server](docs/models.md#your-own-server).

1. **Install Hover.** Open [Hover.dmg](https://github.com/hcompai/hover/releases/latest/download/Hover.dmg) and drag Hover into Applications.
2. **Grant access.** Allow Accessibility, Screen Recording and Microphone during setup. Reopen the app when prompted.
3. **Choose the model.** **Sign in with H**, or give the address of **your own server**.
4. **Choose the voice.** Connect ElevenLabs to talk in any of 15 languages, or download the voice model (483 MB, free, no account) to keep your audio on your Mac.

Then open a web page, press <kbd>⌃</kbd> <kbd>H</kbd> and ask “What are the main points on this page?” Pause to send.

| Shortcut | Action |
| --- | --- |
| <kbd>⌃</kbd> <kbd>H</kbd> | Start or stop listening |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>H</kbd> | Type a request |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>.</kbd> or <kbd>Esc</kbd> twice | **Stop the task** |

On the Mac, Hover also works [in the background](docs/usage.md#working-in-the-background), in one app or several, while you keep the pointer.

### On Windows

Hover also runs on **Windows 10 (2004 and later) and Windows 11**, as a preview.

1. **Download the installer:** [Intel or AMD](https://github.com/hcompai/hover/releases/latest/download/Hover-Setup-x64.exe), which is most PCs, or [ARM](https://github.com/hcompai/hover/releases/latest/download/Hover-Setup-arm64.exe).
2. **Open it.** It is not signed yet, so Windows shows a warning: choose **More info**, then **Run anyway**.
3. **Ask.** Press <kbd>Ctrl</kbd> <kbd>Win</kbd> <kbd>H</kbd> to talk, or <kbd>Ctrl</kbd> <kbd>Win</kbd> <kbd>J</kbd> to type.

The preview does not update itself: download the next version by hand. [What differs from the Mac](docs/windows.md).

### On Linux

Hover runs on **Ubuntu 24.04, Debian 13 or later**: on **GNOME**, the desktop of Ubuntu, or on any other in an **X11 session**. On GNOME with Wayland, Hover asks once to turn on the extension it comes with.

1. **Download the package:** [Intel or AMD](https://github.com/hcompai/hover/releases/latest/download/Hover-x64.deb), which is most PCs, or [ARM](https://github.com/hcompai/hover/releases/latest/download/Hover-arm64.deb).
2. **Install it.** In a terminal, from the folder it is in: `sudo apt install ./Hover-x64.deb`, or `./Hover-arm64.deb`. Then open Hover from the applications.
3. **Ask.** Press <kbd>Ctrl</kbd> <kbd>Super</kbd> <kbd>H</kbd> to talk, or <kbd>Ctrl</kbd> <kbd>Super</kbd> <kbd>J</kbd> to type.

Hover does not update itself on Linux: install the next version over this one, in the same way. [What differs from the Mac](docs/linux.md).

### Meet the octopus

<table align="center">
  <tr>
    <td align="center"><img src="docs/images/readme/hears.webp" width="96" alt=""><br><sub>Hears you</sub></td>
    <td align="center"><img src="docs/images/readme/works.webp" width="96" alt=""><br><sub>Works</sub></td>
    <td align="center"><img src="docs/images/readme/asks.webp" width="96" alt=""><br><sub>Asks you</sub></td>
    <td align="center"><img src="docs/images/readme/done.webp" width="96" alt=""><br><sub>Done</sub></td>
    <td align="center"><img src="docs/images/readme/paused.webp" width="96" alt=""><br><sub>Paused</sub></td>
    <td align="center"><img src="docs/images/readme/asleep.webp" width="96" alt=""><br><sub>Microphone off</sub></td>
  </tr>
</table>

Its arms say what Hover is doing. **Hover → Glass Look** in the menu turns it on or off.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/architecture-dark.svg">
  <img src="docs/images/readme/architecture-light.svg" width="100%" alt="Hover looks at the live screen, Holo 4 decides from the picture, Hover checks the action, acts, and looks again. Beside this loop: the words said during a task, a memory that gets lighter, and a local eye.">
</picture>

Holo answers with actions, and each one runs as soon as it is written, while Holo is still writing the next. A few plain commands,
such as “Open Safari” or “next tab”, need no model and run at once.

### It checks a click before it makes it

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/click-dark.svg">
  <img src="docs/images/readme/click-light.svg" width="100%" alt="The page moved between the screenshot and the click: Hover does not click, looks again, then clicks the right button.">
</picture>

A screen can move between the look and the click. Just before it presses, Hover compares the place it aims at with the screenshot
Holo decided on. If it changed, there is no click: Holo looks again. When Holo aims a little beside a control, the click goes to the
one that has the right name, if there is only one nearby.

### It watches without asking the model

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/eye-dark.svg">
  <img src="docs/images/readme/eye-light.svg" width="100%" alt="In a game of pong the Mac follows the ball by itself: 1 or 2 calls to the model in 45 seconds, against 33 to 36.">
</picture>

A model takes about a second to look: too slow for what moves, wasteful for what lasts. So Holo looks once and says what matters, and
your Mac does the rest.

- **Wait:** “when the export is done, send it to me”. Hover watches that part of the screen for up to an hour, without a call.
- **React:** Holo names the things to follow and writes a few lines of code. The Mac runs them many times a second, in a sandbox
  without files or network. Off by default: turn on **Tools Hover Made → Let Hover Make Tools** in the menu.

<sub>45 s a run on pages made for this bench. It follows what glides, not what jumps from square to square. [Method and limits](docs/development.md#things-that-move-by-themselves).</sub>

### Its memory gets lighter, not shorter

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/memory-dark.svg">
  <img src="docs/images/readme/memory-light.svg" width="100%" alt="The last screenshot is whole, the two before are small, earlier ones leave their text, then one line for each step.">
</picture>

Screenshots are heavy, and a long task has many. Hover keeps the last one sharp and lets the others fade: small, then only their
text, read on your Mac, then one line for each step. In [six long tasks](docs/configuration.md#preferences), five passed with these lines, none without.

### You can talk while it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/words-dark.svg">
  <img src="docs/images/readme/words-light.svg" width="100%" alt="What you say during a task is sorted: a correction, a question, another task, or not for Hover.">
</picture>

One very short call to Holo sorts your words in 0.11 s, while the current action runs. In doubt, they are a correction.

## Measured

| | | How |
| --- | --- | --- |
| First action | **0.59 s** | Median of 6 runs, `holo4-27b`, on a test screen |
| Your words sorted, during a task | **0.11 s** | Median of 91 |
| An answer beside the task | **0.66 s** | Median of 20 |
| A look at the live screen | **2 ms** | Against 52 ms for a new capture |

They depend on the network and the load of the server. [How each was measured](docs/development.md#latency), and the
[benches to run them again](docs/development.md#benchmark). [Sites and apps tried](docs/sites.md) lists what works, and what failed.

## You stay in control

- **Your hand wins.** Move the pointer, scroll, click or type, and the task pauses at once. It goes on two seconds after you let go.
- **It asks first.** Before it sends, deletes, buys, publishes, shares or installs, Hover says what it is about to do and waits, even if
  you asked for it. There is no setting to turn this off. [What asks, and what does not](docs/guardrails.md).
- **Some places are yours alone.** On a bank, tax or health record site it knows, or in a password manager, Hover does nothing and waits for you.
  These windows, and private ones, are cut out of every screenshot before it is sent.
- **You choose where things go.** By default your requests and screenshots go to H. [What each mode shares](docs/privacy.md).

Hover acts on your real desktop, and it can be wrong. Keep sensitive windows out of view and supervise the task.

## Learn more

| Use it | Set it up | Build it |
| --- | --- | --- |
| [User guide](docs/usage.md) | [Configuration](docs/configuration.md) | [Build and test](docs/development.md) |
| [What asks first](docs/guardrails.md) | [Models and your own server](docs/models.md) | [Source map](docs/development.md#source-map) |
| [What Hover shares](docs/privacy.md) | [Speech and languages](docs/speech.md) | [Benchmarks](docs/development.md#benchmark) |

---

[MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
