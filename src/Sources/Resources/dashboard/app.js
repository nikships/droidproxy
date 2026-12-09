// DroidProxy Usage Dashboard — state, generation-guarded refreshes, accessibility, and rendering.

import {
  escapeHtml,
  formatUSD,
  formatTokens,
  formatInt,
  formatPercent,
  formatMs,
  formatTps,
  formatDelta,
  formatCountdown,
  formatRelTime,
  formatShortTimestamp,
  formatFullTimestamp,
  formatProviderName,
  isEventUnpriced,
  formatTokenCompositionTooltip,
  buildModelCatalog,
  buildSeatResolver,
  aggregateCube,
} from "./format.js";
import { ActivityChart } from "./chart.js";

const POLL_MS = 15_000;
const CONTEXT_POLL_MS = 60_000;
const STARTING_RETRY_SECONDS = 3;
const FEED_PAGE_SIZE = 15;

const state = {
  preset: "7d",
  chartMetric: "spend",
  modelSort: { key: "cost", dir: "desc" },
  feedFilter: {
    result: "",
    provider: "",
    model: "",
    authIndex: "",
    q: "",
  },
  context: null,
  catalog: buildModelCatalog([]),
  identityDir: null,
  seatResolver: buildSeatResolver(null, []),
  dashboard: null,
  cube: null,
  telemetry: null,
  events: [],
  nextCursor: "",
  hasMore: false,
  loadingMore: false,
  // loading | ready | not_installed | starting | empty | range_empty | error
  engineState: "loading",
  lastError: "",
  lastUpdatedAt: 0,
  drawerEventId: null,
};

let chart = null;
let rangeGen = 0;
let feedGen = 0;
let rangeRefreshInFlight = false;
let pollTimer = null;
let contextTimer = null;
let retryTimer = null;
let retryCountdown = STARTING_RETRY_SECONDS;
let clockTimer = null;
let eventSource = null;
let liveRefreshDebounce = null;
let searchDebounce = null;
let lastFocusedBeforeDrawer = null;

const $ = (id) => document.getElementById(id);

class ApiError extends Error {
  constructor(status, message, reason = null) {
    super(message);
    this.status = status;
    this.reason = reason;
  }
}

async function fetchJson(url, signal) {
  const res = await fetch(url, {
    headers: { Accept: "application/json" },
    cache: "no-store",
    signal,
  });
  let body = null;
  const ct = res.headers.get("Content-Type") || "";
  if (ct.includes("application/json")) {
    try {
      body = await res.json();
    } catch {
      body = null;
    }
  }
  if (!res.ok) {
    const msg = (body && (body.error || body.message)) || `HTTP ${res.status}`;
    const reason = body && typeof body.reason === "string" ? body.reason : null;
    throw new ApiError(res.status, msg, reason);
  }
  return body;
}

// Fetch DroidProxy context.json (models, accounts, live quota windows, omc status).
async function loadContext({ triggerLoad = true } = {}) {
  try {
    const ctx = await fetchJson("context.json");
    state.context = ctx;
    state.catalog = buildModelCatalog(ctx.models || []);
    state.seatResolver = buildSeatResolver(state.identityDir, ctx.accounts || []);

    const omc = ctx.omc || {};
    const installed = omc.installed !== false;

    const consoleLink = $("consoleLink");
    consoleLink.href = "console";
    consoleLink.setAttribute("aria-disabled", String(!installed));
    consoleLink.tabIndex = installed ? 0 : -1;

    const verParts = [];
    if (ctx.version) verParts.push(`DROIDPROXY V${ctx.version}`);
    if (omc.version) verParts.push(`OMC V${omc.version}`);
    $("footerVersion").textContent = verParts.join(" · ");

    renderRecordingNotice();
    renderQuota();

    if (!installed) {
      stopStartingRetry();
      disconnectLiveStream();
      rangeGen += 1;
      state.engineState = "not_installed";
      state.dashboard = null;
      setLiveIndicator("idle", "NOT INSTALLED");
      renderVisibility();
      return ctx;
    }

    // S9: If a previously uninstalled tab sees omc.installed === true, transition out and load data.
    if (state.engineState === "not_installed") {
      state.engineState = "loading";
      renderVisibility();
      if (triggerLoad && !rangeRefreshInFlight) {
        loadRange({ resetGen: true, silent: false, refreshFeed: true, ignoreCachedUninstall: true });
      }
      return ctx;
    }

    renderVisibility();

    if (state.engineState === "ready") {
      renderModelsAndAccounts();
      populateFilterOptions();
      renderFeedRows();
    }
    return ctx;
  } catch (err) {
    console.warn("context.json unavailable:", err);
    return null;
  }
}

function renderRecordingNotice() {
  const recording = state.context && state.context.omc ? state.context.omc.recording : undefined;
  $("recordingNotice").classList.toggle("is-hidden", recording !== false);
}

async function loadIdentityDirectory() {
  if (state.identityDir) return;
  try {
    const dir = await fetchJson("api/v1/management/identity-directory");
    state.identityDir = dir;
    state.seatResolver = buildSeatResolver(dir, (state.context && state.context.accounts) || []);
  } catch {
    // Fallback labels still work from resource_name / auth_index.
  }
}

// Single generation-guarded refresh for the currently selected range (S1 + S2).
async function loadRange({
  resetGen = true,
  silent = false,
  refreshFeed = true,
  ignoreCachedUninstall = false,
} = {}) {
  if (!ignoreCachedUninstall && state.context && state.context.omc && state.context.omc.installed === false) {
    stopStartingRetry();
    disconnectLiveStream();
    state.engineState = "not_installed";
    setLiveIndicator("idle", "NOT INSTALLED");
    renderVisibility();
    return;
  }

  if (!resetGen && rangeRefreshInFlight) return;
  if (resetGen) rangeGen += 1;
  const myGen = rangeGen;
  const myPreset = state.preset;
  rangeRefreshInFlight = true;

  if (!silent && !state.dashboard) {
    setLiveIndicator("idle", "LOADING");
  }
  if (!silent) $("refreshBtn").disabled = true;

  const p = encodeURIComponent(myPreset);
  try {
    const [dash, cube, telemetry] = await Promise.all([
      fetchJson(`api/v1/management/dashboard?preset=${p}`),
      fetchJson(`api/v1/management/insights/cube?preset=${p}&compare=true`),
      fetchJson(`api/v1/management/trends/telemetry?preset=${p}&group_by=model&top=8`),
      loadIdentityDirectory(),
    ]);

    // Discard stale responses from an older range or superseded refresh (S2).
    if (myGen !== rangeGen || myPreset !== state.preset) return;

    // Trim series strictly to the response window bounds if present.
    if (dash && dash.window && dash.requests && Array.isArray(dash.requests.series)) {
      const fromMs = Number(dash.window.from);
      const toMs = Number(dash.window.to);
      const bucketMs = Number(dash.window.bucket_ms) || 0;
      if (Number.isFinite(fromMs) && Number.isFinite(toMs)) {
        dash.requests.series = dash.requests.series.filter(
          (b) => b.t >= fromMs - bucketMs && b.t <= toMs
        );
      }
    }

    state.dashboard = dash;
    state.cube = cube;
    state.telemetry = telemetry;
    state.lastUpdatedAt = Date.now();
    state.lastError = "";
    stopStartingRetry();
    hideSoftNotice();

    const totalReqs = (dash && dash.requests && dash.requests.total) || 0;
    const hasUsage = dash && dash.coverage ? Boolean(dash.coverage.has_usage) : totalReqs > 0;

    if (totalReqs === 0) {
      state.engineState = hasUsage ? "range_empty" : "empty";
      state.events = [];
      state.hasMore = false;
      state.nextCursor = "";
      if (state.engineState === "range_empty") renderRangeEmptyCopy();
      renderVisibility();
      setLiveIndicator("live", null);
      updateClock();
      // S1: Stay subscribed to SSE (and keep polling) so first request populates automatically.
      connectLiveStream();
      return;
    }

    const wasEmpty = state.engineState !== "ready";
    state.engineState = "ready";
    renderVisibility();
    renderSummary();
    renderActivity();
    renderModelsAndAccounts();
    populateFilterOptions();

    // Refresh page 1 of feed on explicit range load, transition from empty, or quiet refresh when idle on page 1 (S3).
    if (refreshFeed || wasEmpty || (!state.loadingMore && state.events.length <= FEED_PAGE_SIZE)) {
      await loadEvents({ reset: true });
    }

    setLiveIndicator("live", null);
    updateClock();
    connectLiveStream();
  } catch (err) {
    if (myGen !== rangeGen || myPreset !== state.preset) return;
    handleLoadError(err);
  } finally {
    if (myGen === rangeGen) {
      rangeRefreshInFlight = false;
      $("refreshBtn").disabled = false;
    }
  }
}

