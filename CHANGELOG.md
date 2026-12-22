# Changelog

All notable changes to DroidProxy will be documented in this file.

This project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed
- **Compaction on Sonnet 5.6** -- Droid's automatic compaction no longer fails with `"thinking.type.between_tools" is not supported for this model`. The proxy sends `adaptive` thinking instead for the Claude models that reject `between_tools` (Fable 5.2, Opus 5.6, Sonnet 5.6, Haiku 5.5). The reasoning effort Droid sends is unchanged.
- **Opus 5.6 and Sonnet 5.6 use their own Factory base models** -- Their `baseModelId` is now `claude-opus-5-6` / `claude-sonnet-5-6`, so Droid uses its built-in 5.6 definitions instead of the 5.5 ones. Apply Factory Models again to update existing entries.

### Changed (Claude 5.6)
- **Opus 5.6 and Sonnet 5.6 replace Opus 5.5 and Sonnet 5.5** -- Claude OAuth now registers `claude-opus-5-6` and `claude-sonnet-5-6` as `custom:droidproxy:opus-5-6` and `custom:droidproxy:sonnet-5-6`, with `low` / `medium` / `high` / `xhigh` / `max` effort (default `xhigh`) and a 128k output-token ceiling. Re-applying Factory models prunes the 5.5 entries, and an Opus 5.5 or Sonnet 5.5 opt-out carries over. Haiku 5.5 and the Antigravity Claude 5.5 entries are unchanged. Requires a bundled CLIProxyAPI whose model registry lists both 5.6 ids.
### Changed (GPT 6.3 Astra)
- **GPT 6.3 Astra replaces GPT 6.2 Astra** -- Codex OAuth now registers `gpt-6.3-astra` as `custom:droidproxy:gpt-6.3-astra` with `low` / `medium` / `high` / `xhigh` / `max` effort (default `xhigh`), a 272k context window matching Codex's subscription window, and a 128k output-token ceiling. Its Factory `baseModelId` is `gpt-6.2-astra` until Factory lists 6.3 Astra as a built-in model. Re-applying Factory models prunes `custom:droidproxy:gpt-6.2-astra`. The existing Astra Fast Mode toggle (`service_tier=priority`) and any Astra opt-out carry over. GPT 6.3 Astra has no Ultrafast tier, and Codex's `ultra` and `persistent` levels need Codex client features, so Droid does not offer them. Requires a bundled CLIProxyAPI whose model registry lists `gpt-6.3-astra`.

### Added (Usage Dashboard)
- **Optional DroidProxy Usage Dashboard (macOS)** — Install from the new Settings header button. See estimated spend, token and cache usage, latency, request history, and quotas across your models and accounts. Oh My CPA runs locally and records traffic from CLIProxyAPI; direct Grok and Copilot calls are not recorded. Updates keep your history, and uninstall removes it.

