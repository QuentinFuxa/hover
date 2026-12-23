# Security policy

Hover sees your screen, hears your requests, and clicks and types on your Mac. A security problem in it can expose
what is on screen or make it act where it should not, so reports need private handling.

## Report a vulnerability

Do not open a public issue or pull request for a security problem.

- Email [compliance@hcompany.ai](mailto:compliance@hcompany.ai).
- Or open a [private GitHub security advisory](https://github.com/hcompai/hover/security/advisories/new).

Include the Hover version (**Hover → About Hover**), your macOS version, the steps to reproduce, the impact, and a proof of
concept when possible. For a question about your personal data, write to
[privacy@hcompany.ai](mailto:privacy@hcompany.ai).

Only the latest release gets security fixes.

## What we want to hear about

- A web page, document, message or link that makes Hover act without the user's request, or skip a confirmation.
- Screen content, audio or keys that leave the Mac when Hover says they stay.
- A window on the **Hidden from Holo** list that still reaches a screenshot.
- A way for another program or account on the Mac to read Hover's keys.
- A problem in how the app is signed, packaged or updated.

A model that misreads a screen or clicks the wrong thing with no attacker involved is a bug: open a normal issue.

## Current security boundary

- **What leaves the Mac.** When you type or say a request, Hover sends your words, and screenshots and text from your
  screen, to H's Models API: on H's European server if your account has access to it, otherwise on the one in the US.
  When the European server fails or is too slow, requests go to the US one for ten minutes, without a message.
  With ElevenLabs or Gradium, your audio goes to that company. With the voice model on the Mac, it stays there.
- **Updates.** When it opens, then once a day, Hover asks GitHub for its latest version (an hour later if it got no answer). GitHub sees your IP address;
  the request says nothing else about you, your Mac or your keys. A newer version is downloaded, and installed when Hover
  quits, only if it is signed by H like the one you have. This starts once you have accepted the terms, and
  **Automatic updates** in Settings turns it off.
- **How long it is kept.** H deletes screenshots once processed, and your requests and what Hover did after 30 days, or
  90 days outside the European Economic Area ([privacy policy](Resources/Legal/privacy-policy.md)). Audio sent to
  ElevenLabs or Gradium follows that company's own rules.
- **Hidden from Holo.** Password managers, private browser windows, notifications, and pages from a list of password,
  bank, tax and health sites are cut out of screenshots before anything is sent. Other apps and sites are not hidden:
  keep sensitive content out of view.
- **Actions.** Hover asks, and waits for your yes, before what it recognises as sending, deleting, buying, publishing,
  sharing, installing or calling, and before a click or key it could not judge. An order also needs your yes to the total
  it read to you. Recognition is not perfect ([limits](docs/guardrails.md#limits)). Moving the pointer, scrolling,
  clicking or typing pauses a task on your screen, and **Esc** twice stops it.
- **Instructions on screen.** Hover is built to follow your request, not text it reads on a page. This protection is
  not complete: a page or message can still mislead the model. Supervise tasks, above all on content you do not trust.
- **Links.** Any page or app can open a `hover://` link. By default a link can only offer a task, which you read in
  full and accept before it runs, show the text field, or stop a task. Links that start work directly are off unless
  you turn on `allowURLControl`.
- **Keys.** Your H key and voice keys are saved in `~/Library/Application Support/io.holodive.agent/vault.sealed`,
  readable by your macOS user only (mode 0600) and left out of backups. The file is encrypted with a key made by your
  Mac's Secure Enclave: a copy of it does not open on another Mac. Hover does not use Keychain. A program running as your
  user could still ask the Secure Enclave to open it.
- **Uninstalling.** **Hover → Uninstall Hover…** deletes the keys, settings, notes, logs and voice model, and removes
  Hover's permissions. Dragging the app to the Trash leaves them: macOS does not tell Hover.
- **Logs.** Task logs are written to `~/Library/Logs/Hover/` and stay on your Mac. By default they hold timings,
  command names and errors, not your words or screenshots. **Hover → Record Tasks on This Mac** (or `logLevel debug`)
  adds both, with each request sent to Holo and its answer, until you turn it off. Hover erases a recording older than
  3 days when it starts. Keys are never logged.
- **The app.** Releases are signed with H's Developer ID (H.AI, team CJN92527WY), notarized by Apple and run with the
  hardened runtime. Hover asks macOS for Accessibility, Screen Recording and Microphone access. It does not
  update itself: its menus say when a newer version is published, and you install it from the
  [releases page](https://github.com/hcompai/hover/releases).
