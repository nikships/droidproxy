# GPT Image 2.6 compatibility

DroidProxy serves GPT Image through CLIProxyAPI's Codex OAuth route:

```text
POST http://localhost:8317/v1/images/generations
POST http://localhost:8317/v1/images/edits
Authorization: Bearer dummy-not-used
```

| Request | Result through DroidProxy |
|---|---|
| `gpt-image-2.6-flare`, `gpt-image-2.6-sunburst` or `gpt-image-2.6` generation | Image returned |
| 2.6 JSON edit with an `images` data URL | Edited image returned |
| `complexity` | Accepted |
| `markup` on a JSON edit | Accepted |
| `background: "transparent"` with `output_format: "png"` | RGBA PNG with fully transparent pixels |
| `output_format: "svg"` | PNG returned; the helper refuses to save it as SVG |
| `output_format: "gif"` | HTTP 400, `GIF output is not enabled for this request.` |
| `size`, `quality` | The response values can differ from the request |

## Requested versus delivered size

ChatGPT subscription tests through DroidProxy requested `gpt-image-2.6-sunburst` at `quality: "max"`. The PNGs measured about **1.57 megapixels** across aspect ratios. This is an observed pattern, not a published limit. A 3840×2160 request returned 1672×941, consistent with [independent Codex reports](https://github.com/openai/codex/issues/28723).

With only the size field, all four requests returned 1536x1024. Including the ratio and dimensions in the prompt preserved the intended shape:

| Ratio | Largest API request | Returned PNG |
|---|---|---|
| 1:1 | 2880x2880 | 1254x1254 |
| 16:9 | 3840x2160 | 1672x941 |
| 9:16 | 2160x3840 | 941x1672 |
| 3:1 | 3840x1280 | 2172x724 |

The service reported `low` or `medium` quality. A single-base recolor and an alpha-mask edit both returned 1536x1024. A two-image edit using a 1672x941 base returned 1672x941. Compare the CLI's `requested` object with the response `size` and `quality`, then check the file itself. The helper never resamples output.

## Backend boundary

ThinkingProxy forwards non-Grok Images JSON bodies to CLIProxyAPI; it has no
GPT image model allowlist or pricing table. CLIProxyAPI sends the 1.5, 2, 2.5
and 2.6 image IDs directly to the Codex Images endpoints and forwards JSON
bodies unchanged apart from `model` and `stream`. Do not alias a 2.6 ID to a
2.5 ID. Do not send a 2.6 image model as the top-level model of the public
Responses or Chat Completions API.

Image models intentionally stay out of `DroidProxyModelCatalog.swift`:
that catalog provisions Factory **chat** models. The skill's `models` export
lists the image choices and preserves older IDs. API pricing belongs in the
skill, not the Codex subscription quota gauge.

## Official references

- [Flare model](https://developers.openai.com/api/docs/models/gpt-image-2.6-flare)
- [Sunburst model](https://developers.openai.com/api/docs/models/gpt-image-2.6-sunburst)
- [Generation guide](https://developers.openai.com/api/docs/guides/image-generation)
- [Prompting guide](https://developers.openai.com/api/docs/guides/image-prompting)
- [Generate API reference](https://developers.openai.com/api/reference/resources/images/methods/generate/index.md)
- [Edit API reference](https://developers.openai.com/api/reference/resources/images/methods/edit/index.md)

The guide documents 2–64 GIF frames; the API reference documents 2–16.
The helper leaves the upper bound to the API unless `GPT_IMAGE_MAX_FRAMES`
sets a local cap. The still-image size grid does not apply to GIFs.