### Added (Mistral)
- **Mistral provider** -- Sign in with Mistral (browser flow copied from the Vibe CLI, which ends in an ordinary long-lived API key billed to your plan's Vibe Code usage) or paste a Vibe/Studio key. Several accounts are supported with per-account disable and remove, and requests fail over between keys. Registers `mistral-large-4`, `mistral-medium-3-5`, `mistral-small-latest`, `zai-glm-5-3`, and `zai-glm-5-3-flash` as Factory custom models over Chat Completions through CLIProxyAPI's `openai-compatibility` support (no backend upgrade needed). Keys live in `~/.droidproxy/mistral/accounts.json` (0600), never in `~/.cli-proxy-api`. Usage comes from the undocumented `GET /v1/billing/budget` endpoint (the Vibe CLI's own read): the monthly Vibe and API budgets render as gauges in **OAuth Quota Usage**, feed `GET /droidproxy/usage`, and drive budget-based availability in `GET /models`. A key without the org-usage permission gets HTTP 403/404 there and reports `unknown`. The browser flow is undocumented and can change; the pasted key keeps working regardless. Reasoning levels follow Mistral's docs and have not been verified live yet.
- **One shared `openai-compatibility` block** -- Meta Muse and Mistral now contribute entries to a single block written by `OpenAICompatibilityConfig`, because the backend rejects a repeated top-level key. Meta-only output is byte-identical to before.

### Removed
- **Gemini 3.1 Pro and GPT-OSS 120B removed** -- `antigravity-gemini-3.1-pro`, `gemini-3.1-pro-low`, and `gpt-oss-120b-medium` are no longer registered in the DroidProxy catalog. Re-applying Factory models will prune the old `custom:droidproxy:antigravity-gemini-3.1-pro`, `custom:droidproxy:gemini-3.1-pro-low`, and `custom:droidproxy:gpt-oss-120b-medium` ids from `~/.factory/settings.json`.

### Added
- **Banked usage resets** -- **OAuth Quota Usage** now shows each Codex and Claude account's banked resets (count and next expiry) under its rings, with a **Use reset** button that spends one credit after a confirmation (Cancel is the default). Redemption re-reads the credits at spend time with the same idempotency keys as the Linux edition, so retries cannot double-spend; the credit id itself is never stored or shown. A successful redemption invalidates the cached usage so the rings refresh immediately.
- **Account-aware Auto-start daily** -- The Auto-start 5-hour window toggle now appears (and the primer only fires) when a connected account's usage payload actually has a short rolling window. Plans without one (Claude Max/Ultra class, GPT Pro) report only weekly-length windows, so their toggle hides and no priming request is sent. Unknown usage keeps the toggle available, matching the Linux edition.
- **Kimi K3.1 Pro and K3.1 Pro Highspeed** -- Kimi Code now registers `kimi-k3.1-pro` and `kimi-k3.1-pro-highspeed` (`max` effort, 65536 max output), matching the Linux edition. Kimi K2.6's max output is corrected to 65536 (262144 is its context length), and Kimi's quota ring uses its monochrome brand color instead of teal.
- **Gemini 4 Carbon** -- Antigravity now registers `gemini-4-carbon-high` as `DroidProxy: Antigravity: Gemini 4 Carbon` (`low` / `medium` / `high` effort, default `high`, 262k max output, 1M context). Carbon appears in the account's `fetchAvailableModels` before CLIProxyAPI's registry lists it; verified live against a connected Antigravity account. Accounts without it fail the same way as the Claude 5.5 entries.
- **Gemini 4 Neon** -- Antigravity now registers `gemini-4-neon-xhigh` as `DroidProxy: Antigravity: Gemini 4 Neon` (`low` / `medium` / `high` / `xhigh` effort, default `xhigh`). Requires a bundled CLIProxyAPI that lists it for Antigravity (added in 8.0.78) and caps Gemini 4 output at 65536 tokens.
- **Gemini 4 Hydrogen** -- Antigravity now registers `gemini-4-hydrogen-xhigh` as `DroidProxy: Antigravity: Gemini 4 Hydrogen` (`low` / `medium` / `high` / `xhigh` effort, default `xhigh`). Bundled CLIProxyAPI 8.0.69 lists it for Antigravity; verified live against a connected Antigravity account.
- **Per-model Factory switches** -- The Factory custom models section now has a **Choose models** list grouped by provider. Turning a model off removes its `custom:droidproxy:` entry from `~/.factory/settings.json` immediately; turning it back on restores it. Other custom models are untouched, and Copilot keeps its separate three-model selection.
- **Antigravity quota rings** -- **OAuth Quota Usage** now shows Antigravity's Gemini and Claude/GPT pools (five-hour and weekly) as rings, read from Google Cloud Code's quota summary for the connected account. The same windows are available from `GET /droidproxy/usage?provider=antigravity` and the control API.
- **GPT Image 2.6 skill contracts** -- Flare is the configurable default, with Sunburst for quality/detail. A dependency-free Bun helper validates opt-in complexity, markup, SVG/GIF combinations, decodes all image results, and rejects silent format downgrades. Older image IDs remain selectable. Includes request-contract tests and CI. Live probes on November 4 returned HTTP 400 for both 2.6 IDs from CLIProxyAPI; this is client-side preparation, not verified 2.6 OAuth/backend support. No chat-model entries, invented rate limits, or changes to subscription quota accounting.
- **Control API for Droid Office** -- `/droidproxy/control/` on the proxy port lets Droid Office drive DroidProxy: read its state (`GET /status`), start or cancel a provider sign-in (`POST /connect`, `/connect/cancel`), remove an account, flip a provider switch, add DroidProxy's models to Droid (`POST /factory-models`), ask which models can run right now from your quota (`GET /models`), and open Settings. It answers only this Mac: every call needs the token DroidProxy writes to `~/.droidproxy/control.json` (private to your user, new at every launch), and requests from web pages or other machines are refused. The Settings window and the API share one controller, so a sign-in started from either shows in both. Started with `open -g -a DroidProxy.app --args --launched-by droid-office`, DroidProxy runs in the background without opening anything of its own.
- **Copyable usage `curl`** -- Click any quota ring in **OAuth Quota Usage** to copy a `curl` for that account's live usage. It hits the new `GET /droidproxy/usage` endpoint on the proxy port (`?provider=` and `?account=` filter), which returns each window's `remaining_percent` and `resets_in_seconds` as JSON. Paste it to an agent so it can stop near 0% and wait for the reset instead of failing requests (Droid stops retrying after about 30 seconds). Successful results are cached for 15 seconds to protect the upstream usage APIs.
- **Auto-start 5-hour window** -- Each of Claude, Codex, and Meta Muse has an opt-in daily toggle with a time picker (default 7:00). While DroidProxy is running, it sends one tiny request per account at that time (about 25 tokens) so the 5-hour window is already underway when you start work and resets sooner during your day. Weekly limits are unchanged, and a missed time is caught up within 2 hours.

### Added (Claude)
- **Claude Fable 5.2** -- Replaces Fable 5.1 for Claude OAuth subscriptions with `claude-fable-5-2` (`low`, `medium`, `high`, `xhigh`, and `max` effort, default `xhigh`, 128k max output, 1M total context with an 872k client input limit). Apply/Re-apply removes the retired `custom:droidproxy:fable-5-1` entry. The official live model catalog lists Fable 5.2, so bundled CLIProxyAPI 8.0.61 resolves it after its normal startup/3-hour catalog refresh; no patched binary is needed. Until an upstream binary embeds the entry, first-start discovery requires access to that live catalog.
- **Claude Haiku 5.5** -- Claude OAuth subscriptions now register `claude-haiku-5-5` as `DroidProxy: Haiku 5.5` (`low` through `max` effort, default `xhigh`, 128k max output, 1M context). It is Claude-subscription only; Antigravity, Junie, and Copilot do not get a Haiku 5.5 entry. Requests fail with `unknown provider for model claude-haiku-5-5` until the bundled CLIProxyAPI (or its remote model catalog) lists the model.

### Changed (Junie)
- **Junie is Opus 5.5 and Sol 6.1 only** -- Junie now registers `junie-claude-opus-5-5` and the new `junie-gpt-6.1-sol` (Junie Sol 6.1, `low` through `max` effort, default `xhigh`, 272k context). Junie Sonnet 5.5 and Fable 5.1 are dropped and pruned on the next Apply/Re-apply. Sol goes to Grazie's `/v1/responses` with `X-LLM-Model: openai`; Claude keeps `X-LLM-Model: anthropic`.

### Fixed
- **Account labels broke the quota-ring grid with several accounts** -- When a provider had more than one account, each ring's email header rendered inside its gauge group at natural width, so a long email stretched the group, wrapped the ring flow, and left labels floating ambiguously between rows. The label is now a small caption centred under its own ring (fixed width, truncated in the middle, full text on hover), and flow rows top-align so every ring shares the row's top line.
- **Banked-reset row broke the quota-ring layout** -- The reset balance and **Use reset** button rendered inside the account's gauge group, making that group wider and taller than the rest: later rings wrapped to a second row and bottom-alignment dropped them out of line with the other rings. Banked resets now live in full-width rows below all the rings, labelled with their provider, so the gauge flow keeps its shape whether or not an account holds credits.
- **Idle accounts shown as expired** -- An auth file's `expired` time is when its access token stops working, about an hour after the last request for Antigravity. DroidProxy treated that as the account expiring, so an account that hadn't been used for an hour showed "(expired)" in Settings and the control API reported every model of its provider as `signed-out`, even though CLIProxyAPI renews the token with the file's refresh token on the next request. Droid Office then refused to hire on those models. An account is now expired only when its access token has expired and it has no refresh token. Codex usage skips its request while the access token is expired, instead of sending a token that will fail.
- **Grok 4.7 usage counted as X API** -- `grok-4.7` was forwarded to `api.x.ai`, which bills the SuperGrok OAuth bearer as X API usage (`Api` in the billing breakdown) instead of Grok Build. Every Grok chat model now goes to `cli-chat-proxy.grok.com` with the Grok CLI headers, like Grok 4.7 Fast already did. Grok Imagine image requests still use `api.x.ai`.
- **Antigravity Claude 4.6 is back next to 5.5** -- Google only serves Claude 5.5 to directly billed (non-trial) Google AI Pro and Ultra accounts. On any other account (trial, promo, or partner Pro plans), `claude-sonnet-5-5-high` / `claude-opus-5-5-high` never appear in the account's model list, so selecting them fails with `unknown provider for model claude-sonnet-5-5-high`. Antigravity now registers all four Claude entries: `ag-c55s-high` / `ag-c55o-high` for accounts that have 5.5, and `ag-c46s-thinking` / `ag-c46o-thinking` (64k max output) for accounts that only have 4.6. Pick the pair your account serves. Google removes Claude 4.6 on 2026-11-02.
- **Stale Meta Muse quota** -- Meta has no usage endpoint, so the rings only updated while streamed Meta traffic flowed through the proxy and could be hours out of date. Refreshing quota (Settings or `/droidproxy/usage`) now probes each Meta account with a 16-token streamed request when its stored snapshot is over 60 seconds old, then records the same `response.subscription_usage` data. A failed probe falls back to the stored "as of" value.
- **Claude Code version gate** -- Anthropic rejects OAuth requests from Claude Code builds older than 2.1.280 (`Claude Code 2.1.258 does not support this model`). CLIProxyAPI 7.3.15 identifies as `claude-cli/2.1.280 (external, cli)` on its own and assembles the 2.1.280 feature-gated betas, so the `claude-header-defaults` pin in `config.yaml` is gone. Later backend bumps keep the identity current.

### Changed
- **Usage `curl` copy confirmation** -- Clicking a quota ring now turns that ring into a green checkmark for one second and shows a "Copied <provider> usage curl" toast at the top of Settings, so it is clear the command reached the clipboard. Repeat clicks restart both timers.
- **Quota rings show provider logos** -- Each quota ring now carries the provider logo inside it (aspect-fit, brand-tinted), and the account email header only appears when a provider has multiple accounts. The exact percent and reset time moved to an instant hover popover, replacing the sluggish system tooltip.
- **Dual-limit concentric rings** -- Every subscription renders the same dual-ring gauge: the shorter window keeps the normal ring with the logo and the longer window wraps it in an outer ring (an empty track when there is no second limit), so all gauges share one size and placement; the hover popover lists each real limit. Three or more windows (only Claude's per-model buckets) stack half-size so no limit is dropped. Window titles were removed from the cards entirely — titles, percents, and reset times all live in the instant hover popover.
- **Compact quota cards** -- **OAuth Quota Usage** is a wrapping flow of ring gauges with no per-account boxes. Each quota window is a hollow ring gauge that drains as quota is used (green, orange below 25%, red below 10%); hover a ring for the window title, exact percent, and reset time.
- **Codex quota window labels** -- Codex windows are labeled from their reported duration, so weekly-only and monthly-only plans show `Weekly` or `Monthly` instead of a mislabeled `5-hour` ring.
- **GPT lineup is GPT 6 only** -- Codex OAuth now registers GPT 6 Astra, GPT 6 Sol (`gpt-6-sol`), and GPT 6 Luna (`gpt-6-luna`), each with `low` / `medium` / `high` / `xhigh` / `max` effort (default `xhigh`), a 272k context window matching CLIProxyAPI's Codex registry, a 128k output-token ceiling, and an opt-in Fast Mode toggle (`service_tier=priority`). `custom:droidproxy:gpt-5.6-terra`, `gpt-5.6-luna`, and `gpt-5.6-sol` are dropped from the catalog and pruned from `~/.factory/settings.json` on the next Apply/Re-apply, along with their Fast Mode toggles.
- **Older Opus / Fable models retired** -- Only the latest Claude flagships remain: Opus 5.5 and Fable 5.1 (Anthropic OAuth and Junie). `custom:droidproxy:opus-5`, `opus-4-8`, `fable-5`, `junie-claude-opus-5`, and `junie-claude-fable-5` are dropped from the catalog and pruned from `~/.factory/settings.json` on the next Apply/Re-apply.
- **Grok 4.7 default reasoning** -- Factory custom model `custom:droidproxy:grok-4.7` now defaults to `xhigh`. Re-apply Factory models to replace an existing settings entry.

### Added
- **Meta Muse quota usage** -- The **OAuth Quota Usage** section in Settings shows a card for the Meta account serving Responses traffic, with the 5-hour window and weekly rings plus an "as of" timestamp. Meta exposes no usage endpoint, so ThinkingProxy sniffs the `response.subscription_usage` SSE event from relayed `/v1/responses` streams (bytes pass through unchanged) into `~/.droidproxy/meta/usage.json`, and cards update live as new responses arrive. Accounts that have not served a Responses request yet show a waiting state.
- **SuperGrok quota usage** -- The **OAuth Quota Usage** section in Settings shows a card for the connected Grok account with the pooled weekly SuperGrok credit window, read from `cli-chat-proxy.grok.com/v1/billing?format=credits`. The card follows the Grok provider toggle and the account's disabled state, the same as Codex and Claude.
- **Grok 4.7 Fast** -- Factory custom model `custom:droidproxy:grok-4.7-build-fast` (`grok-4.7-build-fast`, 500k context, default reasoning `xhigh`). Same SuperGrok login as Grok 4.7. The public API does not serve this id, so ThinkingProxy sends it to `cli-chat-proxy.grok.com` with `x-grok-model-override: grok-4.7-build-fast` and `x-grok-client-version` (the proxy rejects a missing version). Re-apply Factory models to register it.
- **GPT 6 Astra** -- OpenAI's GPT-6 flagship (`gpt-6-astra`) is registered as Factory custom model `custom:droidproxy:gpt-6-astra` with its native effort levels (`low` / `medium` / `high` / `xhigh` / `max`, default `medium`), 1.05M context window, and 128k output-token ceiling. An opt-in Fast Mode toggle injects `service_tier=priority`. The bundled CLIProxyAPI is updated to 7.2.151 for Codex OAuth routing support.
- **GPT Image skill** -- Bundled `skills/gpt-image` supports only the new `gpt-image-2.5-flare` and `gpt-image-2.5-sunburst` models through `POST http://localhost:8317/v1/images/generations` and `/v1/images/edits` using Codex OAuth. It defaults to Flare for speed and selects Sunburst for maximum quality or editing precision. No `OPENAI_API_KEY`. Requires ChatGPT Plus/Pro; image gen is separate from GPT chat models, same as Grok Imagine.
- **Cursor Agent CLI proxy (Beta)** -- Replaces the hosted `api-for-cursor.standardagents.ai` API-key path. Composer 2.5 and Grok 4.6 are served from the local Cursor `agent` CLI via `cursor-api-proxy` on `127.0.0.1:8320`. Fast Mode is a Settings toggle (`-fast` suffix). Grok thinking levels are Droid's `reasoning_effort` (`low` / `medium` / `high` / `xhigh`). Composer 2.5 has no thinking variants.
- **Kimi K3** -- Moonshot AI's flagship model (`kimi-k3`) is registered as Factory custom model `custom:droidproxy:kimi-k3` with its currently supported `max` reasoning effort, a 65,536-token output ceiling, and routing through Kimi OAuth. The bundled CLIProxyAPI is updated to 7.2.83 so K3 is recognized and its reasoning metadata is translated for the Kimi Code API.
- **GPT 5.6 Sol** -- OpenAI's dynamic-reasoning GPT-5.6 tier (`gpt-5.6-sol`) is registered as Factory custom model `custom:droidproxy:gpt-5.6-sol` with the GPT-5.6 Sol effort levels (`dynamic` / `low` / `medium` / `high` / `xhigh` / `max`, default `medium`) and a 128k output-token ceiling. A GPT 5.6 Sol toggle is added to the Codex Fast Mode subsection (`service_tier=priority`). Luna is not registered: `gpt-5.6-luna` is not yet recognized by the bundled CLIProxyAPI backend.
- **GPT 5.6 Terra** -- OpenAI's balanced GPT-5.6 tier (`gpt-5.6-terra`) is registered as Factory custom model `custom:droidproxy:gpt-5.6-terra` with the GPT-5.6 native effort levels (`none` / `low` / `medium` / `high` / `xhigh` / `max`, default `medium`) and a 128k output-token ceiling. A GPT 5.6 Terra toggle is added to the Codex Fast Mode subsection (`service_tier=priority`).
- **Grok 4.6 OAuth** -- SuperGrok / X Premium+ device-flow login against `auth.x.ai`, credentials at `~/.cli-proxy-api/grok-cli.json`, and TLS forwarding to `api.x.ai` for `grok-4.6`. Connect from Settings → Grok, Apply Factory models, then select `/model` → DroidProxy: Grok 4.6. Some SuperGrok tiers may still require Factory BYOK (`XAI_API_KEY`).
- **Claude Opus 5.5** -- Preemptive Anthropic OAuth registration for `claude-opus-5-5` as Factory custom model `custom:droidproxy:opus-5-5`, using the same adaptive-thinking config as Opus 5 (`low` / `medium` / `high` / `xhigh` / `max`, default `xhigh`) and a 128k output-token ceiling.
- **Claude Fable 5.1** -- Anthropic's newest flagship (`claude-fable-5-1`) is registered as Factory custom model `custom:droidproxy:fable-5-1` with the same effort levels as Opus 4.8 (`low` / `medium` / `high` / `xhigh` / `max`, default `xhigh`) and a 128k output-token ceiling.
- **Claude Fable 5** -- Anthropic's newest flagship (`claude-fable-5`) is registered as Factory custom model `custom:droidproxy:fable-5` with the same effort levels as Opus 4.8 (`low` / `medium` / `high` / `xhigh` / `max`, default `xhigh`) and a 128k output-token ceiling.
- **Gemini provider support** -- OAuth login, credential monitoring, provider enable/disable, and service icon in Settings UI
- **Gemini thinking level controls** -- Per-model thinking level pickers for Gemini 3.1 Pro (`low` / `medium` / `high`) and Gemini 3 Flash (`minimal` / `low` / `medium` / `high`)
- **Gemini Factory custom models** -- `gemini-3.1-pro-preview` and `gemini-3-flash-preview` added to one-click Factory model provisioning
- **Sequential account failover** -- New opt-in checkbox under Settings → Account Routing, for users who stack several accounts on one provider (e.g. multiple Google/Antigravity logins). With it on, DroidProxy stays on a single account until its quota runs out and then moves to the next one automatically, mid-request, without an error reaching Factory/Droid. The exhausted account is parked and skipped until its quota resets, and rejoins the rotation on its own afterwards. Off by default, so existing behavior is unchanged.

  The checkbox rewrites four values in the bundled `config.yaml` and CLIProxyAPI hot-reloads all of them, so no restart is needed: `routing.strategy` `round-robin` → `fill-first`, `disable-cooling` `true` → `false` (so a depleted account is actually parked instead of re-probed on every request), `transient-error-cooldown-seconds` `0` → `-1` (so transient 5xx still never park an auth and the [#57](https://github.com/anand-92/droidproxy/issues/57) blackout stays fixed), and `max-retry-interval` `0` → `30` (wait briefly for the soonest account to recover rather than failing a request outright). Session affinity stays on in both states, so stateful Codex Responses traffic ([#58](https://github.com/anand-92/droidproxy/issues/58)) is unaffected.

  Measured against the bundled CLIProxyAPI backend with five simulated accounts: with the setting on, a depleted account takes **1** upstream call across 10 requests instead of **10**. Note that enabling it also restores the standard 30-minute park on `401`/`403` and 12-hour park on `404` for *all* providers, which is why it is opt-in rather than the default.

### Removed
- **Cursor provider** -- Composer 2.5, Cursor Grok 4.6, the local `cursor-api-proxy` sidecar, Cursor Fast Mode, and the Grok 4.6 Fast Mode divert are gone. Re-apply Factory models to drop `custom:droidproxy:cursor-composer-2.5` and `custom:droidproxy:cursor-grok-4.6`.
- **Cursor Grok 4.5, Cursor Small, and `cursor-grok-4.6-fast` catalog entries** -- No longer registered. Apply/Re-apply prunes leftover Factory ids. Fast Mode is a Settings toggle on `cursor-grok-4.6`, not a separate model.
- **Older Gemini Flash models removed** -- `gemini-3.6-flash-high`, `gemini-3.7-flash-high`, and `gemini-3.1-flash-lite` are no longer registered in the DroidProxy catalog. Gemini 3.8 Flash (High) is the only Flash tier that remains. Re-applying Factory models will prune the old `custom:droidproxy:gemini-3.6-flash-high`, `custom:droidproxy:gemini-3.7-flash-high`, and `custom:droidproxy:gemini-3.1-flash-lite` entries from `~/.factory/settings.json`.
- **GPT 5.2 and GPT 5.3 Codex removed** -- Both models have been sunset in Codex for ChatGPT subscriptions (see [OpenAI Community](https://community.openai.com/t/gpt-5-2-and-gpt-5-3-codex-have-been-sunset-in-codex-with-chatgpt-subscriptions/1382273)). They are no longer registered in the DroidProxy catalog or the Fast Mode UI. Re-applying Factory models will prune the old `custom:droidproxy:gpt-5.2` and `custom:droidproxy:gpt-5.3-codex` entries from `~/.factory/settings.json`.
- **Amp CLI routing removed** -- The leftover Amp integration (the `/auth/cli-login` redirect, `/provider/*` rewrite, `ampcode.com` management forwarding, and Amp provider response normalization in `ThinkingProxy`, plus the `amp-upstream-url` / `amp-restrict-management-to-localhost` keys in the bundled `config.yaml`) has been removed. It was non-functional and unused.
- **Challenger plugin removed** -- The Challenger droids (Opus / GPT / Gemini), the Settings "Challenger Plugin" Apply button, and the bundled `.factory/droids/challenger-*.md` + `.factory/commands/challenge-*.md` files have all been removed. Any previously installed copies under `~/.factory/droids/` and `~/.factory/commands/` should be deleted manually if you no longer want them.

### Fixed
- **Muse Spark `/v1/responses` was rewritten into Chat Completions** -- CLIProxyAPI's `openai-compatibility` executor always POSTs `/chat/completions` for Meta, so a Foundry/Muse Responses request came back as `chatcmpl-*` and dropped `reasoning.encrypted_content`. Long Muse agent runs could not persist thinking. ThinkingProxy now TLS-forwards `muse-spark-1.3` / `muse-spark-1.3-contributor` Responses (including `/responses/compact`) straight to `api.meta.ai` with the minted Model API key. Chat Completions still use the compatibility block so multi-account failover is unchanged for Completions clients.

- **Cursor models never called Droid tools** -- `cursor-api-proxy` was pinned to Ask + chat-only so Cursor CLI would not execute its own Write/Shell tools, but Ask mode's personality answered "Ask mode is on" instead of emitting tool calls, and `agent --print` still wrote absolute paths. ThinkingProxy now prepends `CursorClientToolBridge` (and pins `mode=ask`), the sidecar runs `agent` through a `--sandbox enabled` wrapper, and Factory markup or JSON is lifted into OpenAI `tool_calls`. Cursor `Write`/`Delete` names are remapped to Droid `Create` / `Execute rm` so Factory actually runs them.
- **Copilot gateway stuck on "Local gateway starting"** -- The gateway row reported progress from `Process.run()` alone, which only means `npx` was spawned, so a gateway that exited before binding port 8319 (for example when node is missing from the child's minimal PATH and `npx` fails its `#!/usr/bin/env node` shebang with exit 127) displayed "Local gateway starting" indefinitely. `CopilotGatewayManager` now tracks an explicit `idle`/`starting`/`running`/`failed` state and only reports `running` once the gateway answers a `/v1/models` readiness probe. Settings shows the failure reason captured from the gateway's own output next to a Retry button.
- **Grok OAuth tool 422 on `custom`** -- Factory/Droid agent requests often declare tools with `"type":"custom"`, which `api.x.ai` rejects (`unknown variant custom`). The Grok forward path now remaps those entries to `"type":"function"` (and drops types outside xAI's allowlist) before upstream.
- **Claude thinking display** -- DroidProxy now requests summarized Opus 4.8 thinking and removes the `redact-thinking-2026-02-12` beta for Claude thinking requests so Anthropic streams plaintext `thinking_delta` blocks instead of empty thinking blocks with only signatures.
- **Codex `auth_unavailable` blackout during long sessions** ([#57](https://github.com/anand-92/droidproxy/issues/57)) -- Bundled `config.yaml` now sets `disable-cooling: true` so a single transient failure on a Codex/Claude/Gemini auth no longer parks every available account behind a cooldown window. Long Factory/Droid sessions on `gpt-5.5`, `gpt-5.4`, etc. no longer fail with `503 auth_unavailable: no auth available (providers=codex,github-copilot)` after working normally for hours.
- **Encrypted reasoning state mismatch on `/v1/responses`** ([#58](https://github.com/anand-92/droidproxy/issues/58)) -- Bundled `config.yaml` now enables `routing.session-affinity: true` (TTL `2h`). Stateful Codex Responses API turns now stay pinned to the same upstream auth, so encrypted reasoning content created on turn N is no longer replayed through a different account on turn N+1 with `400 The encrypted content ... could not be verified`.

### Changed
- **Grok 4.7** -- The Factory SuperGrok custom model is now `custom:droidproxy:grok-4.7` (`grok-4.7`, 500k context). Re-applying Factory models replaces `custom:droidproxy:grok-4.6`. Cursor Grok 4.6 is unchanged.
- **Grok 4.6** -- The Factory custom model is now `custom:droidproxy:grok-4.6` (`grok-4.6`, 500k context). Re-applying Factory models replaces `custom:droidproxy:grok-4.5`. Cursor beta is `cursor-grok-4.6` only.
- **Grok Imagine Image 2.0** -- The bundled `skills/grok-imagine` skill now defaults to `grok-imagine-image-2.0`. Quality is `low` / `medium` (default `medium`, 2.0-only; `high` is no longer valid). Multi-image edits are capped at 3 references (`<IMAGE_0>`…`<IMAGE_2>`). Prompting follows the xAI Imagine docs: natural-prose scene description, no negative prompts, edit prompts describe only the change.
- **Switched bundled backend to mainline CLIProxyAPI** -- DroidProxy now bundles [`router-for-me/CLIProxyAPI`](https://github.com/router-for-me/CLIProxyAPI) (`cli-proxy-api`) instead of the discontinued `CLIProxyAPIPlus` fork, restoring automatic upstream updates. The auto-update workflow now tracks mainline releases (`darwin_aarch64`) and opens a bump PR every 12h. No user-facing provider changes -- Claude / Codex / Gemini / Kimi auth and routing are unchanged.
- **Claude Opus 4.8 migration** -- Opus 4.7 support is replaced with Opus 4.8 throughout the app: model detection (`claude-opus-4-8`), the Settings UI label, and the Factory custom-models entry (`custom:droidproxy:opus-4-8`) now target Opus 4.8. Effort options are `low` / `medium` / `high` / `xhigh` / `max`, with a default of `xhigh` per Anthropic's recommendation for coding and agentic workloads.
- **Legacy Opus cleanup** -- Stale `custom:droidproxy:opus-4-5` and `custom:droidproxy:opus-4-6` entries are removed from `customModels` during Apply/Re-apply so users don't end up with old Opus models alongside Opus 4.8.

## [1.8.121] - 2026-04-02

### Added
- **Codex provider support** -- OAuth login, credential monitoring, provider enable/disable, and service icon in Settings UI

### Changed
- **Granular thinking effort controls** -- Replaced the single "Force Opus 4.8 max effort" toggle with separate per-model effort pickers for Opus 4.8 (low/medium/high/max) and Sonnet 4.6 (low/medium/high)
- **Simplified ThinkingProxy** -- Removed model suffix parsing, budget capping, max_tokens adjustment, and interleaved thinking beta header logic; thinking injection now uses per-model preferences directly with adaptive thinking only

## [1.8.120] - 2026-03-17

### Updated
- **CLIProxyAPI 6.8.55-0** - Latest upstream release (#291)
  - Various upstream improvements and stability enhancements


## [1.8.119] - 2026-03-16

### Updated
- **CLIProxyAPI 6.8.54-0** - Latest upstream release (#289)
  - Various upstream improvements and stability enhancements


## [1.8.118] - 2026-03-15

### Updated
- **CLIProxyAPI 6.8.53-0** - Latest upstream release (#287)
  - Various upstream improvements and stability enhancements


## [1.8.117] - 2026-03-13

### Updated
- **CLIProxyAPI 6.8.52-1** - Latest upstream release (#284)
  - Various upstream improvements and stability enhancements


## [1.8.116] - 2026-03-11

### Updated
- **CLIProxyAPI 6.8.51-1** - Latest upstream release (#282)
  - Various upstream improvements and stability enhancements


## [1.8.115] - 2026-03-10

### Updated
- **CLIProxyAPI 6.8.51-0** - Latest upstream release (#280)
  - Various upstream improvements and stability enhancements


## [1.8.114] - 2026-03-10

### Updated
- **CLIProxyAPI 6.8.50-0** - Latest upstream release (#279)
  - Various upstream improvements and stability enhancements


## [1.8.113] - 2026-03-09

### Updated
- **CLIProxyAPI 6.8.49-0** - Latest upstream release (#277)
  - Various upstream improvements and stability enhancements


## [1.8.112] - 2026-03-09

### Updated
- **CLIProxyAPI 6.8.48-0** - Latest upstream release (#276)
  - Various upstream improvements and stability enhancements


## [1.8.111] - 2026-03-08

### Updated
- **CLIProxyAPI 6.8.47-0** - Latest upstream release (#271)
  - Various upstream improvements and stability enhancements


## [1.8.110] - 2026-03-07

### Updated
- **CLIProxyAPI 6.8.46-0** - Latest upstream release (#269)
  - Various upstream improvements and stability enhancements


## [1.8.109] - 2026-03-06

### Updated
- **CLIProxyAPI 6.8.45-0** - Latest upstream release (#268)
  - Various upstream improvements and stability enhancements


## [1.8.108] - 2026-03-06

### Updated
- **CLIProxyAPI 6.8.44-0** - Latest upstream release (#267)
  - Various upstream improvements and stability enhancements


## [1.8.107] - 2026-03-04

### Updated
- **CLIProxyAPI 6.8.41-0** - Latest upstream release (#265)
  - Various upstream improvements and stability enhancements


## [1.8.106] - 2026-03-04

### Updated
- **CLIProxyAPI 6.8.40-1** - Latest upstream release (#263)
  - Various upstream improvements and stability enhancements


## [1.8.105] - 2026-03-03

### Updated
- **CLIProxyAPI 6.8.39-1** - Latest upstream release (#261)
  - Various upstream improvements and stability enhancements


## [1.8.104] - 2026-03-02

### Updated
- **CLIProxyAPI 6.8.37-0** - Latest upstream release (#260)
  - Various upstream improvements and stability enhancements


## [1.8.103] - 2026-03-01

### Updated
- **CLIProxyAPI 6.8.35-0** - Latest upstream release (#258)
  - Various upstream improvements and stability enhancements


## [1.8.102] - 2026-03-01

### Updated
- **CLIProxyAPI 6.8.34-0** - Latest upstream release (#256)
  - Various upstream improvements and stability enhancements


## [1.8.101] - 2026-02-28

### Updated
- **CLIProxyAPI 6.8.32-0** - Latest upstream release (#255)
  - Various upstream improvements and stability enhancements


## [1.8.100] - 2026-02-27

### Updated
- **CLIProxyAPI 6.8.31-0** - Latest upstream release (#253)
  - Various upstream improvements and stability enhancements


## [1.8.99] - 2026-02-27

### Updated
- **CLIProxyAPI 6.8.30-0** - Latest upstream release (#250)
  - Various upstream improvements and stability enhancements


## [1.8.98] - 2026-02-26

### Updated
- **CLIProxyAPI 6.8.28-1** - Latest upstream release (#249)
  - Various upstream improvements and stability enhancements


## [1.8.97] - 2026-02-25

### Updated
- **CLIProxyAPI 6.8.27-0** - Latest upstream release (#246)
  - Various upstream improvements and stability enhancements


## [1.8.96] - 2026-02-23

### Updated
- **CLIProxyAPI 6.8.26-0** - Latest upstream release (#245)
  - Various upstream improvements and stability enhancements


## [1.8.95] - 2026-02-22

### Updated
- **CLIProxyAPI 6.8.24-0** - Latest upstream release (#244)
  - Various upstream improvements and stability enhancements


## [1.8.94] - 2026-02-21

### Updated
- **CLIProxyAPI 6.8.23-0** - Latest upstream release (#243)
  - Various upstream improvements and stability enhancements


## [1.8.93] - 2026-02-20

### Updated
- **CLIProxyAPI 6.8.22-0** - Latest upstream release (#239)
  - Various upstream improvements and stability enhancements


## [1.8.92] - 2026-02-19

### Updated
- **CLIProxyAPI 6.8.21-0** - Latest upstream release (#238)
  - Various upstream improvements and stability enhancements


## [1.8.91] - 2026-02-17

### Updated
- **CLIProxyAPI 6.8.18-1** - Latest upstream release (#237)
  - Various upstream improvements and stability enhancements


## [1.8.90] - 2026-02-15

### Updated
- **CLIProxyAPI 6.8.16-0** - Latest upstream release (#236)
  - Various upstream improvements and stability enhancements


## [1.8.89] - 2026-02-13

### Updated
- **CLIProxyAPI 6.8.15-0** - Latest upstream release (#233)
  - Various upstream improvements and stability enhancements


## [1.8.88] - 2026-02-13

### Updated
- **CLIProxyAPI 6.8.14-0** - Latest upstream release (#231)
  - Various upstream improvements and stability enhancements


## [1.8.87] - 2026-02-12

### Updated
- **CLIProxyAPI 6.8.13-1** - Latest upstream release (#229)
  - Various upstream improvements and stability enhancements


## [1.8.86] - 2026-02-12

### Updated
- **CLIProxyAPI 6.8.12-0** - Latest upstream release (#224)
  - Various upstream improvements and stability enhancements


## [1.8.85] - 2026-02-11

### Updated
- **CLIProxyAPI 6.8.11-0** - Latest upstream release (#223)
  - Various upstream improvements and stability enhancements


## [1.8.84] - 2026-02-10

### Updated
- **CLIProxyAPI 6.8.9-0** - Latest upstream release (#221)
  - Various upstream improvements and stability enhancements


## [1.8.83] - 2026-02-10

### Updated
- **CLIProxyAPI 6.8.8-0** - Latest upstream release (#219)
  - Various upstream improvements and stability enhancements


## [1.8.82] - 2026-02-09

### Updated
- **CLIProxyAPI 6.8.7-0** - Latest upstream release (#218)
  - Various upstream improvements and stability enhancements


## [1.8.81] - 2026-02-09

### Updated
- **CLIProxyAPI 6.8.6-0** - Latest upstream release (#217)
  - Various upstream improvements and stability enhancements


## [1.8.80] - 2026-02-07

### Updated
- **CLIProxyAPI 6.8.4-0** - Latest upstream release (#215)
  - Various upstream improvements and stability enhancements


## [1.8.79] - 2026-02-07

### Updated
- **CLIProxyAPI 6.8.2-0** - Latest upstream release (#214)
  - Various upstream improvements and stability enhancements


## [1.8.78] - 2026-02-06

### Updated
- **CLIProxyAPI 6.7.53-0** - Latest upstream release (#212)
  - Various upstream improvements and stability enhancements


## [1.8.77] - 2026-02-05

### Updated
- **CLIProxyAPI 6.7.48-0** - Latest upstream release (#210)
  - Various upstream improvements and stability enhancements


## [1.8.76] - 2026-02-04

### Updated
- **CLIProxyAPI 6.7.45-0** - Latest upstream release (#209)
  - Various upstream improvements and stability enhancements


## [1.8.74] - 2026-02-03

### Updated
- **CLIProxyAPI 6.7.42-0** - Latest upstream release (#207)
  - Various upstream improvements and stability enhancements


## [1.8.73] - 2026-02-02

### Updated
- **CLIProxyAPI 6.7.41-0** - Latest upstream release (#205)
  - Various upstream improvements and stability enhancements


## [1.8.72] - 2026-02-01

### Updated
- **CLIProxyAPI 6.7.40-0** - Latest upstream release (#203)
  - Various upstream improvements and stability enhancements


## [1.8.71] - 2026-01-31

### Updated
- **CLIProxyAPI 6.7.37-0** - Latest upstream release (#201)
  - Various upstream improvements and stability enhancements


## [1.8.70] - 2026-01-28

### Updated
- **CLIProxyAPI 6.7.26-0** - Latest upstream release (#195)
  - Various upstream improvements and stability enhancements


## [1.8.69] - 2026-01-27

### Updated
- **CLIProxyAPI 6.7.25-0** - Latest upstream release (#193)
  - Various upstream improvements and stability enhancements


## [1.8.67] - 2026-01-26

### Updated
- **CLIProxyAPI 6.7.24-0** - Latest upstream release (#192)
  - Various upstream improvements and stability enhancements


## [1.8.66] - 2026-01-24

### Updated
- **CLIProxyAPI 6.7.20-0** - Latest upstream release (#189)
  - Various upstream improvements and stability enhancements


## [1.8.65] - 2026-01-22

### Updated
- **CLIProxyAPI 6.7.16-0** - Latest upstream release (#187)
  - Various upstream improvements and stability enhancements


## [1.8.64] - 2026-01-20

### Updated
- **CLIProxyAPI 6.7.15-0** - Latest upstream release (#183)
  - Various upstream improvements and stability enhancements


## [1.8.63] - 2026-01-20

### Updated
- **CLIProxyAPI 6.7.11-0** - Latest upstream release (#182)
  - Various upstream improvements and stability enhancements


## [1.8.62] - 2026-01-19

### Updated
- **CLIProxyAPI 6.7.9-0** - Latest upstream release (#180)
  - Various upstream improvements and stability enhancements


## [1.8.61] - 2026-01-17

### Updated
- **CLIProxyAPI 6.7.6-1** - Latest upstream release (#177)
  - Various upstream improvements and stability enhancements


## [1.8.60] - 2026-01-16

### Updated
- **CLIProxyAPI 6.7.4-0** - Latest upstream release (#175)
  - Various upstream improvements and stability enhancements


## [1.8.59] - 2026-01-15

### Updated
- **CLIProxyAPI 6.6.108-0** - Latest upstream release (#171)
  - Various upstream improvements and stability enhancements


## [1.8.58] - 2026-01-15

### Added
- **Intel Mac (x86_64) support** - Separate builds now available for Intel and Apple Silicon Macs
  - Download `DroidProxy-x86_64.dmg` for Intel Macs
  - Download `DroidProxy-arm64.dmg` for Apple Silicon (M1/M2/M3)
  - ⚠️ Intel build is untested - please report if it works!


## [1.8.51] - 2026-01-15

### Updated
- **CLIProxyAPI 6.6.105-0** - Latest upstream release (#170)
  - Various upstream improvements and stability enhancements


### Added
- **Provider Priority** - Enable/disable individual providers to avoid model conflicts ([#159](https://github.com/anand-92/droidproxy/issues/159))
  - Toggle switches in Settings UI to enable/disable each provider
  - Disabled providers have all models excluded via `oauth-excluded-models`
  - Changes apply instantly via hot reload (no restart needed)
  - Useful when logged into multiple providers with overlapping models

### Fixed
- **Amp CLI Login Flow** - Fixed OAuth login failing with "403 Invalid state parameter"
  - Login now redirects directly to ampcode.com to preserve OAuth state cookies
  - Browser stays on ampcode.com during authentication for proper cookie handling
- **Amp CLI OAuth Integration** - Fixed "auth_unavailable" errors when using Amp CLI
  - Enabled local OAuth providers (Claude, Codex, Gemini) for Amp requests
  - Your subscriptions (Claude Max, ChatGPT Plus, Gemini) are now used through Amp
  - Clear error when provider not authenticated (no silent fallback)

### Changed
- **Amp Request Routing** - Improved routing logic for Amp management vs provider requests
  - Management requests (auth, user, threads) forwarded to ampcode.com
  - Provider requests routed through CLIProxyAPI for local OAuth support

## [1.8.49] - 2026-01-13

### Updated
- **CLIProxyAPI 6.6.103-0** - Latest upstream release (#164)
  - Various upstream improvements and stability enhancements


### Added
- **Z.AI GLM Provider Support** - Add Z.AI as a new provider for GLM models (#161)
  - Enter your Z.AI API key directly in the Settings UI
  - Supports GLM-4.7, GLM-4-Plus, GLM-4-Air, and GLM-4-Flash models
  - Get your API key at [z.ai](https://z.ai/manage-apikey/apikey-list)
  - Uses OpenAI-compatible endpoint for seamless integration
- **Edit menu** - Added standard Edit menu for keyboard shortcuts (Cmd+C/V/X/A)

### Fixed
- **YAML escaping** - API keys with special characters are now properly escaped


## [1.8.47] - 2026-01-12

### Updated
- **CLIProxyAPI 6.6.100-0** - Latest upstream release (#163)
  - Various upstream improvements and stability enhancements


## [1.8.46] - 2026-01-10

### Updated
- **CLIProxyAPI 6.6.98-0** - Latest upstream release (#162)
  - Various upstream improvements and stability enhancements


## [1.8.45] - 2026-01-10

### Updated
- **CLIProxyAPI 6.6.96-0** - Latest upstream release (#160)
  - Various upstream improvements and stability enhancements


## [1.8.44] - 2026-01-09

### Updated
- **CLIProxyAPI 6.6.92-0** - Latest upstream release (#158)
  - Various upstream improvements and stability enhancements


## [1.8.43] - 2026-01-08

### Updated
- **CLIProxyAPI 6.6.90-0** - Latest upstream release (#155)
  - Various upstream improvements and stability enhancements


## [1.8.42] - 2026-01-07

### Updated
- **CLIProxyAPI 6.6.88-0** - Latest upstream release (#150)
  - Various upstream improvements and stability enhancements


## [1.8.41] - 2026-01-07

### Updated
- **CLIProxyAPI 6.6.86-0** - Latest upstream release (#149)
  - Various upstream improvements and stability enhancements


## [1.8.40] - 2026-01-05

### Added
- **Claude models via Antigravity** - Support for `gemini-claude-*` model prefixes (#145)
  - `gemini-claude-opus-4-5-thinking`, `gemini-claude-sonnet-4-5-thinking`, etc.
  - Enables extended thinking with Antigravity authentication

### Fixed
- **Codex login timeout** - Fix login hanging when Google account selection takes >15 seconds (#123)
- **ThinkingProxy model matching** - More precise detection of thinking models

### Improved
- **Settings UI** - Services with expired accounts now auto-expand to draw attention


## [1.8.39] - 2026-01-05

### Updated
- **CLIProxyAPI 6.6.84-0** - Latest upstream release (#144)
  - Various upstream improvements and stability enhancements


## [1.8.38] - 2026-01-04

### Updated
- **CLIProxyAPI 6.6.82-0** - Latest upstream release (#143)
  - Various upstream improvements and stability enhancements


## [1.8.37] - 2026-01-04

### Updated
- **CLIProxyAPI 6.6.81-0** - Latest upstream release (#142)
  - Various upstream improvements and stability enhancements


## [1.8.36] - 2026-01-03

### Updated
- **CLIProxyAPI 6.6.80-0** - Latest upstream release (#139)
  - Various upstream improvements and stability enhancements


## [1.8.35] - 2026-01-02

### Updated
- **CLIProxyAPI 6.6.77-1** - Latest upstream release (#138)
  - Various upstream improvements and stability enhancements


## [1.8.34] - 2025-12-31

### Updated
- **CLIProxyAPI 6.6.73-0** - Latest upstream release (#137)
  - Various upstream improvements and stability enhancements


## [1.8.33] - 2025-12-31

### Updated
- **CLIProxyAPI 6.6.71-0** - Latest upstream release (#135)
  - Various upstream improvements and stability enhancements


## [1.8.32] - 2025-12-30

### Updated
- **CLIProxyAPI 6.6.69-0** - Latest upstream release (#134)
  - Various upstream improvements and stability enhancements


## [1.8.31] - 2025-12-30

### Updated
- **CLIProxyAPI 6.6.68-0** - Latest upstream release (#133)
  - Various upstream improvements and stability enhancements


## [1.8.30] - 2025-12-28

### Updated
- **CLIProxyAPI 6.6.63-0** - Latest upstream release (#131)
  - Various upstream improvements and stability enhancements


## [1.8.29] - 2025-12-28

### Updated
- **CLIProxyAPI 6.6.62-0** - Latest upstream release (#130)
  - Various upstream improvements and stability enhancements


## [1.8.28] - 2025-12-27

### Updated
- **CLIProxyAPI 6.6.58-0** - Latest upstream release (#127)
  - Various upstream improvements and stability enhancements


## [1.8.27] - 2025-12-26

### Updated
- **CLIProxyAPI 6.6.56-0** - Latest upstream release (#126)
  - Various upstream improvements and stability enhancements


## [1.8.26] - 2025-12-26

### Updated
- **CLIProxyAPI 6.6.55-0** - Latest upstream release (#124)
  - Various upstream improvements and stability enhancements


## [1.8.25] - 2025-12-25

### Updated
- **CLIProxyAPI 6.6.53-0** - Latest upstream release (#122)
  - Various upstream improvements and stability enhancements


## [1.8.24] - 2025-12-24

### Updated
- **CLIProxyAPI 6.6.50-2** - Latest upstream release (#121)
  - Various upstream improvements and stability enhancements


## [1.8.23] - 2025-12-24

### Updated
- **CLIProxyAPI 6.6.49-0** - Latest upstream release (#119)
  - Various upstream improvements and stability enhancements


## [1.8.22] - 2025-12-23

### Updated
- **CLIProxyAPI 6.6.47-0** - Latest upstream release (#118)
  - Various upstream improvements and stability enhancements


## [1.8.21] - 2025-12-23

### Updated
- **CLIProxyAPI 6.6.46-0** - Latest upstream release (#117)
  - Various upstream improvements and stability enhancements


## [1.8.20] - 2025-12-22

### Updated
- **CLIProxyAPI 6.6.41-0** - Latest upstream release (#116)
  - Various upstream improvements and stability enhancements


## [1.8.19] - 2025-12-21

### Updated
- **CLIProxyAPI 6.6.40-0** - Latest upstream release (#115)
  - Various upstream improvements and stability enhancements


## [1.8.18] - 2025-12-21

### Updated
- **CLIProxyAPI 6.6.38-0** - Latest upstream release (#114)
  - Various upstream improvements and stability enhancements


## [1.8.17] - 2025-12-20

### Updated
- **CLIProxyAPI 6.6.35-0** - Latest upstream release (#112)
  - Various upstream improvements and stability enhancements


## [1.8.16] - 2025-12-20

### Updated
- **CLIProxyAPI 6.6.34-0** - Latest upstream release (#109)
  - Various upstream improvements and stability enhancements


## [1.8.15] - 2025-12-19

### Updated
- **CLIProxyAPI 6.6.29-1** - Latest upstream release (#107)
  - Various upstream improvements and stability enhancements


## [1.8.14] - 2025-12-18

### Updated
- **CLIProxyAPI 6.6.26-0** - Latest upstream release (#102)
  - Various upstream improvements and stability enhancements


## [1.8.13] - 2025-12-18

### Updated
- **CLIProxyAPI 6.6.25-1** - Latest upstream release (#101)
  - Various upstream improvements and stability enhancements


## [1.8.12] - 2025-12-17

### Updated
- **CLIProxyAPI 6.6.22-0** - Latest upstream release (#100)
  - Various upstream improvements and stability enhancements


## [1.8.11] - 2025-12-17

### Updated
- **CLIProxyAPI 6.6.20-0** - Latest upstream release (#98)
  - Various upstream improvements and stability enhancements


## [1.8.10] - 2025-12-16

### Updated
- **CLIProxyAPI 6.6.17-0** - Latest upstream release (#95)
  - Various upstream improvements and stability enhancements


## [1.8.9] - 2025-12-15

### Added
- **Interleaved Thinking Support** - ThinkingProxy now automatically adds the `anthropic-beta: interleaved-thinking-2025-05-14` header when extended thinking is enabled via the `-thinking-*` model suffix. This allows Claude to reason between tool calls for better multi-step coding tasks.

### Updated
- **Documentation** - Updated FACTORY_SETUP.md with GPT 5.2 models and corrected reasoning effort syntax (use parentheses like `gpt-5.2(high)` instead of dashes)


## [1.8.8] - 2025-12-15

### Updated
- **CLIProxyAPI 6.6.14-0** - Latest upstream release (#93)
  - Various upstream improvements and stability enhancements


## [1.8.7] - 2025-12-14

### Updated
- **CLIProxyAPI 6.6.9-1** - Latest upstream release (#92)
  - Various upstream improvements and stability enhancements


## [1.8.6] - 2025-12-13

### Updated
- **CLIProxyAPI 6.6.8-1** - Latest upstream release (#90)
  - Various upstream improvements and stability enhancements


## [1.8.5] - 2025-12-12

### Updated
- **CLIProxyAPI 6.6.5-0** - Latest upstream release (#86)
  - Various upstream improvements and stability enhancements


## [1.8.4] - 2025-12-11

### Updated
- **CLIProxyAPI 6.6.0-1** - Latest upstream release (#84)
  - Various upstream improvements and stability enhancements


## [1.8.3] - 2025-12-10

### Updated
- **CLIProxyAPI 6.5.63-1** - Latest upstream release (#82)
  - Various upstream improvements and stability enhancements


## [1.8.2] - 2025-12-09

### Updated
- **CLIProxyAPI 6.5.58-0** - Latest upstream release (#78)
  - Various upstream improvements and stability enhancements


This release is all about code improvements and standartization. No user-facing changes.

### Fixed
- Race condition in ThinkingProxy stop() method
- Memory leak in pipe handlers (ServerManager and TunnelManager)
- Thread safety issue in TunnelManager URL detection

### Changed
- Minimum macOS version raised to 14.0 (Sonoma)
- Extracted magic numbers to configuration constants
- Replaced force unwraps with proper error handling
- Centralized notification names into type-safe constants
- Made date formatters static for better performance
- Standardized logging to use NSLog throughout


## [1.8.0] - 2025-12-08

### Added
- **GitHub Copilot Support** - Connect your GitHub Copilot subscription for access to Claude, GPT, Gemini and other models

### Changed
- Switched from CLIProxyAPI to CLIProxyAPIPlus for third-party provider support
- Device code now copied with hyphen for easier GitHub authentication

### Updated
- **CLIProxyAPIPlus 6.5.55** - Latest upstream release


## [1.7.0] - 2025-12-08

### Added
- **Multi-Account Support** - Connect multiple accounts per provider (#70)
  - Automatic round-robin distribution across accounts
  - Auto-failover when an account hits rate limits
  - Collapsible account lists in settings UI
  - Per-account removal with confirmation dialog

### Changed
- Improved settings UI with cleaner account management
- Binds CLIProxyAPI to localhost only for improved security (#75)


## [1.6.6] - 2025-12-08

### Updated
- **CLIProxyAPI 6.5.55** - Latest upstream release (#76)
  - Various upstream improvements and stability enhancements


## [1.6.5] - 2025-12-07

### Updated
- **CLIProxyAPI 6.5.53** - Latest upstream release (#73)
  - Various upstream improvements and stability enhancements


## [1.6.4] - 2025-12-06

### Updated
- **CLIProxyAPI 6.5.49** - Latest upstream release (#71)
  - Various upstream improvements and stability enhancements


## [1.6.3] - 2025-12-05

### Updated
- **CLIProxyAPI 6.5.42** - Latest upstream release (#68)
  - Various upstream improvements and stability enhancements


## [1.6.2] - 2025-12-04

### Updated
- **CLIProxyAPI 6.5.38** - Latest upstream release (#66)
  - Various upstream improvements and stability enhancements


## [1.6.1] - 2025-12-03

### Updated
- **CLIProxyAPI 6.5.36** - Latest upstream release (#65)
  - Various upstream improvements and stability enhancements

## [1.6.0] - 2025-12-02

### Added
- **Automatic App Updates** - Sparkle integration for seamless app updates (#59)
  - Check for updates daily automatically
  - Manual "Check for Updates..." menu item in the menu bar
  - Secure EdDSA signed updates
  - Fully automated: new CLIProxyAPI versions are detected, built, signed, notarized, and published automatically

## [1.5.3] - [1.5.7] - 2025-12-02

### Internal
- **Auto-Update Testing** - Internal releases for testing and refining the Sparkle auto-update integration
  - 1.5.3: Initial Sparkle integration
  - 1.5.4: Version comparison fixes
  - 1.5.5: Build number calculation fixes
  - 1.5.6: XPC entitlements for installer permissions
  - 1.5.7: Final verification release

## [1.5.2] - 2025-12-02

### Updated
- **CLIProxyAPI 6.5.32** - Latest upstream release (#64)
  - Various upstream improvements and stability enhancements

## [1.5.1] - 2025-12-01

### Updated
- **CLIProxyAPI 6.5.31** - Latest upstream release (#63)
  - Various upstream improvements and stability enhancements

## [1.5.0] - 2025-11-28

### Updated
- **CLIProxyAPI 6.5.27** - Latest upstream release (#58)
  - Various upstream improvements and stability enhancements

## [1.4.1] - 2025-11-27

### Updated
- **CLIProxyAPI 6.5.26** - Latest upstream release (#56)
  - Various upstream improvements and stability enhancements

## [1.4.0] - 2025-11-26

### Added
- **GPT-5.1 Codex Max Support** - Added configuration and documentation for OpenAI's latest Codex Max model (#54)
  - `gpt-5.1-codex-max` - Optimized for long-horizon agentic coding tasks
  - Complete setup instructions in FACTORY_SETUP.md

### Updated
- **CLIProxyAPI 6.5.23** - Latest upstream release (#55)
  - Includes support for Gemini 3 Pro Image Preview model
  - Various upstream improvements and stability enhancements

### Fixed
- **Gemini 3 Pro Model Names** - Corrected model names to match CLIProxyAPI supported models (#53)
  - Changed `gemini-3-pro-high` / `gemini-3-pro-low` to `gemini-3-pro-preview`
  - Changed `gemini-3-pro-image` to `gemini-3-pro-image-preview`
  - Updated FACTORY_SETUP.md and CHANGELOG.md with correct model names
- **Auto-Update Workflow** - Fixed YAML syntax error in PR notification step
  - Fixed multi-line string indentation in `update-cliproxyapi.yml`
  - Workflow now runs successfully instead of failing immediately
  - Added PR comments with @mentions for better notification delivery

## [1.3.0] - 2025-11-25

### Added
- **Claude Opus 4.8 Support** - Full documentation for Claude's latest Opus 4.8 model
  - Added `claude-opus-4-8` base model configuration
  - Added extended thinking variants: `-thinking-4000`, `-thinking-10000`, `-thinking-32000`
  - Complete setup instructions in FACTORY_SETUP.md
  - Available through bundled CLIProxyAPI 6.5.18+

### Fixed
- **Auto-Update Workflow** - Major improvements to prevent file corruption (#47)
  - Now uses temporary directory for tarball extraction (prevents repo contamination)
  - Added trap-based cleanup for robust error handling
  - Validates that only cli-proxy-api binary is modified before committing
  - Auto-closes old unmerged bump PRs to prevent accumulation
  - Prevents accidental deletion of README.md and LICENSE files
- **Documentation Recovery** - Restored README.md and LICENSE files
  - Files were accidentally deleted in auto-update PR #52
  - Restored from v1.2.0 tag with latest Amp CLI setup guide references

### Changed
- **Workflow Reliability** - Enhanced auto-update workflow maintainability
  - Replaced 8 manual cleanup calls with single trap handler
  - Better error handling for all failure paths
  - Cleaner git commits with validation checks

### Technical Details
- Auto-update workflow now extracts to `mktemp -d` temporary directory
- Trap ensures cleanup on both success and failure
- Git status validation prevents unintended file modifications
- Workflow fixes prevent issues seen in PR #46 and #49

## [1.2.0] - 2025-11-22

### Added
- **Amp CLI Integration** - Full support for Amp CLI through DroidProxy
  - Smart path routing: `/auth/cli-login` → `/api/auth/cli-login` for authentication
  - Provider path rewriting: `/provider/*` → `/api/provider/*` for model requests
  - Management route forwarding to ampcode.com with Location header rewriting
  - Automatic fallback to Amp API when local OAuth tokens are unavailable
  - Seamless integration allowing Factory and Amp CLI through single proxy
- **New Setup Guide** - Comprehensive AMPCODE_SETUP.md with step-by-step instructions
  - Configuration of Amp URL and settings
  - Secrets file format conversion for CLIProxyAPI compatibility
  - Troubleshooting guide for common issues
- **Config Updates** - Added Amp upstream configuration
  - `amp-upstream-url`: https://ampcode.com
  - `amp-restrict-management-to-localhost`: true (security)

### Fixed
- **CLI Flag Fix** - Corrected `-config` flag in ServerManager (was incorrectly using `--config`)
  - Resolves "Could not start backend server on port 8318" errors
- **Token Expiry Handling** - Improved OAuth token expiry detection
  - System now correctly falls back to Amp API when local tokens expire
- **UI Duplicate** - Removed duplicate Antigravity entry in Settings view

### Changed
- **README Updates** - Added reference to new Amp CLI setup guide alongside Factory guide
- **Architecture** - Enhanced ThinkingProxy routing logic for multi-tool support
  - One proxy server now handles Factory CLI, Amp CLI, and future integrations

### Technical Details
- ThinkingProxy path rewrites apply before management route detection
- Location header rewriting in Amp responses ensures redirects work through proxy
- API key resolution from `~/.local/share/amp/secrets.json` for fallback requests
- Compatible with CLIProxyAPI 6.5.7's Amp module

## [1.1.0] - 2025-11-22

### Updated
- **CLIProxyAPI 6.5.7** - Latest upstream release with improvements and bug fixes
  - Commit: 9d50a68, Built: 2025-11-22T13:36:45Z
  - Various upstream improvements and stability enhancements

### Fixed
- **Auto-Update Workflow** - Improved file filtering to prevent unwanted files from CLIProxyAPI releases
  - Now explicitly excludes: README.md, LICENSE, config.example.yaml, config.yaml, README_CN.md
  - Prevents accidental overwriting of DroidProxy documentation files
  - Added debug output to detect unexpected extracted files

### Note
- Switched to semantic versioning: Minor version bump (1.1.0) for CLIProxyAPI updates that may include new features
- Future patch versions (1.1.x) will be for bug fixes only
- Future minor versions (1.x.0) will include new features or significant updates

## [1.0.9] - 2025-11-22

### Added
- **Antigravity OAuth Support** - Full integration with Google's Antigravity service for unified AI model access (#41)
  - Browser-based Antigravity OAuth authentication flow
  - Automatic credential management and token refresh
  - Connection status display with email and expiration tracking
  - Access to Gemini 3 Pro models via Antigravity backend
  
- **Gemini 3 Pro Models** - Support for Google's latest Gemini 3 models through Antigravity
  - `gemini-3-pro-preview` - Latest preview model (recommended)
  - `gemini-3-pro-image-preview` - Enhanced vision capabilities
  - All models use OpenAI API format with Antigravity authentication

### Improved
- **Settings UI** - Reduced window height from 590px to 540px for more compact interface
- **Service Order** - Reordered services alphabetically with Antigravity first
- **Documentation** - Comprehensive Gemini 3 Pro setup guide with Antigravity authentication instructions
  - Updated FACTORY_SETUP.md with complete Antigravity configuration
  - Added important callouts about provider settings and authentication requirements
  - Updated README.md with Antigravity announcements and feature list

### Fixed
- **GitHub Action** - Fixed CLIProxyAPI auto-update workflow to correctly identify binary in tarball
  - Changed from using `head -n 1` to filtering out documentation files
  - Prevents LICENSE file from being misidentified as the binary

## [1.0.8] - 2025-11-21

### Fixed
- **Window Crash Bug** - Fixed critical crash when closing settings window on macOS 26.0.1 (#19)
  - Added NSWindowDelegate protocol and proper window lifecycle management
  - Made settingsWindow a weak reference to prevent memory issues
  - Added windowDidClose delegate method for cleanup

### Added
- **Qwen Models Documentation** - Added Qwen3 Coder Plus and Qwen3 Coder Flash to Factory setup guide (#21)
- **Gemini Models Documentation** - Comprehensive Gemini setup instructions for Factory CLI integration
  - Added working Gemini 2.5 models (Pro, Flash, Flash Lite)
  - Documented Gemini 3 Pro Preview status (requires Vertex AI API, support coming soon)

### Improved
- **Issue Triage** - Resolved 12 open issues with detailed responses and documentation updates
- **Documentation** - Clarified model availability, setup instructions, and troubleshooting

## [1.0.7] - 2025-11-21

### Updated
- **CLIProxyAPI 6.5.1** - Updated to latest upstream binary with bug fixes and improvements:
  - Fixed antigravity callback port to use fixed port 51121
  - Improved SSE usage filtering across streams
  - Fixed Gemini CLI to ignore thoughtSignature and empty parts

### Added
- **Auto-Update Workflow** - Added GitHub Action to automatically check for and update the bundled CLIProxyAPI binary
- **GPT-5.1 Docs** - Updated README and Factory setup instructions for `gpt-5.1*` and `gpt-5.1-codex*` models with Factory CLI

## [1.0.6] - 2025-10-15

### Added
- **Qwen Support** - Full integration with Qwen AI via OAuth authentication
  - Browser-based Qwen OAuth flow with automatic email submission
  - Pre-authentication email collection dialog for seamless UX
  - Automatic credential file creation with type: "qwen"
  - Connection status display with email and expiration tracking
  - Qwen added to end of service providers list

### Improved
- **Settings Window** - Increased height from 440px to 490px to accommodate Qwen service section

## [1.0.5] - 2025-10-14

### Added
- **Claude Thinking Proxy** - Transform Claude model requests with `-thinking-N` suffixes into Anthropic extended thinking calls
  - Dynamic budget parsing with suffix stripping and safe defaults for invalid values
  - Automatic token headroom management that respects Anthropic limits

### Fixed
- **Factory CLI Compatibility** - Forward all headers and honor connection lifecycle to prevent hangs and connection errors
- **Large Request Handling** - Preserve gzip responses and support payloads beyond 64KB without truncation

## [1.0.4] - 2025-10-14

### Added
- **Gemini Support** - Full integration with Google's Gemini AI via OAuth authentication
  - Browser-based Google OAuth flow for secure authentication
  - Automatic credential file creation (`{email}-{project}.json` with type: "gemini")
  - Project selection during authentication (auto-accepts default after 3 seconds)
  - Support for multiple Google Cloud projects
  - Connection status display with email and expiration tracking
  - Help tooltip explaining project selection behavior

- **Authentication Status System** - Unified credential monitoring for all services
  - `AuthManager` scans `~/.cli-proxy-api/` directory for credential files
  - Real-time file system monitoring for credential changes
  - Support for Claude Code, Codex, and Gemini with type-based detection
  - Expiration date tracking with visual indicators (green/red status)
  - Debug logging for troubleshooting authentication issues

### Improved
- **Settings Window** - Increased height from 380px to 440px
  - All three service sections now visible without scrolling
  - Better spacing and readability
  - Services displayed in alphabetical order: Claude Code, Codex, Gemini

- **Authentication Flow** - More reliable completion detection
  - Process termination handler triggers automatic credential refresh
  - Auto-send newline to stdin for non-interactive project selection
  - Better handling of OAuth callback completion
  - Prevents process hanging during project selection prompt

### Fixed
- **Gemini Authentication** - Resolved credential file creation issues
  - Correctly uses `-login` command for OAuth (vs `-gemini-web-auth` for cookies)
  - Credential files properly detected regardless of filename pattern
  - Authentication completion properly triggers UI refresh
  - Browser opens reliably for OAuth flow

## [1.0.3] - 2025-10-14

### Added
- **Icon Caching System** - New `IconCatalog` singleton for thread-safe icon caching
  - Eliminates redundant disk I/O for frequently accessed icons
  - Icons are preloaded on app launch to reduce first-use latency
  - Cached by name, size, and template flag for optimal reuse

- **Modern Notification System** - Migrated from deprecated `NSUserNotification` to `UNUserNotificationCenter`
  - Proper permission handling with user consent
  - Notifications display with banner and sound, including when app is in foreground
  - Permission state checked before sending notifications

### Improved
- **Server Lifecycle Management** - Enhanced reliability and async handling
  - Dedicated process queue for serialized server operations
  - Graceful shutdown with timeout and force-kill fallback
  - Readiness check after startup to verify server is operational
  - Async `stop()` method with optional completion callback

- **Service Disconnect Flow** - Streamlined and more reliable
  - Generic `performDisconnect()` method eliminates code duplication
  - Automatic server restart after credential removal
  - Better error messages for missing credentials

- **Log Buffer Performance** - Replaced array with O(1) ring buffer
  - Fixed-size circular buffer maintains constant memory footprint
  - Optimal for 1000-line log history

### Fixed
- **Menu Bar Icons** - More consistent sizing and reliable fallbacks to system icons
- Improved status updates and icon changes reflecting server state accurately

## [1.0.2] - 2025-10-06

### Fixed
- **Orphaned Process Cleanup** - App now automatically kills any orphaned server processes on startup
  - Prevents "port already in use" errors after app crashes
  - Detects and logs PIDs of orphaned processes before cleanup
  - Ensures clean server restart after unexpected app termination

## [1.0.1] - 2025-10-06

### Fixed
- Service icons (Codex and Claude Code) now display correctly in Settings view
- All resource paths corrected to work with bundled app structure

### Documentation
- Added Apple Silicon (M1/M2/M3/M4) requirement to README and installation guide
- Clarified that Intel Macs are not supported

## [1.0.0] - 2025-10-05

Initial release of DroidProxy - a native macOS menu bar application for managing CLIProxyAPI.

### Features

- **Native macOS Experience** - Clean SwiftUI interface with menu bar integration
- **One-Click Server Management** - Start/stop the proxy server from your menu bar
- **OAuth Integration** - Authenticate with Claude Code and Codex directly from the app
- **Real-Time Status** - Live connection status and automatic credential detection
- **Auto-Updates** - Monitors auth files and updates UI in real-time
- **Beautiful Icons** - Custom icons with dark mode support
- **Self-Contained** - Everything bundled inside the .app (server binary, config, static files)
- **Launch at Login** - Optional auto-start on macOS login
- **Factory AI Integration** - Easy setup guide for Factory Droids

### Technical

- Built on [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI)
- Code signed with Apple Developer ID
- Notarized for seamless installation
- Automated version injection from git tags
- Automated GitHub Actions release workflow

### Requirements

- macOS 13.0 (Ventura) or later
- Apple Silicon (M1/M2/M3/M4) - Intel Macs are not supported

---

## Future Releases

All future changes will be documented here before release.

---

[1.8.120]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.120
[1.8.119]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.119
[1.8.118]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.118
[1.8.117]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.117
[1.8.116]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.116
[1.8.115]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.115
[1.8.114]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.114
[1.8.113]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.113
[1.8.112]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.112
[1.8.111]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.111
[1.8.110]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.110
[1.8.109]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.109
[1.8.108]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.108
[1.8.107]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.107
[1.8.106]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.106
[1.8.105]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.105
[1.8.104]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.104
[1.8.103]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.103
[1.8.102]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.102
[1.8.101]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.101
[1.8.100]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.100
[1.8.99]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.99
[1.8.98]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.98
[1.8.97]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.97
[1.8.96]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.96
[1.8.95]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.95
[1.8.94]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.94
[1.8.93]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.93
[1.8.92]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.92
[1.8.91]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.91
[1.8.90]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.90
[1.8.89]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.89
[1.8.88]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.88
[1.8.87]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.87
[1.8.86]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.86
[1.8.85]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.85
[1.8.84]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.84
[1.8.83]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.83
[1.8.82]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.82
[1.8.81]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.81
[1.8.80]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.80
[1.8.79]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.79
[1.8.78]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.78
[1.8.77]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.77
[1.8.76]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.76
[1.8.74]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.74
[1.8.73]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.73
[1.8.72]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.72
[1.8.71]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.71
[1.8.70]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.70
[1.8.69]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.69
[1.8.67]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.67
[1.8.66]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.66
[1.8.65]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.65
[1.8.64]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.64
[1.8.63]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.63
[1.8.62]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.62
[1.8.61]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.61
[1.8.60]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.60
[1.8.59]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.59
[1.8.51]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.51
[1.8.50]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.50
[1.8.49]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.49
[1.8.47]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.47
[1.8.46]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.46
[1.8.45]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.45
[1.8.44]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.44
[1.8.43]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.43
[1.8.42]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.42
[1.8.41]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.41
[1.8.39]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.39
[1.8.38]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.38
[1.8.37]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.37
[1.8.36]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.36
[1.8.35]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.35
[1.8.34]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.34
[1.8.33]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.33
[1.8.32]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.32
[1.8.31]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.31
[1.8.30]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.30
[1.8.29]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.29
[1.8.28]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.28
[1.8.27]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.27
[1.8.26]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.26
[1.8.25]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.25
[1.8.24]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.24
[1.8.23]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.23
[1.8.22]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.22
[1.8.21]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.21
[1.8.20]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.20
[1.8.19]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.19
[1.8.18]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.18
[1.8.17]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.17
[1.8.16]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.16
[1.8.15]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.15
[1.8.14]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.14
[1.8.13]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.13
[1.8.12]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.12
[1.8.11]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.11
[1.8.10]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.10
[1.8.8]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.8
[1.8.7]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.7
[1.8.6]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.6
[1.8.5]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.5
[1.8.4]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.4
[1.8.3]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.3
[1.8.2]: https://github.com/anand-92/droidproxy/releases/tag/v1.8.2
[1.7.1]: https://github.com/anand-92/droidproxy/releases/tag/v1.7.1
[1.6.6]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.6
[1.6.5]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.5
[1.6.4]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.4
[1.6.3]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.3
[1.6.2]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.2
[1.6.1]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.1
[1.6.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.6.0
[1.5.3] - [1.5.7]: https://github.com/anand-92/droidproxy/releases/tag/v1.5.7
[1.5.2]: https://github.com/anand-92/droidproxy/releases/tag/v1.5.2
[1.5.1]: https://github.com/anand-92/droidproxy/releases/tag/v1.5.1
[1.5.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.5.0
[1.4.1]: https://github.com/anand-92/droidproxy/releases/tag/v1.4.1
[1.4.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.4.0
[1.3.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.3.0
[1.2.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.2.0
[1.1.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.1.0
[1.0.9]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.9
[1.0.8]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.8
[1.0.7]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.7
[1.0.6]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.6
[1.0.5]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.5
[1.0.4]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.4
[1.0.3]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.3
[1.0.2]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.2
[1.0.1]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.1
[1.0.0]: https://github.com/anand-92/droidproxy/releases/tag/v1.0.0