function buildEventsUrl(cursor = "") {
  const params = new URLSearchParams();
  params.set("preset", state.preset);
  params.set("limit", String(FEED_PAGE_SIZE));
  if (state.feedFilter.result) params.set("result", state.feedFilter.result);
  if (state.feedFilter.provider) params.set("provider", state.feedFilter.provider);
  if (state.feedFilter.model) params.set("model", state.feedFilter.model);
  if (state.feedFilter.authIndex) params.set("auth_index", state.feedFilter.authIndex);
  if (state.feedFilter.q.trim()) params.set("q", state.feedFilter.q.trim());
  if (cursor) params.set("cursor", cursor);
  return `api/v1/usage/events?${params.toString()}`;
}

// Feed has its own generation counter (S3) to eliminate filter/pagination races.
async function loadEvents({ reset = true } = {}) {
  if (state.engineState !== "ready") return;
  if (!reset && (!state.hasMore || state.loadingMore)) return;

  if (reset) {
    feedGen += 1;
    state.loadingMore = false;
    state.nextCursor = "";
    state.hasMore = false;
  }

  const myFeedGen = feedGen;
  const myPreset = state.preset;

  if (!reset) {
    state.loadingMore = true;
    $("loadMoreBtn").disabled = true;
    $("loadMoreBtn").textContent = "LOADING...";
  }

  try {
    const data = await fetchJson(buildEventsUrl(reset ? "" : state.nextCursor));
    if (myFeedGen !== feedGen || myPreset !== state.preset) return;
    const items = (data && data.items) || [];
    state.events = reset ? items : [...state.events, ...items];
    state.nextCursor = (data && data.next_cursor) || "";
    state.hasMore = Boolean(data && data.has_more);
    renderFeedRows();
  } catch (err) {
    if (myFeedGen !== feedGen || myPreset !== state.preset) return;
    if (reset) {
      $("feedBody").innerHTML = `<tr><td colspan="8" class="empty-row"><span style="color:var(--danger)">ERR</span> ${escapeHtml(err.message)}</td></tr>`;
    }
  } finally {
    if (myFeedGen === feedGen) {
      state.loadingMore = false;
      $("loadMoreBtn").disabled = false;
      $("loadMoreBtn").textContent = "LOAD MORE →";
    }
  }
}

function handleLoadError(err) {
  const is503 = err instanceof ApiError && err.status === 503;
  const reason = err instanceof ApiError ? err.reason : null;
  const msg = err && err.message ? err.message : "Could not reach data engine";
  state.lastError = msg;

  // S9: Honor machine-readable 503 reason="not_installed", or cached context when no reason is supplied.
  if (
    (is503 && reason === "not_installed") ||
    (!reason && state.context && state.context.omc && state.context.omc.installed === false)
  ) {
    stopStartingRetry();
    disconnectLiveStream();
    state.engineState = "not_installed";
    state.dashboard = null;
    setLiveIndicator("idle", "NOT INSTALLED");
    renderVisibility();
    return;
  }

  // S9: 503 reason="failed" is a real failure — never enter the Starting retry loop.
  if (is503 && reason === "failed") {
    stopStartingRetry();
    if (state.dashboard && state.engineState === "ready") {
      showSoftNotice("ERR", msg);
      setLiveIndicator("error", "OFFLINE");
      return;
    }
    state.engineState = "error";
    $("errorDetail").textContent = msg;
    setLiveIndicator("error", "OFFLINE");
    renderVisibility();
    return;
  }

  // Keep rendered data visible if we already have a snapshot.
  if (state.dashboard && state.engineState === "ready") {
    showSoftNotice(is503 ? "WARN" : "ERR", msg);
    setLiveIndicator(is503 ? "idle" : "error", is503 ? "STARTING" : "OFFLINE");
    if (is503) scheduleStartingRetry();
    return;
  }

  if (is503) {
    state.engineState = "starting";
    $("startingDetail").textContent = msg;
    setLiveIndicator("idle", "STARTING");
    renderVisibility();
    scheduleStartingRetry();
  } else {
    stopStartingRetry();
    state.engineState = "error";
    $("errorDetail").textContent = msg;
    setLiveIndicator("error", "OFFLINE");
    renderVisibility();
  }
}

function scheduleStartingRetry() {
  stopStartingRetry();
  retryCountdown = STARTING_RETRY_SECONDS;
  $("startingCountdown").textContent = `RETRYING IN ${retryCountdown}S`;
  retryTimer = setInterval(() => {
    retryCountdown -= 1;
    if (retryCountdown <= 0) {
      stopStartingRetry();
      Promise.allSettled([
        loadContext({ triggerLoad: false }),
        loadRange({ resetGen: true, silent: true, ignoreCachedUninstall: true }),
      ]);
    } else {
      $("startingCountdown").textContent = `RETRYING IN ${retryCountdown}S`;
    }
  }, 1000);
}

function stopStartingRetry() {
  if (retryTimer) {
    clearInterval(retryTimer);
    retryTimer = null;
  }
}

// S15: Shared handler for both named SSE "usage" frames (OMC v0.4.25+) and default message frames.
function scheduleLiveRefresh() {
  if (liveRefreshDebounce) clearTimeout(liveRefreshDebounce);
  liveRefreshDebounce = setTimeout(() => {
    liveRefreshDebounce = null;
    if (!document.hidden && ["ready", "empty", "range_empty"].includes(state.engineState)) {
      loadRange({ resetGen: false, silent: true, refreshFeed: false });
    }
  }, 1200);
}

function connectLiveStream() {
  if (eventSource) return;
  if (!["ready", "empty", "range_empty"].includes(state.engineState)) return;
  try {
    const es = new EventSource("api/v1/usage/live");
    eventSource = es;
    es.addEventListener("usage", scheduleLiveRefresh);
    es.onmessage = scheduleLiveRefresh;
    es.onerror = () => {
      // 204 (ingestion off / demo) closes EventSource; quiet polling remains active.
      es.close();
      eventSource = null;
    };
  } catch {
    eventSource = null;
  }
}

function disconnectLiveStream() {
  if (liveRefreshDebounce) {
    clearTimeout(liveRefreshDebounce);
    liveRefreshDebounce = null;
  }
  if (eventSource) {
    eventSource.close();
    eventSource = null;
  }
}

function setLiveIndicator(mode, overrideText) {
  const dot = $("liveDot");
  dot.className = "live-dot" + (mode === "idle" ? " is-idle" : mode === "error" ? " is-error" : "");
  if (overrideText != null) {
    $("liveUpdated").textContent = overrideText;
  }
}

function updateClock() {
  if (!["ready", "empty", "range_empty"].includes(state.engineState)) return;
  if (!state.lastUpdatedAt) {
    $("liveUpdated").textContent = "UPDATED";
    return;
  }
  const rel = formatRelTime(state.lastUpdatedAt);
  $("liveUpdated").textContent = rel === "JUST NOW" ? "UPDATED JUST NOW" : `UPDATED ${rel}`;
}

function showSoftNotice(tag, message) {
  const el = $("softNotice");
  const tagEl = $("softNoticeTag");
  tagEl.textContent = tag;
  tagEl.className = `notice-tag ${tag === "ERR" ? "is-err" : "is-warn"}`;
  $("softNoticeText").textContent = message;
  el.classList.remove("is-hidden");
}

function hideSoftNotice() {
  $("softNotice").classList.add("is-hidden");
}

function renderRangeEmptyCopy() {
  const names = { "24h": "last 24 hours", "7d": "last 7 days", "30d": "last 30 days" };
  const cur = names[state.preset] || state.preset;
  $("rangeEmptyTitle").textContent = `No requests in the ${cur}`;
  $("rangeEmptyBody").textContent = `Earlier usage is recorded, but nothing ran during the ${cur}.`;
  const actions = $("rangeEmptyActions");
  const alts = ["24h", "7d", "30d"].filter((p) => p !== state.preset);
  actions.innerHTML = alts
    .map(
      (p, i) =>
        `<button type="button" class="btn ${i === 0 ? "btn-primary" : "btn-secondary"}" data-jump-preset="${p}">VIEW ${p.toUpperCase()} →</button>`
    )
    .join("");
}

function renderVisibility() {
  const mode = state.engineState;
  const showData = mode === "ready";
  const hasQuota = hasAnyQuotaAccounts();

  $("notInstalledState").classList.toggle("is-hidden", mode !== "not_installed");
  $("startingState").classList.toggle("is-hidden", mode !== "starting");
  $("emptyState").classList.toggle("is-hidden", mode !== "empty");
  $("rangeEmptyState").classList.toggle("is-hidden", mode !== "range_empty");
  $("errorState").classList.toggle("is-hidden", mode !== "error");

  const showFootnote = mode === "ready" || mode === "empty" || mode === "range_empty";
  $("secQuota").classList.toggle("is-hidden", !hasQuota && !(showData && state.context !== null));
  $("secSummary").classList.toggle("is-hidden", !showData);
  $("secActivity").classList.toggle("is-hidden", !showData);
  $("secModels").classList.toggle("is-hidden", !showData);
  $("secFeed").classList.toggle("is-hidden", !showData);
  $("footerFootnote").classList.toggle("is-hidden", !showFootnote);
  if (!showData) $("secAccounts").classList.add("is-hidden");

  if (showData) hideSoftNotice();
}

