/**
 * Host half of dsh-plugin-quota.
 *
 * Kimi For Coding, OpenCode, and OpenCode Go report subscription allowance on
 * endpoints that either do not send CORS headers or must never see a key held
 * by a browser, so this half exposes one same-origin proxy:
 *
 *   GET /api/dsh-plugin-quota/query?provider=kimi-coding
 *   GET /api/dsh-plugin-quota/query?provider=opencode
 *   GET /api/dsh-plugin-quota/query?provider=opencode-go
 *   GET /api/dsh-plugin-quota/query?provider=deepseek
 *   GET /api/dsh-plugin-quota/query?provider=<vendor>&baseUrl=...&path=...&kind=...
 *   GET /api/dsh-plugin-quota/providers
 *
 * Credentials resolve per request through ctx.credentials, so secrets stay in
 * DSH's credential store and are never returned to the browser.
 *
 * Adding another provider is one entry in PROVIDERS plus a parse function; the
 * client only cares about the two result kinds ("usage" and "balance").
 */

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const CACHE_MS = 30 * 1000;
const cache = new Map();

/* ============================================================
 * Provider table
 * ============================================================ */

const PROVIDERS = {
  "kimi-coding": {
    label: "Kimi For Coding",
    kind: "usage",
    credentialRefs: ["KIMI_API_KEY", "KIMI_CODE_API_KEY"],
    url: "https://api.kimi.com/coding/v1/usages",
    missingCredential: "未配置 KIMI_API_KEY，也没有可用的 Kimi Code CLI 登录；可在 DSH 凭据、环境变量或本插件设置里填写 Kimi Code API Key",
    cliCredential: kimiCliCredential,
    parse: parseKimiPayload,
  },
  opencode: {
    label: "OpenCode",
    kind: "usage",
    credentialRefs: ["OPENCODE_ZEN_API_KEY", "OPENCODE_API_KEY"],
    url: "https://opencode.ai/console/api/policies/current-budgets",
    orgHeader: "x-org-id",
    missingCredential: "未配置 OPENCODE_API_KEY，也没有 OpenCode CLI 登录；可在 DSH 凭据或本插件设置里填写 Key",
    cliCredential: () => opencodeCliCredential("opencode"),
    parse: parseOpenCodeBudgetsPayload,
  },
  "opencode-go": {
    label: "OpenCode Go",
    kind: "usage",
    credentialRefs: ["OPENCODE_GO_API_KEY", "OPENCODE_API_KEY"],
    url: "https://opencode.ai/zen/go/v1/usage",
    orgHeader: "x-opencode-org-id",
    missingCredential: "未配置 OPENCODE_API_KEY，也没有 OpenCode CLI 登录；可在 DSH 凭据或本插件设置里填写 Key",
    cliCredential: () => opencodeCliCredential("opencode-go"),
    parse: parseOpenCodeGoPayload,
  },
  deepseek: {
    label: "DeepSeek",
    kind: "balance",
    credentialRefs: ["DEEPSEEK_API_KEY"],
    url: "https://api.deepseek.com/user/balance",
    missingCredential: "未配置 DEEPSEEK_API_KEY（可在 DSH 凭据或环境变量中设置）",
    parse: parseDeepSeekPayload,
  },
};

/* ============================================================
 * Small value helpers
 * ============================================================ */

function firstDefined(obj, keys) {
  if (!obj || typeof obj !== "object") return undefined;
  for (const key of keys) {
    const value = obj[key];
    if (value !== undefined && value !== null) return value;
  }
  return undefined;
}

function firstString(obj, keys) {
  if (!obj || typeof obj !== "object") return null;
  for (const key of keys) {
    const value = obj[key];
    if (typeof value === "string" && value !== "") return value;
  }
  return null;
}

function numberValue(value) {
  if (typeof value === "number") return Number.isFinite(value) ? value : null;
  if (typeof value !== "string") return null;
  const text = value.trim();
  if (text === "") return null;
  const parsed = Number(text.replace(/[^\d.-]/g, ""));
  return Number.isFinite(parsed) ? parsed : null;
}

function clampPercent(value) {
  if (!Number.isFinite(value)) return 0;
  return Math.max(0, Math.min(100, value));
}

/* ============================================================
 * Parsers
 *
 * Both usage parsers produce { kind: "usage", periods: [...] } where each
 * period is { id, percent, status, resetsAt } plus an optional display label
 * and optional dollar amounts. Percent always means "used", 0–100.
 * ============================================================ */

function usagePercentFromRatio(raw) {
  const ratio = numberValue(firstDefined(raw, ["used_ratio", "usedRatio"]));
  if (ratio === null) return null;
  return clampPercent(ratio * 100);
}

