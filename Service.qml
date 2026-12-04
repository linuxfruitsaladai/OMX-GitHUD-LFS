import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Hub.js" as Hub
import "Model.js" as Model

// Single shared background & action service across all monitor bars.
// Coordinates GitHub Core, GitHub Actions CI, Traffic Board, and Local Git/LFS Ops.
Item {
  id: service
  visible: false

  property var shell: null
  property var manifest: null
  property var widgetSettings: ({})

  readonly property string home: Quickshell.env("HOME")
  readonly property string xdgConfigHome: Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")
  readonly property string xdgStateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string ghConfigDir: Quickshell.env("GH_CONFIG_DIR") || (xdgConfigHome + "/gh")
  readonly property string actionsStateDir: xdgStateHome + "/omarchy/gh-actions"
  readonly property string trafficConfigDir: xdgConfigHome + "/gh-traffic"
  readonly property string trafficDataDir: home + "/gh-traffic"
  readonly property string trafficExportDir: trafficDataDir + "/exports"

  readonly property string githubScript: Model.fileUrlPath(Qt.resolvedUrl("backend/github_core.py"))
  readonly property string trafficScript: Model.fileUrlPath(Qt.resolvedUrl("backend/traffic_board.py"))
  readonly property string localScript: Model.fileUrlPath(Qt.resolvedUrl("backend/local_git.py"))
  readonly property string watchScript: Model.fileUrlPath(Qt.resolvedUrl("backend/fs_watch.py"))
  readonly property string identityScript: Model.fileUrlPath(Qt.resolvedUrl("backend/identity.sh"))
  readonly property string accountScript: Model.fileUrlPath(Qt.resolvedUrl("backend/account.sh"))
  readonly property string notifyHelper: Model.fileUrlPath(Qt.resolvedUrl("backend/notify.pl"))

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // Theme semantic colors from colors.toml
  property var themed: ({ green: "", yellow: "" })
  readonly property color successColor: themed.green || Commons.Color.accent
  readonly property color warningColor: themed.yellow || Commons.Color.warning || Commons.Color.accent

  FileView {
    id: themeColorsFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    printErrors: false
    onLoaded: service.parseColorsToml(text())
    onLoadFailed: service.themed = ({ green: "", yellow: "" })
  }

  Connections {
    target: Commons.Color
    function onShellValuesChanged() { themeColorsFile.reload() }
  }

  function parseColorsToml(raw) {
    var lines = String(raw || "").split("\n")
    var next = { green: "", yellow: "" }
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*(green|yellow)\s*=\s*["']?(#[0-9A-Fa-f]{6})["']?/)
      if (m) next[m[1]] = m[2]
    }
    themed = next
  }

  // ---------- Settings helpers ----------
  function setting(key, fallback) {
    var v = widgetSettings ? widgetSettings[key] : undefined
    return (v === undefined || v === null) ? fallback : v
  }

  readonly property bool backgroundRefresh: setting("backgroundRefresh", false) === true
  readonly property bool syncGitEnabled: setting("syncGitIdentity", false) === true
  readonly property var rootsList: Model.splitPaths(setting("roots", "~"))
  readonly property var excludeList: Model.splitPaths(setting("exclude", ""))
  readonly property int scanDepth: Math.max(1, Math.min(8, Number(setting("depth", 4)) || 4))
  readonly property int localRefreshSec: Math.max(30, Number(setting("localRefreshSec", 300)) || 300)
  readonly property bool autoFetchLocal: setting("autoFetchLocal", false) === true
  readonly property int fetchIntervalSec: Math.max(300, Number(setting("fetchIntervalSec", 900)) || 900)
  readonly property bool inotifyEnabled: setting("inotifyEnabled", true) !== false
  readonly property string linkRemote: String(setting("linkRemote", "origin") || "origin")
  readonly property var hostOverrides: Model.splitPaths(setting("hosts", ""))
  readonly property string remoteTemplate: String(setting("remoteTemplate", "") || "")
  readonly property var trustedLfsRepos: Array.isArray(setting("trustedLfsRepos", [])) ? setting("trustedLfsRepos", []) : []
  readonly property int actionsPollSec: Math.max(10, Math.min(300, Number(setting("actionsPollSec", 20)) || 20))
  readonly property bool autoWatchMine: setting("autoWatchMine", true) !== false
  readonly property int trafficTtlMs: Math.max(15, Math.min(720, Number(setting("trafficTtlMin", 60)) || 60)) * 60000
  readonly property int weeklyGoal: Math.max(0, Math.min(200, Number(setting("weeklyGoal", 14)) || 0))
  readonly property real densityScale: Model.clampScale(setting("densityScale", 1))
  readonly property bool highContrast: setting("highContrast", false) === true
  readonly property string pixelPalette: String(setting("pixelPalette", "") || "")
  readonly property bool quietHoursEnabled: setting("quietHoursEnabled", false) === true
  readonly property string quietStart: String(setting("quietStart", "22:00") || "22:00")
  readonly property string quietEnd: String(setting("quietEnd", "07:00") || "07:00")
  readonly property bool notifyReview: setting("notifyReview", true) !== false
  readonly property bool notifyTraffic: setting("notifyTraffic", true) !== false
  readonly property bool notifyCi: setting("notifyCi", true) !== false

  // A single shared clock keeps stale-data banners and relative ages live
  // without every view starting its own timer.
  property double clockNow: Date.now()

  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: service.clockNow = Date.now()
  }

  readonly property bool quietNow: quietHoursEnabled &&
    Model.quietHoursActive(new Date(clockNow), quietStart, quietEnd)

  property bool panelOpen: false

  function applySettings(s) {
    widgetSettings = s || ({})
    var w = Model.normalizeWindow(setting("trafficWindow", 14))
    if (w !== trafficWindow) trafficWindow = w
    restartFsWatcher()
    syncGitIdentityIfNeeded()
  }

  function setPanelOpen(open) {
    panelOpen = open
    if (Object.keys(actionsState.unseen || {}).length > 0) actionsState = Model.acknowledge(actionsState)
    if (open) {
      refreshGithub(false)
      scanLocal(false)
      tickActions()
    }
  }

  // ========================================================================
  // 1. GITHUB CORE & IDENTITY
  // ========================================================================
  property var report: ({})
  property var searchResult: null
  property string inboxMessage: ""
  property bool inboxError: false
  property string ghError: ""
  property double ghLastAttempt: 0
  property double ghFinishedAt: 0
  property var ghArgs: []
  property bool ghWorking: false
  property string pendingSearch: ""
  property bool pendingGhRefresh: false
  readonly property bool ghLoading: ghWorking && ghArgs.length === 0
  readonly property bool ghSearching: (ghWorking && ghArgs[0] === "search") || !!pendingSearch
  readonly property bool ghTriaging: ghWorking && ghArgs[0] === "triage"

  property bool envToken: !!(Quickshell.env("GH_TOKEN") || Quickshell.env("GITHUB_TOKEN"))
  property string activeLogin: ""
  readonly property string login: (envToken ? "" : activeLogin) || report.login || ""
  readonly property string confirmedLogin: report.login
    && (envToken || !activeLogin || activeLogin.toLowerCase() === report.login.toLowerCase()) ? report.login : ""
  property var gitIdentity: ({ name: "", email: "" })
  property bool identityWorking: false
  property bool identityFailed: false
  property bool pendingIdentityRead: false
  property var pendingIdentitySet: null
  property var runningIdentitySet: null
  property var resolvedEmails: ({})

  readonly property string commitsAs: gitIdentity.name
    ? "git: " + gitIdentity.name + (gitIdentity.email ? " <" + gitIdentity.email + ">" : "") : ""

  readonly property int unreadInboxCount: report.sections && report.sections.inbox ? (report.sections.inbox.unread || 0) : 0
  readonly property int attentionCount: report.sections && report.sections.attention ? (report.sections.attention.count || 0) : 0

  property double reportLoadedAt: 0
  property bool reportFromCache: false
  readonly property bool reportStale: !!report.login && Model.staleAfter(reportLoadedAt, clockNow, 15 * 60000)
  property var notifiedReviews: ({})

  function parseHostsYml(text) {
    var block = /^github\.com:\s*\n((?:[ \t]+.*\n?|\s*\n)*)/m.exec(text || "")
    var user = block ? /^[ \t]{4}user:[ \t]*"?([A-Za-z0-9][A-Za-z0-9-]{0,38})"?[ \t]*$/m.exec(block[1]) : null
    activeLogin = user ? user[1] : ""
  }

  onActiveLoginChanged: {
    if (!envToken && activeLogin && report.login && activeLogin !== report.login) {
      ghLastAttempt = 0
      refreshGithub(true)
    }
  }

  function refreshGithub(force) {
    var now = Date.now()
    if (ghWorking) {
      if (force) pendingGhRefresh = true
      return
    }
    if (now - ghLastAttempt < (force ? 4000 : 300000)) return
    ghLastAttempt = now
    startGithub([])
  }

  function searchGithub(term) {
    if (!report.login || !String(term || "").trim()) return
    searchResult = null
    if (ghWorking) { pendingSearch = String(term).trim(); return }
    startGithub(["search", report.login, String(term).trim()])
  }

  function triageInbox(action, id) {
    if (ghWorking || !report.login) return
    inboxMessage = ""
    startGithub(["triage", report.login, action, id])
  }

  function startGithub(args) {
    ghWorking = true
    ghArgs = args
    ghProc.command = ["/usr/bin/python3", "-I", githubScript].concat(args)
    ghProc.running = true
  }

  function receiveGithub(result) {
    if (ghArgs[0] === "search") {
      if (report.login === ghArgs[1]) searchResult = result.error ? { rows: [], error: result.error } : result.result
      return
    }
    if (ghArgs[0] === "triage") {
      if (report.login !== ghArgs[1]) return
      inboxError = !!result.error
      if (inboxError) { inboxMessage = "error." + result.error; return }
      var inbox = report.sections.inbox
      var rows = result.action === "done"
        ? inbox.rows.filter(function(r) { return r.id !== result.id })
        : inbox.rows.map(function(r) { return r.id === result.id ? Object.assign({}, r, { unread: false }) : r })
      var unread = rows.filter(function(r) { return r.unread }).length
      var updated = Object.assign({}, inbox, { rows: rows, count: rows.length, unread: unread })
      var sections = Object.assign({}, report.sections, { inbox: updated })
      report = Object.assign({}, report, { sections: sections })
      inboxMessage = result.action === "done" ? "inbox.doneStatus" : "inbox.readStatus"
      return
    }
    if (report.login !== result.login) { searchResult = null; inboxMessage = "" }
    if (result.error && report.login) {
      ghError = String(result.error)
      return
    }
    ghError = ""
    report = result
    reportLoadedAt = Date.now()
    reportFromCache = false
    ghFinishedAt = Date.now()
    saveReportTimer.restart()
    syncGitIdentityIfNeeded()
    scanReviewNotifications()
  }

  // ---------- PR / issue inspector ----------
  property string detailKey: ""
  property string detailRequestKey: ""
  property var detail: null
  property bool detailLoading: false
  property string detailError: ""

  function inspectRow(row) {
    var ref = Model.rowReference(row)
    if (!ref) return
    detailKey = ref.key
    if (detail && detail.repo === ref.repo && detail.number === ref.number && detailError === "") return
    if (!report.login) {
      detail = null
      detailLoading = false
      detailError = "auth"
      return
    }
    if (detailProc.running) return
    detail = null
    detailError = ""
    detailRequestKey = ref.key
    detailProc.command = ["/usr/bin/python3", "-I", githubScript, "detail", report.login, ref.repo, String(ref.number)]
    detailLoading = true
    detailProc.running = true
  }

  function closeDetail() {
    detailKey = ""
    detailRequestKey = ""
    detail = null
    detailError = ""
    detailLoading = false
  }

  function scanReviewNotifications() {
    if (!notifyReview || !report.login) return
    var sec = report.sections ? report.sections.attention : null
    if (!sec || !Array.isArray(sec.rows)) return
    var seen = notifiedReviews || ({})
    var next = {}
    var fresh = []
    for (var i = 0; i < sec.rows.length; i++) {
      var row = sec.rows[i] || {}
      if (!row.url || !Array.isArray(row.attention) || row.attention.indexOf("review") < 0) continue
      next[row.url] = true
      if (!seen[row.url]) fresh.push(row)
    }
    notifiedReviews = next
    var max = Math.min(3, fresh.length)
    for (var j = 0; j < max; j++) {
      sendSafeNotification("Review requested · " + Model.sanitizePlainText(fresh[j].detail, 120),
        fresh[j].title, 1, "󰍉", "review")
    }
  }

  function readIdentity() {
    if (identityWorking) { pendingIdentityRead = true; return }
    pendingIdentityRead = false
    identityWorking = true
    runningIdentitySet = null
    identityProc.command = ["/usr/bin/bash", identityScript, "show"]
    identityProc.running = true
  }

  function expectedEmail(loginName, override) {
    return override || resolvedEmails[loginName] || ""
  }

  function syncGitIdentityIfNeeded() {
    var target = confirmedLogin
    if (!syncGitEnabled || !target) return
    var accounts = setting("accounts", {}) || {}
    var override = (accounts[target] && accounts[target].email) || ""
    var exp = expectedEmail(target, override)
    if (gitIdentity.name !== target || !exp || gitIdentity.email !== exp) {
      pendingIdentitySet = [target, override]
      runPendingIdentity()
    }
  }

  function runPendingIdentity() {
    if (identityWorking) return
    if (!pendingIdentitySet) {
      if (pendingIdentityRead) readIdentity()
      return
    }
    var req = pendingIdentitySet
    pendingIdentitySet = null
    identityWorking = true
    runningIdentitySet = req
    identityProc.command = ["/usr/bin/bash", identityScript, "set", req[0]].concat(req[1] ? [req[1]] : [])
    identityProc.running = true
  }

  function launchAccountAction(action) {
    Quickshell.execDetached(["omarchy", "launch", "terminal", "/usr/bin/bash", accountScript, action])
    ghLastAttempt = 0
  }

  FileView {
    path: service.ghConfigDir + "/hosts.yml"
    watchChanges: true
    printErrors: false
    onLoaded: service.parseHostsYml(text())
    onFileChanged: reload()
    onLoadFailed: service.parseHostsYml("")
  }

  FileView {
    path: service.xdgConfigHome + "/git/config"
    watchChanges: true
    printErrors: false
    onFileChanged: { reload(); service.readIdentity() }
  }

  FileView {
    path: service.home + "/.gitconfig"
    watchChanges: true
    printErrors: false
    onFileChanged: { reload(); service.readIdentity() }
  }

  Timer {
    interval: 300000
    running: service.backgroundRefresh
    repeat: true
    onTriggered: service.refreshGithub(false)
  }

  Process {
    id: ghProc
    stdout: StdioCollector { id: ghOut }
    onExited: function(code) {
      service.ghWorking = false
      var parsed
      try { parsed = JSON.parse(ghOut.text) }
      catch (e) { parsed = { error: "unavailable" } }
      service.receiveGithub(parsed && typeof parsed === "object" ? parsed : { error: "unavailable" })
      if (service.pendingGhRefresh) {
        service.pendingGhRefresh = false
        service.ghLastAttempt = 0
        service.refreshGithub(true)
      } else if (service.pendingSearch) {
        var term = service.pendingSearch
        service.pendingSearch = ""
        service.searchGithub(term)
      }
    }
  }

  // Offline snapshot: keep the last good report so a cold start or a network
  // outage still renders data, clearly marked as cached.
  Timer {
    id: saveReportTimer
    interval: 400
    onTriggered: {
      if (!service.report.login || service.reportFromCache) return
      reportCacheFile.setText(JSON.stringify({
        savedAt: service.reportLoadedAt || Date.now(),
        report: service.report
      }))
    }
  }

  FileView {
    id: reportCacheFile
    path: service.actionsStateDir + "/snapshot.json"
    printErrors: false
    onLoaded: {
      if (service.report.login) return
      try {
        var data = JSON.parse(text())
        var cached = data && data.report
        if (cached && cached.login && cached.sections) {
          service.report = cached
          service.reportLoadedAt = Number(data.savedAt) || 0
          service.reportFromCache = true
          service.syncGitIdentityIfNeeded()
        }
      } catch (e) {}
    }
  }

  Process {
    id: detailProc
    stdout: StdioCollector { id: detailOut }
    onExited: function(code) {
      service.detailLoading = false
      // The inspector was dismissed, or another row was selected, while this
      // request was in flight. Drop the stale result.
      if (!service.detailKey || service.detailKey !== service.detailRequestKey) return
      var parsed = null
      try { parsed = JSON.parse(detailOut.text) } catch (e) { parsed = null }
      if (parsed && typeof parsed.error === "string") {
        service.detailError = parsed.error
        return
      }
      var normalized = Model.normalizeDetail(parsed)
      if (normalized) {
        service.detail = normalized
        service.detailError = ""
      } else {
        service.detailError = code === 0 ? "unavailable" : "network"
      }
    }
  }

  Process {
    id: identityProc
    stdout: StdioCollector { id: idOut }
    onExited: function(code) {
      service.identityWorking = false
      var lines = String(idOut.text || "").split(/\r?\n/)
      var name = (lines[0] || "").trim()
      var email = (lines[1] || "").trim()
      var req = service.runningIdentitySet
      service.runningIdentitySet = null
      if (req) {
        if (code !== 0) {
          service.identityFailed = true
        } else {
          service.identityFailed = false
          service.gitIdentity = { name: name, email: email }
          if (!req[1] && email) {
            var copy = Object.assign({}, service.resolvedEmails)
            copy[req[0]] = email
            service.resolvedEmails = copy
          }
        }
      } else if (code === 0) {
        service.gitIdentity = { name: name, email: email }
      }
      service.runPendingIdentity()
    }
  }

  // ========================================================================
  // 2. GITHUB ACTIONS CI MONITOR
  // ========================================================================
  property var actionsState: Model.emptyActionsState()
  property bool actionsReady: false
  property var liveRuns: ({})
  property var runJobs: ({})
  property var repoChoices: []
  property var repoErrors: ({})
  property string actionsProblem: ""
  property double actionsLastOk: 0
  property var actionsQueue: []
  property var actionsCurrent: null
  property var actionsEtags: ({})
  property var actionsListed: ({})
  property double actionsPausedUntil: 0
  property var notifyQueue: []
  property string currentNotifyPayload: ""
  property bool notifying: false
  property bool runControlBusy: false
  property string runControlKey: ""
  property string lastRunAction: ""
  property string runActionMessage: ""
  property string runActionError: ""
  property var failedLogs: ({})
  property string logsLoadingKey: ""

  readonly property var activeActionsRuns: Model.activeRuns(actionsState, liveRuns)
  readonly property int watchedActiveCount: activeActionsRuns.filter(function(r) { return !!(actionsState.watched && actionsState.watched[r.key]) }).length
  readonly property int waitingWatchedCount: activeActionsRuns.filter(function(r) { return !!(actionsState.watched && actionsState.watched[r.key]) && r.status === "waiting" }).length
  readonly property int unseenFailureCount: Object.keys(actionsState.unseen || {}).length

  readonly property string actionsStatePath: actionsStateDir + "/state.json"

  onActionsStateChanged: saveActionsStateTimer.restart()

  Timer {
    id: saveActionsStateTimer
    interval: 250
    onTriggered: {
      if (!service.actionsReady) return
      actionsStateFile.setText(JSON.stringify(service.actionsState))
    }
  }

  FileView {
    id: actionsStateFile
    path: service.actionsStatePath
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        if (parsed && typeof parsed === "object") {
          service.actionsState = Object.assign(Model.emptyActionsState(), parsed)
        }
      } catch (e) {}
      service.actionsReady = true
    }
    onLoadFailed: {
      service.actionsReady = true
    }
  }

  function addActionsRepo(name) {
    var before = actionsState
    actionsState = Model.addActionsRepo(actionsState, name)
    if (actionsState === before) return
    enqueueActions(Model.listRequest(name), true)
    pumpActions()
  }

  function removeActionsRepo(name) {
    actionsState = Model.removeActionsRepo(actionsState, name)
    actionsQueue = actionsQueue.filter(function(q) { return q.repo !== name })
    var nextLive = Model.shallow(liveRuns); delete nextLive[name]; liveRuns = nextLive
    var nextErr = Model.shallow(repoErrors); delete nextErr[name]; repoErrors = nextErr
    delete actionsListed[name]
  }

  function cycleActionsRule(name) { actionsState = Model.cycleRule(actionsState, name) }
  function toggleWatchRun(run) {
    actionsState = Model.toggleWatch(actionsState, run)
    if (actionsState.watched[run.key]) fetchRunJobs(run)
  }
  function watchAllRuns() {
    actionsState = Model.watchAll(actionsState, activeActionsRuns)
    tickActions()
  }
  function setMineOnlyRuns(v) {
    var next = Model.cloneActionsState(actionsState)
    next.mineOnly = !!v
    actionsState = next
  }
  function fetchRunJobs(run) {
    enqueueActions(Model.jobsRequest(run.repo, run.id), true)
    pumpActions()
  }

  function controlRun(action, repo, id) {
    if (runControlBusy || !report.login) return
    if (action !== "cancel" && action !== "rerun" && action !== "rerun-failed-jobs") return
    runControlBusy = true
    runControlKey = repo + "#" + id
    lastRunAction = action
    runActionMessage = ""
    runActionError = ""
    runControlProc.command = ["/usr/bin/python3", "-I", githubScript, "run", report.login, repo, String(id), action]
    runControlProc.running = true
  }

  function fetchFailedLogs(repo, id) {
    if (!report.login || logsLoadingKey !== "") return
    logsLoadingKey = repo + "#" + id
    logsProc.command = ["/usr/bin/python3", "-I", githubScript, "logs", report.login, repo, String(id)]
    logsProc.running = true
  }
  function refreshActionsChoices() {
    if (repoChoices.length > 0 || actionsProblem === "auth" || actionsProblem === "missing") return
    enqueueActions(Model.choicesRequest(), true)
    pumpActions()
  }
  function signInGh() {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "gh auth login --web --git-protocol https"])
  }

  function tickActions() {
    if (!actionsReady || !actionsState.repos || actionsState.repos.length === 0 || actionsCurrent || actionsQueue.length > 0) return
    if (Date.now() < actionsPausedUntil) return
    if (actionsProblem === "auth" || actionsProblem === "missing") {
      enqueueActions(Model.meRequest(), false)
    } else {
      if (!actionsState.me) enqueueActions(Model.meRequest(), false)
      for (var i = 0; i < actionsState.repos.length; i++) enqueueActions(Model.listRequest(actionsState.repos[i].name), false)
    }
    pumpActions()
  }

  function enqueueActions(req, front) {
    for (var i = 0; i < actionsQueue.length; i++) if (actionsQueue[i].id === req.id) return
    if (actionsCurrent && actionsCurrent.id === req.id) return
    if (front) actionsQueue.unshift(req)
    else actionsQueue.push(req)
  }

  function pumpActions() {
    if (actionsCurrent || actionsProc.running) return
    if (actionsQueue.length === 0) return
    actionsCurrent = actionsQueue.shift()
    actionsProc.command = Model.ghArgv(actionsCurrent, Model.etagFor(actionsCurrent, actionsEtags, runJobs, actionsListed))
    actionsProc.environment = Model.ghEnvironment(actionsCurrent)
    actionsProc.running = true
  }

  function handleActionsResponse(req, res, exitCode, stderr) {
    var prob = Model.classify(res, exitCode, stderr)
    if (prob) {
      if (prob === "rate") actionsPausedUntil = Model.pauseUntil(res, Date.now())
      if (prob === "notfound" && req.repo) {
        var ne = Model.shallow(repoErrors); ne[req.repo] = "notfound"; repoErrors = ne
      } else {
        actionsProblem = prob
      }
      return
    }
    actionsProblem = ""
    actionsLastOk = Date.now()
    if (res.etag) actionsEtags[req.path] = res.etag
    if (res.code === 304) return

    var json
    try { json = JSON.parse(res.body) } catch (e) { return }

    if (req.kind === "me" && json && json.login) {
      var stMe = Model.cloneActionsState(actionsState)
      stMe.me = Model.sanitizePlainText(json.login, 64)
      actionsState = stMe
    } else if (req.kind === "choices") {
      repoChoices = Model.normalizeChoices(json)
    } else if (req.kind === "list") {
      actionsListed[req.repo] = true
      var re = Model.shallow(repoErrors); delete re[req.repo]; repoErrors = re
      var runs = Model.normalizeRuns(json, req.repo)
      var prevLive = liveRuns[req.repo] || []
      var nl = Model.shallow(liveRuns); nl[req.repo] = runs; liveRuns = nl
      processActionsUpdates(req.repo, runs, prevLive)
    } else if (req.kind === "jobs") {
      var nj = Model.shallow(runJobs); nj[req.repo + "#" + req.runId] = Model.jobSummary(json); runJobs = nj
    }
  }

  function processActionsUpdates(repo, runs, prevLive) {
    var next = Model.cloneActionsState(actionsState)
    var rule = "watched"
    for (var i = 0; i < next.repos.length; i++) if (next.repos[i].name === repo) rule = next.repos[i].rule
    var now = Date.now()

    for (var rIdx = 0; rIdx < runs.length; rIdx++) {
      var run = runs[rIdx]
      var p = Model.phase(run)
      if (autoWatchMine && next.me && run.actor === next.me && run.status !== "completed" && !next.watched[run.key]) {
        next.watched[run.key] = { repo: run.repo, id: run.id, name: run.name }
      }
      var isWatched = !!next.watched[run.key]
      if (isWatched && run.status !== "completed") enqueueActions(Model.jobsRequest(run.repo, run.id), false)

      if (run.status === "completed" && (now - (run.updated || run.created || now)) < Model.RECENT_WINDOW_MS) {
        var found = false
        for (var k = 0; k < next.recent.length; k++) {
          if (next.recent[k].key === run.key) { next.recent[k] = run; found = true; break }
        }
        if (!found) next.recent.unshift(run)
      }

      var shouldNotify = rule === "all" || (rule === "failures" && p === "failed") || (rule === "watched" && isWatched)
      var stampKey = run.key + ":" + p
      if (shouldNotify && !next.notified[stampKey] && run.status === "completed") {
        next.notified[stampKey] = now
        if (p === "failed" && !panelOpen) next.unseen[run.key] = now
        sendSafeNotification(
          p === "failed" ? "CI Failed · " + run.repo : (p === "passed" ? "CI Passed · " + run.repo : "CI " + p + " · " + run.repo),
          run.name + (run.branch ? " (" + run.branch + ")" : ""),
          p === "failed" ? 2 : 1,
          p === "failed" ? "󰅚" : "󰗡",
          "ci"
        )
      } else if (isWatched && p === "waiting" && !next.notified[stampKey]) {
        next.notified[stampKey] = now
        sendSafeNotification("CI Waiting · " + run.repo, run.name + " awaits approval", 1, "󰏦", "ci")
      }
    }
    next.recent = next.recent.slice(0, Model.MAX_RECENT)
    actionsState = next
  }

  function sendSafeNotification(summary, body, urgency, glyph, kind) {
    if (kind === "ci" && !notifyCi) return false
    if (kind === "traffic" && !notifyTraffic) return false
    if (kind === "review" && !notifyReview) return false
    if (quietNow) return false
    var payload = JSON.stringify({
      app: "OMX-GitHUD-LFS",
      replaceId: 0,
      summary: Model.sanitizePlainText(summary, 200),
      body: Model.sanitizePlainText(body, 400),
      urgency: urgency,
      hints: { "omarchy-glyph": glyph || "󰊤" }
    })
    notifyQueue.push(payload)
    pumpNotify()
    return true
  }

  function pumpNotify() {
    if (notifying || notifyQueue.length === 0) return
    notifying = true
    currentNotifyPayload = notifyQueue.shift() + "\n"
    notifyProc.command = ["perl", "--", notifyHelper]
    notifyProc.running = true
  }

  Process {
    id: notifyProc
    stdinEnabled: true
    onStarted: {
      if (service.currentNotifyPayload) write(service.currentNotifyPayload)
    }
    onExited: {
      service.notifying = false
      service.currentNotifyPayload = ""
      Qt.callLater(service.pumpNotify)
    }
  }

  Process {
    id: actionsProc
    stdout: StdioCollector { id: actOut }
    stderr: StdioCollector { id: actErr }
    onExited: function(code) {
      var req = service.actionsCurrent
      service.actionsCurrent = null
      if (req) service.handleActionsResponse(req, Model.parseResponse(actOut.text), code, actErr.text)
      Qt.callLater(service.pumpActions)
    }
  }

  Process {
    id: runControlProc
    stdout: StdioCollector { id: runControlOut }
    onExited: function(code) {
      service.runControlBusy = false
      var parsed = null
      try { parsed = JSON.parse(runControlOut.text) } catch (e) { parsed = null }
      if (parsed && typeof parsed.error === "string") {
        service.runActionError = parsed.error
        return
      }
      service.runActionError = ""
      service.runActionMessage = Model.runActionLabel(service.lastRunAction)
      // Force the affected repo to refetch on the next tick.
      var repo = service.runControlKey.split("#")[0]
      if (repo) {
        var nextEtags = Model.shallow(service.actionsEtags)
        delete nextEtags["repos/" + repo + "/actions/runs?per_page=30"]
        service.actionsEtags = nextEtags
        var nextListed = Model.shallow(service.actionsListed)
        delete nextListed[repo]
        service.actionsListed = nextListed
      }
      service.runControlKey = ""
      service.actionsPausedUntil = 0
      Qt.callLater(service.tickActions)
    }
  }

  Process {
    id: logsProc
    stdout: StdioCollector { id: logsOut }
    onExited: function(code) {
      var key = service.logsLoadingKey
      service.logsLoadingKey = ""
      var parsed = null
      try { parsed = JSON.parse(logsOut.text) } catch (e) { parsed = null }
      var normalized = Model.normalizeLogs(parsed)
      if (!normalized) {
        var errText = parsed && typeof parsed.error === "string" ? parsed.error : (code === 0 ? "unavailable" : "network")
        normalized = { key: key, repo: "", runId: 0, job: "", lines: [], available: false, error: errText }
      }
      var next = Model.shallow(service.failedLogs)
      next[normalized.key || key] = normalized
      service.failedLogs = next
    }
  }

  Timer {
    interval: (service.activeActionsRuns.length > 0 ? service.actionsPollSec : 60) * 1000
    running: service.actionsReady && (service.actionsState.repos || []).length > 0
    repeat: true
    onTriggered: service.tickActions()
  }

  // ========================================================================
  // 3. GITHUB TRAFFIC BOARD & PUBLIC LIGHT INSPECTOR
  // ========================================================================
  property var trafficSnapshot: null
  property var lightSnapshot: null
  property string trafficMode: setting("trafficLightUser", "") ? "light" : "traffic"
  property string lightUser: String(setting("trafficLightUser", "") || "")
  property bool trafficBusy: false
  property string trafficError: ""
  property string trafficErrorMsg: ""
  property var trafficConfirmInfo: null
  property string trafficConfirmation: ""
  property bool hasTrafficToken: false
  property string pendingTrafficToken: ""
  property string pendingTrafficRepos: ""
  property string trafficExportPath: ""
  property string trafficReportPath: ""
  property string trafficExportKind: "html"
  property int trafficWindow: Model.normalizeWindow(setting("trafficWindow", 14))
  property double trafficLoadedAt: 0
  property double lightLoadedAt: 0
  property string trafficSpikeKey: ""

  readonly property var trafficView: trafficMode === "light"
    ? Model.buildLightTraffic(lightSnapshot)
    : Model.buildTraffic(trafficSnapshot, trafficWindow)
  readonly property bool trafficStale: trafficView !== null &&
    Model.staleAfter(trafficMode === "light" ? lightLoadedAt : trafficLoadedAt, clockNow, trafficTtlMs)
  readonly property bool trafficSpike: trafficView !== null && trafficView.spike === true && trafficError === ""

  // GitHub logins are [A-Za-z0-9-], max 39 chars. Never let a setting or an
  // API field turn into a path component or an arbitrary JSON read.
  function safeGitHubLogin(value) {
    var s = String(value || "").toLowerCase()
    return /^[a-z0-9](?:[a-z0-9-]{0,38})$/.test(s) ? s : ""
  }

  function setTrafficWindow(days) {
    var next = Model.normalizeWindow(days)
    if (next === trafficWindow) return
    trafficWindow = next
  }

  function probeTrafficToken() {
    if (!tokenProbeProc.running) tokenProbeProc.running = true
  }

  function refreshTraffic(force) {
    if (trafficFetcher.running) return
    if (trafficMode === "light") {
      var lu = safeGitHubLogin(lightUser)
      if (!lu) return
      trafficFetcher.command = [
        "sh", "-c", "mkdir -p \"$1\" && exec python3 -I \"$2\" --json --public \"$3\"",
        "sh", trafficDataDir + "/light", trafficScript, lu
      ]
    } else {
      var selected = setting("trafficRepoMode", "all") === "selected"
      pendingTrafficRepos = selected ? (setting("trafficSelectedRepos", []) || []).join(",") : "*"
      // Repo names go over stdin, never argv, so a private repo name cannot
      // show up in /proc/<pid>/cmdline. '*' means every repo.
      trafficFetcher.command = [
        "sh", "-c", "mkdir -p \"$1\" && exec python3 -I \"$2\" --json --confirm-above \"$3\" --repos-stdin",
        "sh", trafficDataDir, trafficScript, force === true ? "0" : String(Model.WARN_TRAFFIC_REQUESTS)
      ]
    }
    trafficBusy = true
    trafficFetcher.running = true
  }

  function saveTrafficToken(tok) {
    var clean = String(tok || "").trim()
    if (!/^[A-Za-z0-9_]{20,255}$/.test(clean)) return
    if (tokenWriteProc.running) return
    pendingTrafficToken = clean
    // The secret arrives on stdin, never in argv (/proc/<pid>/cmdline).
    tokenWriteProc.command = [
      "sh", "-c", "IFS= read -r token && umask 077 && mkdir -p \"$1\" && chmod 700 \"$1\" && rm -f \"$1/token\" && printf '%s\\n' \"$token\" > \"$1/token\" && unset token",
      "sh", trafficConfigDir
    ]
    tokenWriteProc.running = true
  }

  function removeTrafficToken() {
    if (tokenWriteProc.running) return
    pendingTrafficToken = ""
    tokenWriteProc.command = ["rm", "-f", trafficConfigDir + "/token"]
    tokenWriteProc.running = true
  }

  function exportTrafficReport() {
    if (!trafficView || trafficExporter.running) return
    var lu = safeGitHubLogin(lightUser)
    if (trafficMode === "light" && !lu) return
    var ts = Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss")
    var outPath = trafficExportDir + "/gh-" + (trafficMode === "light" ? "public-" : "traffic-") + ts + ".html"
    var srcPath = trafficMode === "light"
      ? (trafficDataDir + "/light/" + lu + ".json")
      : (trafficDataDir + "/panel.json")
    trafficExportKind = "html"
    trafficReportPath = outPath
    trafficExporter.command = [
      "sh", "-c", "mkdir -p \"$1\" && exec python3 -I \"$2\" --from-json \"$3\" --out \"$4\"",
      "sh", trafficExportDir, trafficScript, srcPath, outPath
    ]
    trafficExporter.running = true
  }

  function exportTrafficData(fmt) {
    if (!trafficView || trafficExporter.running) return
    var lu = safeGitHubLogin(lightUser)
    if (trafficMode === "light" && !lu) return
    var kind = fmt === "csv" ? "csv" : "json"
    var ts = Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss")
    var outPath = trafficExportDir + "/gh-traffic-" + ts + "." + kind
    var srcPath = trafficMode === "light"
      ? (trafficDataDir + "/light/" + lu + ".json")
      : (trafficDataDir + "/panel.json")
    trafficExportKind = kind
    trafficReportPath = outPath
    trafficExporter.command = [
      "sh", "-c", "mkdir -p \"$1\" && exec python3 -I \"$2\" --from-json \"$3\" --out \"$4\" --export \"$5\"",
      "sh", trafficExportDir, trafficScript, srcPath, outPath, kind
    ]
    trafficExporter.running = true
  }

  Process {
    id: tokenProbeProc
    command: ["sh", "-c", "test -s \"$1/token\" || gh auth token --hostname github.com >/dev/null 2>&1", "sh", service.trafficConfigDir]
    onExited: function(code) { service.hasTrafficToken = (code === 0) }
  }

  Process {
    id: tokenWriteProc
    stdinEnabled: true
    onRunningChanged: {
      if (!running || service.pendingTrafficToken === "") return
      var token = service.pendingTrafficToken
      service.pendingTrafficToken = ""
      tokenWriteProc.write(token + "\n")
    }
    onExited: function(code) {
      service.pendingTrafficToken = ""
      service.probeTrafficToken()
      if (code === 0) service.trafficConfirmation = "Token updated"
    }
  }

  Process {
    id: trafficFetcher
    stdinEnabled: true
    stdout: StdioCollector { id: tfOut }
    onRunningChanged: {
      if (!running || service.trafficMode === "light") return
      var repos = service.pendingTrafficRepos
      trafficFetcher.write(repos + "\n")
    }
    onExited: {
      service.trafficBusy = false
      service.pendingTrafficRepos = ""
      var payload = null
      try { payload = JSON.parse(String(tfOut.text || "")) } catch (e) { payload = null }
      if (payload && payload.ok === true && Array.isArray(payload.repos)) {
        service.trafficError = ""
        service.trafficErrorMsg = ""
        service.trafficConfirmInfo = null
        if (payload.light === true) {
          service.lightSnapshot = payload
          service.lightLoadedAt = Date.now()
          var lu = service.safeGitHubLogin(payload.user)
          if (lu) {
            lightCacheFile.path = service.trafficDataDir + "/light/" + lu + ".json"
            lightCacheFile.setText(JSON.stringify(payload))
          }
        } else {
          service.trafficSnapshot = payload
          service.trafficLoadedAt = Date.now()
          trafficCacheFile.setText(JSON.stringify(payload))
          // One traffic-spike alert per day; clearing the key when traffic is
          // normal lets a later spike alert again.
          var tv = Model.buildTraffic(payload, service.trafficWindow)
          if (tv && tv.spike) {
            var hist = Array.isArray(tv.history) && tv.history.length ? tv.history[tv.history.length - 1].date : ""
            var spikeKey = String(hist || new Date(tv.generated).toISOString().slice(0, 10))
            if (spikeKey !== service.trafficSpikeKey) {
              service.trafficSpikeKey = spikeKey
              service.sendSafeNotification(
                "Traffic spike · " + (tv.user || "GitHub"),
                "Views jumped to " + Model.fmtNum(tv.dailyViews[tv.dailyViews.length - 1]) + " in a day",
                1, "󰈈", "traffic"
              )
            }
          } else {
            service.trafficSpikeKey = ""
          }
        }
      } else if (payload && payload.error === "confirm") {
        service.trafficError = "confirm"
        service.trafficErrorMsg = String(payload.message || "")
        service.trafficConfirmInfo = { repoCount: Number(payload.repoCount) || 0, requests: Number(payload.requests) || 0 }
      } else if (payload && typeof payload.error === "string") {
        service.trafficError = payload.error
        service.trafficErrorMsg = String(payload.message || "")
      } else {
        service.trafficError = "helper"
      }
    }
  }

  Process {
    id: trafficExporter
    onExited: function(code) {
      if (code === 0) {
        var kind = service.trafficExportKind
        service.trafficConfirmation = kind === "html" ? "Exported HTML report"
          : "Exported " + kind.toUpperCase() + " · " + service.trafficReportPath
        service.sendSafeNotification("Traffic Export Saved", service.trafficReportPath, 1, "󰈙", "traffic")
      }
    }
  }

  FileView {
    id: trafficCacheFile
    path: service.trafficDataDir + "/panel.json"
    printErrors: false
    onLoaded: {
      try {
        var d = JSON.parse(text())
        if (d && d.ok === true) {
          service.trafficSnapshot = d
          if (!service.trafficLoadedAt) service.trafficLoadedAt = Date.now()
        }
      } catch (e) {}
    }
  }

  FileView {
    id: lightCacheFile
    path: service.safeGitHubLogin(service.lightUser)
      ? (service.trafficDataDir + "/light/" + service.safeGitHubLogin(service.lightUser) + ".json") : ""
    printErrors: false
    onLoaded: {
      try {
        var d = JSON.parse(text())
        if (d && d.ok === true) {
          service.lightSnapshot = d
          if (!service.lightLoadedAt) service.lightLoadedAt = Date.now()
        }
      } catch (e) {}
    }
  }

  // ========================================================================
  // 4. LOCAL GIT TRACKER & FOAMY LFS
  // ========================================================================
  property var localRepos: []
  property bool localScanning: false
  property bool localFetching: false
  property bool pendingLocalFetch: false
  property bool localActing: false
  property string localActingLabel: ""
  property string localResultPath: ""
  property string localResultText: ""
  property bool localResultOk: true
  property double localScannedAt: 0
  property double localFetchedAt: 0
  property string localError: ""
  property bool watcherLive: false
  property var pullAllQueue: []
  property int pullAllDone: 0
  property int pullAllTotal: 0
  property int pullAllFailed: 0
  readonly property bool pullAllRunning: pullAllTotal > 0 && pullAllDone < pullAllTotal
  readonly property var localStats: Model.localCounts(localRepos)

  function scanLocal(fetch) {
    if (localScanProc.running) { if (fetch) pendingLocalFetch = true; return }
    var args = [
      "/usr/bin/python3", "-I", localScript, "scan",
      "--depth", String(scanDepth),
      "--remote", linkRemote,
      "--trusted-json", JSON.stringify(trustedLfsRepos)
    ]
    if (fetch) args.push("--fetch")
    for (var h = 0; h < hostOverrides.length; h++) args.push("--host", hostOverrides[h])
    for (var i = 0; i < excludeList.length; i++) args.push("--exclude", excludeList[i])
    localScanProc.command = args.concat(rootsList.length ? rootsList : ["~"])
    localScanning = true
    localFetching = !!fetch
    localScanProc.running = true
  }

  function runLocalAction(action, path, arg1, arg2) {
    if (!path || localActing) return
    localActing = true
    localActingLabel = action
    localResultPath = path
    localResultText = ""
    var args = ["/usr/bin/python3", "-I", localScript, "act", action, path]
    if (arg1 !== undefined && arg1 !== "") args.push(String(arg1))
    if (arg2 !== undefined && arg2 !== "") args.push(String(arg2))
    localActProc.command = args
    localActProc.running = true
  }

  function pullAllClean() {
    if (pullAllRunning || localActing) return
    var queue = localRepos.filter(Model.canPullClean).map(function(r) { return r.path })
    if (queue.length === 0) return
    pullAllQueue = queue
    pullAllDone = 0
    pullAllTotal = queue.length
    pullAllFailed = 0
    stepPullAll()
  }

  function stepPullAll() {
    if (pullAllQueue.length === 0) {
      localActing = false
      localResultText = pullAllFailed === 0
        ? "Pulled " + pullAllDone + " repositories cleanly"
        : "Pulled " + (pullAllDone - pullAllFailed) + "/" + pullAllTotal + " (" + pullAllFailed + " failed)"
      localResultOk = (pullAllFailed === 0)
      pullAllTotal = 0
      scanLocal(false)
      return
    }
    var nextPath = pullAllQueue[0]
    pullAllQueue = pullAllQueue.slice(1)
    localActing = true
    localActingLabel = "pull (" + (pullAllDone + 1) + "/" + pullAllTotal + ")"
    pullAllProc.command = ["/usr/bin/python3", "-I", localScript, "act", "pull-ff", nextPath]
    pullAllProc.running = true
  }

  function restartFsWatcher() {
    if (fsWatchProc.running) fsWatchProc.running = false
    if (!inotifyEnabled) return
    var targets = rootsList.length ? rootsList : ["~"]
    fsWatchProc.command = ["/usr/bin/python3", "-I", watchScript].concat(targets)
    fsWatchProc.running = true
  }

  Process {
    id: localScanProc
    stdout: StdioCollector { id: scanOut }
    onExited: function(code) {
      service.localScanning = false
      var wasFetch = service.localFetching
      service.localFetching = false
      if (code === 0) {
        try {
          var data = JSON.parse(scanOut.text)
          if (data && Array.isArray(data.repos)) {
            service.localRepos = data.repos
            service.localError = ""
            service.localScannedAt = Date.now()
            if (wasFetch || data.fetched) service.localFetchedAt = service.localScannedAt
          }
        } catch (e) { service.localError = "scan parse error" }
      } else {
        service.localError = "scan failed"
      }
      if (service.pendingLocalFetch) {
        service.pendingLocalFetch = false
        service.scanLocal(true)
      }
    }
  }

  Process {
    id: localActProc
    stdout: StdioCollector { id: actLocalOut }
    onExited: function(code) {
      service.localActing = false
      service.localActingLabel = ""
      var parsed = { ok: false, output: "" }
      try { parsed = JSON.parse(actLocalOut.text) } catch (e) { parsed = { ok: code === 0, output: "" } }
      service.localResultOk = !!parsed.ok
      service.localResultText = Model.sanitizePlainText(parsed.output || (parsed.ok ? "Done" : "Failed"), 500)
      service.scanLocal(false)
    }
  }

  Process {
    id: pullAllProc
    onExited: function(code) {
      service.pullAllDone += 1
      if (code !== 0) service.pullAllFailed += 1
      Qt.callLater(service.stepPullAll)
    }
  }

  Process {
    id: fsWatchProc
    stdout: SplitParser {
      onRead: function(line) {
        try {
          var ev = JSON.parse(line)
          if (ev.event === "ready") service.watcherLive = true
          else if (ev.event === "changed") service.scanLocal(false)
          else if (ev.event === "error") service.watcherLive = false
        } catch (e) {}
      }
    }
    onExited: service.watcherLive = false
  }

  Timer {
    interval: service.localRefreshSec * 1000
    running: true
    repeat: true
    onTriggered: service.scanLocal(false)
  }

  Timer {
    interval: service.fetchIntervalSec * 1000
    running: service.autoFetchLocal
    repeat: true
    onTriggered: service.scanLocal(true)
  }

  // Unified bar state summary
  readonly property bool anyBusy: ghWorking || localScanning || trafficBusy || actionsCurrent !== null
  readonly property int totalBadgeCount: unreadInboxCount + attentionCount + localStats.attention + activeActionsRuns.length
  readonly property bool hasUrgentAlert: unseenFailureCount > 0 || attentionCount > 0 || (localRepos.some(function(r) { return (r.conflicts || 0) > 0 }))

  Component.onCompleted: {
    Hub.set(service)
    Quickshell.execDetached(["install", "-d", "-m", "700", actionsStateDir])
    readIdentity()
    probeTrafficToken()
    Qt.callLater(function() {
      scanLocal(false)
      restartFsWatcher()
    })
  }

  Component.onDestruction: {
    Hub.clear(service)
    if (fsWatchProc.running) fsWatchProc.running = false
  }
}