function hasAnyQuotaAccounts() {
  const usageAccs = (state.context && state.context.usage && Array.isArray(state.context.usage.accounts) && state.context.usage.accounts) || [];
  const ctxAccs = ((state.context && state.context.accounts) || []).filter((a) => a && !a.disabled);
  return usageAccs.length > 0 || ctxAccs.length > 0;
}

function setDeltaEl(el, delta) {
  el.textContent = delta.text;
  el.className = "kpi-delta tabular" + (delta.dir === "up" ? " is-up" : "");
}

// 01 Quota Windows (FIRST) — supports Mistral overage_billed PAYG + explicit Quota unavailable (S7).
function renderQuota() {
  const grid = $("quotaGrid");
  const usage = state.context && state.context.usage;
  const usageAccounts = (usage && Array.isArray(usage.accounts) && usage.accounts) || [];
  const ctxAccounts = ((state.context && state.context.accounts) || []).filter((a) => a && !a.disabled);

  // Merge usage accounts with any enabled context.accounts missing from usage response.
  const seen = new Set();
  const merged = [];

  for (const acc of usageAccounts) {
    const key = `${String(acc.provider || "").toLowerCase()}::${String(acc.id || acc.account || "").toLowerCase()}`;
    seen.add(key);
    merged.push({
      provider: acc.provider,
      label: acc.account || acc.id || "Account",
      windows: Array.isArray(acc.windows) ? acc.windows : [],
      error: acc.error || null,
    });
  }

  for (const acc of ctxAccounts) {
    const idKey = `${String(acc.provider || "").toLowerCase()}::${String(acc.id || "").toLowerCase()}`;
    const emailKey = acc.email ? `${String(acc.provider || "").toLowerCase()}::${String(acc.email).toLowerCase()}` : "";
    if (seen.has(idKey) || (emailKey && seen.has(emailKey))) continue;
    seen.add(idKey);
    merged.push({
      provider: acc.provider,
      label: acc.label || acc.email || acc.id || "Account",
      windows: [],
      error: acc.expired ? "Account token expired — reconnect in Settings" : null,
    });
  }

  if (!merged.length) {
    $("quotaMeta").textContent = "";
    grid.innerHTML = `<div class="quota-card"><div class="quota-unavailable"><span class="quota-unavailable-label">Quota unavailable</span><span class="quota-unavailable-reason">No enabled subscription accounts found.</span></div></div>`;
    return;
  }

  if (usage && usage.generated_at) {
    const ts = Date.parse(usage.generated_at);
    $("quotaMeta").textContent = Number.isFinite(ts) ? `AS OF ${formatRelTime(ts)}` : "";
  } else {
    $("quotaMeta").textContent = "";
  }

  grid.innerHTML = merged
    .map((acc) => {
      const provider = formatProviderName(acc.provider);
      const windows = acc.windows || [];

      let bodyHtml = "";
      if (!windows.length) {
        const reason = acc.error || "No live quota window reported for this account.";
        bodyHtml = `
          <div class="quota-unavailable">
            <span class="quota-unavailable-label">Quota unavailable</span>
            <span class="quota-unavailable-reason">${escapeHtml(reason)}</span>
          </div>`;
      } else {
        bodyHtml = windows
          .map((w) => {
            const rawUsed = w.used_percent != null ? Number(w.used_percent) : null;
            const used = rawUsed != null && Number.isFinite(rawUsed) ? rawUsed : null;
            const rem =
              w.remaining_percent != null
                ? Number(w.remaining_percent)
                : used != null
                  ? Math.max(0, 100 - used)
                  : null;
            const pctNum = rem != null && Number.isFinite(rem) ? Math.max(0, Math.min(100, rem)) : null;
            const overageBilled = Boolean(w.overage_billed);
            // S7: Prefer used >= 100 when reported; fall back to actual zero remaining only when used is absent.
            const isOverage = overageBilled && (used != null ? used >= 100 : pctNum != null && pctNum <= 0);
            const resetTxt = w.resets_in_seconds != null ? `↻ ${formatCountdown(w.resets_in_seconds)}` : "";

            if (isOverage) {
              return `
                <div class="quota-row">
                  <div class="quota-row-top">
                    <span class="quota-win-name" title="${escapeHtml(w.name || "WINDOW")}">${escapeHtml(w.name || "WINDOW")}</span>
                    <span class="quota-win-meta tabular">
                      <span class="quota-pct is-payg">PAYG</span>
                      ${resetTxt ? `<span class="quota-reset">${escapeHtml(resetTxt)}</span>` : ""}
                    </span>
                  </div>
                  <div class="meter">
                    <div class="meter-fill is-payg" style="width:100%"></div>
                  </div>
                  <div class="quota-sub-note">Included budget used, pay-as-you-go</div>
                </div>`;
            }

            const statusCls =
              pctNum == null
                ? ""
                : pctNum <= 0.5 && !overageBilled
                  ? "is-out"
                  : pctNum <= 20
                    ? "is-warn"
                    : "";
            const pctLabel = pctNum == null ? "—" : pctNum > 0 && pctNum < 0.5 ? "<1%" : `${Math.round(pctNum)}%`;

            return `
              <div class="quota-row">
                <div class="quota-row-top">
                  <span class="quota-win-name" title="${escapeHtml(w.name || "WINDOW")}">${escapeHtml(w.name || "WINDOW")}</span>
                  <span class="quota-win-meta tabular">
                    <span class="quota-pct ${statusCls}">${escapeHtml(pctLabel)}</span>
                    ${resetTxt ? `<span class="quota-reset">${escapeHtml(resetTxt)}</span>` : ""}
                  </span>
                </div>
                <div class="meter">
                  <div class="meter-fill ${statusCls}" style="width:${pctNum != null ? pctNum.toFixed(1) : 0}%"></div>
                </div>
              </div>`;
          })
          .join("");

        if (acc.error) {
          bodyHtml += `<div class="quota-unavailable-reason">Stale: ${escapeHtml(acc.error)}</div>`;
        }
      }

      return `
        <div class="quota-card">
          <div class="quota-card-head">
            <span class="quota-provider">${escapeHtml(provider)}</span>
            <span class="quota-account" title="${escapeHtml(acc.label)}">${escapeHtml(acc.label)}</span>
          </div>
          <div class="quota-windows">${bodyHtml}</div>
        </div>`;
    })
    .join("");
}