function usagePercentFromCounts(raw) {
  const detail = raw && raw.detail && typeof raw.detail === "object" ? raw.detail : raw;
  if (!detail || typeof detail !== "object") return null;
  const limit = numberValue(firstDefined(detail, ["limit", "total", "quota"]));
  const used = numberValue(firstDefined(detail, ["used", "usage"]));
  if (limit !== null && limit > 0 && used !== null) return clampPercent((used / limit) * 100);
  const remaining = numberValue(firstDefined(detail, ["remaining", "left"]));
  if (limit !== null && limit > 0 && remaining !== null) return clampPercent(((limit - remaining) / limit) * 100);
  return null;
}

/* Kimi For Coding: `usages` keeps the rolling 5-hour window apart from the
 * monthly total and monthly coding quotas; older payloads only carry a
 * `limits[]` array plus a weekly `usage` block. */
function parseKimiPayload(payload) {
  const periods = [];
  const push = (period) => {
    if (!period) return;
    for (const existing of periods) {
      if (existing.id !== period.id) continue;
      if (period.percent > existing.percent) Object.assign(existing, period);
      return;
    }
    periods.push(period);
  };

  const usages = payload && typeof payload.usages === "object" && payload.usages ? payload.usages : null;
  if (usages) {
    const fiveHour = usages.limit_5h || usages.limit_5h_ratio;
    const weekly = usages.limit_7d || usages.limit_7d_ratio;
    push(periodOfRatio("rolling", fiveHour));
    push(periodOfRatio("weekly", weekly));

    const monthlyTotal = periodOfRatio("monthly", usages.limit_month_total);
    const monthlyCode = periodOfRatio("monthly", usages.limit_month_code);
    if (monthlyTotal && monthlyCode) {
      // Both monthly limiters apply independently, so the binding one is the
      // higher ratio; keep the later reset so the card never claims an earlier
      // un-throttle than the account actually gets.
      const used = monthlyTotal.percent >= monthlyCode.percent ? monthlyTotal : monthlyCode;
      push(Object.assign({}, used, { resetsAt: laterReset(monthlyTotal.resetsAt, monthlyCode.resetsAt) }));
    } else {
      push(monthlyTotal || monthlyCode);
    }
  }

  if (periods.length === 0) {
    const limits = payload && Array.isArray(payload.limits) ? payload.limits : [];
    for (const entry of limits) {
      if (!entry || typeof entry !== "object") continue;
      const percent = usagePercentFromCounts(entry);
      if (percent === null) continue;
      const minutes = windowMinutes(entry.window);
      let id = "rolling";
      if (minutes !== null && minutes > 8 * 24 * 60) id = "monthly";
      else if (minutes !== null && minutes > 6 * 60) id = "weekly";
      push({
        id,
        percent,
        status: null,
        resetsAt: firstString(entry.detail, ["resetTime", "reset_time"]),
        label: minutes !== null ? windowLabel(minutes) : null,
      });
    }
    const weekly = payload && payload.usage;
    if (weekly && typeof weekly === "object") {
      const percent = usagePercentFromCounts(weekly);
      if (percent !== null) {
        push({ id: "weekly", percent, status: null, resetsAt: firstString(weekly, ["resetTime", "reset_time"]) });
      }
    }
  }

  return { kind: "usage", plan: "kimi-coding", periods };
}

function periodOfRatio(id, raw) {
  if (!raw || typeof raw !== "object") return null;
  const percent = usagePercentFromRatio(raw);
  if (percent === null) return null;
  return { id, percent, status: null, resetsAt: firstString(raw, ["reset_time", "resetTime", "resetsAt"]) };
}

function laterReset(a, b) {
  if (!a) return b || null;
  if (!b) return a;
  const left = Date.parse(a);
  const right = Date.parse(b);
  if (!Number.isFinite(left)) return b;
  if (!Number.isFinite(right)) return a;
  return right > left ? b : a;
}

function windowMinutes(window) {
  if (!window || typeof window !== "object") return null;
  const duration = numberValue(window.duration);
  if (duration === null || duration <= 0) return null;
  const unit = String(window.timeUnit || window.time_unit || "").toUpperCase();
  if (unit.includes("MINUTE")) return duration;
  if (unit.includes("HOUR")) return duration * 60;
  if (unit.includes("DAY")) return duration * 24 * 60;
  if (unit.includes("WEEK")) return duration * 7 * 24 * 60;
  return null;
}

