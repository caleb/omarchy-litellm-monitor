.pragma library

// Pure helpers for the LiteLLM Usage plugin: HTTP, parsing, window math,
// formatting. No QML state. All remote payloads pass through the validators
// here before reaching QML properties.

var MAX_RESPONSE_BYTES = 4 * 1024 * 1024;
var MAX_ACTIVITY_ROWS = 400;
var MAX_MODELS_PER_DAY = 200;
var MAX_NAME_LEN = 128;
var MAX_PAGES = 40;
var PAGE_SIZE = 50;

function clampNum(v, max) {
  var n = Number(v);
  if (!isFinite(n) || n < 0) return 0;
  return n > max ? max : n;
}

function sanitizeName(s) {
  if (typeof s !== "string") return "";
  var out = s.replace(/[\x00-\x1f\x7f<>]/g, "").trim();
  return out.length > MAX_NAME_LEN ? out.substring(0, MAX_NAME_LEN) : out;
}

// ---- Dates (local calendar; the dashboard labels daily rows by local date) ----

function isoDate(d) {
  var m = d.getMonth() + 1;
  var day = d.getDate();
  return d.getFullYear() + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day;
}

function addDays(iso, n) {
  var p = iso.split("-");
  var d = new Date(Date.UTC(Number(p[0]), Number(p[1]) - 1, Number(p[2])));
  d.setUTCDate(d.getUTCDate() + n);
  return isoDate(d);
}

// Monday-start ISO week, matching the LiteLLM dashboard.
function weekStart(todayIso) {
  var p = todayIso.split("-");
  var d = new Date(Date.UTC(Number(p[0]), Number(p[1]) - 1, Number(p[2])));
  var dow = d.getUTCDay(); // 0=Sun
  return addDays(todayIso, dow === 0 ? -6 : 1 - dow);
}

// Window bounds for one fetch covering today, this week, and this month.
function windows(nowMs) {
  var d = new Date(nowMs);
  var today = isoDate(d);
  var ws = weekStart(today);
  var ms = today.substring(0, 7) + "-01";
  return {
    today: today,
    weekStart: ws,
    monthStart: ms,
    fetchStart: ws < ms ? ws : ms,
    fetchEnd: today
  };
}

// ---- Configuration ----

function validateConfig(raw) {
  var out = { ok: false, error: "invalid", config: null };
  if (!raw || typeof raw !== "object") return out;
  var baseUrl = typeof raw.baseUrl === "string" ? raw.baseUrl.trim().replace(/\/+$/, "") : "";
  if (baseUrl.length === 0 || baseUrl.length > 512) return out;
  if (!/^https?:\/\//i.test(baseUrl)) {
    out.error = "URL must start with http:// or https://";
    return out;
  }
  var apiKey = typeof raw.apiKey === "string" ? raw.apiKey.trim() : "";
  if (apiKey.length < 1 || apiKey.length > 512 || !/^[\x20-\x7e]+$/.test(apiKey)) {
    out.error = "API key must be printable, 1-512 characters";
    return out;
  }
  var userId = typeof raw.userId === "string" ? sanitizeName(raw.userId) : "";
  var modes = { spend: 1, tokens: 1, both: 1 };
  var barLabel = modes[raw.barLabel] ? raw.barLabel : "spend";
  out.ok = true;
  out.config = { baseUrl: baseUrl, apiKey: apiKey, userId: userId, barLabel: barLabel };
  return out;
}

// ---- HTTP ----

// GET with Bearer auth. cb(err, text, status): exactly one call per request.
function request(url, apiKey, timeoutMs, cb) {
  var done = false;
  var reply = function (err, text, status) {
    if (done) return;
    done = true;
    cb(err, text, status);
  };
  var xhr = new XMLHttpRequest();
  xhr.timeout = timeoutMs;
  xhr.onreadystatechange = function () {
    if (xhr.readyState !== 4) return;
    if (xhr.status === 0) {
      reply("network error", null, 0);
      return;
    }
    if (xhr.status < 200 || xhr.status >= 300) {
      reply("HTTP " + xhr.status, null, xhr.status);
      return;
    }
    var t = xhr.responseText;
    if (typeof t !== "string" || t.length === 0) {
      reply("empty response", null, xhr.status);
      return;
    }
    if (t.length > MAX_RESPONSE_BYTES) {
      reply("response too large", null, xhr.status);
      return;
    }
    reply(null, t, xhr.status);
  };
  xhr.ontimeout = function () { reply("timed out", null, 0); };
  xhr.onerror = function () { reply("network error", null, 0); };
  try {
    xhr.open("GET", url, true);
    xhr.setRequestHeader("Authorization", "Bearer " + apiKey);
    xhr.send();
  } catch (e) {
    reply("request failed", null, 0);
  }
}

function activityUrl(cfg, w) {
  var u = cfg.baseUrl + "/user/daily/activity?start_date=" + w.fetchStart + "&end_date=" + w.fetchEnd;
  if (cfg.userId) u += "&user_id=" + encodeURIComponent(cfg.userId);
  return u;
}

function modelInfoUrl(cfg, page) {
  return cfg.baseUrl + "/v2/model/info?include_team_models=true&page=" + page + "&size=" + PAGE_SIZE;
}