// 02 Summary KPI Strip (S8 honest stats + S10 Estimated API value / Unpriced)
function renderSummary() {
  const d = state.dashboard;
  const t = state.telemetry && state.telemetry.summary;
  if (!d) return;

  const reqs = d.requests || {};
  const toks = d.tokens || {};
  const m = d.metrics || {};
  const cmp = d.comparison || {};

  const presetLabel = { "24h": "LAST 24 HOURS", "7d": "LAST 7 DAYS", "30d": "LAST 30 DAYS" }[state.preset] || state.preset.toUpperCase();
  const winFrom = d.window && d.window.from ? formatShortTimestamp(d.window.from, "7d") : "";
  const winTo = d.window && d.window.to ? formatShortTimestamp(d.window.to, "7d") : "";
  $("windowMeta").textContent = winFrom && winTo ? `${presetLabel} · ${winFrom} → ${winTo}` : presetLabel;

  // 1. Estimated API Value (S10)
  const totalReqs = reqs.total || 0;
  const costed = m.costed_requests || 0;
  const allUnpriced = totalReqs > 0 && costed === 0;
  const cost = m.cost != null ? m.cost : (m.cost_nanos || 0) / 1e9;
  const prevCost = (cmp.cost_nanos || 0) / 1e9;

  const spendEl = $("kpiSpend");
  if (allUnpriced) {
    spendEl.textContent = "Unpriced";
    spendEl.classList.add("is-muted");
    setDeltaEl($("kpiSpendDelta"), { text: "", dir: "flat" });
    $("kpiSpendSub").textContent = "No price book entries for models in this window";
  } else {
    spendEl.textContent = formatUSD(cost);
    spendEl.classList.remove("is-muted");
    setDeltaEl($("kpiSpendDelta"), formatDelta(cost, prevCost));
    const pricedPct = totalReqs > 0 ? Math.round((costed / totalReqs) * 100) : 0;
    const covNote = pricedPct < 100 ? ` · ${formatInt(costed)}/${formatInt(totalReqs)} priced` : ` · ${pricedPct}% priced`;
    $("kpiSpendSub").textContent = `What these tokens would cost at API prices · not a charge${covNote}`;
  }

  // 2. Total Tokens
  $("kpiTokens").textContent = formatTokens(toks.total || 0);
  setDeltaEl($("kpiTokensDelta"), formatDelta(toks.total || 0, cmp.tokens || 0));
  $("kpiTokensSub").textContent = `${formatTokens(toks.input || 0)} IN · ${formatTokens(toks.output || 0)} OUT · ${formatTokens(toks.reasoning || 0)} THINK`;

  // 3. Cache Hit Rate
  const cacheRate = m.cache_rate != null ? m.cache_rate : (toks.input > 0 ? (toks.cache_read / toks.input) * 100 : 0);
  $("kpiCache").textContent = formatPercent(cacheRate);
  $("kpiCacheSub").textContent = `${formatTokens(toks.cache_read || 0)} READ · ${formatTokens(toks.cache_creation || 0)} WRITE`;

  // 4. Requests & Reliability
  $("kpiReq").textContent = formatInt(totalReqs);
  setDeltaEl($("kpiReqDelta"), formatDelta(totalReqs, cmp.requests || 0));
  const failCount = reqs.failed || 0;
  const okRate = reqs.success_rate != null ? reqs.success_rate : (totalReqs > 0 ? ((totalReqs - failCount) / totalReqs) * 100 : 100);
  if (failCount > 0) {
    const parts = [];
    if (t && t.rate_limited_429) parts.push(`${t.rate_limited_429}×429`);
    if (t && t.upstream_5xx) parts.push(`${t.upstream_5xx}×5XX`);
    const breakdown = parts.length ? ` (${parts.join(" · ")})` : "";
    $("kpiReqSub").innerHTML = `${escapeHtml(formatPercent(okRate))} OK · <span class="is-err">${escapeHtml(formatInt(failCount))} ERR${escapeHtml(breakdown)}</span>`;
  } else {
    $("kpiReqSub").textContent = `${formatPercent(okRate)} OK · 0 FAILURES`;
  }

  // 5. Time to first token (S8: never silently substitute mean for P50!)
  const hasP50 = Boolean(t && t.ttft_p50_ms > 0);
  const hasAvg = Boolean(m.avg_ttft_ms > 0);
  const tpsP50 = (t && t.tps_p50) || 0;

  if (hasP50) {
    $("kpiTtftLabel").textContent = "TIME TO FIRST TOKEN";
    $("kpiTps").textContent = "P50";
    $("kpiTtft").textContent = formatMs(t.ttft_p50_ms);
    const parts = [];
    if (t.ttft_p95_ms > 0) parts.push(`P95 ${formatMs(t.ttft_p95_ms)}`);
    if (t.latency_p50_ms > 0) parts.push(`TOTAL ${formatMs(t.latency_p50_ms)}`);
    if (tpsP50 > 0) parts.push(`${formatTps(tpsP50)} TOK/S`);
    $("kpiSpeedSub").textContent = parts.join(" · ") || "—";
  } else if (hasAvg) {
    $("kpiTtftLabel").textContent = "TIME TO FIRST TOKEN";
    $("kpiTps").textContent = "AVG";
    $("kpiTtft").textContent = formatMs(m.avg_ttft_ms);
    const parts = [];
    if (m.avg_latency_ms > 0) parts.push(`TOTAL AVG ${formatMs(m.avg_latency_ms)}`);
    if (tpsP50 > 0) parts.push(`P50 ${formatTps(tpsP50)} TOK/S`);
    $("kpiSpeedSub").textContent = parts.join(" · ") || "—";
  } else {
    $("kpiTtftLabel").textContent = "TIME TO FIRST TOKEN";
    $("kpiTps").textContent = "";
    $("kpiTtft").textContent = "—";
    $("kpiSpeedSub").textContent = "NO TIMING SAMPLES";
  }
}

// 03 Compact Activity Chart (S11)
function renderActivity() {
  const d = state.dashboard;
  if (!d) return;
  const series = (d.requests && d.requests.series) || [];
  const totalReqs = (d.requests && d.requests.total) || 0;
  const costed = (d.metrics && d.metrics.costed_requests) || 0;
  if (chart) {
    chart.setData(series, state.preset, { allUnpriced: totalReqs > 0 && costed === 0 });
  }
}

function renderCostHtml(item, maxCost, isTopBar = false) {
  if (item.unpriced) {
    return `<span class="cell-muted">Unpriced</span>`;
  }
  const shareW = maxCost > 0 ? Math.max(2, (item.cost / maxCost) * 100) : 0;
  const partialNote = item.partialPricing
    ? `<div class="cell-sub">${escapeHtml(formatInt(item.pricedRequests))}/${escapeHtml(formatInt(item.requests))} PRICED</div>`
    : "";
  return `
    <div class="spend-cell">
      <span>${escapeHtml(formatUSD(item.cost))}</span>
      <div class="inline-bar"><div class="inline-bar-fill ${isTopBar ? "is-top" : ""}" style="width:${shareW.toFixed(1)}%"></div></div>
      ${partialNote}
    </div>`;
}

