.pragma library

// Pure JS domain models & security/validation helpers for OMX-GitHUD-LFS.
// Tested directly by Node in tests/test_model.mjs.

var RULES = ["watched", "failures", "all"];
var MAX_REPOS = 50;
var MAX_RECENT = 50;
var MAX_SEGMENTS = 14;
var RECENT_WINDOW_MS = 24 * 3600 * 1000;
var SEEN_TTL_MS = 48 * 3600 * 1000;
var MAX_RESPONSE_CHARS = 4 * 1024 * 1024;

var TRAFFIC_STEPS = [1, 4, 16, 64];
var TRAFFIC_WINDOWS = [14, 30, 90];
var TOP_TRAFFIC_REPOS = 16;
var MORE_TRAFFIC_REPOS = 36;
var WARN_TRAFFIC_REQUESTS = 200;
var TOP_REFERRERS = 5;
var MAX_LOG_LINES = 60;
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
var DAY_MS = 86400000;

function cp(code) { return String.fromCodePoint(code); }

var GLYPHS = {
  idle: cp(0xF040D),
  running: cp(0xF0772),
  queued: cp(0xF0150),
  waiting: cp(0xF03E6),
  passed: cp(0xF05E1),
  failed: cp(0xF015A),
  cancelled: cp(0xF073A),
  other: cp(0xF05E1),
  bell: cp(0xF009A),
  bellOff: cp(0xF009C),
  problem: cp(0xF002A)
};

