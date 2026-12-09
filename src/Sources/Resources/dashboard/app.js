// DroidProxy Usage Dashboard — state, data fetching, live updates, and rendering.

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
  buildModelCatalog,
  buildSeatResolver,
  aggregateCube,
} from "./format.js";
import { ActivityChart } from "./chart.js";

const POLL_MS = 15_000;
const CONTEXT_POLL_MS = 60_000;
const STARTING_RETRY_SECONDS = 3;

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
  engineState: "loading", // loading | ready | starting | empty | error
  lastError: "",
  lastUpdatedAt: 0,
  sseConnected: false,
  drawerEventId: null,
};

let chart = null;
let pollTimer = null;
let contextTimer = null;
let retryTimer = null;
let retryCountdown = STARTING_RETRY_SECONDS;
let clockTimer = null;
let eventSource = null;
let liveRefreshDebounce = null;
let searchDebounce = null;
let activeLoadSeq = 0;

const $ = (id) => document.getElementById(id);

class ApiError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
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
    throw new ApiError(res.status, msg);
  }
  return body;
}

// Fetch DroidProxy context.json (models, accounts, live quota windows).
async function loadContext() {
  try {
    const ctx = await fetchJson("context.json");
    state.context = ctx;
    state.catalog = buildModelCatalog(ctx.models || []);
    state.seatResolver = buildSeatResolver(state.identityDir, ctx.accounts || []);

    if (ctx.version) {
      $("appVersion").textContent = `V${ctx.version}`;
    }
    if (ctx.omc && ctx.omc.consoleURL) {
      // Contract says relative `console` or absolute path; normalize cleanly.
      const link = $("consoleLink");
      link.href = "console";
      if (ctx.omc.version) {
        $("footerEngine").textContent = `DROIDPROXY V${ctx.version || "—"} · OMC V${ctx.omc.version} · LOCALHOST ONLY`;
      }
    }
    renderQuota();
    // Re-render tables if data already loaded so model/seat names update cleanly.
    if (state.engineState === "ready") {
      renderModelsAndSplit();
      renderFeedRows();
    }
  } catch (err) {
    // context.json failing should not block OMC telemetry; log quietly.
    console.warn("context.json unavailable:", err);
  }
}

async function loadIdentityDirectory() {
  if (state.identityDir) return;
  try {
    const dir = await fetchJson("api/v1/management/identity-directory");
    state.identityDir = dir;
    state.seatResolver = buildSeatResolver(dir, (state.context && state.context.accounts) || []);
  } catch {
    // Non-fatal: fallback labels still work from resource_name / auth_index.
  }
}

async function loadAll({ silent = false } = {}) {
  const seq = ++activeLoadSeq;
  if (!silent && !state.dashboard) {
    setLiveIndicator("idle", "LOADING");
  }
  $("refreshBtn").disabled = true;

  const p = encodeURIComponent(state.preset);
  try {
    const [dash, cube, telemetry] = await Promise.all([
      fetchJson(`api/v1/management/dashboard?preset=${p}`),
      fetchJson(`api/v1/management/insights/cube?preset=${p}&compare=true`),
      fetchJson(`api/v1/management/trends/telemetry?preset=${p}&group_by=model&top=8`),
      loadIdentityDirectory(),
    ]);
    if (seq !== activeLoadSeq) return;

    state.dashboard = dash;
    state.cube = cube;
    state.telemetry = telemetry;
    state.lastUpdatedAt = Date.now();
    state.lastError = "";
    stopStartingRetry();

    const totalReqs = (dash && dash.requests && dash.requests.total) || 0;
    const hasUsage = dash && dash.coverage ? Boolean(dash.coverage.has_usage) : totalReqs > 0;

    if (totalReqs === 0 && !hasUsage) {
      state.engineState = "empty";
      state.events = [];
      state.hasMore = false;
      state.nextCursor = "";
      renderVisibility();
      setLiveIndicator("live", "READY");
      updateClock();
      return;
    }

    state.engineState = "ready";
    renderVisibility();
    renderSummary();
    renderActivity();
    renderModelsAndSplit();
    populateFilterOptions();
    await loadEvents({ reset: true, seq });

    setLiveIndicator("live", state.sseConnected ? "LIVE · SSE" : "LIVE");
    updateClock();
    connectLiveStream();
  } catch (err) {
    if (seq !== activeLoadSeq) return;
    handleLoadError(err);
  } finally {
    if (seq === activeLoadSeq) {
      $("refreshBtn").disabled = false;
    }
  }
}

async function loadTail() {
  if (document.hidden || state.engineState !== "ready") return;
  const p = encodeURIComponent(state.preset);
  try {
    const tail = await fetchJson(`api/v1/management/dashboard/tail?preset=${p}`);
    if (!tail || !state.dashboard) return;

    // Merge fresh summary & tail series buckets into current dashboard snapshot.
    const prevSeries = (state.dashboard.requests && state.dashboard.requests.series) || [];
    const tailSeries = (tail.requests && tail.requests.series) || [];
    const merged = new Map(prevSeries.map((b) => [b.t, b]));
    for (const b of tailSeries) merged.set(b.t, b);

    state.dashboard = {
      ...state.dashboard,
      window: tail.window || state.dashboard.window,
      requests: {
        ...tail.requests,
        series: [...merged.values()].sort((a, b) => a.t - b.t),
      },
      tokens: tail.tokens || state.dashboard.tokens,
      metrics: tail.metrics || state.dashboard.metrics,
      comparison: tail.comparison || state.dashboard.comparison,
    };
    state.lastUpdatedAt = Date.now();
    hideSoftNotice();
    renderSummary();
    renderActivity();
    updateClock();

    // Refresh first page of feed quietly if user hasn't paginated far down.
    if (state.events.length <= 30) {
      await loadEvents({ reset: true });
    }
  } catch (err) {
    if (err instanceof ApiError && err.status === 503) {
      showSoftNotice("WARN", "Data engine restarting. Retrying automatically...");
      setLiveIndicator("idle", "STARTING");
    }
  }
}

