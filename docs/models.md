# Models and endpoints

[Hover](../README.md) · [Benchmarks](development.md#benchmark) · [Speech options](speech.md)

Hover uses Holo 4 27B from the [H Models API](https://platform.hcompany.ai/settings/api-keys), on its own endpoint
(`holo4-27b-hover`). The shared `holo4-27b`, then `holo4-35b-a3b`, take over at the rate limit and when an answer is slow to start.

## Your own server

Hover can call any OpenAI-compatible server. For vLLM, start it with
`--enable-auto-tool-choice --tool-call-parser qwen3_coder`, then set its address and relaunch Hover:

```bash
defaults write io.holodive.agent baseURL http://127.0.0.1:8000/v1
defaults write io.holodive.agent model my-model
```

Set `HOLO_BASE_KEY` in `.env.holo` if the server asks for a key. Your H key is only sent to H.

Hover then uses that one model, with no per-minute limit and no race between models. If the server cannot be
reached or answers 404 or 5xx, calls go to the H Models API with `holo4-27b-hover` (`hFallbackModel`) for a minute.
The task log then has a `fellBack` event.

To restore the defaults:

```bash
defaults delete io.holodive.agent baseURL
defaults delete io.holodive.agent model
```

See the [benchmark guide](development.md#benchmark) and the [model evaluation suite](../bench/models/README.md)
to compare models.