function windowLabel(minutes) {
  if (minutes === null) return null;
  if (minutes < 60) return minutes + " 分钟";
  if (minutes < 24 * 60) return Math.round(minutes / 60) + "h";
  return Math.round(minutes / (24 * 60)) + "天";
}

/* OpenCode Go: rolling (5-hour), weekly, and monthly windows. */
function parseOpenCodeGoPayload(payload) {
  const periods = [];
  if (!payload || typeof payload !== "object") return { kind: "usage", plan: "opencode-go", periods };
  const usage = payload.usage && typeof payload.usage === "object" ? payload.usage : payload;
  for (const id of ["rolling", "weekly", "monthly"]) {
    const raw = usage[id];
    if (!raw || typeof raw !== "object") continue;
    const percent = numberValue(raw.percent);
    if (percent === null) continue;
    periods.push({
      id,
      percent: clampPercent(percent),
      status: typeof raw.status === "string" ? raw.status : null,
      resetsAt: firstString(raw, ["resetsAt", "resets_at", "resetTime"]),
    });
  }
  return { kind: "usage", plan: "opencode-go", periods };
}

/* OpenCode (Zen) has no subscription-window endpoint; the Console exposes the
 * workspace budgets as dollars, which fold into the same period shape. */
function parseOpenCodeBudgetsPayload(payload) {
  const list = Array.isArray(payload) ? payload
    : payload && typeof payload === "object" && Array.isArray(payload.data) ? payload.data
      : payload && typeof payload === "object" && Array.isArray(payload.budgets) ? payload.budgets
        : [];
  const periods = [];
  for (const raw of list) {
    if (!raw || typeof raw !== "object") continue;
    const limit = numberValue(firstDefined(raw, ["limitDollars", "limit_dollars", "limit"]));
    const spent = numberValue(firstDefined(raw, ["spentDollars", "spent_dollars", "spent"])) || 0;
    if (limit === null || limit <= 0) continue;
    const models = Array.isArray(raw.models) ? raw.models : [];
    const coverage = typeof raw.coverage === "string" ? raw.coverage : "";
    let label;
    if (coverage === "all") label = "全部模型";
    else if (models.length === 1) label = String(models[0].name || models[0].modelID || "指定模型");
    else if (models.length > 1) label = "指定模型 · " + models.length + " 个";
    else label = "指定模型";
    if (raw.per === "each") label += " · 每人";
    periods.push({
      id: "budget-" + periods.length,
      label,
      percent: clampPercent((spent / limit) * 100),
      status: null,
      resetsAt: firstString(raw, ["resetsAt", "resets_at"]),
      spent,
      limit,
      currency: typeof raw.currency === "string" ? raw.currency.toUpperCase() : "USD",
    });
  }
  return {
    kind: "usage",
    plan: "opencode",
    periods,
    note: "OpenCode Zen 没有订阅窗口接口，这里显示 Console 预算（已用 / 上限）。",
  };
}

/* Any endpoint that already speaks the window shape (custom providers). */
function parseGenericUsagePayload(payload) {
  if (!payload || typeof payload !== "object") return { kind: "usage", plan: "custom", periods: [] };
  const usage = payload.usage && typeof payload.usage === "object" ? payload.usage : payload;
  const periods = [];
  for (const id of ["rolling", "weekly", "monthly"]) {
    const raw = usage[id];
    if (!raw || typeof raw !== "object") continue;
    let percent = numberValue(raw.percent);
    if (percent === null) percent = usagePercentFromRatio(raw);
    if (percent === null) continue;
    periods.push({
      id,
      percent: clampPercent(percent),
      status: typeof raw.status === "string" ? raw.status : null,
      resetsAt: firstString(raw, ["resetsAt", "resets_at", "resetTime", "reset_time"]),
    });
  }
  return { kind: "usage", plan: "custom", periods };
}

/* DeepSeek: /user/balance returns balance_infos[]. */
function parseDeepSeekPayload(payload) {
  if (!payload || typeof payload !== "object") return { kind: "balance", available: null, items: [] };
  const data = payload.data && typeof payload.data === "object" ? payload.data : payload;
  let rawInfos = Array.isArray(payload.balance_infos) ? payload.balance_infos
    : Array.isArray(data.balance_infos) ? data.balance_infos : null;
  if (!rawInfos) {
    const flat = data.balance_infos === undefined ? data : null;
    if (flat && firstDefined(flat, ["total_balance", "balance", "total"]) !== undefined) rawInfos = [flat];
  }
  const items = [];
  if (Array.isArray(rawInfos)) {
    for (const raw of rawInfos) {
      if (!raw || typeof raw !== "object") continue;
      const total = firstDefined(raw, ["total_balance", "total", "balance", "amount", "available_balance"]);
      const granted = firstDefined(raw, ["granted_balance", "granted", "free_balance", "free", "gift_balance"]);
      const toppedUp = firstDefined(raw, ["topped_up_balance", "topped_up", "paid_balance", "recharge_balance", "top_up_balance"]);
      if (total === undefined && granted === undefined && toppedUp === undefined) continue;
      items.push({
        currency: String(raw.currency || raw.currency_code || "CNY").toUpperCase(),
        total,
        granted,
        toppedUp,
        label: typeof raw.label === "string" ? raw.label : undefined,
      });
    }
  }
  let available = firstDefined(payload, ["is_available"]);
  if (available === undefined) available = firstDefined(data, ["is_available"]);
  return {
    kind: "balance",
    available: typeof available === "boolean" ? available : null,
    items,
  };
}