// ---- Parsing (validated; junk rows dropped) ----

function emptyMetrics() {
  return { spend: 0, prompt: 0, completion: 0, total: 0, requests: 0 };
}

function parseMetrics(m) {
  if (!m || typeof m !== "object") return null;
  return {
    spend: clampNum(m.spend, 1e10),
    prompt: clampNum(m.prompt_tokens, 1e13),
    completion: clampNum(m.completion_tokens, 1e13),
    total: clampNum(m.total_tokens, 1e13),
    requests: clampNum(m.api_requests, 1e9)
  };
}

// Response of /user/daily/activity -> array of {date, metrics, models}.
function parseActivity(text) {
  var obj;
  try { obj = JSON.parse(text); } catch (e) { return null; }
  if (!obj || typeof obj !== "object" || !Array.isArray(obj.results)) return null;
  var rows = [];
  var src = obj.results.slice(0, MAX_ACTIVITY_ROWS);
  for (var i = 0; i < src.length; i++) {
    var r = src[i];
    if (!r || typeof r !== "object" || typeof r.date !== "string") continue;
    if (!/^\d{4}-\d{2}-\d{2}$/.test(r.date)) continue;
    var metrics = parseMetrics(r.metrics);
    if (!metrics) continue;
    var models = {};
    var bm = r.breakdown && typeof r.breakdown === "object"
      && r.breakdown.models && typeof r.breakdown.models === "object"
      ? r.breakdown.models : null;
    if (bm) {
      var names = Object.keys(bm).slice(0, MAX_MODELS_PER_DAY);
      for (var j = 0; j < names.length; j++) {
        var name = sanitizeName(names[j]);
        var mm = bm[names[j]] && parseMetrics(bm[names[j]].metrics);
        if (name && mm) models[name] = mm;
      }
    }
    rows.push({ date: r.date, metrics: metrics, models: models });
  }
  return rows;
}

// Response of one /v2/model/info page -> {rows, done}.
function parseModelInfo(text) {
  var obj;
  try { obj = JSON.parse(text); } catch (e) { return null; }
  if (!obj || !Array.isArray(obj.data)) return null;
  var rows = [];
  var src = obj.data.slice(0, PAGE_SIZE);
  for (var i = 0; i < src.length; i++) {
    var d = src[i];
    if (!d || typeof d !== "object") continue;
    var name = sanitizeName(d.model_name);
    var info = d.model_info;
    if (!name || !info || typeof info !== "object") continue;
    rows.push({
      name: name,
      inPerMtok: clampNum(info.input_cost_per_token, 100) * 1e6,
      outPerMtok: clampNum(info.output_cost_per_token, 100) * 1e6
    });
  }
  return { rows: rows, done: src.length < PAGE_SIZE };
}

// ---- Aggregation ----

function sumInto(dst, src) {
  dst.spend += src.spend;
  dst.prompt += src.prompt;
  dst.completion += src.completion;
  dst.total += src.total;
  dst.requests += src.requests;
}

function aggregate(rows, w) {
  var periods = {
    today: { start: w.today, end: w.today },
    week: { start: w.weekStart, end: w.fetchEnd },
    month: { start: w.monthStart, end: w.fetchEnd }
  };
  var out = {};
  Object.keys(periods).forEach(function (key) {
    var agg = emptyMetrics();
    agg.models = {};
    var start = periods[key].start, end = periods[key].end;
    rows.forEach(function (r) {
      if (r.date < start || r.date > end) return;
      sumInto(agg, r.metrics);
      Object.keys(r.models).forEach(function (name) {
        if (!agg.models[name]) agg.models[name] = emptyMetrics();
        sumInto(agg.models[name], r.models[name]);
      });
    });
    var list = Object.keys(agg.models).map(function (name) {
      var m = agg.models[name];
      m.name = name;
      return m;
    }).sort(function (a, b) { return b.spend - a.spend || b.total - a.total; });
    agg.modelList = list;
    out[key] = agg;
  });
  return out;
}

// ---- Formatting ----

function fmtCompact(n) {
  if (n >= 1e9) return (n / 1e9).toFixed(1).replace(/\.0$/, "") + "B";
  if (n >= 1e6) return (n / 1e6).toFixed(1).replace(/\.0$/, "") + "M";
  if (n >= 1e3) return (n / 1e3).toFixed(1).replace(/\.0$/, "") + "K";
  return String(Math.round(n));
}

function fmtMoney(v) {
  if (v >= 1000) return "$" + Math.round(v).toLocaleString("en-US");
  if (v >= 100) return "$" + v.toFixed(1);
  if (v >= 0.005) return "$" + v.toFixed(2);
  if (v > 0) return "<$0.01";
  return "$0.00";
}

function fmtPrice(v) {
  if (v <= 0) return "—";
  if (v >= 100) return "$" + Math.round(v);
  if (v >= 1) return "$" + v.toFixed(2);
  return "$" + v.toFixed(3);
}

function barLabel(mode, today) {
  var spend = fmtMoney(today.spend);
  var tokens = fmtCompact(today.total);
  if (mode === "tokens") return tokens;
  if (mode === "both") return spend + " · " + tokens;
  return spend;
}
