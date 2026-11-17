window.__ModuleLoader__.load({
id: "dsh-plugin-quota",
factory: (require) => {
var module = { exports: {} };
var exports = module.exports;
Object.defineProperty(exports, Symbol.toStringTag, { value: "Module" });
var React = require("react");

/* ============================================================
 * Constants and small helpers
 * ============================================================ */
var STORAGE_DRAG = "dsh-quota.drag-offset";
var STORAGE_COLLAPSED = "dsh-quota.collapsed";
var STORAGE_ENABLED = "dsh-quota.enabled";
var STORAGE_SETTINGS_PROVIDER = "dsh-quota.settings-provider";
var STORAGE_ORG = "dsh-quota.opencode-org";
var STORAGE_CUSTOM = "dsh-quota.custom";
var DEFAULT_BASE_URL = "https://api.deepseek.com";
var HOST_ENDPOINT = "/api/dsh-plugin-quota/query";
var HOST_PROVIDERS_ENDPOINT = "/api/dsh-plugin-quota/providers";
var REFRESH_MS = 30 * 60 * 1000;
var GAP = 10;
var Z_INDEX = 2147483000;

var PROVIDER_META = {
"kimi-coding": {
label: "Kimi For Coding",
short: "Kimi",
description: "api.kimi.com/coding/v1/usages",
credential: "KIMI_API_KEY",
},
opencode: {
label: "OpenCode",
short: "OpenCode",
description: "opencode.ai/console/api/policies/current-budgets",
credential: "OPENCODE_API_KEY",
},
"opencode-go": {
label: "OpenCode Go",
short: "OC Go",
description: "opencode.ai/zen/go/v1/usage",
credential: "OPENCODE_API_KEY",
},
deepseek: {
label: "DeepSeek 余额",
short: "DeepSeek",
description: "api.deepseek.com/user/balance",
credential: "DEEPSEEK_API_KEY",
},
custom: {
label: "自定义额度接口",
short: "自定义",
description: "自定义 baseURL + path",
credential: "厂商 apiKeyEnv",
},
};

/* Display order of the built-in accounts; "custom" always comes last. */
var BUILTIN_ORDER = ["kimi-coding", "opencode", "opencode-go", "deepseek"];
var ACCOUNT_ORDER = BUILTIN_ORDER.concat(["custom"]);

function metaOf(id) {
return PROVIDER_META[id] || { label: id, short: id, description: "", credential: "" };
}
function canonicalIndex(id) {
var index = ACCOUNT_ORDER.indexOf(id);
return index === -1 ? ACCOUNT_ORDER.length : index;
}

function keyStorageKey(id) {
return "dsh-quota.key." + id;
}
function baseStorageKey(id) {
return "dsh-quota.base." + id;
}
function readStorage(key) {
try { return window.localStorage.getItem(key) || ""; } catch (e) { return ""; }
}
function writeStorage(key, value) {
try {
if (value) window.localStorage.setItem(key, value);
else window.localStorage.removeItem(key);
} catch (e) {}
}
function readJson(key, fallback) {
var raw = readStorage(key);
if (!raw) return fallback;
try {
var parsed = JSON.parse(raw);
return parsed && typeof parsed === "object" ? parsed : fallback;
} catch (e) {
return fallback;
}
}
function readKeys() {
var map = {};
for (var i = 0; i < ACCOUNT_ORDER.length; i++) map[ACCOUNT_ORDER[i]] = readStorage(keyStorageKey(ACCOUNT_ORDER[i]));
return map;
}
function readBases() {
return { deepseek: readStorage(baseStorageKey("deepseek")) || DEFAULT_BASE_URL };
}
function readCustom() {
var saved = readJson(STORAGE_CUSTOM, null);
if (!saved) return { vendor: "manual", baseUrl: "", path: "", kind: "balance" };
return {
vendor: typeof saved.vendor === "string" && saved.vendor ? saved.vendor : "manual",
baseUrl: typeof saved.baseUrl === "string" ? saved.baseUrl : "",
path: typeof saved.path === "string" ? saved.path : "",
kind: saved.kind === "usage" ? "usage" : "balance",
};
}
function readEnabled() {
var raw = readStorage(STORAGE_ENABLED);
if (!raw) return null;
try {
var parsed = JSON.parse(raw);
if (!Array.isArray(parsed)) return null;
return parsed.filter(function (id) { return ACCOUNT_ORDER.indexOf(id) !== -1; });
} catch (e) {
return null;
}
}
/* 显式保存（包括空列表）用于区分「用户全部取消勾选」和「从未设置」——
 * 后者才会按宿主凭据自动选择要显示的账户。 */
function writeEnabled(list) {
writeStorage(STORAGE_ENABLED, JSON.stringify(Array.isArray(list) ? list : []));
}
/* 胶囊/卡片形态记忆：默认以小胶囊待机，记住用户上次的选择 */
function readCollapsedInitial() {
return readStorage(STORAGE_COLLAPSED) !== "0";
}
function persistCollapsed(v) {
writeStorage(STORAGE_COLLAPSED, v ? "1" : "0");
}
function readDragOffset() {
var raw = readStorage(STORAGE_DRAG);
if (!raw) return { x: 0, y: 0 };
try {
var parsed = JSON.parse(raw);
var x = Number(parsed && parsed.x);
var y = Number(parsed && parsed.y);
if (!Number.isFinite(x) || !Number.isFinite(y)) return { x: 0, y: 0 };
return { x: x, y: y };
} catch (e) {
return { x: 0, y: 0 };
}
}
function clamp(value, min, max) {
return Math.min(max, Math.max(min, value));
}
function firstDefined(obj, keys) {
if (!obj || typeof obj !== "object") return undefined;
for (var i = 0; i < keys.length; i++) {
var v = obj[keys[i]];
if (v !== undefined && v !== null) return v;
}
return undefined;
}
function toNumber(value) {
if (typeof value === "number") return Number.isFinite(value) ? value : null;
if (typeof value !== "string") return null;
var text = value.trim();
if (text === "") return null;
var n = Number(text.replace(/[^\d.-]/g, ""));
return Number.isFinite(n) ? n : null;
}
function currencySymbol(currency) {
var code = String(currency || "CNY").toUpperCase();
var map = { CNY: "¥", USD: "$", EUR: "€", GBP: "£", JPY: "JP¥", KRW: "₩", HKD: "HK$", TWD: "NT$" };
return map[code] || code + " ";
}
function formatMoney(value, currency) {
if (value === undefined || value === null || value === "") return "—";
var n = toNumber(value);
if (n === null) return String(value);
var text;
try {
text = n.toLocaleString("zh-CN", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
} catch (e) {
text = n.toFixed(2);
}
return currencySymbol(currency) + text;
}
function resetText(value) {
if (!value) return "";
var date = new Date(value);
if (isNaN(date.getTime())) return String(value);
try {
return date.toLocaleString("zh-CN", { month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit" });
} catch (e) {
return String(value);
}
}
function clockText(time) {
try {
return new Date(time).toLocaleTimeString("zh-CN", { hour: "2-digit", minute: "2-digit" });
} catch (e) {
return "";
}
}
function periodName(period) {
if (period && typeof period.label === "string" && period.label) return period.label;
var id = period && period.id;
if (id === "rolling") return "5h";
if (id === "weekly") return "每周";
if (id === "monthly") return "每月";
if (typeof id === "string" && id.indexOf("budget-") === 0) return "预算";
return String(id || "");
}

/* ============================================================
 * Data loading
 * ============================================================ */
function errorMessage(error) {
if (!error) return "查询失败";
if (error.name === "AbortError") return "";
var status = Number(error && error.status);
if (status === 401) return "密钥无效或未授权（401）";
if (status === 403) return "无权访问或未开通该套餐（403）";
if (status === 429) return "请求过于频繁，稍后再试（429）";
if (status >= 500 && error.message && error.message.indexOf("HTTP ") !== 0) return error.message;
if (status) return "查询失败（" + status + "）";
if (error instanceof TypeError) return "网络请求失败，请检查网络连接";
return error.message ? error.message : "查询失败";
}

function fetchHostQuery(id, settings, signal, force) {
var target = id;
var params = "provider=" + encodeURIComponent(target) + (force ? "&fresh=1" : "");
var headers = { Accept: "application/json" };
var key = (settings.keys[id] || "").trim();
if (key) headers["X-Dsh-Quota-Key"] = key;
if (id === "opencode" && settings.org) headers["X-Dsh-Quota-Org"] = settings.org;
if (id === "custom") {
var custom = settings.custom || {};
params += "&baseUrl=" + encodeURIComponent(custom.baseUrl || "")
+ "&path=" + encodeURIComponent(custom.path || "")
+ "&kind=" + encodeURIComponent(custom.kind || "balance");
}
return window.fetch(HOST_ENDPOINT + "?" + params, {
method: "GET",
cache: "no-store",
headers: headers,
signal: signal || null,
}).then(function (response) {
return response.text().then(function (text) {
var payload = null;
try { payload = text ? JSON.parse(text) : null; } catch (e) { payload = null; }
if (!response.ok) {
var err = new Error(payload && payload.error && payload.error.message ? payload.error.message : "宿主查询失败（" + response.status + "）");
err.status = response.status;
err.code = payload && payload.error && payload.error.code ? payload.error.code : "HOST_ERROR";
throw err;
}
if (!payload) {
var bad = new Error("宿主返回了无法解析的响应（请确认 dsh web 已重启）");
bad.code = "HOST_UNAVAILABLE";
throw bad;
}
return payload;
});
});
}

function fetchProviders(signal) {
return window.fetch(HOST_PROVIDERS_ENDPOINT, {
method: "GET",
cache: "no-store",
headers: { Accept: "application/json" },
signal: signal || null,
}).then(function (response) {
return response.json().then(function (payload) {
if (!response.ok) {
var err = new Error("获取账户信息失败（" + response.status + "）");
err.status = response.status;
throw err;
}
return {
providers: Array.isArray(payload && payload.providers) ? payload.providers : [],
available: payload && payload.available && typeof payload.available === "object" ? payload.available : {},
};
});
});
}

/* Enabled accounts, in display order. Until the host reports which credentials
 * exist, nothing is shown rather than four credential errors. */
function activeIds(state) {
var list = state.enabled;
if (!Array.isArray(list)) {
var auto = [];
for (var i = 0; i < BUILTIN_ORDER.length; i++) {
if (state.available[BUILTIN_ORDER[i]] === true) auto.push(BUILTIN_ORDER[i]);
}
return auto;
}
return list.filter(function (id) {
if (id === "custom") return !!(state.custom && state.custom.baseUrl);
return BUILTIN_ORDER.indexOf(id) !== -1;
}).sort(function (a, b) { return canonicalIndex(a) - canonicalIndex(b); });
}

/* ============================================================
 * One shared stylesheet for animations / focus states
 * ============================================================ */
function ensureStyle() {
var existing = document.getElementById("dsh-quota-style");
if (existing) return function () {};
var st = document.createElement("style");
st.id = "dsh-quota-style";
st.textContent = [
/* 旋转（刷新） */
"@keyframes dsh-quota-spin{to{transform:rotate(360deg)}}",
/* 下拉菜单：顶部弹出（无过冲） */
"@keyframes dsh-quota-menu{0%{opacity:0;transform:scale(.95) translateY(-5px)}100%{opacity:1;transform:scale(1) translateY(0)}}",
/* 下拉菜单项：错峰淡入（只用 opacity，避免盖掉按钮 hover 位移） */
"@keyframes dsh-quota-menu-item{from{opacity:0}to{opacity:1}}",
/* 数字/文案切换：轻微上滑淡入 */
"@keyframes dsh-quota-swap{from{opacity:0;transform:translateY(3px)}to{opacity:1;transform:translateY(0)}}",
/* 状态点呼吸（加载中） */
"@keyframes dsh-quota-pulse{0%,100%{box-shadow:0 0 0 2px color-mix(in srgb,currentColor 28%,transparent)}50%{box-shadow:0 0 0 6px transparent}}",
".dsh-quota-menu{transform-origin:top center;animation:dsh-quota-menu .22s cubic-bezier(.19,.9,.28,1) both}",
".dsh-quota-menu-item{animation:dsh-quota-menu-item .22s ease-out both}",
".dsh-quota-num{display:inline-block;animation:dsh-quota-swap .2s ease-out both}",
".dsh-quota-pulse{animation:dsh-quota-pulse 1.15s ease-in-out infinite}",
/* 按钮手感：悬停轻抬、按下缩放；颜色变化平滑过渡 */
".dsh-quota-btn{transition:transform .12s ease,opacity .15s ease,color .18s ease,background-color .18s ease,filter .18s ease}",
".dsh-quota-btn:not(:disabled):hover{transform:translateY(-1px)}",
".dsh-quota-btn:not(:disabled):active{transform:scale(.93)}",
".dsh-quota-btn:disabled{opacity:.45;cursor:default;transform:none}",
/* 胶囊悬停轻抬 */
".dsh-quota-pill{transition:transform .15s ease,box-shadow .2s ease}",
".dsh-quota-pill:hover{transform:translateY(-1px)}",
/* 进度条平滑过渡 */
".dsh-quota-bar{transition:width .5s cubic-bezier(.25,.8,.3,1),height .35s cubic-bezier(.25,.8,.3,1)}",
".dsh-quota-bar:hover{filter:brightness(1.18)}",
/* 输入框 / 下拉聚焦光晕（压过 inline border） */
".dsh-quota-root input:focus,.dsh-quota-root select:focus{outline:none;border-color:var(--dsw-alias-state-business-primary,#416ee6)!important;box-shadow:0 0 0 3px color-mix(in srgb,var(--dsw-alias-state-business-primary,#416ee6) 18%,transparent)}",
/* 保存 / 危险操作按钮 hover */
".dsh-quota-save:not(:disabled):hover{filter:brightness(1.1)}",
".dsh-quota-danger:not(:disabled):hover{background:color-mix(in srgb,var(--dsw-alias-state-error-primary,#ec1313) 12%,transparent)!important}",
/* 细滚动条 */
".dsh-quota-root ::-webkit-scrollbar{width:6px;height:6px}",
".dsh-quota-root ::-webkit-scrollbar-thumb{background:color-mix(in srgb,var(--dsw-alias-label-tertiary,#818284) 30%,transparent);border-radius:3px}",
".dsh-quota-root ::-webkit-scrollbar-track{background:transparent}",
".dsh-quota-root:focus-visible,.dsh-quota-root button:focus-visible{outline:2px solid var(--dsw-alias-state-business-primary,#416ee6);outline-offset:2px}",
"@media (prefers-reduced-motion: reduce){.dsh-quota-spin,.dsh-quota-menu,.dsh-quota-menu-item,.dsh-quota-num,.dsh-quota-pulse{animation:none!important}.dsh-quota-btn,.dsh-quota-pill,.dsh-quota-bar{transition:none!important}}",
].join("\n");
document.head.appendChild(st);
return function () {
if (st.parentNode) st.parentNode.removeChild(st);
};
}

var h = React.createElement;

/* ============================================================
 * Theme tokens (semantic aliases with light fallbacks)
 * ============================================================ */
var T = {
bg: "var(--dsw-specific-input-major,#ffffff)",
text: "var(--dsw-alias-label-primary,#0f1115)",
text2: "var(--dsw-alias-label-secondary,#3c3c3d)",
text3: "var(--dsw-alias-label-tertiary,#818284)",
border: "var(--dsw-alias-border-l2-darkmode-thin,rgba(0,0,0,.1))",
borderStrong: "var(--dsw-alias-border-l3,rgba(0,0,0,.12))",
hover: "var(--dsw-alias-interactive-bg-hover,rgba(38,49,72,.06))",
accent: "var(--dsw-alias-state-business-primary,#416ee6)",
success: "var(--dsw-alias-state-success-primary,#22c55e)",
error: "var(--dsw-alias-state-error-primary,#ec1313)",
warn: "var(--dsw-alias-state-warn-primary,#f59e0b)",
shadow: "var(--dsw-shadow-lv2,0 12px 32px rgba(0,0,0,.18))",
font: 'ui-sans-serif,-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"PingFang SC","Hiragino Sans GB","Microsoft YaHei",sans-serif',
};

function buttonStyle(extra) {
return Object.assign({
display: "inline-flex",
alignItems: "center",
justifyContent: "center",
width: 26,
height: 26,
padding: 0,
border: "none",
borderRadius: 8,
background: "transparent",
color: T.text3,
cursor: "pointer",
flex: "none",
}, extra || {});
}
function iconButton(key, label, icon, onClick, extra) {
return h("button", {
key: key,
type: "button",
className: "dsh-quota-btn",
title: label,
"aria-label": label,
onClick: onClick,
disabled: extra && extra.disabled ? true : false,
style: Object.assign(buttonStyle(), extra && extra.disabled ? {} : { background: "transparent" }, extra && extra.style ? extra.style : {}),
}, icon);
}
function refreshIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 14, height: 14, fill: "none", stroke: "currentColor", strokeWidth: 1.6, strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true },
h("path", { d: "M13.5 8a5.5 5.5 0 1 1-1.6-3.9" }),
h("path", { d: "M13.6 1.8v2.8h-2.8" })
);
}
function spinnerIcon(size) {
return h("svg", { className: "dsh-quota-spin", viewBox: "0 0 16 16", width: size || 13, height: size || 13, fill: "none", stroke: T.accent, strokeWidth: 2, strokeLinecap: "round", style: { animation: "dsh-quota-spin .8s linear infinite", flex: "none" }, "aria-hidden": true },
h("path", { d: "M8 2.5a5.5 5.5 0 1 1-4.9 2.8" })
);
}
function infoIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 14, height: 14, fill: "none", stroke: "currentColor", strokeWidth: 1.6, strokeLinecap: "round", "aria-hidden": true },
h("circle", { cx: 8, cy: 8, r: 6.5 }),
h("path", { d: "M8 11V8", strokeWidth: 1.8 }),
h("circle", { cx: 8, cy: 5.5, r: 0.5, fill: "currentColor" })
);
}
function clockIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 11, height: 11, fill: "none", stroke: "currentColor", strokeWidth: 1.6, strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true },
h("circle", { cx: 8, cy: 8, r: 6 }),
h("path", { d: "M8 4.5V8l2.5 1.5" })
);
}
function switchIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 16, height: 16, fill: "none", stroke: "currentColor", strokeWidth: 1.6, strokeLinecap: "round", "aria-hidden": true },
h("rect", { x: 1.5, y: 4, width: 13, height: 8, rx: 4, strokeWidth: 1.5 }),
h("circle", { cx: 10.5, cy: 8.2, r: 2.2, fill: "currentColor", opacity: 0.1, stroke: "none" }),
h("circle", { cx: 10.5, cy: 8, r: 2.2, fill: "currentColor", stroke: "none" }),
h("circle", { cx: 9.7, cy: 7.2, r: 0.6, fill: "var(--dsw-alias-bg-base,#fff)", opacity: 0.8, stroke: "none" })
);
}
function eyeIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 14, height: 14, fill: "none", stroke: "currentColor", strokeWidth: 1.5, strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true },
h("path", { d: "M1.5 8s2.4-4.2 6.5-4.2S14.5 8 14.5 8s-2.4 4.2-6.5 4.2S1.5 8 1.5 8Z" }),
h("circle", { cx: 8, cy: 8, r: 1.8 })
);
}
function eyeOffIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 14, height: 14, fill: "none", stroke: "currentColor", strokeWidth: 1.5, strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true },
h("path", { d: "m2.5 2.5 11 11" }),
h("path", { d: "M6.8 3.6A6.9 6.9 0 0 1 8 3.5c4.1 0 6.5 4.5 6.5 4.5a13 13 0 0 1-2 2.8M4.1 4.4A12.6 12.6 0 0 0 1.5 8s2.4 4.5 6.5 4.5c1 0 1.9-.2 2.7-.6" }),
h("path", { d: "M9.9 6.1a2 2 0 0 1-2.8 2.8" })
);
}
function closeIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 14, height: 14, fill: "none", stroke: "currentColor", strokeWidth: 1.6, strokeLinecap: "round", "aria-hidden": true },
h("path", { d: "M4 4l8 8" }),
h("path", { d: "M12 4l-8 8" })
);
}
function checkIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 11, height: 11, fill: "none", stroke: "currentColor", strokeWidth: 2.2, strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true },
h("path", { d: "m3 8 3.5 3.5L13 5" })
);
}
function plusIcon() {
return h("svg", { viewBox: "0 0 16 16", width: 11, height: 11, fill: "none", stroke: "currentColor", strokeWidth: 2.2, strokeLinecap: "round", "aria-hidden": true },
h("path", { d: "M8 3v10" }),
h("path", { d: "M3 8h10" })
);
}
function chevronIcon(open) {
return h("svg", { viewBox: "0 0 16 16", width: 12, height: 12, fill: "none", stroke: "currentColor", strokeWidth: 1.8, strokeLinecap: "round", strokeLinejoin: "round", style: { flex: "none", transform: open ? "rotate(180deg)" : "none", transition: "transform .15s ease" }, "aria-hidden": true },
h("path", { d: "m3 6 5 5 5-5" })
);
}