/* Generic balance for custom providers (OpenAI-style billing included). */
function parseCustomBalancePayload(payload) {
  if (!payload || typeof payload !== "object") return { kind: "balance", available: null, items: [] };
  const data = payload.data && typeof payload.data === "object" ? payload.data : payload;
  if (Array.isArray(payload.balance_infos) || Array.isArray(data.balance_infos)) {
    return parseDeepSeekPayload(payload);
  }
  const totalUsageRaw = firstDefined(data, ["total_usage", "totalUsage"]);
  if (totalUsageRaw !== undefined) {
    const cents = Number(totalUsageRaw);
    if (Number.isFinite(cents)) {
      return {
        kind: "balance",
        available: true,
        items: [{ currency: "USD", total: cents / 100, used: cents / 100, label: "已用额度（OpenAI 计费）" }],
      };
    }
  }
  const limitRaw = firstDefined(data, ["hard_limit_usd", "soft_limit_usd"]);
  if (limitRaw !== undefined && typeof data.object === "string" && data.object.indexOf("subscription") !== -1) {
    const limit = Number(limitRaw);
    if (Number.isFinite(limit)) {
      return { kind: "balance", available: true, items: [{ currency: "USD", total: limit, label: "额度上限（OpenAI 计费）" }] };
    }
  }
  const granted = firstDefined(data, ["total_granted", "granted", "total_grants"]);
  const used = firstDefined(data, ["total_used", "used"]);
  const available = firstDefined(data, ["total_available", "available", "balance", "total"]);
  let total = available;
  if (total === undefined && granted !== undefined && used !== undefined) total = Number(granted) - Number(used);
  if (total === undefined) total = granted;
  return {
    kind: "balance",
    available: true,
    items: total === undefined ? [] : [{ currency: "USD", total, granted, used, label: "自定义额度" }],
  };
}

function hasQueryData(data) {
  if (!data) return false;
  if (data.kind === "usage") return Array.isArray(data.periods) && data.periods.length > 0;
  if (data.kind === "balance") return Array.isArray(data.items) && data.items.length > 0;
  return false;
}

/* ============================================================
 * Upstream transport (optional proxy support)
 * ============================================================ */

const proxyAgentCache = new Map();
let undiciModule;

function envProxyUrl() {
  for (const key of ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy"]) {
    const value = process.env[key];
    if (typeof value === "string" && value.trim() !== "") return value.trim();
  }
  return null;
}

function noProxyEntries() {
  const value = process.env.NO_PROXY || process.env.no_proxy || "";
  return value.split(",").map((item) => item.trim().toLowerCase()).filter(Boolean);
}

function bypassProxyFor(targetUrl, noProxy) {
  if (!noProxy.length) return false;
  let host;
  try { host = new URL(targetUrl).hostname.toLowerCase(); } catch { return false; }
  for (const entry of noProxy) {
    if (entry === "*") return true;
    const name = entry.startsWith(".") ? entry.slice(1) : entry;
    if (host === name || host.endsWith("." + name)) return true;
  }
  return false;
}

/* Proxy resolution order: provider settings > global llm-pi-ai.proxy > env. */
function providerSettings(ctx, providerId) {
  try {
    if (!ctx.settings || typeof ctx.settings.get !== "function") return undefined;
    const doc = ctx.settings.get("llm-pi-ai");
    const providers = doc && doc.providers && typeof doc.providers === "object" ? doc.providers : {};
    return providers[providerId];
  } catch (error) {
    ctx.logger?.warn?.("dsh-plugin-quota: failed to read provider settings", error);
    return undefined;
  }
}

