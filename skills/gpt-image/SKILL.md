---
name: gpt-image
version: 3.2.0
description: |
  Generate or edit images by requesting GPT Image 2.6 Sunburst through
  DroidProxy Codex OAuth (no OPENAI_API_KEY). Use when the user asks to
  generate, create, draw, or edit an image with GPT, OpenAI, Codex,
  gpt-image, or DALL-E, including transparent PNGs, and DroidProxy Codex
  OAuth is available. Prefer this over inventing image URLs or base64. If
  they name Grok or Imagine, use grok-imagine instead.
---

# GPT Image 2.6 (via DroidProxy Codex)

## Attach references before generating

**If you can point to what the image should depict, you MUST pass the model visual references.** This includes a subject described in words, a physical object, a place, a screenshot, a software component, or a detail to incorporate into a new scene. Use `edit` even for a completely new composition. Looking at a reference yourself, pasting a page URL into the prompt, or describing it from memory does not give the model the pixels.

1. Start with the user's images and original assets. For software, capture the actual screen in the requested state and include a close crop for small controls. Remove secrets and unrelated private information before sending.
2. **Search online for missing references.** Find clear photographs, official product images or current screenshots. Download and inspect the images, checking the version, angle, scale and details that matter. For an invented world, find real references for its terrain, structures, materials and lighting. Never substitute a generic lookalike for an exact private screen or object. If the necessary source is inaccessible, ask for it.
3. Attach the images in `images` and check the request before sending. Name each input by number and specify what to take from it, what to preserve and what to invent. For example: “Image 1 defines the observatory's structure. Image 2 supplies the instrument panel, including every label. Show the whole facility from a new viewpoint above the cloud deck.” Reserve text-only `generate` for work without a visual referent, such as original abstract typography, or an explicit request for no references.

## Ask for the full result

**Push the model to deliver the complete brief on the first attempt.** GPT Image can render exact copy, dense software interfaces, intricate objects and entire landscapes. Never reduce a scene to a basic prop, replace real text with placeholders, or omit difficult details because you assume the model cannot do them. Honor intentional minimalism with precision, not less effort.

Specify the relationships that make the result convincing: foreground through horizon, scale, material surfaces, light sources and reflections. For text, quote every required string and specify hierarchy, placement and typography. At full resolution, compare the output with the inputs, read the text and inspect small details. If something misses, correct it with stronger references or a targeted edit while preserving the rest of the brief.

## Connection and quality

POST `http://localhost:8317/v1/images/generations` (or `/edits`) with
`Authorization: Bearer dummy-not-used`. Use `gpt-image-2.6-sunburst` for both
generation and editing. Use Flare only on explicit request. No dated
2.6 snapshots are documented. Never use an `OPENAI_API_KEY` with this skill.
These are Images API models, not chat models: do not register them in the
Factory chat-model picker or send them to `/v1/responses` or chat completions.

DroidProxy serves both 2.6 IDs and the `gpt-image-2.6` alias on generations
and edits. Complexity and markup are accepted; SVG and GIF output are not
available through this backend. Keep the model and opt-in features explicit.
Never silently rename 2.6 to 2.5, drop markup, or return a raster image as an
SVG/GIF.

Request **the largest size for the chosen aspect ratio and `quality: "max"`** for still images unless the user specifies otherwise. Choose the aspect ratio from the brief or base image.

