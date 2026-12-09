// Pure formatting, catalog mapping, seat resolution, and cube aggregation.

export function escapeHtml(str) {
  if (str == null) return "";
  return String(str)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

export function formatUSD(usd, { precise = false } = {}) {
  const n = Number(usd);
  if (!Number.isFinite(n)) return "—";
  const abs = Math.abs(n);
  if (abs === 0) return "$0.00";
  if (precise || abs < 0.01) {
    if (abs < 0.0001) return `$${n.toFixed(5)}`;
    if (abs < 0.01) return `$${n.toFixed(4)}`;
    if (abs < 1) return `$${n.toFixed(3)}`;
  }
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(n);
}

export function formatTokens(count) {
  const n = Number(count);
  if (!Number.isFinite(n)) return "—";
  const abs = Math.abs(n);
  if (abs >= 1_000_000_000) return `${(n / 1_000_000_000).toFixed(2)}B`;
  if (abs >= 1_000_000) return `${(n / 1_000_000).toFixed(abs >= 100_000_000 ? 0 : 1)}M`;
  if (abs >= 1_000) return `${(n / 1_000).toFixed(abs >= 100_000 ? 0 : 1)}K`;
  return String(Math.round(n));
}

export function formatInt(count) {
  const n = Number(count);
  if (!Number.isFinite(n)) return "—";
  return new Intl.NumberFormat("en-US").format(Math.round(n));
}

export function formatPercent(pct, decimals = 1) {
  const n = Number(pct);
  if (!Number.isFinite(n)) return "—";
  return `${n.toFixed(decimals)}%`;
}

export function formatMs(ms) {
  const n = Number(ms);
  if (!Number.isFinite(n) || n <= 0) return "—";
  if (n < 1000) return `${Math.round(n)}ms`;
  if (n < 60_000) return `${(n / 1000).toFixed(n >= 10_000 ? 1 : 2)}s`;
  const mins = Math.floor(n / 60_000);
  const secs = Math.round((n % 60_000) / 1000);
  return `${mins}m ${secs}s`;
}

export function formatTps(tps) {
  const n = Number(tps);
  if (!Number.isFinite(n) || n <= 0) return "—";
  return `${Math.round(n)}`;
}

export function formatDelta(current, previous) {
  const curr = Number(current);
  const prev = Number(previous);
  if (!Number.isFinite(curr) || !Number.isFinite(prev) || prev <= 0) {
    return { text: "", dir: "flat" };
  }
  const pct = ((curr - prev) / prev) * 100;
  if (!Number.isFinite(pct)) return { text: "", dir: "flat" };
  const sign = pct > 0 ? "+" : "";
  const rounded = Math.abs(pct) >= 100 ? pct.toFixed(0) : pct.toFixed(1);
  return {
    text: `${sign}${rounded}%`,
    dir: pct > 0.5 ? "up" : pct < -0.5 ? "down" : "flat",
  };
}

export function formatCountdown(seconds) {
  const s = Number(seconds);
  if (!Number.isFinite(s) || s < 0) return "";
  if (s < 60) return "<1M";
  const days = Math.floor(s / 86400);
  const hrs = Math.floor((s % 86400) / 3600);
  const mins = Math.floor((s % 3600) / 60);
  if (days > 0) return `${days}D ${hrs}H`;
  if (hrs > 0) return `${hrs}H ${mins}M`;
  return `${mins}M`;
}

export function formatRelTime(ms, nowMs = Date.now()) {
  const diff = Math.max(0, Math.floor((nowMs - Number(ms)) / 1000));
  if (!Number.isFinite(diff)) return "—";
  if (diff < 5) return "JUST NOW";
  if (diff < 60) return `${diff}S AGO`;
  if (diff < 3600) return `${Math.floor(diff / 60)}M AGO`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}H AGO`;
  return `${Math.floor(diff / 86400)}D AGO`;
}

export function formatShortTimestamp(ms, preset) {
  const d = new Date(Number(ms));
  if (Number.isNaN(d.getTime())) return "—";
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  const mon = d.toLocaleString("en-US", { month: "short" }).toUpperCase();
  const day = d.getDate();
  if (preset === "24h") return `${hh}:${mm}`;
  if (preset === "30d") return `${mon} ${day}`;
  return `${mon} ${day} ${hh}:00`;
}

export function formatFullTimestamp(ms) {
  const d = new Date(Number(ms));
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleString("en-US", {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  });
}

export function formatProviderName(provider) {
  if (!provider) return "UNKNOWN";
  const key = String(provider).toLowerCase();
  const map = {
    claude: "CLAUDE",
    codex: "CODEX",
    antigravity: "ANTIGRAVITY",
    grok: "GROK",
    xai: "GROK",
    mistral: "MISTRAL",
    copilot: "COPILOT",
    gemini: "GEMINI",
    openai: "OPENAI",
    deepseek: "DEEPSEEK",
    kimi: "KIMI",
  };
  if (map[key]) return map[key];
  if (key.startsWith("openai-compatible-")) {
    return key.slice("openai-compatible-".length).toUpperCase();
  }
  return key.toUpperCase();
}

export function isEventUnpriced(ev) {
  if (!ev) return true;
  if (ev.pricing_status && ev.pricing_status !== "priced") return true;
  if (ev.cost_usd == null) return true;
  return false;
}

export function formatTokenCompositionTooltip(item) {
  if (!item) return "";
  const cacheRead = Math.max(0, item.cacheRead || 0);
  const cacheWrite = Math.max(0, item.cacheCreation || 0);
  const uncachedIn = Math.max(0, (item.input || 0) - cacheRead - cacheWrite);
  const reasoning = Math.max(0, item.reasoning || 0);
  const visibleOut = Math.max(0, (item.output || 0) - reasoning);
  return [
    `Tokens: ${formatInt(item.totalTokens || 0)}`,
    `Uncached in: ${formatTokens(uncachedIn)}`,
    `Cache read: ${formatTokens(cacheRead)}`,
    `Cache write: ${formatTokens(cacheWrite)}`,
    `Output: ${formatTokens(visibleOut)}`,
    `Reasoning: ${formatTokens(reasoning)}`,
  ].join(" · ");
}

// Build lookup table from context.json models array.
export function buildModelCatalog(models = []) {
  const exact = new Map();
  const normalized = new Map();

  const norm = (id) =>
    String(id || "")
      .toLowerCase()
      .replaceAll(".", "-")
      .replace(/-(xhigh|high|medium|low|thinking)$/, "");

  for (const m of models) {
    if (!m || !m.id) continue;
    const rawName = String(m.name || m.id);
    const shortName = rawName.replace(/^DroidProxy:\s*/i, "");
    const entry = {
      id: m.id,
      fullName: rawName,
      displayName: shortName,
      provider: m.provider || "",
    };
    exact.set(m.id.toLowerCase(), entry);
    const n = norm(m.id);
    if (!normalized.has(n)) normalized.set(n, entry);
  }

  return {
    resolve(rawId, fallbackProvider = "") {
      if (!rawId) {
        return {
          rawId: "",
          displayName: "Unknown model",
          fullName: "Unknown model",
          provider: fallbackProvider,
          mapped: false,
        };
      }
      const key = String(rawId).toLowerCase();
      const hit = exact.get(key) || normalized.get(norm(rawId));
      if (hit) {
        return {
          rawId,
          displayName: hit.displayName,
          fullName: hit.fullName,
          provider: hit.provider || fallbackProvider,
          mapped: true,
        };
      }
      return {
        rawId,
        displayName: rawId,
        fullName: rawId,
        provider: fallbackProvider,
        mapped: false,
      };
    },
  };
}

// Merge OMC identity-directory credentials with DroidProxy context.json accounts.
export function buildSeatResolver(identityDir, contextAccounts = []) {
  const byAuthIndex = new Map();
  const byFileName = new Map();
  const byEmail = new Map();

  for (const acc of contextAccounts || []) {
    if (!acc) continue;
    if (acc.id) byFileName.set(String(acc.id).toLowerCase(), acc);
    if (acc.email) {
      const k = `${String(acc.provider || "").toLowerCase()}:${String(acc.email).toLowerCase()}`;
      byEmail.set(k, acc);
    }
  }

  const creds = [
    ...((identityDir && identityDir.archived_credentials) || []),
    ...((identityDir && identityDir.credentials) || []),
  ];
  for (const c of creds) {
    if (!c || !c.auth_index) continue;
    const file = c.name || c.file_name || "";
    const ctxMatch =
      (file && byFileName.get(String(file).toLowerCase())) ||
      (c.email && byEmail.get(`${String(c.provider || c.provider_key || "").toLowerCase()}:${String(c.email).toLowerCase()}`));

    const label =
      (ctxMatch && (ctxMatch.label || ctxMatch.email)) ||
      c.email ||
      c.display_name ||
      file.replace(/\.json$/i, "") ||
      c.auth_index;

    byAuthIndex.set(c.auth_index, {
      authIndex: c.auth_index,
      label,
      email: (ctxMatch && ctxMatch.email) || c.email || null,
      fileName: file || null,
      provider: (ctxMatch && ctxMatch.provider) || c.provider || c.provider_key || "",
      disabled: Boolean((ctxMatch && ctxMatch.disabled) || c.disabled),
      expired: Boolean(ctxMatch && ctxMatch.expired),
    });
  }

  return {
    resolve(authIndex, resourceName = "", provider = "") {
      if (authIndex && byAuthIndex.has(authIndex)) {
        return byAuthIndex.get(authIndex);
      }
      if (resourceName) {
        const match = byFileName.get(String(resourceName).toLowerCase());
        if (match) {
          return {
            authIndex: authIndex || match.id,
            label: match.label || match.email || match.id,
            email: match.email || null,
            fileName: resourceName,
            provider: match.provider || provider,
            disabled: Boolean(match.disabled),
            expired: Boolean(match.expired),
          };
        }
        return {
          authIndex: authIndex || resourceName,
          label: String(resourceName).replace(/\.json$/i, ""),
          email: null,
          fileName: resourceName,
          provider,
          disabled: false,
          expired: false,
        };
      }
      return {
        authIndex: authIndex || "default",
        label: authIndex || "API Key",
        email: null,
        fileName: null,
        provider,
        disabled: false,
        expired: false,
      };
    },
  };
}

// Aggregate insights/cube rows into per-model, per-provider, and per-seat tables.
export function aggregateCube(cube) {
  if (!cube || !Array.isArray(cube.rows) || !Array.isArray(cube.columns)) {
    return { models: [], providers: [], seats: [] };
  }
  const col = Object.fromEntries(cube.columns.map((name, idx) => [name, idx]));
  const dims = cube.dims || {};
  const dimModels = dims.models || [];
  const dimProviders = dims.providers || [];
  const dimCreds = dims.credentials || [];

  const modelsMap = new Map();
  const providersMap = new Map();
  const seatsMap = new Map();

  const blank = (key) => ({
    key,
    requests: 0,
    failures: 0,
    input: 0,
    output: 0,
    reasoning: 0,
    cacheRead: 0,
    cacheCreation: 0,
    totalTokens: 0,
    latencySum: 0,
    ttftSum: 0,
    ttftCount: 0,
    costNanos: 0,
    pricedRequests: 0,
    peakTpsMilli: 0,
    provider: "",
  });

  const add = (map, key, row, provider) => {
    let acc = map.get(key);
    if (!acc) {
      acc = blank(key);
      acc.provider = provider || "";
      map.set(key, acc);
    } else if (!acc.provider && provider) {
      acc.provider = provider;
    }
    acc.requests += row[col.requests] || 0;
    acc.failures += row[col.failures] || 0;
    acc.input += row[col.input_tokens] || 0;
    acc.output += row[col.output_tokens] || 0;
    acc.reasoning += row[col.reasoning_tokens] || 0;
    acc.cacheRead += row[col.cache_read_tokens] || 0;
    acc.cacheCreation += row[col.cache_creation_tokens] || 0;
    acc.totalTokens += row[col.total_tokens] || 0;
    acc.latencySum += row[col.latency_sum_ms] || 0;
    acc.ttftSum += row[col.ttft_sum_ms] || 0;
    acc.ttftCount += row[col.ttft_count] || 0;
    acc.costNanos += row[col.cost_nanos] || 0;
    const priced =
      (col.costed_requests != null ? row[col.costed_requests] : null) ??
      (col.priced_requests != null ? row[col.priced_requests] : null) ??
      0;
    acc.pricedRequests += priced || 0;
    const peak = row[col.peak_tps_milli] || 0;
    if (peak > acc.peakTpsMilli) acc.peakTpsMilli = peak;
  };

  for (const row of cube.rows) {
    const modelId = dimModels[row[col.model]] || "unknown";
    const providerId = dimProviders[row[col.provider]] || "unknown";
    const credObj = dimCreds[row[col.credential]];
    const authIndex = (credObj && credObj.auth_index) || "";

    add(modelsMap, `${providerId}::${modelId}`, row, providerId);
    modelsMap.get(`${providerId}::${modelId}`).modelId = modelId;
    add(providersMap, providerId, row, providerId);
    if (authIndex) {
      add(seatsMap, `${providerId}::${authIndex}`, row, providerId);
      seatsMap.get(`${providerId}::${authIndex}`).authIndex = authIndex;
    }
  }

  const finalize = (item) => ({
    ...item,
    cost: item.costNanos / 1e9,
    unpriced: item.requests > 0 && item.pricedRequests === 0,
    partialPricing: item.pricedRequests > 0 && item.pricedRequests < item.requests,
    cacheRate: item.input > 0 ? (item.cacheRead / item.input) * 100 : 0,
    errorRate: item.requests > 0 ? (item.failures / item.requests) * 100 : 0,
    avgLatencyMs: item.requests > 0 ? item.latencySum / item.requests : 0,
    avgTtftMs: item.ttftCount > 0 ? item.ttftSum / item.ttftCount : 0,
    peakTps: item.peakTpsMilli / 1000,
  });

  return {
    models: [...modelsMap.values()].map(finalize),
    providers: [...providersMap.values()].map(finalize),
    seats: [...seatsMap.values()].map(finalize),
  };
}