function providerProxyUrl(ctx, providerId) {
  const settings = providerSettings(ctx, providerId);
  if (settings && typeof settings.proxy === "string" && settings.proxy.trim()) return settings.proxy.trim();
  try {
    if (ctx.settings && typeof ctx.settings.get === "function") {
      const doc = ctx.settings.get("llm-pi-ai");
      if (doc && typeof doc.proxy === "string" && doc.proxy.trim()) return doc.proxy.trim();
    }
  } catch (error) {
    ctx.logger?.warn?.("dsh-plugin-quota: failed to read global proxy setting", error);
  }
  return envProxyUrl();
}

/* undici is an optional peer: without it (or without a proxy) queries go
 * straight through the runtime's fetch. */
async function loadUndici() {
  if (undiciModule !== undefined) return undiciModule;
  try {
    undiciModule = await import("undici");
  } catch {
    undiciModule = null;
  }
  return undiciModule;
}

async function getDispatcher(proxyUrl) {
  if (!proxyUrl || !/^https?:\/\//i.test(proxyUrl)) return undefined;
  if (proxyAgentCache.has(proxyUrl)) return proxyAgentCache.get(proxyUrl);
  const undici = await loadUndici();
  if (!undici || typeof undici.ProxyAgent !== "function") return undefined;
  const agent = new undici.ProxyAgent(proxyUrl);
  proxyAgentCache.set(proxyUrl, agent);
  return agent;
}

async function queryUpstream(target, credential, proxyUrl) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 15000);
  const headers = { Accept: "application/json" };
  if (credential && credential.value) headers.Authorization = "Bearer " + credential.value;
  if (target.headers) Object.assign(headers, target.headers);
  const useProxy = proxyUrl && !bypassProxyFor(target.url, noProxyEntries());
  try {
    let status;
    let text;
    if (useProxy) {
      const undici = await loadUndici();
      const dispatcher = await getDispatcher(proxyUrl);
      if (undici && dispatcher && typeof undici.request === "function") {
        const response = await undici.request(target.url, {
          method: "GET",
          headers,
          dispatcher,
          signal: controller.signal,
        });
        status = response.statusCode;
        text = await response.body.text();
      } else {
        const response = await fetch(target.url, { method: "GET", cache: "no-store", headers, signal: controller.signal });
        status = response.status;
        text = await response.text();
      }
    } else {
      const response = await fetch(target.url, { method: "GET", cache: "no-store", headers, signal: controller.signal });
      status = response.status;
      text = await response.text();
    }
    let payload = null;
    try { payload = text ? JSON.parse(text) : {}; } catch { payload = null; }
    if (status < 200 || status >= 300) {
      const error = new Error(`HTTP ${status}`);
      error.status = status;
      const detail = typeof payload?.error === "string" ? payload.error
        : payload?.error?.message || (typeof payload?.message === "string" ? payload.message : "");
      if (detail) error.message = detail;
      throw error;
    }
    if (payload === null) throw new Error("上游接口返回的不是 JSON（请检查查询路径）");
    return target.parse(payload);
  } catch (error) {
    if (error?.name === "AbortError") {
      const timeout = new Error("查询超时");
      timeout.timeout = true;
      throw timeout;
    }
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

/* ============================================================
 * HTTP surface
 * ============================================================ */

function sendJson(res, status, payload) {
  if (res.headersSent) return;
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
  });
  res.end(JSON.stringify(payload));
}

function headerValue(req, name) {
  const value = req.headers[name];
  return typeof value === "string" ? value.trim() : "";
}

async function resolveCredential(ctx, refs) {
  if (!ctx.credentials || typeof ctx.credentials.resolve !== "function") return null;
  for (const ref of refs) {
    try {
      const resolved = await ctx.credentials.resolve(ref);
      if (resolved && typeof resolved.value === "string" && resolved.value.trim() !== "") {
        return { ref, value: resolved.value.trim() };
      }
    } catch {
      ctx.logger?.warn?.("dsh-plugin-quota: failed to resolve credential %s", ref);
    }
  }
  return null;
}

function joinBasePath(baseUrl, path) {
  const clean = baseUrl.replace(/\/+$/, "");
  let suffix = path;
  if (suffix.startsWith("/v1/") && clean.endsWith("/v1")) suffix = suffix.slice(3);
  return clean + suffix;
}

function originOf(baseUrl) {
  try {
    return new URL(baseUrl).origin;
  } catch {
    return null;
  }
}

/* ============================================================
 * Local CLI credential fallbacks
 *
 * DSH credentials win; when a provider has none, reuse the login the user's
 * own CLI already stores locally so the card works without re-entering a key:
 *
 *   OpenCode / OpenCode Go -> ~/.local/share/opencode/auth.json ({ "<id>": { key } })
 *   Kimi For Coding        -> ~/.kimi-code/credentials/kimi-code.json (OAuth token,
 *                            refreshed through the public OAuth endpoint and written
 *                            back only when the same refresh token is still there)
 *
 * Every step is best-effort: a missing, unreadable, or expired file simply
 * falls through to the "no credential" message.
 * ============================================================ */