**ChatGPT subscription output:** Codex OAuth can honor the aspect ratio while ignoring exact dimensions and quality. Native 4K is unverified on this route. Check the saved file and report its pixel dimensions and the quality the service returned. If they differ from the request, state the difference without suggesting alternatives. See [measured results](COMPATIBILITY.md#requested-versus-delivered-size).

Use this for generating or editing visual assets, not for understanding an
image the user already attached.

## Run the bundled helper (Bun, no dependencies)

Resolve `scripts/image.ts` relative to this installed skill, not the user's
working directory. Write request JSON to a file, then run:

```bash
SKILL="$HOME/.factory/skills/gpt-image"
# Build edit.json with the attached files as shown in Edit below.
bun "$SKILL/scripts/image.ts" edit /absolute/edit.json /absolute/workspace/asset
```

The last argument is an output **prefix**, without an extension. The helper
decodes all `data[].b64_json` results, inspects their bytes, saves `.png`,
`.jpeg`, `.webp`, `.svg`, or `.gif` (numbered when `n>1`), and prints file
paths and response metadata. Embed the resulting absolute path in Markdown.
It never retries, substitutes a model, reads OAuth tokens, or logs image data.

| Configuration | Default | Purpose |
|---|---|---|
| `GPT_IMAGE_MODEL` | JSON `model`, else `gpt-image-2.6-sunburst` | Explicit override, including an older supported ID. |
| `GPT_IMAGE_FEATURES` | empty | Comma-separated opt-ins: `complexity,markup,svg,gif`. Only enable fields your backend accepts. |
| `GPT_IMAGE_MAX_FRAMES` | unset, API validates upper bound | Optional integer cap, e.g. `16` or `64`, while official docs disagree. |
| `GPT_IMAGE_PROXY_URL` | `http://localhost:8317` | Loopback HTTP origin only; no API-key or remote-provider mode. |

Preserve older API model IDs: `gpt-image-1-mini`, `gpt-image-1.5`,
`gpt-image-2`, `gpt-image-2-2026-04-21`, `gpt-image-2.5-flare`,
`gpt-image-2.5-flare-2026-09-08`, `gpt-image-2.5-sunburst`,
`gpt-image-2.5-sunburst-2026-09-08`, and `chatgpt-image-latest`.
The backend aliases `gpt-image-2.5` and `gpt-image-2.6` are also passed through.
OpenAI API support is not a promise of OAuth backend support; older models
may have different parameter limits. `gpt-image-1` shut down October 23, 2026.

## Maximum request size by aspect ratio

With the Bun helper, use `size: "W:H"` (positive integers, width first). It reduces the ratio, sets the largest exact `WIDTHxHEIGHT` and prefixes a canvas instruction because Codex can ignore the size field. For a verbatim prompt, supply the corresponding pixel size instead. Raw HTTP takes pixels or `auto`, never a colon ratio. Explicit pixel sizes pass through unchanged.

For 2.6 stills, each edge must be a multiple of 16 and at most 3840; total pixels must be 655,360–8,294,400, with aspect between 1:3 and 3:1 inclusive. There are **19,377 distinct exact ratios** on this grid. List every ratio and its largest request offline:

```bash
bun "$SKILL/scripts/image.ts" sizes > sizes.json
jq -r '.["16:9"]' sizes.json
```

| Landscape | Largest request | Portrait | Largest request |
|---|---|---|---|
| 1:1 | 2880x2880 | 1:1 | 2880x2880 |
| 5:4 | 3200x2560 | 4:5 | 2560x3200 |
| 4:3 | 3264x2448 | 3:4 | 2448x3264 |
| 7:5 | 3360x2400 | 5:7 | 2400x3360 |
| 3:2 | 3504x2336 | 2:3 | 2336x3504 |
| 16:10 (8:5) | 3584x2240 | 10:16 (5:8) | 2240x3584 |
| 5:3 | 3680x2208 | 3:5 | 2208x3680 |
| 16:9 | 3840x2160 | 9:16 | 2160x3840 |
| 17:9 | 3808x2016 | 9:17 | 2016x3808 |
| 2:1 | 3840x1920 | 1:2 | 1920x3840 |
| 19:9 | 3648x1728 | 9:19 | 1728x3648 |
| 13:6 (19.5:9) | 3744x1728 | 6:13 | 1728x3744 |
| 20:9 | 3840x1728 | 9:20 | 1728x3840 |
| 21:9 (7:3) | 3808x1632 | 9:21 (3:7) | 1632x3808 |
| 239:100 | 3824x1600 | 100:239 | 1600x3824 |
| 12:5 | 3840x1600 | 5:12 | 1600x3840 |
| 5:2 | 3840x1536 | 2:5 | 1536x3840 |
| 3:1 | 3840x1280 | 1:3 | 1280x3840 |

Omitted size means square for generation. For edits the CLI uses the first base64 image's dimensions (Bun.Image). Normalize EXIF orientation first. If an exact base ratio is unavailable, it picks the largest canvas within 0.1% of that ratio, otherwise `auto`. For HTTPS and file IDs, supply the known ratio explicitly or the CLI uses `auto`. For a ratio outside the grid, plan a crop with safe margins and disclose it. Never stretch the image.

## Generate

Requests often take 15–70s. Use `--max-time 180`. For raw HTTP include the framing in the prompt too:

```bash
RESP=$(curl -sS --max-time 180 http://localhost:8317/v1/images/generations \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer dummy-not-used" \
  -d "$(jq -n --arg p 'Square 1:1. Original typographic composition. Interlock the letters of "PHASE SHIFT" in two precisely aligned rows of custom translucent letterforms. Preserve every counter and vary the optical density where strokes overlap. Set "FREQUENCY 440 Hz" in small monospaced type along the lower right baseline. No other text.' \
    '{model:"gpt-image-2.6-sunburst", prompt:$p, size:"2880x2880",
      quality:"max"}')")

if B64=$(printf '%s' "$RESP" | jq -er '.data[0].b64_json' 2>/dev/null); then
  printf '%s' "$B64" | base64 -d > out.png
else
  printf '%s\n' "$RESP" >&2
  exit 1
fi
```

Check the HTTP status and `.data[0].b64_json` before decoding. Codex errors
are JSON (`usage_limit_reached`, `auth_not_found`, `moderation_blocked`).
Report the error code/message, not request headers, credentials or image data.

## Edit

Use `edit` whenever an existing image matters. Put the base first in `images`, then up to 15 references. Name each image's role in the prompt, what to change and what to preserve. For outpainting, give the new ratio and specify which edges to extend. For a local edit, `mask` is a separate same-size PNG with alpha: transparent pixels mark the area to change, opaque pixels protect the rest. Check the result outside the mask; boundaries are guidance. Use `markup` instead when drawing instructions rather than selecting pixels.

```bash
# Base and reference; omit the second entry for a single-image edit.
base64 < base.png | tr -d '\r\n' > base.b64
base64 < reference.jpg | tr -d '\r\n' > ref.b64
jq -n --rawfile b base.b64 --rawfile r ref.b64 \
  '{prompt:"Photograph the complete observatory from image 1 above a cloud deck at dawn. Preserve its dome geometry, catwalks and fasteners. Through the open control room door show the panel from image 2 with its exact labels and switch positions. Match the reflections on the panel glass to the low sun.", size:"16:9",
    images:[{image_url:("data:image/png;base64,"+$b)},{image_url:("data:image/jpeg;base64,"+$r)}]}' > edit.json
bun "$SKILL/scripts/image.ts" edit edit.json /absolute/workspace/observatory
# Optional masked variant on the same base.
base64 < mask.png | tr -d '\r\n' > mask.b64
jq --rawfile m mask.b64 '.mask={image_url:("data:image/png;base64,"+$m)}' edit.json > masked.json
bun "$SKILL/scripts/image.ts" edit masked.json /absolute/workspace/masked
```

Use a private temporary directory and remove request files after use. A newline inside a data URL can cause HTTP 400. Keep `images[0]` and its mask or markup aligned after orientation.

Same auth. Prefer JSON with a data URL, with no upload step. Public API
`file_id` inputs require access to that file and are not verified on OAuth. Do **not**
pass the data URL through `jq --arg`: a typical generated PNG is larger
than `ARG_MAX` (~1MB on macOS) and `jq` dies with `Argument list too long`.
Write the data URL to a file and use `--rawfile`, then POST with
`--data-binary`. Decode the same way as Generate.

```bash
SRC_FILE=$(mktemp)
REQ=$(mktemp)
printf 'data:image/png;base64,%s' "$(base64 -i ./photo.png)" > "$SRC_FILE"
jq -n --arg p "Make it blue-tinted studio lighting" --rawfile u "$SRC_FILE" \
  '{model:"gpt-image-2.6-sunburst", prompt:$p, images:[{image_url:$u}],
    size:"3504x2336",quality:"max"}' > "$REQ" # 3:2 base

RESP=$(curl -sS --max-time 180 http://localhost:8317/v1/images/edits \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer dummy-not-used" \
  --data-binary @"$REQ")
rm -f "$SRC_FILE" "$REQ"

if B64=$(printf '%s' "$RESP" | jq -er '.data[0].b64_json' 2>/dev/null); then
  printf '%s' "$B64" | base64 -d > out.png
else
  printf '%s\n' "$RESP" >&2
  exit 1
fi
```

Pick the data-URL mime from the source (`image/jpeg`, `image/png`,
`image/webp`). Optional `mask.image_url` (PNG with alpha) marks the region
to replace. Chain edits by feeding each output back as the next
`images[0].image_url`.

## Markup-guided edits (opt-in)

Keep the original as `images[0]`. Make a separate transparent PNG overlay
with circles, arrows, sketches or labels. After orientation, it must match
the first input's pixel dimensions and contain transparent pixels. Each may
have at most 16,777,216 pixels; the overlay must be at most 50 MB.
Do not flatten the overlay onto the source or combine `markup` with `mask`
or `prompt_rewriter`. Check these file properties locally before sending;
the helper checks JSON shape, not image dimensions or alpha.

JSON uses `images` and a `markup` object with **exactly one** of `image_url`
(HTTPS or base64 PNG data URL) or `file_id`. Additional images are references.
For local files, avoid `ARG_MAX` by writing data URLs to files:

```bash
base64 -i /absolute/photo.png | tr -d '\n' > /tmp/photo.b64
base64 -i /absolute/overlay.png | tr -d '\n' > /tmp/overlay.b64
jq -n --rawfile photo /tmp/photo.b64 --rawfile overlay /tmp/overlay.b64 \
  '{model:"gpt-image-2.6-sunburst",
    prompt:"Make only the circled vase cobalt blue. Preserve everything else. Remove the annotations.",
    images:[{image_url:("data:image/png;base64,"+$photo)}],
    markup:{image_url:("data:image/png;base64,"+$overlay)},quality:"max"}' > /tmp/edit.json
GPT_IMAGE_FEATURES=markup bun "$SKILL/scripts/image.ts" edit /tmp/edit.json /absolute/workspace/vase
```

The public API also accepts multipart field `markup` (PNG file) alongside
`image` and `prompt` on `/v1/images/edits`. Prefer the JSON path through
DroidProxy; multipart markup is not verified. Markup has no extra fee.

## SVG export (generations only, opt-in)

Through DroidProxy, an SVG request returns a PNG and the helper refuses to
save it. The request shape below applies to a backend that returns SVG.

Example request file:

```json
{"model":"gpt-image-2.6-sunburst","prompt":"An original editable typographic emblem spelling 'ORBIT' with interwoven concentric strokes, precise tangencies, optically balanced spacing and individually editable letters.","output_format":"svg","n":1,"quality":"max","complexity":"high"}
```

```bash
GPT_IMAGE_FEATURES=svg,complexity \
  bun "$SKILL/scripts/image.ts" generate /absolute/svg-request.json /absolute/workspace/orbit
```

SVG requires `n=1`. Omit streaming, `partial_images`, `output_compression`,
and `prompt_rewriter`. Quality and complexity control the reference image
used to author the SVG. Base64-decode `data[0].b64_json` as UTF-8 XML and
save `.svg`, not PNG. Edits accept neither SVG input nor SVG output.
Inspect the XML before embedding it; do not treat untrusted SVG as executable
HTML. SVG incurs the reference image cost plus the unnamed authoring model's
token rate, so there is no documented fixed total SVG price.

## Animated GIF (generations only, experimental opt-in)

```json
{"model":"gpt-image-2.6-sunburst","prompt":"Seamless loop of two intricate fields of fine concentric lines rotating in opposite directions to form a traveling interference pattern. Lock the outer contour and return to the initial alignment without a duplicate frame.","output_format":"gif","frame_count":9,"frame_duration_ms":200,"size":"auto"}
```

```bash
GPT_IMAGE_FEATURES=gif GPT_IMAGE_MAX_FRAMES=16 \
  bun "$SKILL/scripts/image.ts" generate /absolute/gif-request.json /absolute/workspace/interference
```

Through DroidProxy, GIF requests return HTTP 400 `GIF output is not enabled
for this request.` The guide says `frame_count` 2–64, but the API
reference says 2–16. Do not hard-code either as universal: set an optional
local cap and let the API validate. Defaults are 9 frames and 200 ms.
`frame_duration_ms` is 20–2000, rounded by the API to 10 ms. Frame fields
are GIF-only. Omit streaming, partial images, compression and
`prompt_rewriter`. Save decoded binary as `.gif`; never rename a PNG to GIF.
If a pixel-budget error occurs, reduce frames, frame size, or `n`.

## Prompting

If the user gives a detailed prompt or asks you to use theirs, use it
verbatim. Otherwise define the intended result, then describe the subject,
action/pose, setting, style, composition, lighting/mood, visible details, and
constraints. For complex work, use labeled sections. Keep requirements easy
to read rather than relying on special prompt syntax.

For targeted revisions, say “change only X” and restate critical preservation constraints on every turn.

Ground named people, brands, places, and “current/latest” facts with a web
search first. For a named real person, edit from a real reference photo —
do not generate the likeness from text alone.

## Parameters

| Field | Values | Notes |
|---|---|---|
| `model` | `gpt-image-2.6-sunburst`, `gpt-image-2.6-flare` | Sunburst by default. Explicit overrides above. |
| `prompt` | 1–32,000 characters | Required for both operations, including any canvas prefix. |
| `size` | `W:H` (helper only), `WIDTHxHEIGHT`, `auto` | See maximum sizes above. Explicit `auto` delegates framing. |
| `quality` | `auto`, `low`, `medium`, `high`, `xhigh`, `max` | Helper defaults to `max` for 2.6 raster stills. Independent of size. |
| `complexity` | `low`, `medium`, `high` | Default `high` if omitted; independent of quality. Lower for focused edits, higher for dense text/layouts. No separate fee; can affect latency and unwanted changes. SVG: reference-image complexity. |
| `n` | 1–10 | Default 1. Same-prompt variations use `n`, not parallel calls. |
| `background` | `auto`, `opaque`, `transparent` | `transparent` needs `output_format` `png` or `webp`. |
| `output_format` | `png`, `jpeg`, `webp`; `svg`, `gif` on generations only | Send `png` for transparency. SVG/GIF are opt-in. |
| `output_compression` | 0–100 | JPEG/WebP only. Omit unless asked. |
| `images` | 1–16 entries, each `{image_url}` or `{file_id}` | Edits only. PNG/JPEG/WebP data URL or HTTPS URL (up to 20,971,520 characters per URL); file IDs not verified on OAuth. |
| `mask` | `{image_url}` or `{file_id}` | Edits only. Alpha PNG matching the first image. |
| `markup` | `{image_url}` or `{file_id}` | Edits only; exactly one source. Transparent PNG annotation overlay; incompatible with mask and prompt_rewriter. |
| `frame_count` | ≥2; conflicting published upper limits 16/64 | GIF only; default 9. Configurable local cap; API validates. |
| `frame_duration_ms` | 20–2000 | GIF only; default 200, rounded to 10 ms. |
| `moderation` | `auto` (default), `low` | API moderation setting. Leave at default unless requested. |
| `safety_identifier`, `user` | string | API safety identifier (≤128 characters); use a stable pseudonymous value. `user` is deprecated. |
| `stream`, `partial_images` | boolean, 0–3 | Streaming API only. Omit both for the JSON helper. |
| `store`, `previous_request_id` | boolean, string (1–128) | Public JSON edits with stored-edit access. `store:false` opts out. Reuse the previous `x-request-id` in the same project within 30 days of the first saved edit. Unverified on OAuth; the helper requires `images` and does not capture headers. |
| `encrypted_edit_state` | string | Public edit continuation: return the state unchanged with the matching latest image first. Unverified on OAuth; the helper does not export state. |
| `svg` | `{model, reasoning:{effort}}` | SVG author selection where enabled, separate from `complexity`. Unavailable here. |
| `style`, `response_format`, `input_fidelity` | legacy | Omit for 2.6. Describe style and what to preserve in the prompt. |

## Response

```json
{"created": 0, "background": "opaque", "data": [{"b64_json": "..."}],
 "output_format": "png", "quality": "low", "size": "1536x1024", "usage": {}}
```

GPT Image returns base64, so do not send `response_format`.
`.data[0]` is only `b64_json` — no `url`, no `mime_type`. Pick the file
extension from top-level `output_format` when present, otherwise from the
decoded magic bytes (`PNG` / `JFIF` / `RIFF…WEBP`).

Codex OAuth often ignores `size` and sometimes `quality`. A `1024x1024` /
`low` request may come back `1536x1024` / `low`, or an off-enum size like
`1312x1199` with `quality: medium`. Trust the response `size` / `quality` /
`background` and the decoded IHDR. Do **not** retry just because they
differ from the request.

## Transparency

When the user **explicitly** wants a transparent PNG or alpha background
(sticker, cutout, icon), send both:

```json
{"background":"transparent","output_format":"png"}
```

If they asked for a campaign, slide, or print asset without mentioning
transparency, keep opaque or ask. Don't assume.

The prompt beats `background`. If it describes a backdrop, scene, color,
plinth, or shadow, the model paints that instead of alpha. Keep the prompt
on an isolated subject and say so explicitly:

- Isolated object, fully visible, generously padded
- Actual fully transparent alpha
- No backdrop, rectangle, plinth, cast shadow or watermark. Preserve requested label text.
- Preserve natural transparency, refraction, and fine material edges (glass, ribbon, fibers)

Use `1:1` for icons, `2:3` for portrait product shots and `3:2` for landscape charts unless the brief specifies another shape. Check the saved file's dimensions and inspect small details at full resolution.

**Products / campaign cutouts.** One object. No scene. Ask for fully
transparent alpha around the silhouette. Good for reuse across storefronts
and seasonal backgrounds.

**Charts for dark slides.** Ask for a genuinely transparent background
*and* a transparent plot area — not just a transparent silhouette. No
card, frame, filled panel, title, or grid fill. Specify pale/white labels
and bright series colors so they read on navy or gradient themes. Keep
exact data values in the prompt, then verify labels and proportions
against the source before using the chart.

**Icons, stickers, decorations.** Keep everything outside the tile, die-cut
border, or sprig transparent — including gaps between branches and leaves.
No unrequested text, watermark, or drop shadow.

**Print-on-demand.** Generate the artwork and any blank garments as
separate transparent PNGs. Keep open space *inside* the design transparent
too (no white rectangle or badge). Composite locally; do not bake the
print onto the garment in one generation if they need to reuse it.

After decoding, confirm a real alpha channel (RGBA / PNG `tRNS`) and that
some pixels are fully transparent. Also check top-level
`"background":"transparent"`. If the file is opaque, strip backdrop
language from the prompt and retry once.

If `background:transparent` 400s, generate on a flat uniform background
that contrasts with the subject and key it out locally (PIL, ImageMagick).
Recolor the subject for the background they named before you finish — a
near-black mark on a dark header is invisible. Say what you did.

## API pricing and quota

Both 2.6 variants have the same published rates, per 1M tokens:

| Token type | Input | Cached input | Output |
|---|---:|---:|---:|
| Text | $5 | $1.25 | — |
| Image | $8 | $2 | $30 |

These are public API rates, not a subscription charge or guaranteed cache
discount on this OAuth route. No fixed per-image price, published rate-limit
table, or image-specific subscription quota is available. Limits vary by
tier. Do not infer remaining image quota from the Codex text-token gauge.
Use returned usage/errors and reset information; do not probe in a loop.

## Failures

| Symptom | Fix |
|---|---|
| Connection refused | DroidProxy isn't running — tell the user to launch it |
| `auth_not_found` / no auth for `codex` | Check Settings → Connect Codex. Free-tier access on this route is unverified. |
| `usage_limit_reached` (`plan_type`, `resets_in_seconds`) | Quota exhausted. Tell the user when it resets. Do not retry in a loop. |
| 401 after a long idle | OAuth session dead — Settings → Connect Codex |
| 400 unsupported model | The backend does not serve that ID. Report the rejection; never silently substitute another model. |
| Unsupported complexity/markup/SVG/GIF | Disable that opt-in only if the user accepts losing the feature. Do not discard annotation guidance or claim a different format succeeded. |
| Format mismatch | Helper refuses to save raster bytes under `.svg`/`.gif`. Report the backend's actual format. |
| `jq: Argument list too long` | You put a data URL in `jq --arg`. Use `--rawfile` as in Edit. |
| Response `size`/`quality` ≠ request | Not a failure. Save the image. Do not retry. |

On `moderation_blocked`, stop. Don't retry and don't paraphrase the prompt
to evade the filter. Report the API's own message. Never invent image
content or a URL for a request that failed.

## Sources

- [GPT Image 2.6 Flare](https://developers.openai.com/api/docs/models/gpt-image-2.6-flare)
- [GPT Image 2.6 Sunburst](https://developers.openai.com/api/docs/models/gpt-image-2.6-sunburst)
- [Image prompting guide](https://developers.openai.com/api/docs/guides/image-prompting)
- [Image generation guide](https://developers.openai.com/api/docs/guides/image-generation)
- [Images generate reference](https://developers.openai.com/api/reference/resources/images/methods/generate/index.md)
- [Images edit reference](https://developers.openai.com/api/reference/resources/images/methods/edit/index.md)
