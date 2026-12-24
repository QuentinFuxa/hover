# Models and endpoints

[Hover](../README.md) · [Benchmarks](development.md#benchmark) · [Speech options](speech.md)

Hover runs on Holo 4, H's model for operating a computer, through the [H Models API](https://platform.hcompany.ai/settings/api-keys).
There is nothing to choose. When a model is at its rate limit, refuses a request or is slow to start answering, Hover asks the next one:

| Order | Model | What it is |
| --- | --- | --- |
| 1 | `holo4-27b-hover` | Holo 4 27B, served for Hover |
| 2 | `holo4-27b` | The same model, on the endpoint open to every H Models user |
| 3 | `holo4-35b-a3b` | Another size of Holo 4. It reads the screen less well, so it never writes the answer to a question asked during a task |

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