const KIMI_OAUTH_CLIENT_ID = "17e5f671-d194-4dfb-9706-5516cb48c098";
const KIMI_OAUTH_TOKEN_URL = "https://auth.kimi.com/api/oauth/token";
const KIMI_CREDENTIAL_FILES = [
  [".kimi-code", "credentials", "kimi-code.json"],
  [".kimi", "credentials", "kimi-code.json"],
];
const OPENCODE_AUTH_FILE = [".local", "share", "opencode", "auth.json"];

let kimiTokenCache = null;

function homeFile(parts) {
  return path.join(os.homedir(), ...parts);
}

function readJsonFile(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

function opencodeCliCredential(id) {
  const data = readJsonFile(homeFile(OPENCODE_AUTH_FILE));
  if (!data || typeof data !== "object") return null;
  const entry = data[id];
  if (!entry || typeof entry !== "object") return null;
  if (typeof entry.key === "string" && entry.key.trim() !== "") {
    return { ref: "opencode-cli-auth", value: entry.key.trim() };
  }
  if (typeof entry.access === "string" && entry.access.trim() !== "") {
    return { ref: "opencode-cli-oauth", value: entry.access.trim() };
  }
  return null;
}

function writable(file) {
  try {
    fs.accessSync(file, fs.constants.W_OK);
    return true;
  } catch {
    return false;
  }
}

function freshestKimiFile() {
  let best = null;
  for (const parts of KIMI_CREDENTIAL_FILES) {
    const file = homeFile(parts);
    let stat;
    try {
      stat = fs.statSync(file);
    } catch {
      continue;
    }
    if (!best || stat.mtimeMs > best.mtimeMs) best = { file, mtimeMs: stat.mtimeMs };
  }
  return best ? best.file : null;
}

async function refreshKimiToken(refreshToken) {
  if (kimiTokenCache
    && kimiTokenCache.usedRefreshToken === refreshToken
    && kimiTokenCache.expiresAt > Date.now() + 60 * 1000) {
    return kimiTokenCache;
  }
  const body = new URLSearchParams({
    grant_type: "refresh_token",
    refresh_token: refreshToken,
    client_id: KIMI_OAUTH_CLIENT_ID,
  }).toString();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 15000);
  try {
    const response = await fetch(KIMI_OAUTH_TOKEN_URL, {
      method: "POST",
      headers: {
        "content-type": "application/x-www-form-urlencoded",
        Accept: "application/json",
      },
      body,
      signal: controller.signal,
    });
    if (!response.ok) return null;
    const payload = await response.json();
    if (!payload || typeof payload.access_token !== "string" || payload.access_token === "") return null;
    const expiresIn = Number(payload.expires_in) > 0 ? Number(payload.expires_in) : 900;
    const token = {
      accessToken: payload.access_token,
      refreshToken: typeof payload.refresh_token === "string" && payload.refresh_token !== "" ? payload.refresh_token : refreshToken,
      usedRefreshToken: refreshToken,
      expiresAt: Date.now() + expiresIn * 1000,
    };
    kimiTokenCache = { accessToken: token.accessToken, refreshToken: token.refreshToken, usedRefreshToken: token.usedRefreshToken, expiresAt: token.expiresAt };
    return token;
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

/* Write the refreshed token back so the CLI keeps working, but only when the
 * file still holds the refresh token this request started from. */
function persistKimiToken(file, usedRefreshToken, token) {
  if (!file || !writable(file)) return;
  try {
    const current = readJsonFile(file);
    if (!current || current.refresh_token !== usedRefreshToken) return;
    const next = Object.assign({}, current, {
      access_token: token.accessToken,
      refresh_token: token.refreshToken,
      token_type: typeof current.token_type === "string" ? current.token_type : "Bearer",
      expires_in: Math.max(1, Math.round((token.expiresAt - Date.now()) / 1000)),
      expires_at: token.expiresAt / 1000,
    });
    const tmp = file + ".dsh-quota.tmp";
    fs.writeFileSync(tmp, JSON.stringify(next), { mode: 0o600 });
    fs.renameSync(tmp, file);
  } catch {
    // A failed write-back only means the CLI refreshes on its own next time.
  }
}

async function kimiCliCredential() {
  const file = freshestKimiFile();
  if (!file) return null;
  const data = readJsonFile(file);
  if (!data || typeof data !== "object") return null;
  const now = Date.now() / 1000;
  const expiresAt = Number(data.expires_at) || 0;
  if (typeof data.access_token === "string" && data.access_token !== "" && expiresAt - 60 > now) {
    return { ref: "kimi-cli-oauth", value: data.access_token };
  }
  const refreshToken = typeof data.refresh_token === "string" ? data.refresh_token : "";
  if (refreshToken === "") return null;
  const token = await refreshKimiToken(refreshToken);
  if (!token) return null;
  persistKimiToken(file, refreshToken, token);
  return { ref: "kimi-cli-oauth", value: token.accessToken };
}

async function resolveProviderCredential(ctx, provider, proxyUrl) {
  const fromDsh = await resolveCredential(ctx, provider.credentialRefs);
  if (fromDsh) return fromDsh;
  if (typeof provider.cliCredential === "function") {
    try {
      const local = await provider.cliCredential(proxyUrl);
      if (local) return local;
    } catch (error) {
      ctx.logger?.warn?.("dsh-plugin-quota: local CLI credential failed", error);
    }
  }
  return null;
}

function listLlmProviders(ctx) {
  const map = new Map();
  try {
    for (const provider of ctx.llm?.listProviders?.() || []) {
      const settings = providerSettings(ctx, provider.id) || {};
      map.set(provider.id, {
        id: provider.id,
        name: provider.name,
        live: true,
        apiKeyEnv: typeof settings.apiKeyEnv === "string" ? settings.apiKeyEnv : undefined,
        baseURL: typeof settings.baseURL === "string" ? settings.baseURL : undefined,
        api: typeof settings.api === "string" ? settings.api : undefined,
      });
    }
  } catch (error) {
    ctx.logger?.warn?.("dsh-plugin-quota: listProviders failed", error);
  }
  return [...map.values()];
}

function errorPayloadFor(provider, error) {
  const status = Number(error?.status);
  const code = status === 401 ? "INVALID_CREDENTIAL"
    : status === 403 ? "FORBIDDEN"
      : status === 429 ? "RATE_LIMITED"
        : error?.timeout ? "UPSTREAM_TIMEOUT"
          : "UPSTREAM_ERROR";
  let message;
  if (status === 401) message = `${provider.label} 的凭据无效或未授权（401）`;
  else if (status === 403) message = `${provider.label} 拒绝访问（403）：该密钥可能没有此套餐，或工作区未开通`;
  else if (status === 429) message = `${provider.label} 请求过于频繁，请稍后再试（429）`;
  else if (error?.timeout) message = `${provider.label} 查询超时`;
  else message = error?.message || `${provider.label} 查询失败`;
  return { error: { code, status, message } };
}

async function handleRequest(ctx, req, res) {
  let url;
  try {
    url = new URL(req.url || "/", "http://localhost");
  } catch {
    sendJson(res, 400, { error: { code: "BAD_REQUEST", message: "无效的请求地址" } });
    return;
  }
  if (req.method !== "GET") {
    sendJson(res, 405, { error: { code: "METHOD_NOT_ALLOWED", message: "仅支持 GET" } });
    return;
  }
  const providerId = url.searchParams.get("provider") || "deepseek";
  const provider = PROVIDERS[providerId];
  const forceFresh = url.searchParams.get("fresh") === "1";
  const clientKey = headerValue(req, "x-dsh-quota-key");
  const clientOrg = headerValue(req, "x-dsh-quota-org") || (url.searchParams.get("org") || "").trim();

  /* Custom / DSH-synced vendor: baseUrl + path + kind come from the client and
   * the credential is resolved server-side from the vendor's apiKeyEnv. This is
   * the extension point for providers that are not built in. */
  if (!provider) {
    const baseUrl = url.searchParams.get("baseUrl");
    const kind = url.searchParams.get("kind") === "usage" ? "usage" : "balance";
    if (typeof baseUrl !== "string" || !/^https?:\/\//.test(baseUrl)) {
      sendJson(res, 400, { error: { code: "BAD_CUSTOM_CONFIG", message: "自定义厂商需要 http(s) 的 baseUrl" } });
      return;
    }
    let credential;
    if (clientKey) {
      credential = { ref: "client-header", value: clientKey };
    } else {
      const settings = providerSettings(ctx, providerId) || {};
      const refs = typeof settings.apiKeyEnv === "string" && settings.apiKeyEnv
        ? [settings.apiKeyEnv]
        : [providerId.toUpperCase().replace(/-/g, "_") + "_API_KEY"];
      credential = await resolveCredential(ctx, refs);
    }
    if (!credential) {
      sendJson(res, 502, { error: { code: "MISSING_CREDENTIAL", message: `未配置 ${providerId} 的 API Key（apiKeyEnv）` } });
      return;
    }

    const userPath = url.searchParams.get("path");
    const candidates = [];
    if (typeof userPath === "string" && userPath !== "" && userPath.startsWith("/")) {
      candidates.push(userPath);
    } else {
      const balancePaths = [
        "/v1/dashboard/billing/usage",
        "/v1/dashboard/billing/subscription",
        "/v1/dashboard/billing/credit_grants",
        "/v1/user/balance",
        "/user/balance",
        "/api/user/self",
        "/api/user/balance",
        "/v1/balance",
      ];
      const usagePaths = ["/v1/usage", "/usages", "/usage"];
      const list = kind === "usage" ? usagePaths.concat(balancePaths) : balancePaths.concat(usagePaths);
      for (const item of list) candidates.push(item);
    }

    const proxyUrl = providerProxyUrl(ctx, providerId);
    const tried = [];
    for (const path of candidates) {
      const urls = [joinBasePath(baseUrl, path)];
      const origin = originOf(baseUrl);
      if (origin && path.startsWith("/api/")) urls.push(origin + path);
      for (const target of urls) {
        const cacheKey = providerId + "|" + target + "|" + kind;
        const cached = cache.get(cacheKey);
        if (!forceFresh && cached && Date.now() - cached.time < CACHE_MS) {
          sendJson(res, 200, cached.data);
          return;
        }
        const customProvider = {
          url: target,
          label: providerId,
          kind,
          parse: kind === "usage" ? parseGenericUsagePayload : parseCustomBalancePayload,
        };
        try {
          const data = await queryUpstream(customProvider, credential, proxyUrl);
          if (hasQueryData(data)) {
            cache.set(cacheKey, { time: Date.now(), data });
            sendJson(res, 200, data);
            return;
          }
          tried.push(target + "（返回为空）");
        } catch (error) {
          tried.push(target + "（" + (error?.message || error?.status || "失败") + "）");
        }
      }
    }
    sendJson(res, 502, { error: { code: "NO_QUOTA_ENDPOINT", message: `没有找到 ${providerId} 可用的额度接口，已尝试：${tried.join("、")}` } });
    return;
  }

  const cacheKey = providerId + "|" + clientOrg;
  const cached = cache.get(cacheKey);
  if (!forceFresh && cached && Date.now() - cached.time < CACHE_MS) {
    sendJson(res, 200, cached.data);
    return;
  }

  const credential = clientKey
    ? { ref: "client-header", value: clientKey }
    : await resolveProviderCredential(ctx, provider, providerProxyUrl(ctx, providerId));
  if (!credential) {
    sendJson(res, 502, { error: { code: "MISSING_CREDENTIAL", message: provider.missingCredential } });
    return;
  }

  const headers = {};
  if (provider.orgHeader) {
    let org = clientOrg;
    if (!org) {
      const resolved = await resolveCredential(ctx, ["OPENCODE_ORG_ID", "OPENCODE_ORG"]);
      if (resolved) org = resolved.value;
    }
    if (org) headers[provider.orgHeader] = org;
  }

  try {
    const data = await queryUpstream({ ...provider, headers }, credential, providerProxyUrl(ctx, providerId));
    cache.set(cacheKey, { time: Date.now(), data });
    sendJson(res, 200, data);
  } catch (error) {
    sendJson(res, 502, errorPayloadFor(provider, error));
  }
}

async function handleProviders(ctx, req, res) {
  if (req.method !== "GET") {
    sendJson(res, 405, { error: { code: "METHOD_NOT_ALLOWED", message: "仅支持 GET" } });
    return;
  }
  const available = {};
  await Promise.all(Object.entries(PROVIDERS).map(async ([id, provider]) => {
    available[id] = !!(await resolveProviderCredential(ctx, provider, null));
  }));
  sendJson(res, 200, { providers: listLlmProviders(ctx), available });
}

export const name = "dsh-plugin-quota";
export const inject = ["credentials", "webServer", "llm", "settings"];

export function apply(ctx) {
  ctx.effect(() => ctx.webServer.register({
    kind: "exact",
    path: "/api/dsh-plugin-quota/query",
    handler: (req, res) => handleRequest(ctx, req, res),
  }), "dsh-plugin-quota query route");

  ctx.effect(() => ctx.webServer.register({
    kind: "exact",
    path: "/api/dsh-plugin-quota/providers",
    handler: (req, res) => handleProviders(ctx, req, res),
  }), "dsh-plugin-quota providers route");
}