function dotStyle(color) {
return {
width: 8,
height: 8,
borderRadius: "50%",
background: color,
boxShadow: "0 0 0 3px color-mix(in srgb, " + color + " 18%, transparent), 0 0 10px color-mix(in srgb, " + color + " 40%, transparent)",
flex: "none",
};
}
function smallTextStyle(color, weight) {
return {
fontSize: 11,
lineHeight: "15px",
color: color || T.text3,
fontWeight: weight || 400,
};
}
/* 用量百分比色标：<80% 绿（充足）、80–95% 黄（接近上限）、≥95% 红（见底） */
function usageColor(percent) {
if (percent >= 95) return T.error;
if (percent >= 80) return T.warn;
return T.success;
}

/* ============================================================
 * Widget component
 * ============================================================ */
function QuotaWidget() {
var first = React.useState(function () {
return {
enabled: readEnabled(),
keys: readKeys(),
bases: readBases(),
org: readStorage(STORAGE_ORG),
custom: readCustom(),
settingsProvider: readStorage(STORAGE_SETTINGS_PROVIDER) || "kimi-coding",
entries: {},
providers: [],
available: {},
refreshing: false,
collapsed: readCollapsedInitial(),
panel: null,
refreshTick: 0,
};
});
var state = first[0];
var setState = first[1];
var stateRef = React.useRef(state);
stateRef.current = state;
var boxRef = React.useRef(null);
var keyRef = React.useRef(null);
var urlRef = React.useRef(null);
var orgRef = React.useRef(null);
var customUrlRef = React.useRef(null);
var vendorRef = React.useRef(null);
var pathRef = React.useRef(null);
var kindRef = React.useRef(null);
var showKeyState = React.useState(false);
var showKey = showKeyState[0];
var setShowKey = showKeyState[1];
var seqRef = React.useRef(0);
var abortRef = React.useRef(null);
var positionState = React.useState({ visible: false, left: -9999, top: -9999 });
var pos = positionState[0];
var setPos = positionState[1];
var dragState = React.useState(false);
var dragging = dragState[0];
var setDragging = dragState[1];
var dragOffsetRef = React.useRef(readDragOffset());
var dragInfoRef = React.useRef(null);
var suppressClickRef = React.useRef(false);
var dropdownState = React.useState(false);
var dropdownOpen = dropdownState[0];
var setDropdownOpen = dropdownState[1];
var vendorDropdownState = React.useState(false);
var vendorDropdownOpen = vendorDropdownState[0];
var setVendorDropdownOpen = vendorDropdownState[1];
var expandAtRef = React.useRef(0);
var AUTO_COLLAPSE_GRACE_MS = 700;
var AUTO_COLLAPSE_LEAVE_MS = 300;

/* 收起：卡片立即变成胶囊，没有过渡动画；已经是胶囊时忽略（点击外部不再触发）。 */
function requestCollapse() {
if (stateRef.current.collapsed) return;
disarmLeaveWatch();
setState(function (prev) {
if (prev.collapsed) return prev;
return Object.assign({}, prev, { collapsed: true, panel: null });
});
}

/* 移开自动缩回（点击/悬停展开统一）：不依赖 mouseleave（胶囊与卡片锚点可能翻转、
 * 指针从不在卡片上导致事件永不触发），改用全局 mousemove + 200ms 定时轮询——
 * 指针被观测到离开卡片 350ms 且距展开超过 1s 宽限即收起；移回卡片内即取消。
 * 即使鼠标在宽限期内移走后就停住，轮询也会在宽限结束后触发。 */
var leaveWatchTimerRef = React.useRef(null);
var leaveWatchMoveRef = React.useRef(null);
var outsideSinceRef = React.useRef(0);
function armLeaveWatch() {
disarmLeaveWatch();
outsideSinceRef.current = 0;
function onMove(e) {
var card = boxRef.current;
if (!card) return;
var r = card.getBoundingClientRect();
var m = 20;
var inside = e.clientX >= r.left - m && e.clientX <= r.right + m
&& e.clientY >= r.top - m && e.clientY <= r.bottom + m;
if (inside) { outsideSinceRef.current = 0; return; }
if (!outsideSinceRef.current) outsideSinceRef.current = performance.now();
}
document.addEventListener("mousemove", onMove, true);
leaveWatchMoveRef.current = onMove;
leaveWatchTimerRef.current = window.setInterval(function () {
if (outsideSinceRef.current === 0) return;
var now = performance.now();
if (now - outsideSinceRef.current >= AUTO_COLLAPSE_LEAVE_MS
&& now - expandAtRef.current >= AUTO_COLLAPSE_GRACE_MS) {
disarmLeaveWatch();
requestCollapse();
}
}, 200);
}
function disarmLeaveWatch() {
if (leaveWatchTimerRef.current) {
window.clearInterval(leaveWatchTimerRef.current);
leaveWatchTimerRef.current = null;
}
if (leaveWatchMoveRef.current) {
document.removeEventListener("mousemove", leaveWatchMoveRef.current, true);
leaveWatchMoveRef.current = null;
}
outsideSinceRef.current = 0;
}

/* 悬停行为：只有两种形态——胶囊、卡片。
 * 悬停 0.2 秒直接把胶囊展开成卡片并打开明细；单击同样展开；移开指针自动收回。
 * 位移迟滞用来忽略锚点重定位把胶囊挪回指针下造成的「假悬停」。 */
var hoverTimerRef = React.useRef(null);
var pillHoveredRef = React.useRef(false);
var lastLeavePosRef = React.useRef(null);
React.useEffect(function () {
persistCollapsed(state.collapsed);
}, [state.collapsed]);
var HOVER_EXPAND_MS = 200;
var HOVER_REENTER_MOVE_PX = 8;
function clearHoverTimer() {
if (hoverTimerRef.current) {
window.clearTimeout(hoverTimerRef.current);
hoverTimerRef.current = null;
}
}
/* 胶囊 → 卡片（同时打开明细）。从非胶囊状态调用时什么也不做。 */
function expandFromPill() {
var current = stateRef.current;
if (!current.collapsed) return;
expandAtRef.current = performance.now();
setState(function (prev) {
if (!prev.collapsed) return prev;
return Object.assign({}, prev, { collapsed: false, panel: "detail" });
});
armLeaveWatch();
}
function widgetHoverEnter(e) {
pillHoveredRef.current = true;
clearHoverTimer();
var blocked = false;
if (lastLeavePosRef.current && e && typeof e.clientX === "number") {
var mx = Math.abs(e.clientX - lastLeavePosRef.current.x);
var my = Math.abs(e.clientY - lastLeavePosRef.current.y);
if (mx + my < HOVER_REENTER_MOVE_PX) blocked = true;
}
if (blocked) return;
hoverTimerRef.current = window.setTimeout(function () {
hoverTimerRef.current = null;
if (!pillHoveredRef.current) return;
var pill = boxRef.current;
if (!pill || (typeof pill.matches === "function" && !pill.matches(":hover"))) return;
expandFromPill();
}, HOVER_EXPAND_MS);
}
function widgetHoverLeave(e) {
pillHoveredRef.current = false;
if (e && typeof e.clientX === "number") {
lastLeavePosRef.current = { x: e.clientX, y: e.clientY };
}
clearHoverTimer();
}

function dragHandles() {
var root = boxRef.current;
var anchor = document.querySelector("[data-composer-card]");
var rect = anchor && anchor.getBoundingClientRect();
if (!root || !rect || rect.width < 1 || rect.height < 1) return null;
var width = root.offsetWidth;
var height = root.offsetHeight;
var baseLeft = clamp(rect.left, 8, Math.max(8, window.innerWidth - width - 8));
var baseTop = rect.top - height - GAP;
if (baseTop < 8) baseTop = rect.bottom + GAP;
baseTop = clamp(baseTop, 8, Math.max(8, window.innerHeight - height - 8));
return { baseLeft: baseLeft, baseTop: baseTop, width: width, height: height };
}

function beginDrag(e) {
if (e.button !== undefined && e.button !== 0) return;
if (!state.collapsed && e.target && typeof e.target.closest === "function") {
if (e.target.closest("button,input,select,textarea,a")) return;
}
var handles = dragHandles();
if (!handles) return;
clearHoverTimer();
var root = boxRef.current;
dragInfoRef.current = {
pointerId: e.pointerId,
startX: e.clientX,
startY: e.clientY,
startLeft: pos.left,
startTop: pos.top,
baseLeft: handles.baseLeft,
baseTop: handles.baseTop,
width: handles.width,
height: handles.height,
moved: false,
};
suppressClickRef.current = false;
var captureTarget = e.currentTarget && typeof e.currentTarget.setPointerCapture === "function" ? e.currentTarget : root;
try { captureTarget.setPointerCapture(e.pointerId); } catch (err) {}
setDragging(true);
e.preventDefault();
e.stopPropagation();
}

function moveDrag(e) {
var info = dragInfoRef.current;
var root = boxRef.current;
if (!info || !root || e.pointerId !== info.pointerId) return;
var dx = e.clientX - info.startX;
var dy = e.clientY - info.startY;
if (Math.abs(dx) > 3 || Math.abs(dy) > 3) info.moved = true;
var left = clamp(info.startLeft + dx, 8, Math.max(8, window.innerWidth - info.width - 8));
var top = clamp(info.startTop + dy, 8, Math.max(8, window.innerHeight - info.height - 8));
dragOffsetRef.current = { x: left - info.baseLeft, y: top - info.baseTop };
setPos({ visible: true, left: Math.round(left), top: Math.round(top) });
}

function endDrag(e) {
var info = dragInfoRef.current;
if (!info || e.pointerId !== info.pointerId) return;
dragInfoRef.current = null;
suppressClickRef.current = info.moved;
setDragging(false);
writeStorage(STORAGE_DRAG, JSON.stringify(dragOffsetRef.current));
}

function resetPosition() {
dragOffsetRef.current = { x: 0, y: 0 };
writeStorage(STORAGE_DRAG, "");
setPos(function (prev) {
return { visible: false, left: -9999, top: -9999 };
});
}

/* ----- data loading ----- */
function runRefresh(force) {
var current = stateRef.current;
var ids = activeIds(current);
if (!ids.length) return;
if (abortRef.current) {
try { abortRef.current.abort(); } catch (e) {}
}
var controller = typeof AbortController === "function" ? new AbortController() : null;
abortRef.current = controller;
var seq = ++seqRef.current;
var pending = ids.length;
setState(function (prev) {
var entries = Object.assign({}, prev.entries);
for (var i = 0; i < ids.length; i++) {
var id = ids[i];
var old = entries[id] || {};
entries[id] = Object.assign({}, old, { status: old.data ? "ready" : "loading", error: "" });
}
return Object.assign({}, prev, { entries: entries, refreshing: true });
});
function settle() {
pending -= 1;
if (pending > 0 || seq !== seqRef.current) return;
setState(function (prev) {
return Object.assign({}, prev, { refreshing: false });
});
}
for (var i = 0; i < ids.length; i++) {
(function (id) {
var signal = controller && controller.signal;
fetchHostQuery(id, stateRef.current, signal, force === true).then(function (data) {
if (seq !== seqRef.current) return;
setState(function (prev) {
var entries = Object.assign({}, prev.entries);
entries[id] = { status: "ready", data: data, error: "", updatedAt: Date.now() };
return Object.assign({}, prev, { entries: entries });
});
settle();
}, function (error) {
if (seq !== seqRef.current) return;
if (error && error.name === "AbortError") { settle(); return; }
setState(function (prev) {
var entries = Object.assign({}, prev.entries);
var old = prev.entries[id] || {};
entries[id] = { status: "error", data: old.data || null, error: errorMessage(error), updatedAt: old.updatedAt || 0 };
return Object.assign({}, prev, { entries: entries });
});
settle();
});
})(ids[i]);
}
}

var enabledKey = activeIds(state).join(",");
React.useEffect(function () {
if (activeIds(stateRef.current).length) runRefresh(false);
}, [enabledKey, state.refreshTick]);

React.useEffect(function () {
var timer = window.setInterval(function () {
if (activeIds(stateRef.current).length) runRefresh(false);
}, REFRESH_MS);
return function () {
window.clearInterval(timer);
if (abortRef.current) {
try { abortRef.current.abort(); } catch (e) {}
}
};
}, []);

/* ----- click outside collapses the widget (same as X) ----- */
React.useEffect(function () {
function onOutsidePointer(e) {
var root = boxRef.current;
if (root && e.target instanceof Node && !root.contains(e.target)) {
requestCollapse();
}
}
document.addEventListener("pointerdown", onOutsidePointer, true);
return function () {
document.removeEventListener("pointerdown", onOutsidePointer, true);
};
}, []);

/* 卸载时清理悬停计时与离开监测 */
React.useEffect(function () {
return function () {
clearHoverTimer();
disarmLeaveWatch();
};
}, []);

/* ----- sync the DSH account list and the credentials the host already has ----- */
React.useEffect(function () {
var controller = typeof AbortController === "function" ? new AbortController() : null;
fetchProviders(controller && controller.signal).then(function (info) {
setState(function (prev) {
var next = Object.assign({}, prev, {
providers: info.providers,
available: info.available,
});
if (!prev.enabled) {
var auto = [];
for (var i = 0; i < BUILTIN_ORDER.length; i++) {
if (info.available && info.available[BUILTIN_ORDER[i]] === true) auto.push(BUILTIN_ORDER[i]);
}
if (auto.length) next.enabled = auto;
}
return next;
});
}, function () {
// Host providers endpoint is optional; the widget keeps working without it.
});
return function () {
if (controller) controller.abort();
};
}, []);

/* ----- save / clear settings ----- */
function persistKeys(state) {
for (var i = 0; i < ACCOUNT_ORDER.length; i++) writeStorage(keyStorageKey(ACCOUNT_ORDER[i]), (state.keys[ACCOUNT_ORDER[i]] || "").trim());
}
function saveSettings() {
var current = stateRef.current;
var id = current.settingsProvider;
var nextKey = keyRef.current ? keyRef.current.value.trim() : (current.keys[id] || "");
var nextOrg = orgRef.current ? orgRef.current.value.trim() : current.org;
var nextBase = urlRef.current ? urlRef.current.value.trim().replace(/\/+$/, "") : (current.bases[id] || "");
if (!nextBase && id === "deepseek") nextBase = DEFAULT_BASE_URL;
var nextCustom = current.custom;
if (id === "custom") {
var vendor = vendorRef.current && vendorRef.current.value ? vendorRef.current.value.trim() : current.custom.vendor;
var baseUrl = customUrlRef.current ? customUrlRef.current.value.trim().replace(/\/+$/, "") : current.custom.baseUrl;
var customPath = pathRef.current ? pathRef.current.value.trim() : current.custom.path;
if (customPath && customPath.charAt(0) !== "/") customPath = "/" + customPath;
var kind = kindRef.current ? kindRef.current.value : current.custom.kind;
if (kind !== "usage" && kind !== "balance") kind = "balance";
nextCustom = { vendor: vendor || "manual", baseUrl: baseUrl, path: customPath, kind: kind };
writeStorage(STORAGE_CUSTOM, nextCustom.baseUrl || nextCustom.path ? JSON.stringify(nextCustom) : "");
}
writeStorage(STORAGE_ORG, nextOrg);
writeStorage(baseStorageKey(id), nextBase === DEFAULT_BASE_URL && id === "deepseek" ? "" : nextBase);
setState(function (prev) {
var keys = Object.assign({}, prev.keys);
keys[id] = nextKey;
var bases = Object.assign({}, prev.bases);
bases[id] = nextBase;
var enabled = activeIds(prev).slice();
if (enabled.indexOf(id) === -1 && (id !== "custom" || nextCustom.baseUrl)) enabled.push(id);
enabled.sort(function (a, b) { return canonicalIndex(a) - canonicalIndex(b); });
writeEnabled(enabled);
var next = Object.assign({}, prev, {
keys: keys,
bases: bases,
org: nextOrg,
custom: nextCustom,
enabled: enabled,
settingsProvider: id,
panel: null,
entries: {},
refreshTick: prev.refreshTick + 1,
});
persistKeys(next);
return next;
});
writeStorage(STORAGE_SETTINGS_PROVIDER, id);
}
function clearSettings() {
var current = stateRef.current;
var id = current.settingsProvider;
var next = Object.assign({}, current.keys);
next[id] = "";
writeStorage(keyStorageKey(id), "");
setState(function (prev) {
var keys = Object.assign({}, prev.keys);
keys[id] = "";
if (keyRef.current) keyRef.current.value = "";
return Object.assign({}, prev, { keys: keys, panel: "settings", refreshTick: prev.refreshTick + 1, entries: {} });
});
}

/* 面板切换：立即切换，不做高度弹簧、也不做离场动画。 */
function togglePanel(name) {
var current = stateRef.current.panel;
var next = current === name ? null : name;
setState(function (prev) {
return Object.assign({}, prev, { panel: next });
});
}
function toggleCollapsed() {
if (stateRef.current.collapsed) {
clearHoverTimer();
expandAtRef.current = performance.now();
armLeaveWatch();
}
setState(function (prev) {
return Object.assign({}, prev, { collapsed: !prev.collapsed });
});
}

/* ----- anchoring above the composer card ----- */
React.useLayoutEffect(function () {
var root = boxRef.current;
if (!root) return;
var raf = 0;
var lastKey = "";
function measure() {
var anchor = document.querySelector("[data-composer-card]");
var rect = anchor && anchor.getBoundingClientRect();
if (!anchor || !rect || rect.width < 1 || rect.height < 1 || root.offsetWidth < 1 || root.offsetHeight < 1) {
lastKey = "";
setPos(function (prev) {
return prev.visible ? { visible: false, left: -9999, top: -9999 } : prev;
});
return;
}
var width = root.offsetWidth;
var height = root.offsetHeight;
var baseLeft = clamp(rect.left, 8, Math.max(8, window.innerWidth - width - 8));
var baseTop = rect.top - height - GAP;
if (baseTop < 8) baseTop = rect.bottom + GAP;
baseTop = clamp(baseTop, 8, Math.max(8, window.innerHeight - height - 8));
var offset = dragOffsetRef.current;
var left = clamp(baseLeft + offset.x, 8, Math.max(8, window.innerWidth - width - 8));
var top = clamp(baseTop + offset.y, 8, Math.max(8, window.innerHeight - height - 8));
var key = Math.round(left) + ":" + Math.round(top);
if (key === lastKey) return;
lastKey = key;
setPos({ visible: true, left: Math.round(left), top: Math.round(top) });
}
function schedule() {
if (raf) return;
raf = window.requestAnimationFrame(function () {
raf = 0;
measure();
});
}
/* 在布局阶段直接量一次：形态切换（胶囊 ↔ 卡片）后卡片立刻落到正确位置，
 * 不会先按旧尺寸画一帧再跳过去。 */
measure();

var ro = null;
if (typeof ResizeObserver === "function") {
ro = new ResizeObserver(schedule);
ro.observe(root);
var anchor0 = document.querySelector("[data-composer-card]");
if (anchor0) ro.observe(anchor0);
}
window.addEventListener("resize", schedule);
window.addEventListener("scroll", schedule, true);
var fallback = window.setInterval(schedule, 1000);

return function () {
if (raf) window.cancelAnimationFrame(raf);
if (ro) ro.disconnect();
window.removeEventListener("resize", schedule);
window.removeEventListener("scroll", schedule, true);
window.clearInterval(fallback);
};
}, [state.collapsed, state.panel, state.entries, state.refreshing]);

/* ============================================================
 * Render helpers
 * ============================================================ */
var ids = activeIds(state);
var accounts = [];
for (var ai = 0; ai < ids.length; ai++) {
var id = ids[ai];
var entry = state.entries[id] || { status: "idle", data: null, error: "", updatedAt: 0 };
var data = entry.data;
var kind = data && data.kind ? data.kind : (id === "deepseek" ? "balance" : "usage");
var periods = kind === "usage" && data && Array.isArray(data.periods) ? data.periods : [];
var items = kind === "balance" && data && Array.isArray(data.items) ? data.items : [];
var primary = null;
for (var pi2 = 0; pi2 < items.length; pi2++) {
if (items[pi2].total !== undefined && items[pi2].total !== null) { primary = items[pi2]; break; }
}
var worst = 0;
for (var wi = 0; wi < periods.length; wi++) worst = Math.max(worst, Number(periods[wi].percent) || 0);
accounts.push({
id: id,
meta: metaOf(id),
entry: entry,
kind: kind,
periods: periods,
items: items,
primary: primary,
worst: worst,
loading: entry.status === "loading" || (state.refreshing && !data && !entry.error),
});
}
var anyLoading = state.refreshing || accounts.some(function (a) { return a.loading; });
var anyError = accounts.some(function (a) { return !!a.entry.error; });
var overallColor = anyError ? T.error : accounts.length === 0 ? T.text3 : (anyLoading ? T.warn : T.success);
var lastUpdated = 0;
for (var li = 0; li < accounts.length; li++) lastUpdated = Math.max(lastUpdated, accounts[li].entry.updatedAt || 0);

function periodColor(period) {
return usageColor(Math.round(Number(period.percent) || 0));
}
function usageChip(period, keyPrefix) {
var pct = Math.round(Number(period.percent) || 0);
var color = periodColor(period);
var name = periodName(period);
var tooltip = name + " 已用 " + pct + "%";
if (period.resetsAt) tooltip += " · " + resetText(period.resetsAt) + " 重置";
if (period.spent !== undefined && period.limit !== undefined) tooltip += " · " + formatMoney(period.spent, period.currency) + " / " + formatMoney(period.limit, period.currency);
return h("span", {
key: keyPrefix + period.id,
title: tooltip,
style: {
display: "inline-flex",
alignItems: "center",
gap: 5,
padding: "2px 8px",
borderRadius: 999,
background: "color-mix(in srgb, " + color + " 10%, transparent)",
border: "1px solid color-mix(in srgb, " + color + " 24%, transparent)",
color: color,
fontSize: 11,
lineHeight: "17px",
fontWeight: 700,
fontVariantNumeric: "tabular-nums",
whiteSpace: "nowrap",
},
},
h("span", { style: { width: 4, height: 4, borderRadius: "50%", background: color, flex: "none" } }),
h("span", { style: { fontWeight: 500, opacity: 0.85 } }, name),
pct + "%"
);
}

function accountSubtitle(account) {
if (account.entry.error) return account.entry.error;
if (account.loading) return account.kind === "usage" ? "正在查询套餐用量…" : "正在查询余额…";
if (account.kind === "usage") {
if (!account.periods.length) return "接口未返回用量窗口";
var first = account.periods[0];
if (first.resetsAt) return periodName(first) + " " + resetText(first.resetsAt) + " 重置";
return account.entry.updatedAt ? "更新于 " + clockText(account.entry.updatedAt) : "";
}
if (account.data && account.data.available === false) return "当前账户不可用";
return account.entry.updatedAt ? "更新于 " + clockText(account.entry.updatedAt) : "";
}

function accountColor(account) {
if (account.entry.error) return T.error;
if (!account.entry.data) return account.loading ? T.warn : T.text3;
if (account.kind === "usage") return usageColor(account.worst);
if (account.data && account.data.available === false) return T.error;
return T.accent;
}

/* ----- root styles ----- */
var rootStyle = {
position: "fixed",
left: pos.visible ? pos.left : -9999,
top: pos.visible ? pos.top : -9999,
visibility: pos.visible ? "visible" : "hidden",
zIndex: Z_INDEX,
boxSizing: "border-box",
width: "max-content",
maxWidth: 400,
borderRadius: 18,
border: "1px solid color-mix(in srgb, " + T.accent + " 12%, " + T.border + ")",
background: "color-mix(in srgb, var(--dsw-specific-input-major,#ffffff) 92%, transparent)",
color: T.text,
backdropFilter: "blur(14px) saturate(1.4)",
WebkitBackdropFilter: "blur(14px) saturate(1.4)",
boxShadow: T.shadow + ", inset 0 1px 0 color-mix(in srgb, var(--dsw-alias-bg-base,#ffffff) 55%, transparent)",
fontFamily: T.font,
fontSize: 13,
lineHeight: "18px",
pointerEvents: "auto",
WebkitFontSmoothing: "antialiased",
cursor: dragging ? "grabbing" : "grab",
touchAction: dragging ? "none" : "auto",
userSelect: "none",
};

/* ----- collapsed pill ----- */
if (state.collapsed) {
var pillChips = [];
for (var ci = 0; ci < accounts.length; ci++) {
var account = accounts[ci];
if (ci > 0) {
pillChips.push(h("span", { key: "sep-" + ci, style: { color: T.text3, opacity: 0.45, margin: "0 3px" }, "aria-hidden": true }, "·"));
}
pillChips.push(h("span", { key: "name-" + account.id, style: { color: T.text3, fontWeight: 500, marginRight: 4, whiteSpace: "nowrap" } }, account.meta.short));
if (account.kind === "usage" && account.periods.length > 0) {
var pillPeriod = account.periods[0];
var pillPct = Math.round(Number(pillPeriod.percent) || 0);
pillChips.push(h("span", {
key: "chip-" + account.id,
className: "dsh-quota-num",
title: periodName(pillPeriod) + " 已用 " + pillPct + "%"
+ (account.periods.length > 1 ? "，其余 " + (account.periods.length - 1) + " 个窗口在卡片里" : "")
+ (pillPeriod.resetsAt ? " · " + resetText(pillPeriod.resetsAt) + " 重置" : ""),
style: { fontWeight: 700, color: usageColor(pillPct), fontVariantNumeric: "tabular-nums", marginRight: 6, whiteSpace: "nowrap" },
}, pillPct + "%"));
} else if (account.kind === "usage") {
pillChips.push(h("span", { key: "empty-" + account.id, className: "dsh-quota-num", style: { fontWeight: 700, color: T.text3 } }, account.entry.error ? "—" : "…"));
} else {
pillChips.push(h("span", { key: "amt-" + account.id, className: "dsh-quota-num", style: { fontWeight: 700, color: accountColor(account), fontVariantNumeric: "tabular-nums", marginRight: 6 } }, account.primary ? formatMoney(account.primary.total, account.primary.currency) : "—"));
}
}
if (!accounts.length) {
pillChips.push(h("span", { key: "none", className: "dsh-quota-num", style: { fontWeight: 700, color: T.text3 } }, "未选择账户"));
}
return h("div", {
ref: boxRef,
className: "dsh-quota-root",
style: Object.assign({}, rootStyle, { width: "auto", display: "flex", alignItems: "center", padding: 0 }),
title: "可拖动调整位置，单击展开",
},
h("div", {
role: "button",
tabIndex: 0,
className: "dsh-quota-pill",
onPointerDown: beginDrag,
onPointerMove: moveDrag,
onPointerUp: endDrag,
onPointerCancel: endDrag,
onKeyDown: function (e) {
if (e.key === "Enter" || e.key === " ") {
e.preventDefault();
toggleCollapsed();
}
},
onClick: function (e) {
if (suppressClickRef.current) {
suppressClickRef.current = false;
e.preventDefault();
return;
}
toggleCollapsed();
},
onMouseEnter: widgetHoverEnter,
onMouseLeave: widgetHoverLeave,
title: "悬停 0.2 秒展开卡片与明细，单击展开，可拖动调整位置",
style: {
display: "inline-flex", alignItems: "center", gap: 7,
border: "none", background: "transparent", cursor: "pointer",
padding: "8px 4px 8px 12px", borderRadius: 14, color: T.text,
fontFamily: T.font, fontSize: 12, lineHeight: "18px",
},
},
h("span", { className: anyLoading ? "dsh-quota-pulse" : undefined, style: dotStyle(overallColor) }),
h("span", { style: { color: T.text3, fontWeight: 500 } }, "额度"),
h("span", { style: { color: T.text3, opacity: 0.45 }, "aria-hidden": true }, "·"),
h("span", { className: "dsh-quota-num", style: { display: "inline-flex", alignItems: "center", fontVariantNumeric: "tabular-nums" } }, pillChips)
),
h("button", {
type: "button",
className: "dsh-quota-btn",
onClick: function (e) {
e.stopPropagation();
runRefresh(true);
},
disabled: anyLoading,
title: "立即刷新",
"aria-label": "立即刷新",
style: {
display: "inline-flex",
alignItems: "center",
justifyContent: "center",
width: 24,
height: 24,
margin: "0 4px 0 2px",
border: "none",
borderRadius: 8,
background: "transparent",
color: anyLoading ? T.accent : T.text3,
cursor: "pointer",
flex: "none",
},
}, anyLoading ? spinnerIcon(13) : refreshIcon())
);
}

/* ----- expanded card ----- */
var titleStyle = {
display: "flex",
alignItems: "center",
gap: 6,
fontSize: 11,
lineHeight: "15px",
fontWeight: 600,
color: T.text3,
letterSpacing: ".08em",
textTransform: "uppercase",
};
var amountStyle = {
fontSize: 21,
lineHeight: "26px",
fontWeight: 800,
fontVariantNumeric: "tabular-nums",
flex: "none",
};

var activeBtnBg = "color-mix(in srgb, " + T.accent + " 14%, transparent)";
var actions = [];
actions.push(iconButton("refresh", "立即刷新", refreshIcon(), function () {
runRefresh(true);
}, {
disabled: anyLoading,
style: { background: "transparent", color: anyLoading ? T.accent : T.text3 },
}));
actions.push(iconButton("detail", state.panel === "detail" ? "收起明细" : "查看明细", infoIcon(), function () {
togglePanel("detail");
}, {
style: { background: state.panel === "detail" ? activeBtnBg : "transparent", color: state.panel === "detail" ? T.accent : T.text3 },
}));
actions.push(iconButton("settings", state.panel === "settings" ? "收起设置" : "选择账户与密钥", switchIcon(), function () {
togglePanel("settings");
}, {
style: { background: state.panel === "settings" ? activeBtnBg : "transparent", color: state.panel === "settings" ? T.accent : T.text3 },
}));
actions.push(iconButton("close", "折叠为小悬浮球", closeIcon(), requestCollapse, {
style: { background: "transparent", color: T.text3 },
}));

var headerSubtitle = accounts.length === 0 ? "点开关按钮选择要显示的账户"
: anyLoading ? "正在刷新…"
: lastUpdated ? "更新于 " + clockText(lastUpdated)
: "—";

var header = h("div", { style: { display: "flex", alignItems: "center", gap: 12, padding: "11px 10px 11px 14px", minWidth: 210 } },
h("div", { style: { display: "flex", flexDirection: "column", gap: 2, minWidth: 0, flex: "1 1 auto" } },
h("div", { style: titleStyle },
h("span", { className: anyLoading ? "dsh-quota-pulse" : undefined, style: dotStyle(overallColor) }),
"账户额度",
anyLoading ? spinnerIcon(11) : null
),
h("div", { style: smallTextStyle(T.text3) }, headerSubtitle)
),
h("div", { style: { display: "flex", alignItems: "center", gap: 2, flex: "none", background: "color-mix(in srgb, " + T.text3 + " 7%, transparent)", borderRadius: 11, padding: "2px" } }, actions)
);

var accountRows = [];
if (!accounts.length) {
accountRows.push(h("div", { key: "empty", style: { padding: "4px 14px 12px", borderTop: "1px solid " + T.border, color: T.text3, fontSize: 12, lineHeight: "18px" } },
"尚未选择账户。点右上角开关按钮勾选 Kimi For Coding、OpenCode、OpenCode Go 或 DeepSeek；已配置 DSH 凭据的账户会自动出现。"
));
} else {
for (var ri = 0; ri < accounts.length; ri++) {
var acc = accounts[ri];
var valueEl;
if (acc.kind === "usage") {
if (acc.periods.length === 0) {
valueEl = h("span", { style: { fontSize: 17, lineHeight: "23px", fontWeight: 750, color: T.text3, fontVariantNumeric: "tabular-nums", flex: "none" } }, "—");
} else {
var chipEls = [];
var maxChips = 3;
for (var pk = 0; pk < acc.periods.length && pk < maxChips; pk++) chipEls.push(usageChip(acc.periods[pk], "card-"));
if (acc.periods.length > maxChips) {
chipEls.push(h("span", { key: "more", title: "展开明细查看全部 " + acc.periods.length + " 个窗口", style: { fontSize: 10, lineHeight: "16px", fontWeight: 700, color: T.text3, background: T.hover, borderRadius: 999, padding: "1px 7px", flex: "none" } }, "+" + (acc.periods.length - maxChips)));
}
valueEl = h("div", { style: { display: "flex", alignItems: "center", gap: 5, flexWrap: "wrap", justifyContent: "flex-end", flex: "none", maxWidth: 232 } }, chipEls);
}
} else {
valueEl = h("div", { style: Object.assign({}, amountStyle, { color: accountColor(acc) }) },
h("span", { key: "amt-" + acc.id + "-" + (acc.primary ? String(acc.primary.total) : ""), className: "dsh-quota-num" }, acc.primary ? formatMoney(acc.primary.total, acc.primary.currency) : "—")
);
}
accountRows.push(h("div", {
key: acc.id,
style: { display: "flex", alignItems: "center", gap: 10, padding: "8px 12px 8px 14px", borderTop: "1px solid " + T.border },
},
h("div", { style: { display: "flex", flexDirection: "column", gap: 1, minWidth: 0, flex: "1 1 auto" } },
h("div", { style: titleStyle },
h("span", { className: acc.loading ? "dsh-quota-pulse" : undefined, style: dotStyle(accountColor(acc)) }),
acc.meta.label,
acc.loading ? spinnerIcon(11) : null
),
h("div", { style: smallTextStyle(acc.entry.error ? T.error : T.text3) }, accountSubtitle(acc))
),
valueEl
));
}
}

var panelNode = null;

if (state.panel === "detail") {
var sections = [];
for (var di = 0; di < accounts.length; di++) {
var dacc = accounts[di];
var body;
if (dacc.entry.error && !dacc.entry.data) {
body = h("div", { style: { padding: "2px 12px 10px", color: T.text3, fontSize: 11, lineHeight: "16px" } }, dacc.entry.error);
} else if (dacc.kind === "usage") {
if (dacc.periods.length === 0) {
body = h("div", { style: { padding: "2px 12px 10px", color: T.text3, fontSize: 12, lineHeight: "18px" } }, "套餐接口未返回可显示的用量。");
} else {
body = h("div", { style: { paddingBottom: 4 } },
dacc.periods.map(function (period, index) {
var percent = Math.round(Number(period.percent) || 0);
var color = usageColor(percent);
return h("div", {
key: period.id || index,
style: {
margin: "6px 10px",
padding: "10px 12px",
borderRadius: 12,
background: T.hover,
border: "1px solid color-mix(in srgb, " + color + " 14%, transparent)",
},
},
h("div", { style: { display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12, marginBottom: 8 } },
h("span", { style: { fontSize: 11, lineHeight: "15px", color: T.text3, fontWeight: 600, letterSpacing: ".04em" } }, periodName(period) + " 用量"),
h("span", { style: { fontSize: 13, lineHeight: "18px", fontWeight: 750, color: color, fontVariantNumeric: "tabular-nums" } }, percent + "%")
),
h("div", { style: { height: 7, borderRadius: 4, background: "color-mix(in srgb, " + color + " 14%, transparent)", overflow: "hidden" } },
h("div", { className: "dsh-quota-bar", style: { height: "100%", width: percent + "%", borderRadius: 4, background: "linear-gradient(90deg, " + color + ", color-mix(in srgb, " + color + " 72%, transparent))" } })
),
period.spent !== undefined && period.limit !== undefined
? h("div", { style: Object.assign({}, smallTextStyle(T.text2), { marginTop: 6 }) }, "已用 " + formatMoney(period.spent, period.currency) + " / " + formatMoney(period.limit, period.currency))
: null,
period.resetsAt ? h("div", { style: Object.assign({}, smallTextStyle(T.text3), { marginTop: 6, display: "flex", gap: 4, alignItems: "center" }) }, clockIcon(), resetText(period.resetsAt) + " 重置") : null
);
})
);
}
} else {
var rows = dacc.items.map(function (item, index) {
var pieces = [];
if (item.used !== undefined && item.used !== null) pieces.push("已用 " + formatMoney(item.used, item.currency));
if (item.toppedUp !== undefined && item.toppedUp !== null) pieces.push("充值 " + formatMoney(item.toppedUp, item.currency));
if (item.granted !== undefined && item.granted !== null) {
if (item.used !== undefined && item.used !== null && item.toppedUp === undefined) pieces.push("总额 " + formatMoney(item.granted, item.currency));
else pieces.push("赠送 " + formatMoney(item.granted, item.currency));
}
return h("div", {
key: index,
style: { display: "flex", flexDirection: "column", gap: 3, padding: "7px 12px", borderTop: "1px solid " + T.border },
},
h("div", { style: { display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 } },
h("span", { style: { fontSize: 11, lineHeight: "15px", color: T.text3, fontWeight: 600 } }, item.label || ("币种 · " + item.currency)),
h("span", { style: { fontSize: 13, lineHeight: "18px", fontWeight: 700, color: T.accent, fontVariantNumeric: "tabular-nums" } }, formatMoney(item.total, item.currency))
),
pieces.length > 0 ? h("div", { style: smallTextStyle(T.text2) }, pieces.join(" · ")) : null
);
});
body = rows.length > 0 ? h("div", null, rows)
: h("div", { style: { padding: "2px 12px 10px", color: T.text3, fontSize: 12, lineHeight: "18px" } }, "余额接口未返回可显示的余额条目。");
}
sections.push(h("div", { key: "sec-" + dacc.id },
h("div", { style: { display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, padding: "7px 12px 2px", borderTop: "1px solid " + T.border } },
h("span", { style: { fontSize: 11, lineHeight: "15px", fontWeight: 600, color: T.text3, letterSpacing: ".06em" } }, dacc.meta.label),
dacc.entry.updatedAt ? h("span", { style: smallTextStyle(T.text3) }, clockText(dacc.entry.updatedAt)) : null
),
dacc.data && dacc.data.note ? h("div", { style: { padding: "2px 12px 0", color: T.text3, fontSize: 10, lineHeight: "14px" } }, dacc.data.note) : null,
body
));
}
if (!sections.length) sections.push(h("div", { key: "empty", style: { padding: "10px 14px 12px", borderTop: "1px solid " + T.border, color: T.text3, fontSize: 12, lineHeight: "18px" } }, "暂无可显示的账户。"));
panelNode = h("div", { key: "panel-detail", style: { padding: "2px 0 6px" } }, sections);
} else if (state.panel === "settings") {
var fieldLabel = { display: "block", fontSize: 11, lineHeight: "15px", fontWeight: 600, color: T.text3, letterSpacing: ".04em", margin: "0 0 5px" };
var fieldInput = {
boxSizing: "border-box",
width: "100%",
height: 32,
padding: "0 10px",
border: "1px solid " + T.borderStrong,
borderRadius: 9,
background: "var(--dsw-alias-bg-base,#ffffff)",
color: T.text,
fontFamily: T.font,
fontSize: 12,
lineHeight: "18px",
outline: "none",
};
var settingsId = ACCOUNT_ORDER.indexOf(state.settingsProvider) === -1 ? "kimi-coding" : state.settingsProvider;
var settingsMeta = metaOf(settingsId);

function accountToggle(optionId) {
var on = activeIds(stateRef.current).indexOf(optionId) !== -1;
return h("button", {
key: optionId,
type: "button",
className: "dsh-quota-btn",
onClick: function () {
setState(function (prev) {
var list = activeIds(prev).slice();
var at = list.indexOf(optionId);
if (at === -1) list.push(optionId); else list.splice(at, 1);
list.sort(function (a, b) { return canonicalIndex(a) - canonicalIndex(b); });
writeEnabled(list);
return Object.assign({}, prev, { enabled: list, settingsProvider: optionId });
});
},
style: {
display: "inline-flex",
alignItems: "center",
gap: 5,
padding: "4px 9px",
borderRadius: 999,
cursor: "pointer",
fontSize: 11,
lineHeight: "16px",
fontWeight: 600,
border: "1px solid " + (on ? "color-mix(in srgb, " + T.accent + " 40%, transparent)" : T.borderStrong),
background: on ? "color-mix(in srgb, " + T.accent + " 12%, transparent)" : "transparent",
color: on ? T.accent : T.text3,
},
}, on ? checkIcon() : plusIcon(), metaOf(optionId).short);
}

var accountChips = h("div", { style: { display: "flex", gap: 6, flexWrap: "wrap" } },
ACCOUNT_ORDER.map(accountToggle)
);

var accountOptions = ACCOUNT_ORDER.map(function (optionId) {
return { value: optionId, label: metaOf(optionId).label };
});
var selectedAccount = null;
for (var si = 0; si < accountOptions.length; si++) {
if (accountOptions[si].value === settingsId) { selectedAccount = accountOptions[si]; break; }
}
if (!selectedAccount) selectedAccount = accountOptions[0];

var providerSelect = h("div", { style: { position: "relative" } },
h("button", {
type: "button",
className: "dsh-quota-btn",
onClick: function () { setDropdownOpen(function (v) { return !v; }); },
style: Object.assign({}, fieldInput, { display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, cursor: "pointer", textAlign: "left" }),
},
h("span", { style: { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", flex: "1 1 auto" } }, selectedAccount.label),
chevronIcon(dropdownOpen)
),
dropdownOpen ? h("div", {
className: "dsh-quota-menu",
style: {
position: "absolute",
top: "calc(100% + 4px)",
left: 0,
right: 0,
zIndex: 20,
background: "var(--dsw-alias-bg-layer-3,#ffffff)",
border: "1px solid " + T.borderStrong,
borderRadius: 10,
boxShadow: T.shadow,
padding: 4,
maxHeight: 220,
overflowY: "auto",
},
}, accountOptions.map(function (option, index) {
var active = option.value === settingsId;
return h("button", {
key: option.value || index,
type: "button",
className: "dsh-quota-btn dsh-quota-menu-item",
onClick: function () {
setDropdownOpen(false);
writeStorage(STORAGE_SETTINGS_PROVIDER, option.value);
setState(function (prev) {
if (prev.settingsProvider === option.value) return prev;
return Object.assign({}, prev, { settingsProvider: option.value });
});
},
style: {
display: "flex",
alignItems: "center",
justifyContent: "space-between",
gap: 8,
width: "100%",
padding: "8px 10px",
border: "none",
borderRadius: 7,
background: active ? "color-mix(in srgb, " + T.accent + " 12%, transparent)" : "transparent",
color: active ? T.accent : T.text,
fontSize: 12,
lineHeight: "18px",
cursor: "pointer",
textAlign: "left",
boxShadow: active ? "inset 3px 0 0 " + T.accent : "none",
animationDelay: (index * 20) + "ms",
},
},
h("span", { style: { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" } }, option.label),
active ? checkIcon() : null
);
})) : null
);

var keyInput = h("div", null,
h("label", { style: fieldLabel }, "API Key（可选，留空则使用 DSH 凭据 " + settingsMeta.credential + "）"),
h("div", { style: { display: "flex", gap: 6 } },
h("input", {
key: "key-" + settingsId + "-" + ((state.keys[settingsId] || "") ? "set" : "empty"),
ref: keyRef,
type: showKey ? "text" : "password",
defaultValue: state.keys[settingsId] || "",
placeholder: settingsId === "custom" ? "留空则使用厂商 apiKeyEnv" : "sk-...",
autoComplete: "off",
spellCheck: false,
style: fieldInput,
}),
h("button", {
type: "button",
className: "dsh-quota-btn",
onClick: function () { setShowKey(function (v) { return !v; }); },
title: showKey ? "隐藏 Key" : "显示 Key",
"aria-label": showKey ? "隐藏 Key" : "显示 Key",
style: buttonStyle({ background: T.hover, color: T.text2, height: 30, borderRadius: 8 }),
}, showKey ? eyeOffIcon() : eyeIcon())
)
);

var fields = null;
if (settingsId === "kimi-coding") {
fields = h("div", { style: { display: "flex", flexDirection: "column", gap: 9 } },
keyInput,
h("div", { style: smallTextStyle(T.text3) }, "查询 api.kimi.com/coding/v1/usages 的 5 小时 / 每周 / 每月额度；Kimi For Coding 订阅密钥来自 Kimi Code 控制台。")
);
} else if (settingsId === "opencode") {
fields = h("div", { style: { display: "flex", flexDirection: "column", gap: 9 } },
keyInput,
h("div", null,
h("label", { style: fieldLabel }, "组织 ID（可选，x-org-id）"),
h("input", {
key: "org-" + state.org,
ref: orgRef,
type: "text",
defaultValue: state.org || "",
placeholder: "wrk_...（留空则用 DSH 凭据 OPENCODE_ORG_ID）",
autoComplete: "off",
spellCheck: false,
style: fieldInput,
})
),
h("div", { style: smallTextStyle(T.text3) }, "OpenCode Zen 没有订阅窗口接口，这里读取 Console 预算（opencode.ai/console/api/policies/current-budgets），按已用金额 / 上限显示；组织 ID 与该预算所属工作区一致。")
);
} else if (settingsId === "opencode-go") {
fields = h("div", { style: { display: "flex", flexDirection: "column", gap: 9 } },
keyInput,
h("div", { style: smallTextStyle(T.text3) }, "查询 opencode.ai/zen/go/v1/usage，显示 5 小时 / 每周 / 每月三个窗口的已用百分比；密钥与 OpenCode 相同（OPENCODE_API_KEY）。")
);
} else if (settingsId === "deepseek") {
fields = h("div", { style: { display: "flex", flexDirection: "column", gap: 9 } },
keyInput,
h("div", null,
h("label", { style: fieldLabel }, "余额接口地址（官方 Key 保持默认）"),
h("input", {
key: "url-" + state.bases.deepseek,
ref: urlRef,
type: "text",
defaultValue: state.bases.deepseek || DEFAULT_BASE_URL,
placeholder: DEFAULT_BASE_URL,
autoComplete: "off",
spellCheck: false,
style: fieldInput,
})
),
h("div", { style: smallTextStyle(T.text3) }, "查询 api.deepseek.com/user/balance；兼容服务可填写其 /user/balance 基地址。")
);
} else {
var vendorOptions = [{ value: "manual", label: "手动填写" }];
for (var vi = 0; vi < state.providers.length; vi++) {
var vp = state.providers[vi];
if (BUILTIN_ORDER.indexOf(vp.id) !== -1) continue;
vendorOptions.push({ value: vp.id, label: (vp.name || vp.id) + "（" + vp.id + "）" });
}
var selectedVendor = null;
for (var vj = 0; vj < vendorOptions.length; vj++) {
if (vendorOptions[vj].value === state.custom.vendor) { selectedVendor = vendorOptions[vj]; break; }
}
if (!selectedVendor) {
selectedVendor = { value: state.custom.vendor, label: state.custom.vendor };
vendorOptions.push(selectedVendor);
}
var selectedVendorInfo = null;
for (var vk = 0; vk < state.providers.length; vk++) {
if (state.providers[vk].id === state.custom.vendor) { selectedVendorInfo = state.providers[vk]; break; }
}
var vendorSelect = h("div", { style: { position: "relative" } },
h("button", {
type: "button",
className: "dsh-quota-btn",
onClick: function () { setVendorDropdownOpen(function (v) { return !v; }); },
style: Object.assign({}, fieldInput, { display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, cursor: "pointer", textAlign: "left" }),
},
h("span", { style: { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", flex: "1 1 auto" } }, selectedVendor.label),
chevronIcon(vendorDropdownOpen)
),
vendorDropdownOpen ? h("div", {
className: "dsh-quota-menu",
style: {
position: "absolute",
top: "calc(100% + 4px)",
left: 0,
right: 0,
zIndex: 20,
background: "var(--dsw-alias-bg-layer-3,#ffffff)",
border: "1px solid " + T.borderStrong,
borderRadius: 10,
boxShadow: T.shadow,
padding: 4,
maxHeight: 180,
overflowY: "auto",
},
}, vendorOptions.map(function (vendor, index) {
var active = vendor.value === state.custom.vendor;
return h("button", {
key: vendor.value || index,
type: "button",
className: "dsh-quota-btn dsh-quota-menu-item",
onClick: function () {
setVendorDropdownOpen(false);
setState(function (prev) {
if (prev.custom.vendor === vendor.value) return prev;
var next = Object.assign({}, prev, { custom: Object.assign({}, prev.custom, { vendor: vendor.value }) });
for (var pz = 0; pz < prev.providers.length; pz++) {
if (prev.providers[pz].id === vendor.value && prev.providers[pz].baseURL) {
next.custom = Object.assign({}, next.custom, { baseUrl: prev.providers[pz].baseURL });
break;
}
}
var keys = Object.assign({}, prev.keys);
keys.custom = readStorage(keyStorageKey("custom"));
next.keys = keys;
return next;
});
},
style: {
display: "flex",
alignItems: "center",
justifyContent: "space-between",
gap: 8,
width: "100%",
padding: "8px 10px",
border: "none",
borderRadius: 7,
background: active ? "color-mix(in srgb, " + T.accent + " 12%, transparent)" : "transparent",
color: active ? T.accent : T.text,
fontSize: 12,
lineHeight: "18px",
cursor: "pointer",
textAlign: "left",
boxShadow: active ? "inset 3px 0 0 " + T.accent : "none",
animationDelay: (index * 20) + "ms",
},
},
h("span", { style: { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" } }, vendor.label),
active ? checkIcon() : null
);
})) : null
);

fields = h("div", { style: { display: "flex", flexDirection: "column", gap: 9 } },
h("div", null,
h("label", { style: fieldLabel }, "厂商（来自 DSH 模型列表）"),
vendorSelect
),
selectedVendorInfo && selectedVendorInfo.apiKeyEnv ? h("div", { style: { padding: "6px 10px", borderRadius: 8, background: T.hover, color: T.text2, fontSize: 11, lineHeight: "16px" } },
"密钥将自动使用 DSH 凭据 " + selectedVendorInfo.apiKeyEnv + "；填写下面的 Key 可覆盖。"
) : null,
keyInput,
h("div", null,
h("label", { style: fieldLabel }, "接口 Base URL"),
h("input", {
key: "custom-url-" + state.custom.baseUrl,
ref: customUrlRef,
type: "text",
defaultValue: state.custom.baseUrl,
placeholder: "https://example.com",
autoComplete: "off",
spellCheck: false,
style: fieldInput,
})
),
h("div", null,
h("label", { style: fieldLabel }, "接口路径"),
h("input", {
key: "path-" + state.custom.path,
ref: pathRef,
type: "text",
defaultValue: state.custom.path,
placeholder: "留空自动探测，例如 /user/balance",
autoComplete: "off",
spellCheck: false,
style: fieldInput,
})
),
h("div", null,
h("label", { style: fieldLabel }, "返回类型"),
h("select", {
key: "kind-" + state.custom.kind,
ref: kindRef,
defaultValue: state.custom.kind,
style: fieldInput,
},
h("option", { value: "balance" }, "余额（total_balance / balance）"),
h("option", { value: "usage" }, "用量（usage.rolling/weekly/monthly）")
)
),
h("div", { style: smallTextStyle(T.text3) }, "自定义接口经 DSH 宿主代理查询，密钥默认使用该厂商在 DSH 中配置的 apiKeyEnv；路径留空时宿主会自动尝试常见额度路径。其他服务商就是从这里接入的。")
);
}

panelNode = h("div", { key: "panel-settings", style: { borderTop: "1px solid " + T.border, padding: "10px 12px 12px", display: "flex", flexDirection: "column", gap: 9 } },
h("div", null,
h("label", { style: fieldLabel }, "显示哪些账户"),
accountChips
),
h("div", null,
h("label", { style: fieldLabel }, "账户设置"),
providerSelect
),
fields,
h("div", { style: { display: "flex", gap: 8, justifyContent: "flex-end", flexWrap: "wrap" } },
(state.keys[settingsId] || "") ? h("button", {
type: "button",
className: "dsh-quota-btn dsh-quota-danger",
onClick: clearSettings,
style: { border: "1px solid " + T.border, background: "transparent", color: T.error, borderRadius: 9, padding: "5px 10px", fontSize: 12, lineHeight: "18px", cursor: "pointer" },
}, "清除本地 Key") : null,
h("button", {
type: "button",
className: "dsh-quota-btn",
onClick: resetPosition,
style: { border: "1px solid " + T.borderStrong, background: "transparent", color: T.text2, borderRadius: 9, padding: "5px 10px", fontSize: 12, lineHeight: "18px", cursor: "pointer" },
}, "恢复默认位置"),
h("button", {
type: "button",
className: "dsh-quota-btn dsh-quota-save",
onClick: saveSettings,
style: { border: "none", background: T.accent, color: "#ffffff", borderRadius: 9, padding: "5px 12px", fontSize: 12, lineHeight: "18px", fontWeight: 600, cursor: "pointer" },
}, "保存并查询")
)
);
}

return h("div", {
ref: boxRef,
className: "dsh-quota-root",
style: rootStyle,
title: "可拖动调整位置，移开鼠标自动收起",
onPointerDown: beginDrag,
onPointerMove: moveDrag,
onPointerUp: endDrag,
onPointerCancel: endDrag,
},
header,
accountRows,
panelNode
);
}

/* ============================================================
 * Plugin surface: register into the shell overlay slot.
 * ============================================================ */
var inject = ["slots"];

function apply(ctx) {
ctx.effect(ensureStyle, "dsh-plugin-quota styles");
var register = function () {
return ctx.slots.register({ name: "shell.overlay", id: "dsh-plugin-quota" }, QuotaWidget);
};
if (ctx.slots && typeof ctx.slots.inject === "function") {
ctx.effect(function () {
return ctx.slots.inject("shell.overlay", register);
}, "dsh-plugin-quota overlay");
} else {
ctx.effect(register, "dsh-plugin-quota overlay");
}
}
exports.apply = apply;
exports.inject = inject;
return module.exports;
}
});
