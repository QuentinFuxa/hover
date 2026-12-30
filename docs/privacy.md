# What Hover shares

[Hover](../README.md) · [What asks first](guardrails.md) · [Your own server](models.md#your-own-server) · [Configuration](configuration.md)

Hover acts on your desktop and sends requests and screenshots to the selected model.
With [your own model server on this Mac](models.md#where-your-data-goes), nothing Hover sends leaves it: no H, no cloud voice, no automatic update check.
Keep sensitive windows out of view and supervise the task. Vault stores your keys in an encrypted file only your macOS user can read.
Setup offers [a voice model on your Mac](speech.md#on-this-mac), which keeps your audio there, or
[ElevenLabs](speech.md#connect-a-speech-account), which receives it.

## In each mode

- With your own server, all that follows goes to it instead of H. On this Mac, nothing Hover sends leaves the Mac.
- Desktop model requests include the request, screenshots of the display under the pointer, relevant
  observations and any matching app preference. A native control label can accompany pointer references.
- **Hidden from Holo.** Some windows are cut out of every screenshot on your Mac, before anything is sent, and Holo cannot
  click or type in them. Edit the list in the menu, Hidden from Holo. By default:
  - password managers (Passwords, Keychain Access, 1Password, Bitwarden, LastPass, KeePassXC, MacPass, Keeper, Proton Pass,
    Enpass, NordPass);
  - browser windows whose open tab is one of a [short list](../Sources/DiveKit/Screen/HiddenSites.swift) of password, bank, tax and
    health record sites, or the browser's own password page;
  - private browser windows;
  - notifications and desktop widgets.

  An address never opens in one of these windows: Hover opens an ordinary window for it, or tells you if it can't.

  Holo is still told which app is in front. Other banks and health sites, the titles of other tabs, and the same information in
  a document or an email are not hidden. Checked with Safari, Chrome and Firefox; in a browser that does not give its
  page's address to Accessibility, sites are not recognized.
- **What you ask Hover to remember,** if you turn it on, stays in a file that only your account can read (`Memory.json`, beside your keys, not
  encrypted). All of it goes with each request, also with those it does not matter for. Turned off, none of it goes; the file stays until you
  forget it from the menu or uninstall Hover.
- **Background Task…** sends the typed request, available control names and toggle states, completed action
  descriptions and any matching preference to the configured model service. Existing editable values
  are compared locally. No screenshots are taken in this mode. Control labels may contain personal data.
  On the hosted H service a second, one-token target check can receive the request and control list.
- **Words said or typed during a task** go to H with the task's request and the app name to be sorted. A question asked
  then is answered from the task's context and a fresh screenshot.
- **Work in the Background** and one-off background requests send screenshots of the chosen app’s windows, task context
  and request to the model. Hosted hands-free checks can send the transcript, app name
  and previous request to H, including words ultimately classified as conversation.
  For a one-off request, the target selection call sends only instructions and the
  current request. Voice prediction can send a desktop observation before a late
  background instruction is heard. Say “in the background” first to avoid this.
- **Speech.** Parakeet transcribes on your Mac. The service you choose instead (ElevenLabs, Gradium, Mistral, OpenAI, Groq or your own server)
  receives the audio the voice filter accepts. Selecting `whisper-gpu` sends that audio to your configured Whisper server.
- **Updates.** When it opens, then once a day, Hover asks GitHub for its latest version, and downloads it when it is newer. Without an answer, it tries again an hour later. GitHub sees your IP address.
- **Logs.** Task logs stay on your Mac. By default they include timings, command names and errors.
  **Hover → Record Tasks on This Mac** also keeps your words, Holo's answers and the screenshots, for 3 days.
