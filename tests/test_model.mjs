import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(here);

function loadQmlLib(filename) {
  const raw = fs.readFileSync(path.join(root, filename), "utf8").replace(/^\.pragma library\s*/, "");
  const ctx = vm.createContext({ Math, Date, Number, String, Array, Object, RegExp, parseInt, isFinite, isNaN, encodeURIComponent, decodeURIComponent, Float32Array, Uint8Array });
  vm.runInContext(raw, ctx);
  return ctx;
}

const Model = loadQmlLib("Model.js");
const Pixel = loadQmlLib("PixelFieldModel.js");

// 1. Markup neutralization & URL safety
assert.equal(Model.sanitizePlainText('<img src="https://evil.invalid/x">hello\x00world'), 'img src="https://evil.invalid/x"hello world');
assert.equal(Model.safeGithubUrl("https://github.com/linuxfruitsaladai/OMX-GitHUD-LFS"), "https://github.com/linuxfruitsaladai/OMX-GitHUD-LFS");
assert.equal(Model.safeGithubUrl("javascript:alert(1)"), "");
assert.equal(Model.safeHttpsUrl("https://gitlab.example.com/org/repo/-/merge_requests/1"), "https://gitlab.example.com/org/repo/-/merge_requests/1");
assert.equal(Model.safeHttpsUrl("http://insecure.example.com/repo"), "");

// 2. GitHub Actions ETag, classification & job segments
const parsed = Model.parseResponse("HTTP/2 200\r\netag: W/\"abc\"\r\nx-ratelimit-remaining: 4999\r\n\r\n{\"runs\":[]}");
assert.equal(parsed.code, 200);
assert.equal(parsed.etag, "W/\"abc\"");
assert.equal(Model.classify(parsed, 0, ""), "");
assert.equal(Model.classify({ code: 401 }, 0, ""), "auth");
assert.equal(Model.classify({ code: 0 }, 127, ""), "missing");
assert.deepEqual(Model.segments(["done", "active", "failed", "idle"], 14), ["done", "active", "failed", "idle"]);
assert.equal(Model.segments(new Array(20).fill("done").map((v, i) => (i === 19 ? "failed" : v)), 14)[13], "failed");

// 3. Traffic Board trend & model builder
assert.equal(Model.trafficTrend([1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2]), 100);
const tv = Model.buildTraffic({
  ok: true,
  user: "octocat",
  generated: "2026-12-01T12:00:00Z",
  repos: [{
    name: "omx-githud",
    private: false,
    stars: 42,
    views: { count: 20, uniques: 10, daily: [{ date: "2026-11-30", count: 20, uniques: 10 }] },
    clones: { count: 5, uniques: 3, daily: [{ date: "2026-11-30", count: 5, uniques: 3 }] },
    referrers: [{ referrer: "github.com", count: 12 }]
  }]
});
assert.equal(tv.views, 20);
assert.equal(tv.clones, 5);
assert.equal(tv.referrers[0].name, "github.com");

// 4. Local Git Tracker + LFS heat signature
const repos = [
  { name: "clean", path: "/a", branch: "main", hasRemote: true, upstream: "origin/main", ahead: 0, behind: 0, staged: 0, modified: 0, untracked: 0, conflicts: 0, usesLfs: false, lastCommit: 100 },
  { name: "dirty-lfs", path: "/b", branch: "dev", hasRemote: true, upstream: "origin/dev", ahead: 2, behind: 0, staged: 1, modified: 3, untracked: 0, conflicts: 0, usesLfs: true, lastCommit: 50 },
  { name: "pullable", path: "/c", branch: "main", hasRemote: true, upstream: "origin/main", ahead: 0, behind: 4, staged: 0, modified: 0, untracked: 0, conflicts: 0, usesLfs: false, lastCommit: 80 }
];
const counts = Model.localCounts(repos);
assert.equal(counts.all, 3);
assert.equal(counts.attention, 2);
assert.equal(counts.lfs, 1);
assert.equal(counts.pullable, 1);
assert.deepEqual(Array.from(Model.repoHeatCells(repos[1])), [1, 2, 0, 2, 0, 0]);

// 5. PixelFieldModel wordmark & theme resolution
const pal = Pixel.resolvePalette("hackerman", "#000", "#82fb9c", "#fff", "#f00");
assert.equal(pal.bgCss, "rgb(6,6,12)");
const wm = Pixel.buildWordmarkPixels(Pixel.buildHashNoise(Pixel.HASH_SEED));
assert.ok(wm.length > 50);

// 6. Roadmap helpers: inspectors, logs, quiet hours, goals, batches, staleness
assert.equal(JSON.stringify(Model.rowReference({ url: "https://github.com/octo/repo/pull/42" })), JSON.stringify({ repo: "octo/repo", number: 42, key: "octo/repo#42" }));
assert.equal(Model.rowReference({ url: "https://github.com/octo/repo/issues" }), null);
const det = Model.normalizeDetail({ detail: {
  repo: "octo/repo", number: 7, kind: "pr", title: "<b>Fix</b>", url: "https://github.com/octo/repo/pull/7",
  state: "OPEN", body: "hello", comments: 3, labels: [{ name: "bug", color: "ff0000" }],
  assignees: ["alice"], mergeable: "MERGEABLE", mergeState: "CLEAN", review: "APPROVED",
  readiness: "ready", checks: "SUCCESS", reviews: [{ author: "bob", state: "APPROVED", at: "2026-12-01T00:00:00Z" }],
  additions: 4, deletions: 2, files: 1, commitCount: 2, head: "feat", base: "main"
} });
assert.equal(det.title, "bFix/b");
assert.equal(det.kind, "pr");
assert.equal(det.state, "open");
assert.equal(det.labels[0].color, "ff0000");
const logs = Model.normalizeLogs({ logs: { repo: "octo/repo", runId: 9, job: "test", lines: ["a\x00b", "<x>"], available: true, error: "" } });
assert.equal(logs.available, true);
assert.deepEqual(Array.from(logs.lines), ["a b", "x"]);
assert.equal(Model.quietHoursActive(new Date(2026, 0, 1, 23, 0), "22:00", "07:00"), true);
assert.equal(Model.quietHoursActive(new Date(2026, 0, 1, 12, 0), "22:00", "07:00"), false);
assert.equal(Model.quietHoursActive(new Date(2026, 0, 1, 6, 30), "22:00", "07:00"), true);
assert.equal(Model.goalProgress({ commits: 8 }, 10).pct, 0.8);
assert.equal(Model.goalProgress({ commits: 8 }, 10).remaining, 2);
assert.equal(Model.compareDelta(12, 10).pct, 20);
assert.deepEqual(Array.from(Model.batchTargets(repos, "pull")), ["/c"]);
assert.equal(Model.staleAfter(0, 1000, 60000), true);
assert.equal(Model.clampScale(3), 1.3);
assert.ok(Model.paletteNames().indexOf("hackerman") >= 0);

console.log("MODEL_TESTS_OK");