// 04 Models grouped by Provider + 05 Conditional Multi-Account Split (S8, S10, S12, S14)
function renderModelsAndAccounts() {
  const agg = aggregateCube(state.cube);
  const telByModel = new Map();
  if (state.telemetry && Array.isArray(state.telemetry.series)) {
    for (const s of state.telemetry.series) {
      if (s && s.id) telByModel.set(s.id, s);
    }
  }

  const enrichedModels = agg.models.map((m) => {
    const rawId = m.modelId || m.key;
    const resolved = state.catalog.resolve(rawId, m.provider);
    const tel = telByModel.get(rawId);
    const hasTtftP50 = Boolean(tel && tel.ttft_p50_ms > 0);
    const hasLatP50 = Boolean(tel && tel.latency_p50_ms > 0);
    const hasTpsP50 = Boolean(tel && tel.tps_p50 > 0);
    return {
      ...m,
      rawId,
      name: resolved.displayName,
      fullName: resolved.fullName,
      mapped: resolved.mapped,
      groupProvider: m.provider || resolved.provider || "unknown",
      ttft: hasTtftP50 ? tel.ttft_p50_ms : m.avgTtftMs || 0,
      ttftP95: (tel && tel.ttft_p95_ms) || 0,
      ttftStat: hasTtftP50 ? "P50" : "AVG",
      latency: hasLatP50 ? tel.latency_p50_ms : m.avgLatencyMs || 0,
      latencyP95: (tel && tel.latency_p95_ms) || 0,
      latencyStat: hasLatP50 ? "P50" : "AVG",
      tps: hasTpsP50 ? tel.tps_p50 : m.peakTps || 0,
      tpsStat: hasTpsP50 ? "P50" : "PEAK",
    };
  });

  // Sort header indicators
  const { key, dir } = state.modelSort;
  const mul = dir === "asc" ? 1 : -1;
  document.querySelectorAll("#modelsTable th[data-sort]").forEach((th) => {
    const k = th.getAttribute("data-sort");
    const base = th.textContent.replace(/\s*[↑↓]$/, "");
    if (k === key) {
      th.classList.add("is-sorted");
      th.textContent = `${base} ${dir === "asc" ? "↑" : "↓"}`;
    } else {
      th.classList.remove("is-sorted");
      th.textContent = base;
    }
  });

  const sortModels = (list) =>
    list.sort((a, b) => {
      if (key === "name") return mul * a.name.localeCompare(b.name);
      if (key === "cost") {
        // Keep unpriced rows below priced rows on desc sort.
        if (a.unpriced !== b.unpriced) return a.unpriced ? 1 : -1;
        return mul * (a.cost - b.cost);
      }
      const av = key === "tokens" ? a.totalTokens : a[key] || 0;
      const bv = key === "tokens" ? b.totalTokens : b[key] || 0;
      return mul * (av - bv);
    });

  // Group models by provider, sorting providers by total estimated value desc then requests desc.
  const provById = new Map(agg.providers.map((p) => [p.key, p]));
  const grouped = new Map();
  for (const m of enrichedModels) {
    if (!grouped.has(m.groupProvider)) grouped.set(m.groupProvider, []);
    grouped.get(m.groupProvider).push(m);
  }

  const orderedProviders = [...grouped.keys()].sort((a, b) => {
    const pa = provById.get(a) || { cost: 0, requests: 0, unpriced: true };
    const pb = provById.get(b) || { cost: 0, requests: 0, unpriced: true };
    if (pa.unpriced !== pb.unpriced) return pa.unpriced ? 1 : -1;
    return pb.cost - pa.cost || pb.requests - pa.requests;
  });

  const maxModelCost = enrichedModels.reduce((mx, m) => (m.unpriced ? mx : Math.max(mx, m.cost)), 0) || 1;
  const topCostModel = enrichedModels.reduce((best, m) => (!m.unpriced && (!best || m.cost > best.cost) ? m : best), null);
  $("modelsMeta").textContent = `${orderedProviders.length} PROVIDER${orderedProviders.length === 1 ? "" : "S"} · ${enrichedModels.length} MODEL${enrichedModels.length === 1 ? "" : "S"}`;

  const tbody = $("modelsBody");
  if (!enrichedModels.length) {
    tbody.innerHTML = `<tr><td colspan="8" class="empty-row">NO MODEL ACTIVITY IN THIS WINDOW</td></tr>`;
  } else {
    const rowsHtml = [];
    for (const provId of orderedProviders) {
      const p = provById.get(provId) || {
        key: provId,
        cost: 0,
        requests: 0,
        failures: 0,
        totalTokens: 0,
        cacheRate: 0,
        unpriced: true,
        pricedRequests: 0,
        partialPricing: false,
      };
      const isProvSel = state.feedFilter.provider === provId && !state.feedFilter.authIndex;
      const provCostText = p.unpriced
        ? `<span class="cell-muted">Unpriced</span>`
        : `<span>${escapeHtml(formatUSD(p.cost))}</span>`;

      rowsHtml.push(`
        <tr class="group-row is-clickable ${isProvSel ? "is-selected" : ""}" data-filter-provider="${escapeHtml(provId)}">
          <td>
            <button type="button" class="group-btn" data-filter-provider="${escapeHtml(provId)}" aria-pressed="${String(isProvSel)}">
              ${escapeHtml(formatProviderName(provId))}
            </button>
          </td>
          <td class="num tabular">${provCostText}</td>
          <td class="num tabular">${escapeHtml(formatInt(p.requests))}${p.failures > 0 ? ` <span style="color:var(--danger)">(${escapeHtml(formatInt(p.failures))})</span>` : ""}</td>
          <td class="num tabular">${escapeHtml(formatTokens(p.totalTokens))}</td>
          <td class="num tabular">${escapeHtml(formatPercent(p.cacheRate))}</td>
          <td class="num"></td>
          <td class="num"></td>
          <td class="num"></td>
        </tr>`);

      const models = sortModels(grouped.get(provId));
      for (const m of models) {
        const isSel = state.feedFilter.model === m.rawId;
        const isTop = topCostModel && topCostModel.rawId === m.rawId && topCostModel.groupProvider === m.groupProvider;
        const rawSubtitle = m.mapped && m.rawId !== m.name ? m.rawId : "";
        const tokTooltip = formatTokenCompositionTooltip(m);

        rowsHtml.push(`
          <tr class="model-row is-clickable ${isSel ? "is-selected" : ""}" data-filter-model="${escapeHtml(m.rawId)}" title="${escapeHtml(tokTooltip)}">
            <td>
              <div class="cell-primary">
                <button type="button" class="row-btn" data-filter-model="${escapeHtml(m.rawId)}" aria-pressed="${String(isSel)}">${escapeHtml(m.name)}</button>
              </div>
              ${rawSubtitle ? `<div class="cell-sub">${escapeHtml(rawSubtitle)}</div>` : ""}
            </td>
            <td class="num tabular">${renderCostHtml(m, maxModelCost, isTop)}</td>
            <td class="num tabular">
              <div>${escapeHtml(formatInt(m.requests))}</div>
              ${m.failures > 0 ? `<div class="cell-sub" style="color:var(--danger)">${escapeHtml(formatInt(m.failures))} ERR</div>` : ""}
            </td>
            <td class="num tabular" title="${escapeHtml(tokTooltip)}">
              <div>${escapeHtml(formatTokens(m.totalTokens))}</div>
              <div class="cell-sub">${escapeHtml(formatTokens(m.input))} / ${escapeHtml(formatTokens(m.output))}</div>
            </td>
            <td class="num tabular">${escapeHtml(formatPercent(m.cacheRate))}</td>
            <td class="num tabular" title="Time to first token (${m.ttftStat})">
              <div>${escapeHtml(formatMs(m.ttft))}</div>
              <div class="cell-sub">${m.ttftStat === "P50" ? `P50 · P95 ${escapeHtml(formatMs(m.ttftP95))}` : "AVG"}</div>
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatMs(m.latency))}</div>
              <div class="cell-sub">${m.latencyStat === "P50" ? `P50 · P95 ${escapeHtml(formatMs(m.latencyP95))}` : "AVG"}</div>
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatTps(m.tps))}</div>
              <div class="cell-sub">${escapeHtml(m.tpsStat)}</div>
            </td>
          </tr>`);
      }
    }
    tbody.innerHTML = rowsHtml.join("");
  }

  // 05 Conditional Multi-Account Split (S12: only providers with >1 account; neutral styling!)
  const seatsByProvider = new Map();
  for (const s of agg.seats) {
    if (!seatsByProvider.has(s.provider)) seatsByProvider.set(s.provider, []);
    seatsByProvider.get(s.provider).push(s);
  }
  // Also count configured accounts per provider from context.json so a 2-account provider
  // where only 1 account saw traffic still surfaces as a multi-account provider.
  const ctxCountByProvider = new Map();
  for (const a of (state.context && state.context.accounts) || []) {
    if (!a || !a.provider) continue;
    const pk = String(a.provider).toLowerCase();
    ctxCountByProvider.set(pk, (ctxCountByProvider.get(pk) || 0) + 1);
  }

  const multiProviderIds = [...seatsByProvider.keys()].filter((p) => {
    const activeCount = (seatsByProvider.get(p) || []).length;
    const configuredCount = ctxCountByProvider.get(String(p).toLowerCase()) || 0;
    return activeCount > 1 || (activeCount >= 1 && configuredCount > 1);
  });

  const secAccounts = $("secAccounts");
  if (!multiProviderIds.length) {
    secAccounts.classList.add("is-hidden");
    $("feedSectionIdx").textContent = "05";
    return;
  }

  secAccounts.classList.remove("is-hidden");
  $("feedSectionIdx").textContent = "06";

  const multiSeats = [];
  for (const provId of multiProviderIds) {
    const provTotal = (provById.get(provId) && provById.get(provId).requests) || 1;
    const list = (seatsByProvider.get(provId) || [])
      .map((s) => {
        const info = state.seatResolver.resolve(s.authIndex, "", s.provider);
        return {
          ...s,
          ...info,
          sharePct: (s.requests / provTotal) * 100,
        };
      })
      .sort((a, b) => b.requests - a.requests || b.cost - a.cost);
    multiSeats.push(...list);
  }

  $("accountSplitMeta").textContent = `${multiProviderIds.map(formatProviderName).join(" · ")}`;
  $("seatsBody").innerHTML = multiSeats
    .map((s) => {
      const isSel = state.feedFilter.authIndex === s.authIndex;
      const flags = [];
      if (s.disabled) flags.push(`<span class="tag">DISABLED</span>`);
      if (s.expired) flags.push(`<span class="tag tag-danger">EXPIRED</span>`);
      const costCell = s.unpriced ? `<span class="cell-muted">Unpriced</span>` : escapeHtml(formatUSD(s.cost));

      return `
        <tr class="is-clickable ${isSel ? "is-selected" : ""}" data-filter-seat="${escapeHtml(s.authIndex)}" title="${escapeHtml(s.fileName || s.authIndex)}">
          <td>
            <div class="cell-primary">
              <button type="button" class="row-btn" data-filter-seat="${escapeHtml(s.authIndex)}" aria-pressed="${String(isSel)}">${escapeHtml(s.label)}</button>
              ${flags.join("")}
            </div>
            <div class="cell-sub">${escapeHtml(formatProviderName(s.provider))}${s.fileName ? ` · ${escapeHtml(s.fileName)}` : ""}</div>
          </td>
          <td class="num tabular">
            <div class="spend-cell">
              <span>${escapeHtml(formatPercent(s.sharePct, 0))}</span>
              <div class="inline-bar" style="width:54px"><div class="inline-bar-fill" style="width:${Math.min(100, s.sharePct).toFixed(0)}%"></div></div>
            </div>
          </td>
          <td class="num tabular">${escapeHtml(formatInt(s.requests))}</td>
          <td class="num tabular">${costCell}</td>
          <td class="num tabular">${s.failures > 0 ? `<span class="tag tag-danger">${escapeHtml(formatInt(s.failures))}</span>` : `<span class="cell-sub">0</span>`}</td>
        </tr>`;
    })
    .join("");
}