function buildEventsUrl(cursor = "") {
  const params = new URLSearchParams();
  params.set("preset", state.preset);
  params.set("limit", "30");
  if (state.feedFilter.result) params.set("result", state.feedFilter.result);
  if (state.feedFilter.provider) params.set("provider", state.feedFilter.provider);
  if (state.feedFilter.model) params.set("model", state.feedFilter.model);
  if (state.feedFilter.authIndex) params.set("auth_index", state.feedFilter.authIndex);
  if (state.feedFilter.q.trim()) params.set("q", state.feedFilter.q.trim());
  if (cursor) params.set("cursor", cursor);
  return `api/v1/usage/events?${params.toString()}`;
}

async function loadEvents({ reset = true, seq = activeLoadSeq } = {}) {
  if (!reset && (!state.hasMore || state.loadingMore)) return;
  if (!reset) {
    state.loadingMore = true;
    $("loadMoreBtn").disabled = true;
    $("loadMoreBtn").textContent = "LOADING...";
  }
  try {
    const data = await fetchJson(buildEventsUrl(reset ? "" : state.nextCursor));
    if (seq !== activeLoadSeq) return;
    const items = (data && data.items) || [];
    state.events = reset ? items : [...state.events, ...items];
    state.nextCursor = (data && data.next_cursor) || "";
    state.hasMore = Boolean(data && data.has_more);
    renderFeedRows();
  } catch (err) {
    if (reset) {
      $("feedBody").innerHTML = `<tr><td colspan="8" class="empty-row"><span style="color:var(--danger)">ERR</span> ${escapeHtml(err.message)}</td></tr>`;
    }
  } finally {
    state.loadingMore = false;
    $("loadMoreBtn").disabled = false;
    $("loadMoreBtn").textContent = "LOAD MORE →";
  }
}

