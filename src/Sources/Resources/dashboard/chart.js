// Compact hand-rolled SVG activity chart in Factory dark style.
// Modes: "spend" (Estimated API value $) and "requests" (with failure ticks).

import {
  formatUSD,
  formatTokens,
  formatInt,
  formatShortTimestamp,
  escapeHtml,
} from "./format.js";

const SVG_NS = "http://www.w3.org/2000/svg";

function el(tag, attrs = {}, text = null) {
  const node = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v != null) node.setAttribute(k, String(v));
  }
  if (text != null) node.textContent = text;
  return node;
}

function niceMax(val) {
  if (!Number.isFinite(val) || val <= 0) return 1;
  const exp = Math.pow(10, Math.floor(Math.log10(val)));
  const frac = val / exp;
  let nice;
  if (frac <= 1) nice = 1;
  else if (frac <= 1.5) nice = 1.5;
  else if (frac <= 2) nice = 2;
  else if (frac <= 2.5) nice = 2.5;
  else if (frac <= 5) nice = 5;
  else nice = 10;
  return nice * exp;
}

export class ActivityChart {
  constructor(svgEl, readoutEl) {
    this.svg = svgEl;
    this.readout = readoutEl;
    this.series = [];
    this.metric = "spend";
    this.preset = "7d";
    this.allUnpriced = false;
    this.hoverIdx = -1;

    this._onPointerMove = this._onPointerMove.bind(this);
    this._onPointerLeave = this._onPointerLeave.bind(this);
    this.svg.addEventListener("pointermove", this._onPointerMove);
    this.svg.addEventListener("pointerleave", this._onPointerLeave);

    this._ro = new ResizeObserver(() => this.render());
    this._ro.observe(this.svg.parentElement);
  }

  setData(series, preset, { allUnpriced = false } = {}) {
    this.series = Array.isArray(series) ? series : [];
    this.preset = preset || "7d";
    this.allUnpriced = Boolean(allUnpriced);
    this.hoverIdx = -1;
    this.render();
  }

  setMetric(metric) {
    this.metric = metric === "requests" ? "requests" : "spend";
    this.hoverIdx = -1;
    this.render();
  }

  _valueOf(point) {
    if (!point) return 0;
    return this.metric === "requests" ? (point.v || 0) : (point.cost_nanos || 0) / 1e9;
  }

  _formatY(val) {
    if (this.metric === "requests") return formatInt(val);
    if (val === 0) return "$0";
    if (Math.abs(val - Math.round(val)) < 1e-6) return `$${Math.round(val)}`;
    return val >= 10 ? `$${Math.round(val)}` : `$${val.toFixed(val < 1 ? 2 : 1)}`;
  }

  _renderReadout(idx) {
    if (!this.readout) return;
    if (idx < 0 || idx >= this.series.length) {
      if (!this.series.length) {
        this.readout.innerHTML = "";
        return;
      }
      if (this.metric === "spend" && this.allUnpriced) {
        this.readout.innerHTML = `<span class="section-meta">UNPRICED MODELS IN THIS WINDOW</span>`;
        return;
      }
      const peak = this.series.reduce((m, p) => Math.max(m, this._valueOf(p) || 0), 0);
      const totalVal = this.series.reduce((s, p) => s + (this._valueOf(p) || 0), 0);
      if (this.metric === "requests") {
        this.readout.innerHTML =
          `<span>PEAK <strong>${escapeHtml(formatInt(peak))}</strong></span>` +
          `<span>TOTAL <strong>${escapeHtml(formatInt(totalVal))}</strong></span>`;
      } else {
        this.readout.innerHTML =
          `<span>PEAK <strong class="r-accent">${escapeHtml(formatUSD(peak))}</strong></span>` +
          `<span>WINDOW <strong>${escapeHtml(formatUSD(totalVal))}</strong></span>`;
      }
      return;
    }

    const p = this.series[idx];
    const ts = formatShortTimestamp(p.t, this.preset);
    const spendVal = (p.cost_nanos || 0) / 1e9;
    const spend = this.allUnpriced && spendVal === 0 ? "Unpriced" : formatUSD(spendVal, { precise: true });
    const reqs = formatInt(p.v || 0);
    const fails = p.f || 0;
    const toks = formatTokens(p.tokens || 0);

    this.readout.innerHTML =
      `<span><strong>${escapeHtml(ts)}</strong></span>` +
      `<span>EST. VALUE <strong class="${this.metric === "spend" ? "r-accent" : ""}">${escapeHtml(spend)}</strong></span>` +
      `<span>REQS <strong class="${this.metric === "requests" ? "r-accent" : ""}">${escapeHtml(reqs)}</strong>` +
      (fails > 0 ? ` <span class="r-err">(${escapeHtml(formatInt(fails))} ERR)</span>` : "") +
      `</span>` +
      `<span>TOKENS <strong>${escapeHtml(toks)}</strong></span>`;
  }

  _onPointerMove(ev) {
    if (!this.series.length || !this._layout) return;
    const rect = this.svg.getBoundingClientRect();
    const x = ev.clientX - rect.left;
    const { padL, plotW } = this._layout;
    const rel = Math.max(0, Math.min(plotW - 0.001, x - padL));
    const idx = Math.floor((rel / plotW) * this.series.length);
    if (idx !== this.hoverIdx) {
      this.hoverIdx = idx;
      this._updateHover();
    }
  }

  _onPointerLeave() {
    if (this.hoverIdx !== -1) {
      this.hoverIdx = -1;
      this._updateHover();
    }
  }