// Keep selected model/scope visible across range changes even if 0 requests in new range (S3).
function populateFilterOptions() {
  const agg = aggregateCube(state.cube);
  const modSel = $("modelSelect");
  const scopeSel = $("scopeSelect");

  // Unique model IDs across providers
  const byModel = new Map();
  for (const m of agg.models) {
    const id = m.modelId || m.key;
    const prev = byModel.get(id);
    if (!prev) {
      byModel.set(id, { id, provider: m.provider, requests: m.requests });
    } else {
      prev.requests += m.requests;
    }
  }
  const mods = [...byModel.values()].sort((a, b) => b.requests - a.requests);
  const curMod = state.feedFilter.model;
  let modOpts = `<option value="">ALL MODELS</option>`;
  if (curMod && !byModel.has(curMod)) {
    const name = state.catalog.resolve(curMod).displayName;
    modOpts += `<option value="${escapeHtml(curMod)}" selected>${escapeHtml(name)} (0)</option>`;
  }
  modOpts += mods
    .map((m) => {
      const name = state.catalog.resolve(m.id, m.provider).displayName;
      return `<option value="${escapeHtml(m.id)}" ${m.id === curMod ? "selected" : ""}>${escapeHtml(name)} (${formatInt(m.requests)})</option>`;
    })
    .join("");
  modSel.innerHTML = modOpts;

  // Compact combined Provider / Account scope select
  const curScope = state.feedFilter.authIndex
    ? `seat:${state.feedFilter.authIndex}`
    : state.feedFilter.provider
      ? `prov:${state.feedFilter.provider}`
      : "";

  const provs = [...agg.providers].sort((a, b) => b.requests - a.requests);
  const seats = [...agg.seats]
    .map((s) => ({ ...s, ...state.seatResolver.resolve(s.authIndex, "", s.provider) }))
    .sort((a, b) => b.requests - a.requests);

  let scopeHtml = `<option value="">ALL PROVIDERS / ACCOUNTS</option>`;
  const hasCurInProvs = provs.some((p) => `prov:${p.key}` === curScope);
  const hasCurInSeats = seats.some((s) => `seat:${s.authIndex}` === curScope);

  if (curScope && !hasCurInProvs && !hasCurInSeats) {
    const label = curScope.startsWith("seat:")
      ? state.seatResolver.resolve(curScope.slice(5)).label
      : formatProviderName(curScope.slice(5));
    scopeHtml += `<option value="${escapeHtml(curScope)}" selected>${escapeHtml(label)} (0)</option>`;
  }

  if (provs.length) {
    scopeHtml += `<optgroup label="PROVIDERS">${provs
      .map((p) => {
        const val = `prov:${p.key}`;
        return `<option value="${escapeHtml(val)}" ${val === curScope ? "selected" : ""}>${escapeHtml(formatProviderName(p.key))} (${formatInt(p.requests)})</option>`;
      })
      .join("")}</optgroup>`;
  }

  if (seats.length) {
    scopeHtml += `<optgroup label="ACCOUNTS">${seats
      .map((s) => {
        const val = `seat:${s.authIndex}`;
        return `<option value="${escapeHtml(val)}" ${val === curScope ? "selected" : ""}>${escapeHtml(s.label)} · ${escapeHtml(formatProviderName(s.provider))} (${formatInt(s.requests)})</option>`;
      })
      .join("")}</optgroup>`;
  }

  scopeSel.innerHTML = scopeHtml;
  syncClearButton();
}

function syncClearButton() {
  const f = state.feedFilter;
  const any = Boolean(f.result || f.provider || f.model || f.authIndex || f.q.trim());
  $("clearFiltersBtn").classList.toggle("is-hidden", !any);
}

function renderFeedRows() {
  syncClearButton();
  const tbody = $("feedBody");
  const items = state.events;

  $("feedFooterMeta").textContent = state.hasMore
    ? `SHOWING ${formatInt(items.length)} RECENT REQUESTS`
    : `${formatInt(items.length)} MATCHING REQUEST${items.length === 1 ? "" : "S"}`;
  $("loadMoreBtn").classList.toggle("is-hidden", !state.hasMore);

  if (!items.length) {
    tbody.innerHTML = `<tr><td colspan="8" class="empty-row">NO MATCHING REQUESTS IN THIS WINDOW</td></tr>`;
    return;
  }

  tbody.innerHTML = items
    .map((ev) => {
      const m = state.catalog.resolve(ev.model, ev.provider);
      const seat = state.seatResolver.resolve(ev.auth_index, ev.resource_name, ev.provider);
      const tok = ev.tokens || {};
      const cachePct = tok.input > 0 ? ((tok.cache_read || 0) / tok.input) * 100 : 0;
      const tags = [];
      if (ev.reasoning_effort && ev.reasoning_effort !== "none") {
        tags.push(`<span class="tag">${escapeHtml(ev.reasoning_effort)}</span>`);
      }
      if (ev.resolved_service_tier === "priority" || ev.service_tier === "priority") {
        tags.push(`<span class="tag tag-accent">FAST</span>`);
      }
      const statusTag = ev.failed
        ? `<span class="tag tag-danger">${escapeHtml(ev.fail_status_code ? String(ev.fail_status_code) : "ERR")}</span>`
        : `<span class="tag tag-ok">OK</span>`;

      const ttftTxt = ev.ttft_ms > 0 ? formatMs(ev.ttft_ms) : "—";
      const latTxt = ev.latency_ms > 0 ? formatMs(ev.latency_ms) : "—";
      const costHtml = isEventUnpriced(ev)
        ? `<span class="cell-muted">Unpriced</span>`
        : ev.failed && !(tok.total > 0) && !(ev.cost_usd > 0)
          ? `<span class="cell-muted">—</span>`
          : escapeHtml(formatUSD(ev.cost_usd, { precise: true }));

      return `
        <tr class="is-clickable ${state.drawerEventId === ev.id ? "is-selected" : ""}" data-event-id="${escapeHtml(ev.id)}">
          <td class="mono tabular" style="white-space:nowrap" title="${escapeHtml(formatFullTimestamp(ev.timestamp_ms))}">
            <div>${escapeHtml(formatRelTime(ev.timestamp_ms))}</div>
            <div class="cell-sub">${escapeHtml(formatShortTimestamp(ev.timestamp_ms, "24h"))}</div>
          </td>
          <td>
            <div class="cell-primary">
              <button type="button" class="row-btn" data-open-event="${escapeHtml(ev.id)}" aria-label="Request details for ${escapeHtml(m.displayName)}">${escapeHtml(m.displayName)}</button>
              ${tags.join("")}
            </div>
            <div class="cell-sub">${escapeHtml(formatProviderName(ev.provider || m.provider))}${m.mapped && ev.model !== m.displayName ? ` · ${escapeHtml(ev.model)}` : ""}</div>
          </td>
          <td>
            <div class="mono" style="font-size:11px;max-width:185px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${escapeHtml(seat.fileName || seat.authIndex)}">${escapeHtml(seat.label)}</div>
          </td>
          <td class="num tabular">
            <div>${escapeHtml(formatTokens(tok.total || 0))}</div>
            <div class="cell-sub">${escapeHtml(formatTokens(tok.input || 0))} / ${escapeHtml(formatTokens(tok.output || 0))}</div>
          </td>
          <td class="num tabular">${tok.input > 0 ? escapeHtml(formatPercent(cachePct, 0)) : "—"}</td>
          <td class="num tabular">
            <div>${escapeHtml(ttftTxt)}</div>
            <div class="cell-sub">${escapeHtml(latTxt)}</div>
          </td>
          <td class="num tabular">${costHtml}</td>
          <td class="num">${statusTag}</td>
        </tr>`;
    })
    .join("");
}

// Request Detail Drawer with full keyboard accessibility & focus trap (S14).
function getDrawerFocusables() {
  const panel = $("drawerPanel");
  if (!panel) return [];
  return [...panel.querySelectorAll('a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])')];
}

async function openDrawer(eventId, triggerEl = null) {
  if (state.drawerEventId == null) {
    lastFocusedBeforeDrawer = triggerEl || document.activeElement;
  }
  state.drawerEventId = eventId;
  renderFeedRows();

  const backdrop = $("drawerBackdrop");
  backdrop.hidden = false;
  backdrop.inert = false;
  $("drawerIdLabel").textContent = `#${eventId}`;
  $("drawerTitle").textContent = "Loading request...";
  $("drawerBody").innerHTML = `<div class="section-meta">FETCHING REQUEST RECORD...</div>`;
  $("drawerCloseBtn").focus();

  try {
    const detail = await fetchJson(`api/v1/usage/events/${encodeURIComponent(eventId)}`);
    if (state.drawerEventId !== eventId) return;
    renderDrawerContent(detail);
  } catch (err) {
    if (state.drawerEventId !== eventId) return;
    $("drawerTitle").textContent = "Failed to load request";
    $("drawerBody").innerHTML = `<div class="notice"><div class="notice-left"><span class="notice-tag is-err">ERR</span><span class="notice-text">${escapeHtml(err.message)}</span></div></div>`;
  }
}

function closeDrawer() {
  if (state.drawerEventId == null && $("drawerBackdrop").hidden) return;
  const target = lastFocusedBeforeDrawer;
  const targetEventId = state.drawerEventId;
  lastFocusedBeforeDrawer = null;
  state.drawerEventId = null;
  const backdrop = $("drawerBackdrop");
  backdrop.hidden = true;
  backdrop.inert = true;
  renderFeedRows();

  const connectedTarget = target && document.contains(target) ? target : null;
  const replacementTarget = connectedTarget || [...document.querySelectorAll("#feedBody [data-open-event]")]
    .find((el) => el.getAttribute("data-open-event") === String(targetEventId));
  if (replacementTarget && typeof replacementTarget.focus === "function") {
    replacementTarget.focus();
  }
}