function handleLoadError(err) {
  const is503 = err instanceof ApiError && err.status === 503;
  const msg = err && err.message ? err.message : "Could not reach data engine";
  state.lastError = msg;

  // If we already have rendered data, keep it visible and show a calm inline notice.
  if (state.dashboard && state.engineState === "ready") {
    showSoftNotice(is503 ? "WARN" : "ERR", msg);
    setLiveIndicator(is503 ? "idle" : "error", is503 ? "STARTING" : "DEGRADED");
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
      loadAll({ silent: true });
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

function connectLiveStream() {
  if (eventSource || state.engineState !== "ready") return;
  try {
    const es = new EventSource("api/v1/usage/live");
    eventSource = es;
    es.onopen = () => {
      state.sseConnected = true;
      setLiveIndicator("live", "LIVE · SSE");
    };
    es.onmessage = () => {
      if (liveRefreshDebounce) clearTimeout(liveRefreshDebounce);
      liveRefreshDebounce = setTimeout(() => loadTail(), 1500);
    };
    es.onerror = () => {
      // Demo mode or paused ingestion returns 204, which closes EventSource cleanly.
      state.sseConnected = false;
      es.close();
      eventSource = null;
      if (state.engineState === "ready") {
        setLiveIndicator("live", "LIVE");
      }
    };
  } catch {
    state.sseConnected = false;
  }
}

function setLiveIndicator(mode, label) {
  const dot = $("liveDot");
  dot.className = "live-dot" + (mode === "idle" ? " is-idle" : mode === "error" ? " is-error" : "");
  $("liveLabel").textContent = label;
}

function updateClock() {
  if (!state.lastUpdatedAt) {
    $("liveUpdated").textContent = "";
    return;
  }
  $("liveUpdated").textContent = `· ${formatRelTime(state.lastUpdatedAt)}`;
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

function renderVisibility() {
  const mode = state.engineState;
  const showData = mode === "ready";
  const hasQuota = Boolean(state.context && state.context.usage && (state.context.usage.accounts || []).length);

  $("startingState").classList.toggle("is-hidden", mode !== "starting");
  $("emptyState").classList.toggle("is-hidden", mode !== "empty");
  $("errorState").classList.toggle("is-hidden", mode !== "error");

  $("secSummary").classList.toggle("is-hidden", !showData);
  $("secActivity").classList.toggle("is-hidden", !showData);
  $("secModels").classList.toggle("is-hidden", !showData);
  $("secSplit").classList.toggle("is-hidden", !showData);
  $("secFeed").classList.toggle("is-hidden", !showData);

  // Quota windows come directly from DroidProxy context.json, so keep them visible
  // even while OMC is starting or on a fresh install!
  $("secQuota").classList.toggle("is-hidden", !hasQuota && !showData);

  if (showData) hideSoftNotice();
}

function setDeltaEl(el, delta) {
  el.textContent = delta.text;
  el.className = "kpi-delta tabular" + (delta.dir === "up" ? " is-up" : delta.dir === "down" ? " is-down" : "");
}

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

  // 1. API-Equivalent Spend
  const cost = m.cost != null ? m.cost : (m.cost_nanos || 0) / 1e9;
  const prevCost = (cmp.cost_nanos || 0) / 1e9;
  $("kpiSpend").textContent = formatUSD(cost);
  setDeltaEl($("kpiSpendDelta"), formatDelta(cost, prevCost));
  const pricedPct = reqs.total > 0 ? Math.round(((m.costed_requests || 0) / reqs.total) * 100) : 0;
  $("kpiSpendSub").textContent = `AT API RATES · ${pricedPct}% PRICED`;

  // 2. Total Tokens
  $("kpiTokens").textContent = formatTokens(toks.total || 0);
  setDeltaEl($("kpiTokensDelta"), formatDelta(toks.total || 0, cmp.tokens || 0));
  $("kpiTokensSub").textContent = `${formatTokens(toks.input || 0)} IN · ${formatTokens(toks.output || 0)} OUT · ${formatTokens(toks.reasoning || 0)} THINK`;

  // 3. Cache Hit Rate
  const cacheRate = m.cache_rate != null ? m.cache_rate : (toks.input > 0 ? (toks.cache_read / toks.input) * 100 : 0);
  $("kpiCache").textContent = formatPercent(cacheRate);
  $("kpiCacheSub").textContent = `${formatTokens(toks.cache_read || 0)} READ · ${formatTokens(toks.cache_creation || 0)} WRITE`;

  // 4. Requests & Reliability
  $("kpiReq").textContent = formatInt(reqs.total || 0);
  setDeltaEl($("kpiReqDelta"), formatDelta(reqs.total || 0, cmp.requests || 0));
  const failCount = reqs.failed || 0;
  const okRate = reqs.success_rate != null ? reqs.success_rate : (reqs.total > 0 ? ((reqs.total - failCount) / reqs.total) * 100 : 100);
  if (failCount > 0) {
    const parts = [];
    if (t && t.rate_limited_429) parts.push(`${t.rate_limited_429}×429`);
    if (t && t.upstream_5xx) parts.push(`${t.upstream_5xx}×5XX`);
    const breakdown = parts.length ? ` (${parts.join(" · ")})` : "";
    $("kpiReqSub").innerHTML = `${escapeHtml(formatPercent(okRate))} OK · <span class="is-err">${escapeHtml(formatInt(failCount))} ERR${escapeHtml(breakdown)}</span>`;
  } else {
    $("kpiReqSub").textContent = `${formatPercent(okRate)} OK · 0 FAILURES`;
  }

  // 5. Speed (P50 TTFT / Latency / tok/s)
  const ttftP50 = (t && t.ttft_p50_ms) || m.avg_ttft_ms || 0;
  const ttftP95 = (t && t.ttft_p95_ms) || 0;
  const latP50 = (t && t.latency_p50_ms) || m.avg_latency_ms || 0;
  const tpsP50 = (t && t.tps_p50) || 0;

  $("kpiTtft").textContent = formatMs(ttftP50);
  $("kpiTps").textContent = tpsP50 > 0 ? `${formatTps(tpsP50)} TOK/S` : "";
  const speedParts = [];
  if (ttftP95 > 0) speedParts.push(`P95 ${formatMs(ttftP95)}`);
  if (latP50 > 0) speedParts.push(`TOTAL ${formatMs(latP50)}`);
  $("kpiSpeedSub").textContent = speedParts.join(" · ") || "NO TIMING SAMPLES";
}

function renderActivity() {
  const d = state.dashboard;
  if (!d) return;
  const series = (d.requests && d.requests.series) || [];
  const bucketMins = d.window && d.window.bucket_ms ? Math.round(d.window.bucket_ms / 60_000) : 0;
  const bucketUnit = bucketMins >= 1440 ? `${Math.round(bucketMins / 1440)}D` : bucketMins >= 60 ? `${Math.round(bucketMins / 60)}H` : bucketMins > 0 ? `${bucketMins}M` : "";
  $("activityMeta").textContent = bucketUnit ? `${series.length} × ${bucketUnit} BUCKETS` : `${series.length} BUCKETS`;

  if (chart) {
    chart.setData(series, state.preset);
  }

  // Token Anatomy: input = uncached + cache_read + cache_creation; output = visible + reasoning
  const toks = d.tokens || {};
  const cacheRead = Math.max(0, toks.cache_read || 0);
  const cacheWrite = Math.max(0, toks.cache_creation || 0);
  const uncachedIn = Math.max(0, (toks.input || 0) - cacheRead - cacheWrite);
  const reasoning = Math.max(0, toks.reasoning || 0);
  const visibleOut = Math.max(0, (toks.output || 0) - reasoning);
  const total = cacheRead + uncachedIn + cacheWrite + visibleOut + reasoning;

  $("anatomyTotal").textContent = `${formatInt(toks.total || total)} TOTAL TOKENS`;

  const segments = [
    { key: "CACHE READ", val: cacheRead, cls: "seg-cache-read" },
    { key: "UNCACHED IN", val: uncachedIn, cls: "seg-uncached" },
    { key: "CACHE WRITE", val: cacheWrite, cls: "seg-cache-write" },
    { key: "REASONING", val: reasoning, cls: "seg-reasoning" },
    { key: "OUTPUT", val: visibleOut, cls: "seg-output" },
  ];

  $("anatomyBar").innerHTML = segments
    .filter((s) => s.val > 0 && total > 0)
    .map((s) => {
      const pct = (s.val / total) * 100;
      return `<div class="anatomy-seg ${s.cls}" style="width:${pct.toFixed(2)}%" title="${escapeHtml(s.key)}: ${escapeHtml(formatTokens(s.val))} (${pct.toFixed(1)}%)"></div>`;
    })
    .join("");

  $("anatomyLegend").innerHTML = segments
    .map((s) => {
      const pct = total > 0 ? (s.val / total) * 100 : 0;
      return `<span class="legend-item"><span class="legend-swatch ${s.cls}"></span>${escapeHtml(s.key)} <span class="legend-val">${escapeHtml(formatTokens(s.val))}</span> (${pct.toFixed(1)}%)</span>`;
    })
    .join("");
}

function renderQuota() {
  const grid = $("quotaGrid");
  const usage = state.context && state.context.usage;
  const accounts = (usage && usage.accounts) || [];
  const ctxAccounts = (state.context && state.context.accounts) || [];

  if (!accounts.length && !ctxAccounts.length) {
    grid.innerHTML = `<div class="quota-card"><div class="quota-empty-note">NO SUBSCRIPTION ACCOUNTS REPORTED BY DROIDPROXY</div></div>`;
    return;
  }

  if (usage && usage.generated_at) {
    const ts = Date.parse(usage.generated_at);
    $("quotaMeta").textContent = Number.isFinite(ts)
      ? `LIVE HEADROOM · AS OF ${formatRelTime(ts)}`
      : "LIVE SUBSCRIPTION HEADROOM";
  }

  const cards = accounts.map((acc) => {
    const provider = formatProviderName(acc.provider);
    const label = acc.account || acc.id || "Account";
    const windows = acc.windows || [];

    let bodyHtml = "";
    if (acc.error && !windows.length) {
      bodyHtml = `<div class="quota-empty-note"><span style="color:var(--danger)">ERR</span> ${escapeHtml(acc.error)}</div>`;
    } else if (!windows.length) {
      bodyHtml = `<div class="quota-empty-note">NO QUOTA METER AVAILABLE FOR THIS PROVIDER</div>`;
    } else {
      bodyHtml = windows
        .map((w) => {
          const rem = w.remaining_percent != null ? Number(w.remaining_percent) : (w.used_percent != null ? Math.max(0, 100 - Number(w.used_percent)) : null);
          const pctNum = rem != null && Number.isFinite(rem) ? Math.max(0, Math.min(100, rem)) : null;
          const statusCls = pctNum == null ? "" : pctNum <= 0.5 ? "is-out" : pctNum <= 20 ? "is-warn" : "";
          const pctLabel = pctNum == null ? "—" : `${Math.round(pctNum)}%`;
          const resetTxt = w.resets_in_seconds != null ? `↻ ${formatCountdown(w.resets_in_seconds)}` : "";
          return `
            <div class="quota-row">
              <div class="quota-row-top">
                <span class="quota-win-name">${escapeHtml(w.name || "WINDOW")}</span>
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
        bodyHtml += `<div class="quota-empty-note"><span style="color:var(--accent)">STALE</span> ${escapeHtml(acc.error)}</div>`;
      }
    }

    return `
      <div class="quota-card">
        <div class="quota-card-head">
          <span class="quota-provider">${escapeHtml(provider)}</span>
          <span class="quota-account" title="${escapeHtml(label)}">${escapeHtml(label)}</span>
        </div>
        <div class="quota-windows">${bodyHtml}</div>
      </div>`;
  });

  grid.innerHTML = cards.join("");
}

function renderModelsAndSplit() {
  const agg = aggregateCube(state.cube);
  const telByModel = new Map();
  if (state.telemetry && Array.isArray(state.telemetry.series)) {
    for (const s of state.telemetry.series) {
      if (s && s.id) telByModel.set(s.id, s);
    }
  }

  // Enrich models with catalog display names and telemetry P50/P95 speed
  const enrichedModels = agg.models.map((m) => {
    const resolved = state.catalog.resolve(m.key, m.provider);
    const tel = telByModel.get(m.key);
    return {
      ...m,
      rawId: m.key,
      name: resolved.displayName,
      fullName: resolved.fullName,
      mapped: resolved.mapped,
      provider: resolved.provider || m.provider,
      ttft: (tel && tel.ttft_p50_ms) || m.avgTtftMs || 0,
      ttftP95: (tel && tel.ttft_p95_ms) || 0,
      ttftIsP50: Boolean(tel && tel.ttft_p50_ms),
      latency: (tel && tel.latency_p50_ms) || m.avgLatencyMs || 0,
      latencyP95: (tel && tel.latency_p95_ms) || 0,
      tps: (tel && tel.tps_p50) || m.peakTps || 0,
      tpsIsP50: Boolean(tel && tel.tps_p50),
    };
  });

  // Sort models
  const { key, dir } = state.modelSort;
  const mul = dir === "asc" ? 1 : -1;
  enrichedModels.sort((a, b) => {
    if (key === "name") return mul * a.name.localeCompare(b.name);
    const av = key === "tokens" ? a.totalTokens : a[key] || 0;
    const bv = key === "tokens" ? b.totalTokens : b[key] || 0;
    return mul * (av - bv);
  });

  // Update table sort header indicators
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

  const maxModelCost = enrichedModels.reduce((mx, m) => Math.max(mx, m.cost), 0) || 1;
  const modelsBody = $("modelsBody");
  if (!enrichedModels.length) {
    modelsBody.innerHTML = `<tr><td colspan="8" class="empty-row">NO MODEL ACTIVITY IN THIS WINDOW</td></tr>`;
  } else {
    modelsBody.innerHTML = enrichedModels
      .map((m, idx) => {
        const shareW = Math.max(2, (m.cost / maxModelCost) * 100);
        const isSel = state.feedFilter.model === m.rawId;
        const rawSubtitle = m.mapped && m.rawId !== m.name ? ` · ${m.rawId}` : "";
        return `
          <tr class="is-clickable ${isSel ? "is-selected" : ""}" data-filter-model="${escapeHtml(m.rawId)}" title="${escapeHtml(m.fullName)} (${escapeHtml(m.rawId)})">
            <td>
              <div class="cell-primary">${escapeHtml(m.name)}</div>
              <div class="cell-sub">${escapeHtml(formatProviderName(m.provider))}${escapeHtml(rawSubtitle)}</div>
            </td>
            <td class="num tabular">
              <div class="spend-cell">
                <span>${escapeHtml(formatUSD(m.cost))}</span>
                <div class="inline-bar"><div class="inline-bar-fill ${idx === 0 ? "is-top" : ""}" style="width:${shareW.toFixed(1)}%"></div></div>
              </div>
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatInt(m.requests))}</div>
              ${m.failures > 0 ? `<div class="cell-sub" style="color:var(--danger)">${escapeHtml(formatInt(m.failures))} ERR</div>` : ""}
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatTokens(m.totalTokens))}</div>
              <div class="cell-sub">${escapeHtml(formatTokens(m.input))} / ${escapeHtml(formatTokens(m.output))}</div>
            </td>
            <td class="num tabular">${escapeHtml(formatPercent(m.cacheRate))}</td>
            <td class="num tabular">
              <div>${escapeHtml(formatMs(m.ttft))}</div>
              <div class="cell-sub">${m.ttftIsP50 ? `P95 ${escapeHtml(formatMs(m.ttftP95))}` : "AVG"}</div>
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatMs(m.latency))}</div>
              <div class="cell-sub">${m.latencyP95 > 0 ? `P95 ${escapeHtml(formatMs(m.latencyP95))}` : "AVG"}</div>
            </td>
            <td class="num tabular">
              <div>${escapeHtml(formatTps(m.tps))}</div>
              <div class="cell-sub">${m.tpsIsP50 ? "P50" : "PEAK"}</div>
            </td>
          </tr>`;
      })
      .join("");
  }

  // 05 Left: Providers
  const providers = [...agg.providers].sort((a, b) => b.cost - a.cost || b.requests - a.requests);
  const maxProvCost = providers.reduce((mx, p) => Math.max(mx, p.cost), 0) || 1;
  $("providerCount").textContent = `${providers.length} ACTIVE`;
  $("providersBody").innerHTML = providers.length
    ? providers
        .map((p, idx) => {
          const shareW = Math.max(2, (p.cost / maxProvCost) * 100);
          const isSel = state.feedFilter.provider === p.key;
          return `
            <tr class="is-clickable ${isSel ? "is-selected" : ""}" data-filter-provider="${escapeHtml(p.key)}">
              <td>
                <div class="cell-primary mono" style="font-size:11.5px;letter-spacing:0.06em">${escapeHtml(formatProviderName(p.key))}</div>
              </td>
              <td class="num tabular">
                <div class="spend-cell">
                  <span>${escapeHtml(formatUSD(p.cost))}</span>
                  <div class="inline-bar" style="width:64px"><div class="inline-bar-fill ${idx === 0 ? "is-top" : ""}" style="width:${shareW.toFixed(1)}%"></div></div>
                </div>
              </td>
              <td class="num tabular">${escapeHtml(formatInt(p.requests))}</td>
              <td class="num tabular">${escapeHtml(formatTokens(p.totalTokens))}</td>
              <td class="num tabular">${escapeHtml(formatPercent(p.cacheRate))}</td>
              <td class="num tabular">${p.failures > 0 ? `<span class="tag tag-danger">${escapeHtml(formatInt(p.failures))}</span>` : `<span class="cell-sub">0</span>`}</td>
            </tr>`;
        })
        .join("")
    : `<tr><td colspan="6" class="empty-row">NO PROVIDER DATA</td></tr>`;

  // 05 Right: Seats / Multi-Account Load Balance
  const providerTotals = new Map(providers.map((p) => [p.key, p.requests || 1]));
  const providerSeatCounts = new Map();
  for (const s of agg.seats) {
    providerSeatCounts.set(s.provider, (providerSeatCounts.get(s.provider) || 0) + 1);
  }
  const seats = agg.seats
    .map((s) => {
      const info = state.seatResolver.resolve(s.authIndex, "", s.provider);
      const provReqs = providerTotals.get(s.provider) || s.requests || 1;
      const multiSeat = (providerSeatCounts.get(s.provider) || 1) > 1;
      return {
        ...s,
        ...info,
        sharePct: (s.requests / provReqs) * 100,
        imbalanced: multiSeat && (s.requests / provReqs) >= 0.8,
      };
    })
    .sort((a, b) => b.requests - a.requests || b.cost - a.cost);

  $("seatCount").textContent = `${seats.length} SEATS USED`;
  $("seatsBody").innerHTML = seats.length
    ? seats
        .map((s) => {
          const isSel = state.feedFilter.authIndex === s.authIndex;
          const flags = [];
          if (s.disabled) flags.push(`<span class="tag">DISABLED</span>`);
          if (s.expired) flags.push(`<span class="tag tag-danger">EXPIRED</span>`);
          return `
            <tr class="is-clickable ${isSel ? "is-selected" : ""}" data-filter-seat="${escapeHtml(s.authIndex)}" title="${escapeHtml(s.fileName || s.authIndex)}">
              <td>
                <div class="cell-primary">${escapeHtml(s.label)} ${flags.join("")}</div>
                <div class="cell-sub">${escapeHtml(formatProviderName(s.provider))}${s.fileName ? ` · ${escapeHtml(s.fileName)}` : ""}</div>
              </td>
              <td class="num tabular">
                <div class="spend-cell">
                  <span>${escapeHtml(formatPercent(s.sharePct, 0))}</span>
                  <div class="inline-bar" style="width:54px"><div class="inline-bar-fill ${s.imbalanced ? "is-top" : ""}" style="width:${Math.min(100, s.sharePct).toFixed(0)}%"></div></div>
                </div>
              </td>
              <td class="num tabular">${escapeHtml(formatInt(s.requests))}</td>
              <td class="num tabular">${escapeHtml(formatUSD(s.cost))}</td>
              <td class="num tabular">${s.failures > 0 ? `<span class="tag tag-danger">${escapeHtml(formatInt(s.failures))}</span>` : `<span class="cell-sub">0</span>`}</td>
            </tr>`;
        })
        .join("")
    : `<tr><td colspan="5" class="empty-row">NO ACCOUNT ACTIVITY</td></tr>`;
}

function populateFilterOptions() {
  const agg = aggregateCube(state.cube);
  const provSel = $("providerSelect");
  const modSel = $("modelSelect");
  const curProv = state.feedFilter.provider;
  const curMod = state.feedFilter.model;

  const provs = [...agg.providers].sort((a, b) => b.requests - a.requests);
  provSel.innerHTML =
    `<option value="">ALL PROVIDERS</option>` +
    provs
      .map((p) => `<option value="${escapeHtml(p.key)}" ${p.key === curProv ? "selected" : ""}>${escapeHtml(formatProviderName(p.key))} (${formatInt(p.requests)})</option>`)
      .join("");

  const mods = [...agg.models].sort((a, b) => b.requests - a.requests);
  modSel.innerHTML =
    `<option value="">ALL MODELS</option>` +
    mods
      .map((m) => {
        const name = state.catalog.resolve(m.key, m.provider).displayName;
        return `<option value="${escapeHtml(m.key)}" ${m.key === curMod ? "selected" : ""}>${escapeHtml(name)} (${formatInt(m.requests)})</option>`;
      })
      .join("");
}

function renderActiveFilterChips() {
  const chips = [];
  if (state.feedFilter.authIndex) {
    const info = state.seatResolver.resolve(state.feedFilter.authIndex);
    chips.push(`<span class="filter-chip">SEAT: ${escapeHtml(info.label)} <button type="button" data-clear="authIndex" aria-label="Clear seat filter">×</button></span>`);
  }
  $("activeFilterChips").innerHTML = chips.join(" ");
}

function renderFeedRows() {
  renderActiveFilterChips();
  const tbody = $("feedBody");
  const items = state.events;

  $("feedMeta").textContent = `${formatInt(items.length)} SHOWN${state.hasMore ? "+" : ""}`;
  $("feedFooterMeta").textContent = state.hasMore
    ? `SHOWING ${formatInt(items.length)} MOST RECENT MATCHING REQUESTS`
    : `END OF MATCHING REQUESTS (${formatInt(items.length)})`;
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

      return `
        <tr class="is-clickable ${state.drawerEventId === ev.id ? "is-selected" : ""}" data-event-id="${escapeHtml(ev.id)}">
          <td class="mono tabular" style="white-space:nowrap" title="${escapeHtml(formatFullTimestamp(ev.timestamp_ms))}">
            <div>${escapeHtml(formatRelTime(ev.timestamp_ms))}</div>
            <div class="cell-sub">${escapeHtml(formatShortTimestamp(ev.timestamp_ms, "24h"))}</div>
          </td>
          <td>
            <div class="cell-primary">${escapeHtml(m.displayName)} ${tags.join("")}</div>
            <div class="cell-sub">${escapeHtml(formatProviderName(ev.provider || m.provider))}${m.mapped && ev.model !== m.displayName ? ` · ${escapeHtml(ev.model)}` : ""}</div>
          </td>
          <td>
            <div class="mono" style="font-size:11.5px;max-width:190px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${escapeHtml(seat.fileName || seat.authIndex)}">${escapeHtml(seat.label)}</div>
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
          <td class="num tabular">${ev.cost_usd != null ? escapeHtml(formatUSD(ev.cost_usd, { precise: true })) : "—"}</td>
          <td class="num">${statusTag}</td>
        </tr>`;
    })
    .join("");
}

// Request Detail Drawer
async function openDrawer(eventId) {
  state.drawerEventId = eventId;
  renderFeedRows();
  const backdrop = $("drawerBackdrop");
  backdrop.classList.add("is-open");
  backdrop.setAttribute("aria-hidden", "false");
  $("drawerIdLabel").textContent = `#${eventId}`;
  $("drawerTitle").textContent = "Loading request...";
  $("drawerBody").innerHTML = `<div class="section-meta">FETCHING REQUEST RECORD...</div>`;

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
  state.drawerEventId = null;
  const backdrop = $("drawerBackdrop");
  backdrop.classList.remove("is-open");
  backdrop.setAttribute("aria-hidden", "true");
  renderFeedRows();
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

  const cacheRead = tok.cache_read || 0;
  const cacheWrite = tok.cache_creation || 0;
  const uncachedIn = Math.max(0, (tok.input || 0) - cacheRead - cacheWrite);
  const reasoning = tok.reasoning || 0;
  const visibleOut = Math.max(0, (tok.output || 0) - reasoning);
  const tps = ev.latency_ms > 0 && tok.output > 0 ? (tok.output / (ev.latency_ms / 1000)) : 0;

  let html = "";

  // Failure callout first if request failed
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

  // Overview KV grid
  const statusVal = ev.failed ? `FAILED (${ev.fail_status_code || "ERR"})` : "OK";
  const servedNote = ev.model_substituted && ev.response_model ? `${ev.response_model} (SUBSTITUTED)` : (ev.response_model || ev.model || "—");
  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">01</span> OVERVIEW</div>
      <div class="kv-grid tabular">
        <div class="kv-item"><span class="kv-label">STATUS</span><span class="kv-val" style="${ev.failed ? "color:var(--danger)" : ""}">${escapeHtml(statusVal)}</span></div>
        <div class="kv-item"><span class="kv-label">TIMESTAMP</span><span class="kv-val">${escapeHtml(formatFullTimestamp(ev.timestamp_ms))}</span></div>
        <div class="kv-item"><span class="kv-label">PROVIDER</span><span class="kv-val">${escapeHtml(formatProviderName(ev.provider))}</span></div>
        <div class="kv-item"><span class="kv-label">SEAT / ACCOUNT</span><span class="kv-val" title="${escapeHtml(seat.fileName || seat.authIndex)}">${escapeHtml(seat.label)}</span></div>
        <div class="kv-item"><span class="kv-label">SERVED MODEL</span><span class="kv-val" title="${escapeHtml(servedNote)}">${escapeHtml(servedNote)}</span></div>
        <div class="kv-item"><span class="kv-label">ENDPOINT</span><span class="kv-val">${escapeHtml(ev.endpoint || "—")}${ev.stream ? " · SSE" : ""}</span></div>
        <div class="kv-item"><span class="kv-label">TTFT / TOTAL</span><span class="kv-val">${escapeHtml(formatMs(ev.ttft_ms))} / ${escapeHtml(formatMs(ev.latency_ms))}</span></div>
        <div class="kv-item"><span class="kv-label">THROUGHPUT</span><span class="kv-val">${tps > 0 ? `${escapeHtml(formatTps(tps))} TOK/S` : "—"}</span></div>
        <div class="kv-item"><span class="kv-label">REASONING EFFORT</span><span class="kv-val">${escapeHtml((ev.reasoning_effort || "—").toUpperCase())}</span></div>
        <div class="kv-item"><span class="kv-label">SERVICE TIER</span><span class="kv-val">${escapeHtml((ev.resolved_service_tier || ev.service_tier || "default").toUpperCase())}</span></div>
      </div>
    </div>`;

  // Token breakdown table
  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">02</span> TOKENS</div>
      <div class="panel">
        <table class="data-table">
          <tbody>
            <tr><td>Uncached Input</td><td class="num mono tabular">${escapeHtml(formatInt(uncachedIn))}</td></tr>
            <tr><td>Cache Read</td><td class="num mono tabular" style="color:var(--accent)">${escapeHtml(formatInt(cacheRead))}</td></tr>
            <tr><td>Cache Write</td><td class="num mono tabular">${escapeHtml(formatInt(cacheWrite))}</td></tr>
            <tr><td>Output (Visible)</td><td class="num mono tabular">${escapeHtml(formatInt(visibleOut))}</td></tr>
            <tr><td>Reasoning / Thinking</td><td class="num mono tabular">${escapeHtml(formatInt(reasoning))}</td></tr>
            <tr><td><strong>Total</strong></td><td class="num mono tabular"><strong>${escapeHtml(formatInt(tok.total || 0))}</strong></td></tr>
          </tbody>
        </table>
      </div>
    </div>`;

  // Itemized Cost Breakdown
  const buckets = cb && cb.quote && Array.isArray(cb.quote.buckets) ? cb.quote.buckets : [];
  html += `
    <div class="drawer-section">
      <div class="eyebrow"><span class="eyebrow-idx">03</span> API-EQUIVALENT COST · ${escapeHtml(formatUSD(ev.cost_usd || 0, { precise: true }))}</div>
      <div class="panel">
        ${
          buckets.length
            ? `<table class="data-table">
                <thead><tr><th>BUCKET</th><th class="num">TOKENS</th><th class="num">RATE / 1M</th><th class="num">COST</th></tr></thead>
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
            : `<div style="padding:12px 14px" class="section-meta">${escapeHtml(cb && cb.status ? `PRICING STATUS: ${cb.status.toUpperCase()}` : "NO ITEMIZED PRICE BOOK ENTRY FOR THIS MODEL")}</div>`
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

  // Chart metric switcher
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

  // Refresh / Retry buttons
  $("refreshBtn").addEventListener("click", () => {
    loadContext();
    loadAll();
  });
  $("startingRetryBtn").addEventListener("click", () => {
    stopStartingRetry();
    loadContext();
    loadAll();
  });
  $("emptyRefreshBtn").addEventListener("click", () => {
    loadContext();
    loadAll();
  });
  $("errorRetryBtn").addEventListener("click", () => {
    loadContext();
    loadAll();
  });
  $("softNoticeRetry").addEventListener("click", () => {
    loadAll();
  });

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
    renderModelsAndSplit();
  });

  // Cross-filtering from Models, Providers, Seats
  $("modelsBody").addEventListener("click", (e) => {
    const tr = e.target.closest("tr[data-filter-model]");
    if (!tr) return;
    const val = tr.getAttribute("data-filter-model");
    state.feedFilter.model = state.feedFilter.model === val ? "" : val;
    $("modelSelect").value = state.feedFilter.model;
    renderModelsAndSplit();
    loadEvents({ reset: true });
    $("secFeed").scrollIntoView({ behavior: "smooth", block: "nearest" });
  });

  $("providersBody").addEventListener("click", (e) => {
    const tr = e.target.closest("tr[data-filter-provider]");
    if (!tr) return;
    const val = tr.getAttribute("data-filter-provider");
    state.feedFilter.provider = state.feedFilter.provider === val ? "" : val;
    $("providerSelect").value = state.feedFilter.provider;
    renderModelsAndSplit();
    loadEvents({ reset: true });
  });

  $("seatsBody").addEventListener("click", (e) => {
    const tr = e.target.closest("tr[data-filter-seat]");
    if (!tr) return;
    const val = tr.getAttribute("data-filter-seat");
    state.feedFilter.authIndex = state.feedFilter.authIndex === val ? "" : val;
    renderModelsAndSplit();
    loadEvents({ reset: true });
  });

  $("activeFilterChips").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-clear]");
    if (!btn) return;
    const field = btn.getAttribute("data-clear");
    state.feedFilter[field] = "";
    renderModelsAndSplit();
    loadEvents({ reset: true });
  });

  // Feed filters
  $("statusFilter").addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-result]");
    if (!btn) return;
    state.feedFilter.result = btn.getAttribute("data-result");
    $("statusFilter").querySelectorAll("button").forEach((b) => {
      b.classList.toggle("is-active", b.getAttribute("data-result") === state.feedFilter.result);
    });
    loadEvents({ reset: true });
  });

  $("providerSelect").addEventListener("change", (e) => {
    state.feedFilter.provider = e.target.value;
    renderModelsAndSplit();
    loadEvents({ reset: true });
  });

  $("modelSelect").addEventListener("change", (e) => {
    state.feedFilter.model = e.target.value;
    renderModelsAndSplit();
    loadEvents({ reset: true });
  });

  $("searchInput").addEventListener("input", (e) => {
    state.feedFilter.q = e.target.value;
    if (searchDebounce) clearTimeout(searchDebounce);
    searchDebounce = setTimeout(() => loadEvents({ reset: true }), 220);
  });

  $("loadMoreBtn").addEventListener("click", () => loadEvents({ reset: false }));

  // Feed row -> Drawer
  $("feedBody").addEventListener("click", (e) => {
    const tr = e.target.closest("tr[data-event-id]");
    if (!tr) return;
    const id = Number(tr.getAttribute("data-event-id"));
    if (Number.isFinite(id)) openDrawer(id);
  });

  // Drawer close
  $("drawerCloseBtn").addEventListener("click", closeDrawer);
  $("drawerBackdrop").addEventListener("click", (e) => {
    if (e.target === $("drawerBackdrop")) closeDrawer();
  });

  // Keyboard shortcuts
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && state.drawerEventId != null) {
      closeDrawer();
      return;
    }
    const tag = (e.target && e.target.tagName) || "";
    if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA" || e.metaKey || e.ctrlKey || e.altKey) {
      return;
    }
    if (e.key === "1") setPreset("24h");
    else if (e.key === "2") setPreset("7d");
    else if (e.key === "3") setPreset("30d");
    else if (e.key === "r" || e.key === "R") {
      loadContext();
      loadAll();
    }
  });

  document.addEventListener("visibilitychange", () => {
    if (!document.hidden && state.engineState === "ready") {
      loadTail();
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
  loadAll();
}

function init() {
  chart = new ActivityChart($("activityChart"), $("chartReadout"));
  wireEvents();
  loadContext();
  loadAll();

  pollTimer = setInterval(() => {
    if (!document.hidden && state.engineState === "ready") {
      loadTail();
    }
  }, POLL_MS);

  contextTimer = setInterval(() => {
    if (!document.hidden) loadContext();
  }, CONTEXT_POLL_MS);

  clockTimer = setInterval(updateClock, 5000);
}

init();