  _updateHover() {
    this._renderReadout(this.hoverIdx);
    const hoverLine = this.svg.querySelector("[data-hover-line]");
    const bars = this.svg.querySelectorAll("[data-bar-idx]");

    bars.forEach((b) => {
      const i = Number(b.getAttribute("data-bar-idx"));
      if (this.hoverIdx === -1) {
        b.setAttribute("fill", b.getAttribute("data-base-fill"));
      } else if (i === this.hoverIdx) {
        b.setAttribute("fill", "#EF6F2E");
      } else {
        b.setAttribute("fill", "rgba(238, 238, 238, 0.22)");
      }
    });

    if (this.hoverIdx < 0 || !this._layout) {
      if (hoverLine) hoverLine.setAttribute("opacity", "0");
      return;
    }

    const { padL, plotW } = this._layout;
    const step = plotW / this.series.length;
    const cx = padL + (this.hoverIdx + 0.5) * step;

    if (hoverLine) {
      hoverLine.setAttribute("x1", cx.toFixed(1));
      hoverLine.setAttribute("x2", cx.toFixed(1));
      hoverLine.setAttribute("opacity", "1");
    }
  }

  render() {
    const rect = this.svg.parentElement.getBoundingClientRect();
    const width = Math.max(320, Math.floor(rect.width - 28));
    const height = Math.max(132, Math.floor(rect.height - 20));
    this.svg.setAttribute("viewBox", `0 0 ${width} ${height}`);
    this.svg.innerHTML = "";

    const padL = 48;
    const padR = 10;
    const padT = 8;
    const padB = 22;
    const plotW = Math.max(40, width - padL - padR);
    const plotH = Math.max(40, height - padT - padB);

    const data = this.series;
    if (!data.length) {
      this._layout = null;
      this._renderReadout(-1);
      return;
    }

    const rawMax = data.reduce((m, p) => Math.max(m, this._valueOf(p) || 0), 0);
    const maxVal = niceMax(rawMax);
    this._layout = { padL, padT, plotW, plotH, maxVal };

    // Horizontal hairline gridlines + Y labels
    const ticks = 3;
    for (let i = 0; i <= ticks; i++) {
      const frac = i / ticks;
      const y = padT + plotH - frac * plotH;
      const val = maxVal * frac;

      this.svg.appendChild(
        el("line", {
          x1: padL,
          x2: padL + plotW,
          y1: y.toFixed(1),
          y2: y.toFixed(1),
          stroke: i === 0 ? "rgba(255,255,255,0.14)" : "rgba(180,179,176,0.08)",
          "stroke-width": 1,
        })
      );

      this.svg.appendChild(
        el(
          "text",
          {
            x: padL - 8,
            y: (y + 3).toFixed(1),
            "text-anchor": "end",
            fill: "rgba(255,255,255,0.36)",
            "font-family": "var(--font-mono)",
            "font-size": "10",
          },
          this._formatY(val)
        )
      );
    }

    const step = plotW / data.length;
    const gap = step > 10 ? 3 : step > 5 ? 2 : 1;
    const barW = Math.max(2, step - gap);
    const baseFill = this.metric === "spend" ? "#EE6018" : "#D4D4D4";

    for (let i = 0; i < data.length; i++) {
      const p = data[i];
      const val = this._valueOf(p) || 0;
      const x = padL + i * step + (step - barW) / 2;
      const h = val > 0 ? Math.max(2, (val / maxVal) * plotH) : 0;
      const y = padT + plotH - h;

      if (h > 0) {
        this.svg.appendChild(
          el("rect", {
            x: x.toFixed(1),
            y: y.toFixed(1),
            width: barW.toFixed(1),
            height: h.toFixed(1),
            rx: 1,
            fill: baseFill,
            "data-bar-idx": i,
            "data-base-fill": baseFill,
          })
        );
      }

      if (this.metric === "requests" && p.f > 0) {
        const fh = Math.max(2, (p.f / maxVal) * plotH);
        this.svg.appendChild(
          el("rect", {
            x: x.toFixed(1),
            y: (padT + plotH - fh).toFixed(1),
            width: barW.toFixed(1),
            height: fh.toFixed(1),
            fill: "#EF4444",
          })
        );
      }
    }

    // X-axis tick labels (evenly spaced, preventing right-edge collision)
    const maxLabels = Math.min(data.length, Math.max(3, Math.floor(plotW / 118)));
    const labelStep = Math.max(1, Math.ceil((data.length - 1) / Math.max(1, maxLabels - 1)));
    const indices = [];
    for (let i = 0; i < data.length; i += labelStep) indices.push(i);
    const lastIdx = data.length - 1;
    if (indices.length && indices[indices.length - 1] !== lastIdx) {
      if (lastIdx - indices[indices.length - 1] < Math.max(1, labelStep * 0.65)) {
        indices[indices.length - 1] = lastIdx;
      } else {
        indices.push(lastIdx);
      }
    }

    for (const i of new Set(indices)) {
      const x = padL + (i + 0.5) * step;
      const anchor = i === 0 ? "start" : i === lastIdx ? "end" : "middle";
      this.svg.appendChild(
        el(
          "text",
          {
            x: (i === 0 ? padL : i === lastIdx ? padL + plotW : x).toFixed(1),
            y: (padT + plotH + 15).toFixed(1),
            "text-anchor": anchor,
            fill: "rgba(255,255,255,0.36)",
            "font-family": "var(--font-mono)",
            "font-size": "10",
          },
          formatShortTimestamp(data[i].t, this.preset)
        )
      );
    }

    this.svg.appendChild(
      el("line", {
        x1: 0,
        x2: 0,
        y1: padT,
        y2: padT + plotH,
        stroke: "rgba(255,255,255,0.28)",
        "stroke-width": 1,
        "stroke-dasharray": "2,2",
        opacity: 0,
        "data-hover-line": "1",
      })
    );

    this._renderReadout(this.hoverIdx);
  }
}