function renderDrawerContent(detail) {
  const ev = (detail && detail.event) || {};
  const cb = detail && detail.cost_breakdown;
  const relErrs = (detail && detail.related_errors) || [];
  const m = state.catalog.resolve(ev.model, ev.provider);
  const seat = state.seatResolver.resolve(ev.auth_index, ev.resource_name, ev.provider);
  const tok = ev.tokens || {};

  $("drawerIdLabel").textContent = ev.request_id || `#${ev.id}`;
  $("drawerTitle").textContent = m.displayName;

  const cacheRead = Math.max(0, tok.cache_read || 0);
  const cacheWrite = Math.max(0, tok.cache_creation || 0);
  const uncachedIn = Math.max(0, (tok.input || 0) - cacheRead - cacheWrite);
  const reasoning = Math.max(0, tok.reasoning || 0);
  const visibleOut = Math.max(0, (tok.output || 0) - reasoning);
  const totalTok = cacheRead + uncachedIn + cacheWrite + reasoning + visibleOut;
  const tps = ev.latency_ms > 0 && tok.output > 0 ? tok.output / (ev.latency_ms / 1000) : 0;

  let html = "";

  if (ev.failed) {
    const code = ev.fail_status_code ? `HTTP ${ev.fail_status_code}` : "REQUEST FAILED";
    html += `
      <div class="drawer-section">
        <div class="eyebrow"><span class="eyebrow-idx" style="color:var(--danger)">ERR</span> FAILURE DETAIL · ${escapeHtml(code)}</div>
        ${ev.fail_body ? `<pre class="code-block">${escapeHtml(ev.fail_body)}</pre>` : `<div class="section-meta">NO RESPONSE ERROR BODY CAPTURED</div>`}
        ${
          relErrs.length
            ? `<div class="cell-sub">${escapeHtml(relErrs.map((e) => `${e.code || e.status_code}${e.retryable ? " (RETRYABLE)" : ""}${e.quota_exceeded ? " · QUOTA EXCEEDED" : ""}`).join(" · "))}</div>`
            : ""
        }
      </div>`;
  }

  const statusVal = ev.failed ? `FAILED (${ev.fail_status_code || "ERR"})` : "OK";
  const servedNote = ev.model_substituted && ev.response_model ? `${ev.response_model} (SUBSTITUTED)` : (ev.response_model || ev.model || "—");
  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">01</span> OVERVIEW</div>
      <div class="kv-grid tabular">
        <div class="kv-item"><span class="kv-label">STATUS</span><span class="kv-val" style="${ev.failed ? "color:var(--danger)" : ""}">${escapeHtml(statusVal)}</span></div>
        <div class="kv-item"><span class="kv-label">TIMESTAMP</span><span class="kv-val">${escapeHtml(formatFullTimestamp(ev.timestamp_ms))}</span></div>
        <div class="kv-item"><span class="kv-label">PROVIDER</span><span class="kv-val">${escapeHtml(formatProviderName(ev.provider))}</span></div>
        <div class="kv-item"><span class="kv-label">ACCOUNT</span><span class="kv-val" title="${escapeHtml(seat.fileName || seat.authIndex)}">${escapeHtml(seat.label)}</span></div>
        <div class="kv-item"><span class="kv-label">SERVED MODEL</span><span class="kv-val" title="${escapeHtml(servedNote)}">${escapeHtml(servedNote)}</span></div>
        <div class="kv-item"><span class="kv-label">ENDPOINT</span><span class="kv-val">${escapeHtml(ev.endpoint || "—")}${ev.stream ? " · STREAM" : ""}</span></div>
        <div class="kv-item"><span class="kv-label">TIME TO FIRST TOKEN</span><span class="kv-val">${escapeHtml(formatMs(ev.ttft_ms))}</span></div>
        <div class="kv-item"><span class="kv-label">TOTAL LATENCY</span><span class="kv-val">${escapeHtml(formatMs(ev.latency_ms))}${tps > 0 ? ` · ${escapeHtml(formatTps(tps))} TOK/S` : ""}</span></div>
        <div class="kv-item"><span class="kv-label">REASONING EFFORT</span><span class="kv-val">${escapeHtml((ev.reasoning_effort || "—").toUpperCase())}</span></div>
        <div class="kv-item"><span class="kv-label">SERVICE TIER</span><span class="kv-val">${escapeHtml((ev.resolved_service_tier || ev.service_tier || "default").toUpperCase())}</span></div>
      </div>
    </div>`;

  // Token composition bar + table (moved here from main flow per S11)
  const segments = [
    { key: "Cache Read", val: cacheRead, cls: "seg-cache-read" },
    { key: "Uncached Input", val: uncachedIn, cls: "seg-uncached" },
    { key: "Cache Write", val: cacheWrite, cls: "seg-cache-write" },
    { key: "Reasoning", val: reasoning, cls: "seg-reasoning" },
    { key: "Output (Visible)", val: visibleOut, cls: "seg-output" },
  ];
  const barHtml = totalTok > 0
    ? `<div class="anatomy-bar">${segments
        .filter((s) => s.val > 0)
        .map((s) => `<div class="anatomy-seg ${s.cls}" style="width:${((s.val / totalTok) * 100).toFixed(2)}%" title="${escapeHtml(s.key)}: ${escapeHtml(formatInt(s.val))}"></div>`)
        .join("")}</div>`
    : "";

  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">02</span> TOKEN COMPOSITION</div>
      ${barHtml}
      <div class="panel">
        <table class="data-table">
          <tbody>
            <tr><td>Uncached Input</td><td class="num mono tabular">${escapeHtml(formatInt(uncachedIn))}</td></tr>
            <tr><td>Cache Read</td><td class="num mono tabular" style="color:var(--accent)">${escapeHtml(formatInt(cacheRead))}</td></tr>
            <tr><td>Cache Write</td><td class="num mono tabular">${escapeHtml(formatInt(cacheWrite))}</td></tr>
            <tr><td>Output (Visible)</td><td class="num mono tabular">${escapeHtml(formatInt(visibleOut))}</td></tr>
            <tr><td>Reasoning / Thinking</td><td class="num mono tabular">${escapeHtml(formatInt(reasoning))}</td></tr>
            <tr><td><strong>Total</strong></td><td class="num mono tabular"><strong>${escapeHtml(formatInt(tok.total || totalTok))}</strong></td></tr>
          </tbody>
        </table>
      </div>
    </div>`;

  // Estimated API Value Breakdown (S10: Unpriced when coverage is zero)
  const buckets = cb && cb.quote && Array.isArray(cb.quote.buckets) ? cb.quote.buckets : [];
  const unpriced = isEventUnpriced(ev) && !buckets.length;
  const costHeader = unpriced ? "UNPRICED" : formatUSD(ev.cost_usd || 0, { precise: true });

  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">03</span> ESTIMATED API VALUE · ${escapeHtml(costHeader)}</div>
      <div class="panel">
        ${
          buckets.length
            ? `<table class="data-table">
                <thead><tr><th>BUCKET</th><th class="num">TOKENS</th><th class="num">RATE / 1M</th><th class="num">VALUE</th></tr></thead>
                <tbody>
                  ${buckets
                    .map(
                      (b) => `
                    <tr>
                      <td class="mono" style="text-transform:uppercase;font-size:11px">${escapeHtml(String(b.kind || "").replaceAll("_", " "))}</td>
                      <td class="num mono tabular">${escapeHtml(formatInt(b.tokens || 0))}</td>
                      <td class="num mono tabular">${escapeHtml(formatUSD(b.rate_per_1m || 0, { precise: true }))}</td>
                      <td class="num mono tabular">${escapeHtml(formatUSD((b.nanos || 0) / 1e9, { precise: true }))}</td>
                    </tr>`
                    )
                    .join("")}
                </tbody>
              </table>`
            : `<div style="padding:12px 14px" class="section-meta">${escapeHtml(unpriced ? "UNPRICED — NO PRICE BOOK ENTRY FOR THIS MODEL" : "NO ITEMIZED PRICE BREAKDOWN AVAILABLE")}</div>`
        }
      </div>
    </div>`;

  $("drawerBody").innerHTML = html;
}

// Event Wiring
function wireEvents() {
  // Time range switcher
  $("rangeSwitch").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-preset]");
    if (!btn) return;
    const preset = btn.getAttribute("data-preset");
    if (preset === state.preset) return;
    setPreset(preset);
  });

  // Quick range jump buttons in rangeEmptyState
  $("rangeEmptyActions").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-jump-preset]");
    if (!btn) return;
    setPreset(btn.getAttribute("data-jump-preset"));
  });

  // Chart metric switcher (2 modes: spend / requests)
  $("chartTabs").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-metric]");
    if (!btn) return;
    const metric = btn.getAttribute("data-metric");
    state.chartMetric = metric;
    $("chartTabs").querySelectorAll("button").forEach((b) => {
      const active = b.getAttribute("data-metric") === metric;
      b.classList.toggle("is-active", active);
      b.setAttribute("aria-selected", String(active));
    });
    if (chart) chart.setMetric(metric);
  });

  // Refresh / Retry buttons (S9 + S16: fetch context and range concurrently so Check Again & manual refresh never stall)
  const fullManualRefresh = async () => {
    stopStartingRetry();
    await Promise.allSettled([
      loadContext({ triggerLoad: false }),
      loadRange({ resetGen: true, silent: false, refreshFeed: true, ignoreCachedUninstall: true }),
    ]);
  };
  $("refreshBtn").addEventListener("click", fullManualRefresh);
  $("notInstalledCheckBtn").addEventListener("click", fullManualRefresh);
  $("startingRetryBtn").addEventListener("click", fullManualRefresh);
  $("emptyRefreshBtn").addEventListener("click", fullManualRefresh);
  $("errorRetryBtn").addEventListener("click", fullManualRefresh);
  $("softNoticeRetry").addEventListener("click", fullManualRefresh);

  // Models table sorting
  $("modelsTable").querySelector("thead").addEventListener("click", (e) => {
    const th = e.target.closest("th[data-sort]");
    if (!th) return;
    const key = th.getAttribute("data-sort");
    if (state.modelSort.key === key) {
      state.modelSort.dir = state.modelSort.dir === "desc" ? "asc" : "desc";
    } else {
      state.modelSort = { key, dir: key === "name" ? "asc" : "desc" };
    }
    renderModelsAndAccounts();
  });

  // Cross-filtering from Models & Provider group rows
  $("modelsBody").addEventListener("click", (e) => {
    const provTarget = e.target.closest("[data-filter-provider]");
    if (provTarget) {
      const val = provTarget.getAttribute("data-filter-provider");
      state.feedFilter.authIndex = "";
      state.feedFilter.provider = state.feedFilter.provider === val ? "" : val;
      populateFilterOptions();
      renderModelsAndAccounts();
      loadEvents({ reset: true });
      return;
    }
    const modTarget = e.target.closest("[data-filter-model]");
    if (!modTarget) return;
    const val = modTarget.getAttribute("data-filter-model");
    state.feedFilter.model = state.feedFilter.model === val ? "" : val;
    populateFilterOptions();
    renderModelsAndAccounts();
    loadEvents({ reset: true });
    $("secFeed").scrollIntoView({ behavior: "smooth", block: "nearest" });
  });

  // Cross-filtering from Multi-Account Split
  $("seatsBody").addEventListener("click", (e) => {
    const seatTarget = e.target.closest("[data-filter-seat]");
    if (!seatTarget) return;
    const val = seatTarget.getAttribute("data-filter-seat");
    state.feedFilter.provider = "";
    state.feedFilter.authIndex = state.feedFilter.authIndex === val ? "" : val;
    populateFilterOptions();
    renderModelsAndAccounts();
    loadEvents({ reset: true });
  });

  // Feed filters
  $("statusFilter").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-result]");
    if (!btn) return;
    state.feedFilter.result = btn.getAttribute("data-result");
    $("statusFilter").querySelectorAll("button").forEach((b) => {
      const active = b.getAttribute("data-result") === state.feedFilter.result;
      b.classList.toggle("is-active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    loadEvents({ reset: true });
  });

  $("modelSelect").addEventListener("change", (e) => {
    state.feedFilter.model = e.target.value;
    renderModelsAndAccounts();
    loadEvents({ reset: true });
  });

  $("scopeSelect").addEventListener("change", (e) => {
    const v = e.target.value;
    if (v.startsWith("prov:")) {
      state.feedFilter.provider = v.slice(5);
      state.feedFilter.authIndex = "";
    } else if (v.startsWith("seat:")) {
      state.feedFilter.authIndex = v.slice(5);
      state.feedFilter.provider = "";
    } else {
      state.feedFilter.provider = "";
      state.feedFilter.authIndex = "";
    }
    renderModelsAndAccounts();
    loadEvents({ reset: true });
  });

  $("searchInput").addEventListener("input", (e) => {
    state.feedFilter.q = e.target.value;
    syncClearButton();
    if (searchDebounce) clearTimeout(searchDebounce);
    searchDebounce = setTimeout(() => loadEvents({ reset: true }), 220);
  });

  $("clearFiltersBtn").addEventListener("click", () => {
    state.feedFilter = { result: "", provider: "", model: "", authIndex: "", q: "" };
    $("searchInput").value = "";
    $("statusFilter").querySelectorAll("button").forEach((b) => {
      const active = b.getAttribute("data-result") === "";
      b.classList.toggle("is-active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    populateFilterOptions();
    renderModelsAndAccounts();
    loadEvents({ reset: true });
  });

  $("loadMoreBtn").addEventListener("click", () => loadEvents({ reset: false }));

  // Feed row / real button -> Drawer (S14)
  $("feedBody").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-open-event]");
    if (btn) {
      const id = Number(btn.getAttribute("data-open-event"));
      if (Number.isFinite(id)) openDrawer(id, btn);
      return;
    }
    const tr = e.target.closest("tr[data-event-id]");
    if (!tr) return;
    const id = Number(tr.getAttribute("data-event-id"));
    const rowBtn = tr.querySelector("button[data-open-event]");
    if (Number.isFinite(id)) openDrawer(id, rowBtn || tr);
  });

  // Drawer close & focus trap (S14)
  $("drawerCloseBtn").addEventListener("click", closeDrawer);
  $("drawerBackdrop").addEventListener("click", (e) => {
    if (e.target === $("drawerBackdrop")) closeDrawer();
  });

  document.addEventListener("keydown", (e) => {
    const drawerOpen = !$("drawerBackdrop").hidden;
    if (drawerOpen) {
      if (e.key === "Escape") {
        e.preventDefault();
        closeDrawer();
        return;
      }
      if (e.key === "Tab") {
        const focusables = getDrawerFocusables();
        if (!focusables.length) {
          e.preventDefault();
          return;
        }
        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        if (e.shiftKey && (document.activeElement === first || !$("drawerPanel").contains(document.activeElement))) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && (document.activeElement === last || !$("drawerPanel").contains(document.activeElement))) {
          e.preventDefault();
          first.focus();
        }
        return;
      }
      return;
    }

    const tag = (e.target && e.target.tagName) || "";
    if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA" || e.metaKey || e.ctrlKey || e.altKey) {
      return;
    }
    if (e.key === "1") setPreset("24h");
    else if (e.key === "2") setPreset("7d");
    else if (e.key === "3") setPreset("30d");
    else if (e.key === "r" || e.key === "R") fullManualRefresh();
  });

  // S1 + S2 + S9: Focus refresh works for empty, range_empty, ready, and not_installed states.
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) return;
    if (state.engineState === "not_installed") {
      loadContext({ triggerLoad: true });
      return;
    }
    if (["ready", "empty", "range_empty"].includes(state.engineState)) {
      loadContext({ triggerLoad: false });
      loadRange({ resetGen: false, silent: true, refreshFeed: false });
    }
  });
}

function setPreset(preset) {
  state.preset = preset;
  $("rangeSwitch").querySelectorAll("button[data-preset]").forEach((b) => {
    const active = b.getAttribute("data-preset") === preset;
    b.classList.toggle("is-active", active);
    b.setAttribute("aria-pressed", String(active));
  });
  // S3: invalidate any in-flight feed pagination immediately on range switch.
  feedGen += 1;
  loadRange({ resetGen: true, silent: false, refreshFeed: true });
}

async function init() {
  chart = new ActivityChart($("activityChart"), $("chartReadout"));
  wireEvents();

  // S9 + S16: Start context.json and local history concurrently so slow upstream quota
  // fetches never block history, while 503 reason="not_installed" prevents Starting flashes.
  await Promise.allSettled([
    loadContext({ triggerLoad: false }),
    loadRange({ resetGen: true, silent: false, refreshFeed: true, ignoreCachedUninstall: true }),
  ]);

  // S1 + S2: Poll while ready, empty, or range_empty using unified range refresh.
  pollTimer = setInterval(() => {
    if (document.hidden) return;
    if (["ready", "empty", "range_empty"].includes(state.engineState)) {
      loadRange({ resetGen: false, silent: true, refreshFeed: false });
    }
  }, POLL_MS);

  contextTimer = setInterval(() => {
    if (!document.hidden) loadContext({ triggerLoad: true });
  }, CONTEXT_POLL_MS);

  clockTimer = setInterval(updateClock, 5000);
}

init();