// Strip markup/control characters before handing dynamic strings to shared Omarchy sinks.
function sanitizePlainText(value, maxLen) {
  var s = String(value === undefined || value === null ? "" : value);
  s = s.replace(/[\u0000-\u001f\u007f]+/g, " ")
       .replace(/[<>]/g, "")
       .replace(/&([a-zA-Z0-9#]+);/g, "$1")
       .trim();
  return maxLen && maxLen > 0 ? s.slice(0, maxLen) : s;
}

function fileUrlPath(url) {
  var s = String(url || "");
  if (s.indexOf("file://") === 0) s = s.slice(7);
  return decodeURIComponent(s);
}

function safeGithubUrl(value) {
  var url = typeof value === "string" ? value : "";
  return url.length <= 500 && /^https:\/\/github\.com\/[A-Za-z0-9_.\-\/?=&%#]+$/.test(url) ? url : "";
}

function safeHttpsUrl(value) {
  var url = typeof value === "string" ? value : "";
  return url.length <= 500 && /^https:\/\/[A-Za-z0-9.-]+(?::\d+)?\/[A-Za-z0-9_.\-\/?=&%#~+]*$/.test(url) ? url : "";
}

function shallow(obj) {
  var out = {};
  if (!obj) return out;
  var keys = Object.keys(obj);
  for (var i = 0; i < keys.length; i++) out[keys[i]] = obj[keys[i]];
  return out;
}

function fmtNum(n) {
  return String(Math.round(Number(n) || 0)).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

function compactNum(n) {
  n = Number(n) || 0;
  if (n < 1000) return String(Math.round(n));
  var s = n >= 100000 ? Math.round(n / 1000) + "k" : (Math.round(n / 100) / 10).toFixed(1) + "k";
  return s.replace(".0k", "k");
}

function pad2(n) { return n < 10 ? "0" + n : String(n); }

function ago(ms) {
  if (!isFinite(ms) || ms < 0) return "just now";
  var s = Math.floor(ms / 1000);
  if (s < 45) return "just now";
  var m = Math.floor(s / 60);
  if (m < 60) return m + "m ago";
  var h = Math.floor(m / 60);
  if (h < 48) return h + "h ago";
  return Math.floor(h / 24) + "d ago";
}

function durationText(ms) {
  if (!isFinite(ms) || ms <= 0) return "";
  var s = Math.floor(ms / 1000);
  if (s < 60) return s + "s";
  var m = Math.floor(s / 60);
  var rem = s % 60;
  if (m < 60) return m + "m " + (rem < 10 ? "0" : "") + rem + "s";
  return Math.floor(m / 60) + "h " + (m % 60) + "m";
}

// ---------- GitHub Actions CI ----------

var RUN_FIELDS = "{id,name,title:.display_title,status,conclusion,branch:.head_branch,"
  + "actor:.actor.login,trigger:.triggering_actor.login,url:.html_url,created:.created_at,"
  + "started:.run_started_at,updated:.updated_at,attempt:.run_attempt}";
var JOBS_FILTER = "{total:.total_count,jobs:[.jobs[]|{name,status,conclusion,"
  + "started:.started_at,completed:.completed_at,"
  + "step:([.steps[]?|select(.conclusion==\"failure\")|.name]|first)}]}";

function meRequest() { return { id: "me", kind: "me", path: "user", jq: "{login}" }; }
function choicesRequest() {
  return { id: "choices", kind: "choices", path: "user/repos?per_page=100&sort=pushed", jq: "[.[].full_name]" };
}
function repoPath(repo, rest) { return "repos/" + repo + rest; }
function repoEndpoint(rest) { return "repos/{owner}/{repo}" + rest; }

function listRequest(repo) {
  var rest = "/actions/runs?per_page=30";
  return {
    id: "list:" + repo, kind: "list", repo: repo,
    path: repoPath(repo, rest), endpoint: repoEndpoint(rest),
    jq: "{runs:[.workflow_runs[]|" + RUN_FIELDS + "]}"
  };
}

function jobsRequest(repo, id) {
  var rest = "/actions/runs/" + id + "/jobs?per_page=100&filter=latest";
  return {
    id: "jobs:" + repo + "#" + id, kind: "jobs", repo: repo, runId: id,
    path: repoPath(repo, rest), endpoint: repoEndpoint(rest),
    jq: JOBS_FILTER
  };
}

function etagFor(request, etags, jobs, listed) {
  if (request.then) return "";
  if (request.kind === "jobs" && !jobs[request.repo + "#" + request.runId]) return "";
  if (request.kind === "list" && !listed[request.repo]) return "";
  return etags[request.path] || "";
}

function ghArgv(request, etag) {
  var argv = ["env", "gh", "api", "--include", "--method", "GET", request.endpoint || request.path, "--jq", request.jq];
  if (etag) argv.push("--header", "If-None-Match: " + etag);
  return argv;
}

function ghEnvironment(request) {
  return {
    GH_PROMPT_DISABLED: "1",
    GH_NO_UPDATE_NOTIFIER: "1",
    GH_REPO: request.repo ? String(request.repo) : ""
  };
}

function parseResponse(stdout) {
  var text = String(stdout || "");
  var out = { code: 0, etag: "", remaining: -1, reset: 0, retryAfter: 0, body: "" };
  if (text.length > MAX_RESPONSE_CHARS) return out;
  var match = text.match(/^HTTP\/[\d.]+ (\d{3})/);
  if (!match) return out;
  out.code = parseInt(match[1], 10);
  var split = text.search(/\r?\n\r?\n/);
  var head = split >= 0 ? text.slice(0, split) : text;
  out.body = split >= 0 ? text.slice(split).replace(/^\s+/, "") : "";
  var lines = head.split(/\r?\n/);
  for (var i = 1; i < lines.length; i++) {
    var colon = lines[i].indexOf(":");
    if (colon < 0) continue;
    var name = lines[i].slice(0, colon).toLowerCase();
    var value = lines[i].slice(colon + 1).trim();
    if (name === "etag") out.etag = value.slice(0, 200);
    else if (name === "x-ratelimit-remaining") out.remaining = parseInt(value, 10);
    else if (name === "x-ratelimit-reset") out.reset = parseInt(value, 10);
    else if (name === "retry-after") out.retryAfter = parseInt(value, 10);
  }
  return out;
}

function classify(response, exitCode, stderr) {
  var code = response.code;
  if (exitCode === 127) return "missing";
  if (code === 200 || code === 304) return "";
  if (code === 401 || exitCode === 4 || /gh auth login/.test(String(stderr || ""))) return "auth";
  if (code === 429 || (code === 403 && (response.remaining === 0 || response.retryAfter > 0))) return "rate";
  if (code === 403 || code === 404) return "notfound";
  return "network";
}

function pauseUntil(response, now) {
  var at = now + 60 * 1000;
  if (response.retryAfter > 0) at = Math.max(at, now + response.retryAfter * 1000);
  if (response.remaining === 0 && response.reset > 0) at = Math.max(at, response.reset * 1000);
  return Math.min(at, now + 3600 * 1000);
}

function validRepo(name) {
  var value = String(name || "");
  if (value.length > 140 || !/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(value)) return false;
  var parts = value.split("/");
  return parts[0] !== "." && parts[0] !== ".." && parts[1] !== "." && parts[1] !== "..";
}

function stamp(value) {
  var at = typeof value === "string" ? Date.parse(value) : NaN;
  return isFinite(at) ? at : 0;
}

function normalizeRun(raw, repo) {
  if (!raw || typeof raw !== "object" || !Number.isSafeInteger(raw.id) || raw.id <= 0) return null;
  var created = stamp(raw.created);
  return {
    key: repo + "#" + raw.id,
    repo: repo,
    id: raw.id,
    name: sanitizePlainText(raw.name, 160) || sanitizePlainText(raw.title, 160) || "Workflow",
    status: sanitizePlainText(raw.status, 32),
    conclusion: sanitizePlainText(raw.conclusion, 32),
    branch: sanitizePlainText(raw.branch, 120),
    actor: sanitizePlainText(raw.actor, 64),
    trigger: sanitizePlainText(raw.trigger, 64),
    url: safeGithubUrl(raw.url),
    created: created,
    started: stamp(raw.started) || created,
    updated: stamp(raw.updated),
    attempt: Number.isSafeInteger(raw.attempt) && raw.attempt > 0 ? raw.attempt : 1
  };
}

function normalizeRuns(json, repo) {
  var raw = json && Array.isArray(json.runs) ? json.runs.slice(0, 100) : [];
  var out = [];
  for (var i = 0; i < raw.length; i++) {
    var run = normalizeRun(raw[i], repo);
    if (run) out.push(run);
  }
  return out;
}

function normalizeChoices(json) {
  return (Array.isArray(json) ? json : []).filter(validRepo).slice(0, 200);
}

function phase(run) {
  if (run.status === "completed") {
    var c = run.conclusion;
    if (c === "success") return "passed";
    if (c === "failure" || c === "timed_out" || c === "startup_failure") return "failed";
    if (c === "cancelled") return "cancelled";
    if (c === "action_required") return "waiting";
    return "other";
  }
  if (run.status === "waiting") return "waiting";
  if (run.status === "in_progress") return "running";
  return "queued";
}

function jobState(job) {
  if (job.status === "completed") {
    if (job.conclusion === "failure" || job.conclusion === "timed_out") return "failed";
    return job.conclusion === "cancelled" ? "idle" : "done";
  }
  return job.status === "in_progress" ? "active" : "idle";
}

var SEGMENT_RANK = { done: 0, idle: 1, active: 2, failed: 3 };

function segments(states, max) {
  if (states.length <= max) return states;
  var out = [];
  for (var i = 0; i < max; i++) {
    var worst = "done";
    var end = Math.floor((i + 1) * states.length / max);
    for (var j = Math.floor(i * states.length / max); j < end; j++) {
      if (SEGMENT_RANK[states[j]] > SEGMENT_RANK[worst]) worst = states[j];
    }
    out.push(worst);
  }
  return out;
}

function jobSummary(json) {
  var raw = json && Array.isArray(json.jobs) ? json.jobs.slice(0, 100) : [];
  var jobs = [];
  var failed = [];
  var finished = 0;
  var step = "";
  for (var i = 0; i < raw.length; i++) {
    var j = raw[i] || {};
    var item = {
      name: sanitizePlainText(j.name, 140) || "job",
      status: sanitizePlainText(j.status, 32),
      conclusion: sanitizePlainText(j.conclusion, 32),
      state: jobState(j),
      started: stamp(j.started),
      completed: stamp(j.completed),
      step: sanitizePlainText(j.step, 140)
    };
    jobs.push(item);
    if (item.status === "completed") finished++;
    if (item.state === "failed") {
      failed.push(item.name);
      if (!step && item.step) step = item.step;
    }
  }
  return {
    total: Number.isSafeInteger(json && json.total) ? json.total : jobs.length,
    finished: finished,
    jobs: jobs,
    failed: failed,
    step: step,
    segments: segments(jobs.map(function(x) { return x.state; }), MAX_SEGMENTS)
  };
}

function emptyActionsState() {
  return {
    me: "",
    mineOnly: false,
    repos: [],
    watched: {},
    notified: {},
    seen: {},
    recent: [],
    unseen: {}
  };
}

function cloneActionsState(st) {
  var src = st || emptyActionsState();
  return {
    me: src.me || "",
    mineOnly: !!src.mineOnly,
    repos: (src.repos || []).slice(),
    watched: shallow(src.watched),
    notified: shallow(src.notified),
    seen: shallow(src.seen),
    recent: (src.recent || []).slice(),
    unseen: shallow(src.unseen)
  };
}

function addActionsRepo(st, name) {
  if (!validRepo(name) || (st.repos || []).length >= MAX_REPOS) return st;
  for (var i = 0; i < st.repos.length; i++) if (st.repos[i].name === name) return st;
  var next = cloneActionsState(st);
  next.repos.push({ name: name, rule: "watched" });
  return next;
}

function removeActionsRepo(st, name) {
  var next = cloneActionsState(st);
  next.repos = next.repos.filter(function(r) { return r.name !== name; });
  return next;
}

function cycleRule(st, name) {
  var next = cloneActionsState(st);
  for (var i = 0; i < next.repos.length; i++) {
    if (next.repos[i].name === name) {
      var idx = RULES.indexOf(next.repos[i].rule);
      next.repos[i] = { name: name, rule: RULES[(idx + 1) % RULES.length] };
      break;
    }
  }
  return next;
}

function toggleWatch(st, run) {
  var next = cloneActionsState(st);
  if (next.watched[run.key]) delete next.watched[run.key];
  else next.watched[run.key] = { repo: run.repo, id: run.id, name: run.name };
  return next;
}

function watchAll(st, runs) {
  var next = cloneActionsState(st);
  for (var i = 0; i < runs.length; i++) {
    var r = runs[i];
    next.watched[r.key] = { repo: r.repo, id: r.id, name: r.name };
  }
  return next;
}

function acknowledge(st) {
  if (!st || Object.keys(st.unseen || {}).length === 0) return st;
  var next = cloneActionsState(st);
  next.unseen = {};
  return next;
}

function activeRuns(st, live) {
  var list = [];
  var repos = Object.keys(live || {});
  for (var i = 0; i < repos.length; i++) {
    var runs = live[repos[i]] || [];
    for (var j = 0; j < runs.length; j++) {
      var r = runs[j];
      if (r.status !== "completed") list.push(r);
    }
  }
  list.sort(function(a, b) {
    var aw = st.watched && st.watched[a.key] ? 1 : 0;
    var bw = st.watched && st.watched[b.key] ? 1 : 0;
    if (aw !== bw) return bw - aw;
    return (b.started || 0) - (a.started || 0);
  });
  return list;
}

// ---------- GitHub Traffic Board ----------

function isoDay(d) {
  return d.getUTCFullYear() + "-" + pad2(d.getUTCMonth() + 1) + "-" + pad2(d.getUTCDate());
}

function parseDay(s) {
  var p = String(s).split("-");
  return new Date(Date.UTC(Number(p[0]), Number(p[1]) - 1, Number(p[2])));
}

function dayLabel(d) {
  return MONTHS[d.getUTCMonth()] + " " + d.getUTCDate();
}

function trafficLevel(x) {
  var l = 0;
  for (var i = 0; i < TRAFFIC_STEPS.length; i++) if (x >= TRAFFIC_STEPS[i]) l++;
  return l;
}

function sumList(list) {
  var t = 0;
  for (var i = 0; i < list.length; i++) t += Number(list[i]) || 0;
  return t;
}

function trafficTrend(series) {
  if (!series || series.length < 14) return null;
  var prior = sumList(series.slice(-14, -7));
  var recent = sumList(series.slice(-7));
  if (prior === 0) return null;
  return Math.round((recent - prior) * 100 / prior);
}

function trafficWindows() { return [14, 30, 90]; }

function normalizeWindow(value) {
  var n = Number(value);
  return TRAFFIC_WINDOWS.indexOf(n) >= 0 ? n : 14;
}

function historyRows(snapshot) {
  var out = [];
  var src = snapshot && Array.isArray(snapshot.history) ? snapshot.history : [];
  for (var i = 0; i < src.length; i++) {
    var row = src[i] || {};
    var day = String(row.date || "");
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) continue;
    out.push({ date: day, views: Math.max(0, Number(row.views) || 0), clones: Math.max(0, Number(row.clones) || 0) });
  }
  out.sort(function(a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : 0; });
  return out;
}

function normalizeBudget(value) {
  var b = value && typeof value === "object" ? value : {};
  var limit = Math.max(0, Number(b.limit) || 0);
  var remaining = Math.max(0, Number(b.remaining) || 0);
  if (limit > 0 && remaining > limit) remaining = limit;
  return {
    limit: limit,
    remaining: remaining,
    used: Math.max(0, Number(b.used) || (limit ? limit - remaining : 0)),
    reset: Math.max(0, Number(b.reset) || 0)
  };
}

function budgetPct(budget) {
  var b = normalizeBudget(budget);
  if (b.limit <= 0) return 0;
  return Math.max(0, Math.min(1, b.remaining / b.limit));
}

function requestsFor(count) {
  return 4 * count + Math.floor(count / 100) + 2;
}

function relTime(iso, now) {
  var t = new Date(iso).getTime();
  if (!iso || isNaN(t)) return "";
  var d = Math.floor(((now || new Date()).getTime() - t) / DAY_MS);
  if (d <= 0) return "today";
  if (d === 1) return "yesterday";
  if (d < 30) return d + "d ago";
  if (d < 365) return Math.floor(d / 30) + "mo ago";
  return Math.floor(d / 365) + "y ago";
}

function nextTrafficStep(shown, total) {
  if (shown >= total) return null;
  if (shown <= TOP_TRAFFIC_REPOS && total - shown > MORE_TRAFFIC_REPOS) {
    return { count: shown + MORE_TRAFFIC_REPOS, label: "Show " + MORE_TRAFFIC_REPOS + " more" };
  }
  return { count: total, label: "Show all " + total };
}

function buildLightTraffic(snapshot, now) {
  if (!snapshot || snapshot.ok !== true || snapshot.light !== true || !Array.isArray(snapshot.repos)) return null;
  var repos = snapshot.repos.map(function(r) {
    return {
      name: sanitizePlainText(r.name, 120),
      stars: Number(r.stars) || 0,
      language: sanitizePlainText(r.language, 40),
      pushed: sanitizePlainText(r.pushed_at, 40),
      updated: relTime(r.pushed_at, now)
    };
  });
  repos.sort(function(a, b) {
    return (b.stars - a.stars) || (a.pushed < b.pushed ? 1 : a.pushed > b.pushed ? -1 : 0) || (a.name < b.name ? -1 : 1);
  });
  var stars = sumList(repos.map(function(r) { return r.stars; }));
  return {
    light: true,
    user: sanitizePlainText(snapshot.user, 64),
    stars: stars,
    followers: Number(snapshot.followers) || 0,
    repoCount: repos.length,
    repos: repos,
    barLabel: compactNum(stars),
    budget: normalizeBudget(snapshot.budget),
    spike: false
  };
}

function buildTraffic(snapshot, windowDays) {
  if (!snapshot || snapshot.ok !== true || snapshot.light === true || !Array.isArray(snapshot.repos)) return null;
  var generated = new Date(snapshot.generated);
  if (isNaN(generated.getTime())) return null;
  var today = parseDay(isoDay(generated));
  var window = normalizeWindow(windowDays);

  var last = null;
  snapshot.repos.forEach(function(r) {
    ["views", "clones"].forEach(function(kind) {
      ((r[kind] && r[kind].daily) || []).forEach(function(e) {
        var d = parseDay(e.date);
        if (!isNaN(d.getTime()) && (last === null || d > last)) last = d;
      });
    });
  });
  if (last === null || last >= today) last = new Date(today.getTime() - DAY_MS);

  var days = [];
  for (var i = 0; i < window; i++) days.push(new Date(last.getTime() - (window - 1 - i) * DAY_MS));
  var keys = days.map(isoDay);

  // GitHub only exposes 14 days per repo. The persisted history file extends
  // the chart to 30/90 days; per-repo heat strips stay on the live 14 days.
  var repoKeys = keys.slice(-14);
  var repoDays = days.slice(-14);

  function perDay(entries, field) {
    var m = {};
    (entries || []).forEach(function(e) { m[e.date] = Number(e[field]) || 0; });
    return repoKeys.map(function(k) { return m[k] || 0; });
  }

  var repos = snapshot.repos.map(function(r) {
    var views = perDay(r.views && r.views.daily, "count");
    var uniques = perDay(r.views && r.views.daily, "uniques");
    var clones = perDay(r.clones && r.clones.daily, "count");
    var vSum = sumList(views);
    var cSum = sumList(clones);
    return {
      name: sanitizePlainText(r.name, 120),
      private: r.private === true,
      stars: Number(r.stars) || 0,
      views: vSum,
      clones: cSum,
      daily: views,
      dailyUniques: uniques,
      dailyClones: clones,
      levels: views.map(trafficLevel),
      viewTrend: trafficTrend(views),
      cloneTrend: trafficTrend(clones)
    };
  });
  repos.sort(function(a, b) {
    return (b.views - a.views) || (b.clones - a.clones) || (a.name < b.name ? -1 : 1);
  });

  var dailyViews = keys.map(function(_, idx) { return sumList(repos.map(function(r) { return r.daily[idx]; })); });
  var dailyClones = keys.map(function(_, idx) { return sumList(repos.map(function(r) { return r.dailyClones[idx]; })); });
  var dayLabels = days.map(dayLabel);

  var history = historyRows(snapshot);
  if (history.length >= 2) {
    var hist = history.slice(-window);
    dailyViews = hist.map(function(r) { return r.views; });
    dailyClones = hist.map(function(r) { return r.clones; });
    dayLabels = hist.map(function(r) { return dayLabel(parseDay(r.date)); });
  } else if (window > 14) {
    dailyViews = dailyViews.slice(-14);
    dailyClones = dailyClones.slice(-14);
    dayLabels = dayLabels.slice(-14);
  }

  var refs = {};
  var pathRefs = {};
  snapshot.repos.forEach(function(r) {
    (r.referrers || []).forEach(function(x) {
      var name = sanitizePlainText(x.referrer, 80);
      if (name) refs[name] = (refs[name] || 0) + (Number(x.count) || 0);
    });
    (r.paths || []).forEach(function(x) {
      var name = sanitizePlainText(x.path, 120);
      if (name) pathRefs[name] = (pathRefs[name] || 0) + (Number(x.count) || 0);
    });
  });
  var referrers = Object.keys(refs).map(function(k) { return { name: k, count: refs[k] }; });
  referrers.sort(function(a, b) { return (b.count - a.count) || (a.name < b.name ? -1 : 1); });
  var paths = Object.keys(pathRefs).map(function(k) { return { name: k, count: pathRefs[k] }; });
  paths.sort(function(a, b) { return (b.count - a.count) || (a.name < b.name ? -1 : 1); });

  var prev = dailyViews.slice(-7, -1).slice().sort(function(a, b) { return a - b; });
  var median = prev.length ? prev[Math.floor(prev.length / 2)] : 0;
  var totalViews = sumList(dailyViews);
  var totalClones = sumList(dailyClones);

  return {
    light: false,
    user: sanitizePlainText(snapshot.user, 64),
    repoCount: repos.length,
    windowDays: window,
    views: totalViews,
    clones: totalClones,
    viewTrend: trafficTrend(dailyViews),
    cloneTrend: trafficTrend(dailyClones),
    dailyViews: dailyViews,
    dailyClones: dailyClones,
    dayLabels: dayLabels,
    maxDay: Math.max(1, Math.max.apply(null, dailyViews.concat(dailyClones))),
    repos: repos,
    referrers: referrers.slice(0, TOP_REFERRERS),
    paths: paths.slice(0, TOP_REFERRERS),
    history: history,
    budget: normalizeBudget(snapshot.budget),
    generated: generated.getTime(),
    skipped: Array.isArray(snapshot.skipped) ? snapshot.skipped : [],
    spike: dailyViews.length > 0 && dailyViews[dailyViews.length - 1] >= Math.max(20, median * 3),
    barLabel: compactNum(totalViews)
  };
}

// ---------- Local Git Tracker + Foamy LFS ----------

function splitPaths(value) {
  return String(value || "").split(",").map(function(s) { return s.trim(); }).filter(function(s) { return s.length > 0; });
}

function changesCount(r) {
  return !r ? 0 : (r.staged || 0) + (r.modified || 0) + (r.untracked || 0) + (r.conflicts || 0);
}

function needsPush(r) { return !r ? false : (r.ahead || 0) > 0 || (r.hasRemote && !r.upstream && !!r.branch); }
function needsPull(r) { return !r ? false : (r.behind || 0) > 0; }
function isLocalOnly(r) { return !r ? false : !r.hasRemote; }
function needsAttention(r) {
  return !r ? false : changesCount(r) > 0 || needsPush(r) || needsPull(r) || !!r.merging || !!r.error;
}
function canPullClean(r) {
  return !!r && !r.merging && !r.error && !!r.upstream && (r.behind || 0) > 0 && (r.ahead || 0) === 0 && changesCount(r) === 0;
}

function filterLocalRepos(repos, filter, query) {
  var q = String(query || "").trim().toLowerCase();
  var out = (repos || []).filter(function(r) {
    if (filter === "attention" && !needsAttention(r)) return false;
    if (filter === "commit" && changesCount(r) === 0 && !r.merging) return false;
    if (filter === "push" && !needsPush(r)) return false;
    if (filter === "pull" && !needsPull(r)) return false;
    if (filter === "local" && !isLocalOnly(r)) return false;
    if (filter === "lfs" && !r.usesLfs) return false;
    if (!q) return true;
    var hay = (String(r.name || "") + " " + String(r.branch || "") + " " + String(r.displayPath || "")).toLowerCase();
    return hay.indexOf(q) >= 0;
  });
  out.sort(function(a, b) {
    var aa = needsAttention(a) ? 1 : 0;
    var ba = needsAttention(b) ? 1 : 0;
    if (aa !== ba) return ba - aa;
    return (b.lastCommit || 0) - (a.lastCommit || 0);
  });
  return out;
}

function localCounts(repos) {
  var c = { all: 0, attention: 0, commit: 0, push: 0, pull: 0, local: 0, lfs: 0, pullable: 0 };
  var list = repos || [];
  c.all = list.length;
  for (var i = 0; i < list.length; i++) {
    var r = list[i];
    if (needsAttention(r)) c.attention++;
    if (changesCount(r) > 0 || r.merging) c.commit++;
    if (needsPush(r)) c.push++;
    if (needsPull(r)) c.pull++;
    if (isLocalOnly(r)) c.local++;
    if (r.usesLfs) c.lfs++;
    if (canPullClean(r)) c.pullable++;
  }
  return c;
}

function pickRemote(repo, name) {
  var list = (repo && repo.remotes) || [];
  for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i];
  return list[0] || null;
}

function remoteLinks(repo, remote) {
  if (!repo || !remote || !remote.url || !remote.forge) return [];
  var base = remote.url;
  var b = encodeURIComponent(repo.branch || "");
  var out = [{ kind: "repo", label: "Repo", url: base }];
  if (!remote.pushed || !repo.branch) return out;
  if (remote.forge === "github") {
    out.push({ kind: "branch", label: "Branch", url: base + "/tree/" + b });
    if (remote.defaultBranch && repo.branch !== remote.defaultBranch)
      out.push({ kind: "pr", label: "New PR", url: base + "/compare/" + encodeURIComponent(remote.defaultBranch) + "..." + b + "?expand=1" });
    if (remote.synced && repo.head)
      out.push({ kind: "commit", label: "Commit", url: base + "/commit/" + repo.head });
  } else if (remote.forge === "gitlab") {
    out.push({ kind: "branch", label: "Branch", url: base + "/-/tree/" + b });
    if (remote.defaultBranch && repo.branch !== remote.defaultBranch)
      out.push({ kind: "pr", label: "New MR", url: base + "/-/merge_requests/new?merge_request[source_branch]=" + b });
    if (remote.synced && repo.head)
      out.push({ kind: "commit", label: "Commit", url: base + "/-/commit/" + repo.head });
  } else if (remote.forge === "gitea") {
    out.push({ kind: "branch", label: "Branch", url: base + "/src/branch/" + b });
    if (remote.defaultBranch && repo.branch !== remote.defaultBranch)
      out.push({ kind: "pr", label: "New PR", url: base + "/compare/" + encodeURIComponent(remote.defaultBranch) + "..." + b });
    if (remote.synced && repo.head)
      out.push({ kind: "commit", label: "Commit", url: base + "/commit/" + repo.head });
  } else if (remote.forge === "bitbucket") {
    out.push({ kind: "branch", label: "Branch", url: base + "/src/" + b });
    if (remote.synced && repo.head)
      out.push({ kind: "commit", label: "Commit", url: base + "/commits/" + repo.head });
  }
  return out;
}

function remoteFromTemplate(tpl, name) {
  var t = String(tpl || "").trim();
  if (!t || !name) return "";
  return t.replace(/\{name\}/g, name);
}

// 6-cell animated heat strip signature for a local repo [staged, modified, untracked, ahead, behind, error/conflict]
function repoHeatCells(r) {
  if (!r) return [0, 0, 0, 0, 0, 0];
  function lvl(n) { return n <= 0 ? 0 : (n === 1 ? 1 : (n <= 4 ? 2 : (n <= 12 ? 3 : 4))); }
  return [
    lvl(r.staged || 0),
    lvl(r.modified || 0),
    lvl(r.untracked || 0),
    lvl(r.ahead || 0),
    lvl(r.behind || 0),
    (r.conflicts || 0) > 0 || r.merging || r.error ? 4 : 0
  ];
}

// ---------- Inspectors, run actions & log tails ----------

// Extract owner/repo#number from a GitHub issue or pull URL.
function rowReference(row) {
  if (!row) return null;
  var url = String(row.url || "");
  var match = url.match(/^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/(?:issues|pull)\/([1-9][0-9]{0,9})$/);
  var repo = "";
  var number = 0;
  if (match) {
    repo = match[1] + "/" + match[2];
    number = Number(match[3]);
  } else if (row.number && validRepo(row.detail)) {
    repo = row.detail;
    number = Number(row.number);
  }
  if (!validRepo(repo) || !Number.isSafeInteger(number) || number <= 0) return null;
  return { repo: repo, number: number, key: repo + "#" + number };
}

function detailHeading(detail) {
  if (!detail) return "";
  return (detail.kind === "pr" ? "PR" : "Issue") + " #" + detail.number + " · " + detail.repo;
}

function normalizeDetail(json) {
  var raw = json && typeof json === "object" ? json.detail : null;
  if (!raw || typeof raw !== "object") return null;
  var repo = String(raw.repo || "");
  var number = Number(raw.number);
  if (!validRepo(repo) || !Number.isSafeInteger(number) || number <= 0) return null;
  var url = safeGithubUrl(raw.url);
  if (!url) return null;
  function rows(list, map) {
    var out = [];
    var src = Array.isArray(list) ? list.slice(0, 16) : [];
    for (var i = 0; i < src.length; i++) {
      var item = map(src[i] || {});
      if (item) out.push(item);
    }
    return out;
  }
  return {
    repo: repo,
    number: number,
    kind: raw.kind === "pr" ? "pr" : "issue",
    title: sanitizePlainText(raw.title, 240) || ("#" + number),
    url: url,
    state: sanitizePlainText(raw.state, 20).toLowerCase(),
    body: sanitizePlainText(raw.body, 480),
    created: stamp(raw.created),
    updated: stamp(raw.updated),
    comments: Number.isSafeInteger(raw.comments) ? raw.comments : 0,
    labels: rows(raw.labels, function(x) {
      var name = sanitizePlainText(x.name, 40);
      if (!name) return null;
      var color = /^[0-9A-Fa-f]{6}$/.test(String(x.color || "")) ? String(x.color) : "";
      return { name: name, color: color };
    }),
    assignees: rows(raw.assignees, function(x) {
      var name = sanitizePlainText(x, 39);
      return name ? name : null;
    }),
    milestone: raw.milestone && sanitizePlainText(raw.milestone.title, 80)
      ? { title: sanitizePlainText(raw.milestone.title, 80), due: sanitizePlainText(raw.milestone.due, 20) }
      : null,
    draft: raw.draft === true,
    mergeable: sanitizePlainText(raw.mergeable, 20).toUpperCase(),
    mergeState: sanitizePlainText(raw.mergeState, 20).toUpperCase(),
    review: sanitizePlainText(raw.review, 30).toUpperCase(),
    readiness: sanitizePlainText(raw.readiness, 30),
    checks: sanitizePlainText(raw.checks, 20).toUpperCase(),
    reviews: rows(raw.reviews, function(x) {
      var author = sanitizePlainText(x.author, 39);
      return author ? { author: author, state: sanitizePlainText(x.state, 30), at: stamp(x.at) } : null;
    }),
    additions: Number(raw.additions) || 0,
    deletions: Number(raw.deletions) || 0,
    files: Number(raw.files) || 0,
    commitCount: Number(raw.commitCount) || 0,
    head: sanitizePlainText(raw.head, 120),
    base: sanitizePlainText(raw.base, 120)
  };
}

function normalizeLogs(json) {
  var raw = json && typeof json === "object" ? json.logs : null;
  if (!raw || typeof raw !== "object") return null;
  var repo = String(raw.repo || "");
  var runId = Number(raw.runId);
  if (!validRepo(repo) || !Number.isSafeInteger(runId) || runId <= 0) return null;
  var lines = [];
  var src = Array.isArray(raw.lines) ? raw.lines.slice(-MAX_LOG_LINES) : [];
  for (var i = 0; i < src.length; i++) {
    var line = sanitizePlainText(src[i], 400);
    if (line) lines.push(line);
  }
  return {
    repo: repo,
    runId: runId,
    key: repo + "#" + runId,
    job: sanitizePlainText(raw.job, 140),
    lines: lines,
    available: raw.available === true && lines.length > 0,
    error: sanitizePlainText(raw.error, 200)
  };
}

function runActionLabel(action) {
  return action === "cancel" ? "Cancel run" : (action === "rerun" ? "Rerun all jobs" : "Rerun failed jobs");
}

// ---------- Notifications: quiet hours ----------

function parseClock(value) {
  var m = String(value || "").trim().match(/^([0-9]{1,2}):([0-9]{2})$/);
  if (!m) return -1;
  var h = Number(m[1]);
  var min = Number(m[2]);
  if (h < 0 || h > 23 || min < 0 || min > 59) return -1;
  return h * 60 + min;
}

function quietHoursActive(now, start, end) {
  var from = parseClock(start);
  var to = parseClock(end);
  if (from < 0 || to < 0 || from === to) return false;
  var d = now instanceof Date ? now : new Date(now || Date.now());
  var minutes = d.getHours() * 60 + d.getMinutes();
  if (from < to) return minutes >= from && minutes < to;
  return minutes >= from || minutes < to;
}

// ---------- Overview goals & comparisons ----------

function goalProgress(weekly, goal) {
  var target = Math.max(0, Number(goal) || 0);
  var done = weekly ? Math.max(0, Number(weekly.commits) || 0) : 0;
  return {
    target: target,
    done: done,
    remaining: Math.max(0, target - done),
    pct: target > 0 ? Math.max(0, Math.min(1, done / target)) : 0,
    met: target > 0 && done >= target
  };
}

function compareDelta(recent, prior) {
  var a = Number(recent) || 0;
  var b = Number(prior) || 0;
  if (b === 0) return { delta: a, pct: a > 0 ? 100 : 0 };
  return { delta: a - b, pct: Math.round((a - b) * 100 / b) };
}

// ---------- Local Git batch operations ----------

function batchTargets(repos, op) {
  var list = repos || [];
  var out = [];
  for (var i = 0; i < list.length; i++) {
    var r = list[i];
    if (!r || !r.path || !r.hasRemote || r.error) continue;
    if (op === "pull") {
      if (!canPullClean(r)) continue;
    } else if (op === "fetch") {
      if (!r.hasRemote) continue;
    } else {
      continue;
    }
    out.push(r.path);
  }
  return out;
}

// ---------- Stale snapshot cache ----------

function staleAfter(loadedAt, now, ttlMs) {
  var at = Number(loadedAt) || 0;
  if (at <= 0) return true;
  return (Number(now) || Date.now()) - at > Math.max(60000, Number(ttlMs) || 0);
}

function snapshotAge(loadedAt, now) {
  var at = Number(loadedAt) || 0;
  if (at <= 0) return "";
  return ago(Math.max(0, (Number(now) || Date.now()) - at));
}

// ---------- Accessibility & density ----------

function clampScale(value) {
  var n = Number(value);
  if (!isFinite(n)) return 1;
  return Math.max(0.8, Math.min(1.3, Math.round(n * 100) / 100));
}

function nextScale(value, step) {
  return clampScale(clampScale(value) + (Number(step) || 0.05));
}

function paletteNames() {
  return [
    "", "omx-base", "tokyo-night", "white", "catppuccin", "gruvbox", "matte-black",
    "rose-pine", "catppuccin-latte", "ethereal", "everforest", "flexoki-light", "hackerman",
    "kanagawa", "last-horizon", "lumon", "lupine", "miasma", "nord", "osaka-jade",
    "retro-82", "ristretto", "solitude", "vantablack"
  ];
}
