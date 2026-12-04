import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

// Local Git Tracker + Foamy Git LFS Manager:
// - Auto-expanding Split View: Repo List (with animated 6-cell status heat strips + LFS chips)
//   + Interactive Right Action Drawer (Commit, Push, Pull, Pull All, Merge, Abort, Add Remote,
//   Forge Web Links, Lazygit, Terminal, File Manager, LFS Trust Toggle)
Item {
  id: root

  property var service: null
  property bool active: true
  property bool expanded: false
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent
  readonly property color okColor: service ? service.successColor : accent
  readonly property color warnColor: service ? service.warningColor : accent

  signal openUrl(string url)
  signal saveSettings(var changes)
  signal rippleAt(real px, real py, bool isError)

  property string filter: "all"
  property string selectedPath: ""
  property bool mergeOpen: false
  property string pendingMerge: ""
  property string cardRemoteName: ""
  property bool lfsInfoOpen: false
  property string pendingLfsMigrate: ""

  readonly property var allRepos: service ? service.localRepos : []
  readonly property var counts: service ? service.localStats : ({ all: 0, attention: 0, commit: 0, push: 0, pull: 0, local: 0, lfs: 0, pullable: 0 })
  readonly property var shown: Model.filterLocalRepos(allRepos, filter, searchInput.text)
  readonly property var selected: {
    for (var i = 0; i < shown.length; i++) if (shown[i].path === selectedPath) return shown[i]
    return shown.length > 0 ? shown[0] : null
  }
  readonly property bool hasInspector: !!selected

  // Animate the split ratio instead of snapping the inspector open and shut.
  property real inspectorWidth: hasInspector ? Commons.Style.space(360) : 0
  Behavior on inspectorWidth {
    NumberAnimation { duration: Commons.Style.duration(230); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
  }
  readonly property var cardRemote: Model.pickRemote(selected, cardRemoteName)
  readonly property var cardLinks: Model.remoteLinks(selected, cardRemote)

  readonly property bool canCommit: !!selected && service && !service.localActing && (Model.changesCount(selected) > 0 || selected.merging)
  readonly property bool canPush: !!selected && service && !service.localActing && selected.hasRemote && Model.needsPush(selected)
  readonly property bool canPull: !!selected && service && !service.localActing && !!selected.upstream
  readonly property bool canMerge: !!selected && service && !service.localActing && (selected.branches || []).length > 0

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  onSelectedChanged: {
    mergeOpen = false
    pendingMerge = ""
    cardRemoteName = ""
    lfsInfoOpen = false
    pendingLfsMigrate = ""
    if (selected && service) {
      remoteInput.text = Model.remoteFromTemplate(service.remoteTemplate, selected.name)
    }
  }

  function focusSearch() {
    searchInput.forceActiveFocus()
  }

  function moveSelection(delta) {
    if (shown.length === 0) return
    var idx = -1
    for (var i = 0; i < shown.length; i++) {
      if (shown[i].path === selectedPath) { idx = i; break }
    }
    if (idx < 0) idx = 0
    else idx = Math.max(0, Math.min(shown.length - 1, idx + delta))
    selectedPath = shown[idx].path
    repoList.positionViewAtIndex(idx, ListView.Contain)
  }

  function activateSelection() {
    if (!selected) { moveSelection(1); return }
    selectedPath = selected.path
  }

  function dismissOverlay() {
    if (pendingLfsMigrate !== "") { pendingLfsMigrate = ""; return true }
    if (mergeOpen) { mergeOpen = false; pendingMerge = ""; return true }
    return false
  }

  function stash(repo) {
    if (!repo || !service) return
    service.runLocalAction("stash", repo.path)
  }

  function resolveConflict(repo, file, side) {
    if (!repo || !service || !file) return
    service.runLocalAction("resolve", repo.path, file, side)
  }

  function trackLfs(repo) {
    var pattern = lfsPatternInput.text.trim()
    if (!repo || !service || !pattern) return
    service.runLocalAction("lfs-track", repo.path, pattern)
    lfsPatternInput.text = ""
  }

  function migrateLfs(repo) {
    var pattern = lfsPatternInput.text.trim()
    if (!repo || !service || !pattern) return
    var token = repo.path + ":" + pattern
    if (pendingLfsMigrate === token) {
      pendingLfsMigrate = ""
      service.runLocalAction("lfs-migrate", repo.path, pattern, "confirm")
    } else {
      pendingLfsMigrate = token
    }
  }

  function toggleTrust(repo) {
    if (!repo || !service) return
    var list = (service.trustedLfsRepos || []).slice()
    var real = repo.realPath || repo.path
    var next = list.filter(function(e) {
      return (typeof e === "string" ? e : e.realPath) !== real
    })
    if (next.length === list.length) {
      next.push({ realPath: real, dev: repo.dev || 0, ino: repo.ino || 0 })
    }
    saveSettings({ trustedLfsRepos: next })
    service.scanLocal(false)
  }

  function hideRepo(repo) {
    if (!repo || !service) return
    var excl = Model.splitPaths(service.setting("exclude", ""))
    if (excl.indexOf(repo.path) < 0) excl.push(repo.path)
    saveSettings({ exclude: excl.join(", ") })
    service.scanLocal(false)
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.body
    elide: Text.ElideRight
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Commons.Style.space(8)

    // Filter + Toolbar row
    RowLayout {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Flow {
        Layout.fillWidth: true
        spacing: Commons.Style.space(4)
        Repeater {
          model: [
            { id: "all", count: root.counts.all },
            { id: "attention", count: root.counts.attention },
            { id: "commit", count: root.counts.commit },
            { id: "push", count: root.counts.push },
            { id: "pull", count: root.counts.pull },
            { id: "local", count: root.counts.local },
            { id: "lfs", count: root.counts.lfs }
          ]
          Ui.Button {
            required property var modelData
            visible: modelData.id === "all" || modelData.id === "attention" || modelData.count > 0
            foreground: root.ink
            accent: root.accent
            bordered: true
            selected: root.filter === modelData.id
            text: strings.t("local.filter." + modelData.id) + " (" + Commons.I18n.formatNumber(modelData.count) + ")"
            onClicked: root.filter = modelData.id
          }
        }
      }

      Ui.Button {
        visible: root.counts.pullable > 0
        foreground: root.ink
        accent: root.accent
        bordered: true
        enabled: root.service && !root.service.pullAllRunning && !root.service.localActing
        text: root.service && root.service.pullAllRunning
          ? root.service.localActingLabel
          : strings.t("local.pullAll").arg(Commons.I18n.formatNumber(root.counts.pullable))
        onClicked: if (root.service) root.service.pullAllClean()
      }

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        enabled: root.service && !root.service.localScanning
        text: strings.t("local.rescan")
        onClicked: if (root.service) root.service.scanLocal(false)
      }

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        enabled: root.service && !root.service.localScanning
        text: root.service && root.service.localFetching ? strings.t("local.fetching") : strings.t("local.fetchAll")
        onClicked: if (root.service) root.service.scanLocal(true)
      }
    }

    // Search + Live watcher pill
    RowLayout {
      Layout.fillWidth: true
      spacing: Commons.Style.space(8)

      Ui.TextField {
        id: searchInput
        Layout.fillWidth: true
        foreground: root.ink
        accent: root.accent
        placeholderText: strings.t("local.searchPlaceholder")
      }

      Rectangle {
        implicitWidth: watchTxt.implicitWidth + Commons.Style.space(12)
        implicitHeight: Commons.Style.space(26)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.service && root.service.watcherLive ? root.service.successColor : root.ink, 0.1)
        border.width: 1
        border.color: Qt.alpha(root.service && root.service.watcherLive ? root.service.successColor : root.ink, 0.35)
        PlainText {
          id: watchTxt
          anchors.centerIn: parent
          font.pixelSize: Commons.Style.space(11)
          color: root.service && root.service.watcherLive ? root.service.successColor : root.muted
          text: root.service && root.service.watcherLive ? strings.t("local.watchLive") : strings.t("local.watchPoll")
        }
      }
    }

    // Split List + Animated Inspector Pane
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Commons.Style.space(10)

      // Left: Local Repositories List
      ListView {
        id: repoList
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: root.hasInspector ? Commons.Style.space(340) : parent.width
        clip: true
        spacing: Commons.Style.space(5)
        model: root.shown
        Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

        add: Transition {
          NumberAnimation { properties: "opacity"; from: 0; to: 1; duration: Commons.Style.duration(180); easing.type: Easing.OutCubic }
          NumberAnimation { properties: "y"; from: Commons.Style.space(7); to: 0; duration: Commons.Style.duration(200); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
        }
        displaced: Transition {
          NumberAnimation { properties: "y"; duration: Commons.Style.duration(160); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
        }
        remove: Transition {
          NumberAnimation { properties: "opacity"; to: 0; duration: Commons.Style.duration(120); easing.type: Easing.OutCubic }
        }

        delegate: Rectangle {
          required property var modelData
          readonly property bool isSel: root.selected && root.selected.path === modelData.path
          readonly property bool dirty: Model.needsAttention(modelData)
          readonly property var heat: Model.repoHeatCells(modelData)

          width: repoList.width - Commons.Style.space(8)
          implicitHeight: rCol.implicitHeight + Commons.Style.space(14)
          radius: Commons.Style.cornerRadius
          color: Qt.alpha(isSel ? root.accent : root.ink, isSel ? 0.12 : (rHover.containsMouse ? 0.08 : 0.04))
          border.width: 1
          border.color: Qt.alpha(
            modelData.error || (modelData.conflicts || 0) > 0 ? Commons.Color.urgent : (isSel ? root.accent : root.ink),
            isSel ? 0.7 : 0.14
          )
          scale: rHover.containsMouse ? 1.004 : 1.0
          Accessible.role: Accessible.ListItem
          Accessible.name: modelData.name + (modelData.branch ? " " + modelData.branch : "")
          Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }
          Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(130) } }
          Behavior on scale { NumberAnimation { duration: Commons.Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }

          RowLayout {
            id: rCol
            anchors.fill: parent
            anchors.margins: Commons.Style.space(8)
            spacing: Commons.Style.space(8)

            ColumnLayout {
              Layout.fillWidth: true
              spacing: 2

              RowLayout {
                Layout.fillWidth: true
                spacing: Commons.Style.space(6)
                PlainText {
                  font.bold: true
                  text: modelData.name + (modelData.branch ? " · " + modelData.branch : "")
                }
                Rectangle {
                  visible: modelData.usesLfs === true
                  implicitWidth: lfsChipTxt.implicitWidth + 8
                  implicitHeight: Commons.Style.space(16)
                  radius: 3
                  color: Qt.alpha(modelData.trusted ? root.okColor : root.warnColor, 0.16)
                  border.width: 1
                  border.color: Qt.alpha(modelData.trusted ? root.okColor : root.warnColor, 0.5)
                  PlainText {
                    id: lfsChipTxt
                    anchors.centerIn: parent
                    font.pixelSize: Commons.Style.space(9)
                    font.bold: true
                    color: modelData.trusted ? root.okColor : root.warnColor
                    text: modelData.trusted ? "LFS ✓" : "LFS !"
                  }
                }
              }

              PlainText {
                Layout.fillWidth: true
                font.pixelSize: Commons.Style.space(11)
                color: modelData.error ? Commons.Color.urgent : root.muted
                text: [
                  modelData.error ? modelData.error : "",
                  (modelData.staged || 0) > 0 ? modelData.staged + " staged" : "",
                  (modelData.modified || 0) > 0 ? modelData.modified + " mod" : "",
                  (modelData.untracked || 0) > 0 ? modelData.untracked + " new" : "",
                  (modelData.ahead || 0) > 0 ? "↑" + modelData.ahead : "",
                  (modelData.behind || 0) > 0 ? "↓" + modelData.behind : "",
                  modelData.merging ? "MERGING" : "",
                  modelData.displayPath || ""
                ].filter(function(x) { return !!x }).join(" · ")
              }
            }

            // Animated 6-cell local status heat strip
            Row {
              spacing: 2
              Repeater {
                model: heat
                Rectangle {
                  required property int modelData
                  required property int index
                  width: Commons.Style.space(6)
                  height: Commons.Style.space(14)
                  radius: 1.5
                  color: modelData <= 0 ? Qt.alpha(root.ink, 0.08)
                    : (index === 5 ? Commons.Color.urgent
                    : Qt.alpha(index >= 3 ? root.accent : (root.service ? root.service.warningColor : root.accent), [0, 0.4, 0.62, 0.82, 1.0][modelData]))
                  Behavior on color { ColorAnimation { duration: Commons.Style.duration(200) } }
                }
              }
            }
          }

          MouseArea {
            id: rHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: function(m) {
              root.selectedPath = modelData.path
              var p = mapToItem(root, m.x, m.y)
              root.rippleAt(p.x, p.y, false)
            }
          }
        }

        PlainText {
          anchors.centerIn: parent
          visible: root.shown.length === 0
          color: root.muted
          text: root.service && root.service.localScanning ? strings.t("local.scanning") : strings.t("local.empty")
        }
      }

      // Right: Smooth Auto-Expanding Inspector & Action Card
      Rectangle {
        visible: opacity > 0.01
        Layout.fillHeight: true
        Layout.preferredWidth: root.inspectorWidth
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, 0.04)
        border.width: 1
        border.color: Qt.alpha(root.accent, 0.3)
        clip: true
        opacity: root.hasInspector ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }

        Flickable {
          anchors.fill: parent
          anchors.margins: Commons.Style.space(10)
          clip: true
          contentWidth: width
          contentHeight: inspCol.implicitHeight
          Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

          ColumnLayout {
            id: inspCol
            width: parent.width - Commons.Style.space(6)
            spacing: Commons.Style.space(8)

            RowLayout {
              Layout.fillWidth: true
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                PlainText { font.bold: true; font.pixelSize: Commons.Style.space(14); text: root.selected ? root.selected.name : "" }
                PlainText { font.pixelSize: Commons.Style.space(11); color: root.muted; text: root.selected ? (root.selected.subject || root.selected.displayPath) : "" }
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                text: "󰈉"
                tooltipText: strings.t("local.hideRepo")
                onClicked: root.hideRepo(root.selected)
              }
            }

            // LFS Trust Drawer (from foamy-github)
            Rectangle {
              visible: !!root.selected && root.selected.usesLfs === true
              Layout.fillWidth: true
              implicitHeight: lfsCol.implicitHeight + Commons.Style.space(12)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.selected && root.selected.trusted ? root.okColor : root.warnColor, 0.1)
              border.width: 1
              border.color: Qt.alpha(root.selected && root.selected.trusted ? root.okColor : root.warnColor, 0.4)

              ColumnLayout {
                id: lfsCol
                anchors.fill: parent
                anchors.margins: Commons.Style.space(6)
                spacing: Commons.Style.space(4)
                RowLayout {
                  Layout.fillWidth: true
                  PlainText {
                    Layout.fillWidth: true
                    font.bold: true
                    font.pixelSize: Commons.Style.space(11)
                    color: root.selected && root.selected.trusted ? root.okColor : root.warnColor
                    text: root.selected && root.selected.trusted ? strings.t("local.lfsTrusted") : strings.t("local.lfsUntrusted")
                  }
                  Ui.Button {
                    foreground: root.ink; accent: root.accent; bordered: true
                    text: root.selected && root.selected.trusted ? strings.t("local.untrust") : strings.t("local.trust")
                    onClicked: root.toggleTrust(root.selected)
                  }
                }
                PlainText {
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  elide: Text.ElideNone
                  font.pixelSize: Commons.Style.space(10)
                  color: root.muted
                  text: strings.t("local.lfsHint")
                }
              }
            }

            // Branches: switch instantly or create a new one.
            Rectangle {
              visible: !!root.selected
              Layout.fillWidth: true
              implicitHeight: branchCol.implicitHeight + Commons.Style.space(12)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.ink, 0.04)
              border.width: 1
              border.color: Qt.alpha(root.ink, 0.14)

              ColumnLayout {
                id: branchCol
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(5)

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(6)
                  PlainText {
                    font.bold: true
                    font.pixelSize: Commons.Style.space(11)
                    color: root.muted
                    text: strings.t("local.branches")
                  }
                  PlainText {
                    Layout.fillWidth: true
                    font.pixelSize: Commons.Style.space(11)
                    color: root.accent
                    text: (root.selected ? root.selected.branch : "") || "—"
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(4)
                  Repeater {
                    model: root.selected ? (root.selected.branches || []) : []
                    Ui.Button {
                      required property string modelData
                      foreground: root.ink; accent: root.accent; bordered: true
                      enabled: root.service && !root.service.localActing
                      text: modelData
                      tooltipText: strings.t("local.switchBranch")
                      onClicked: root.service.runLocalAction("switch", root.selected.path, modelData)
                    }
                  }
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(6)
                  Ui.TextField {
                    id: branchInput
                    Layout.fillWidth: true
                    placeholderText: strings.t("local.branchPlaceholder")
                    onAccepted: if (text.trim()) {
                      root.service.runLocalAction("create-branch", root.selected.path, text.trim())
                      text = ""
                    }
                  }
                  Ui.Button {
                    foreground: root.ink; accent: root.accent; bordered: true
                    enabled: !!root.selected && branchInput.text.trim().length > 0 && root.service && !root.service.localActing
                    text: strings.t("local.createBranch")
                    onClicked: {
                      root.service.runLocalAction("create-branch", root.selected.path, branchInput.text.trim())
                      branchInput.text = ""
                    }
                  }
                }
              }
            }

            // Stash controls
            RowLayout {
              visible: !!root.selected
              Layout.fillWidth: true
              spacing: Commons.Style.space(6)
              PlainText {
                Layout.fillWidth: true
                font.pixelSize: Commons.Style.space(11)
                color: root.muted
                text: strings.t("local.stashCount").arg(Commons.I18n.formatNumber(root.selected ? (root.selected.stashes || 0) : 0))
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: !!root.selected && Model.changesCount(root.selected) > 0 && root.service && !root.service.localActing
                text: strings.t("local.stash")
                onClicked: root.stash(root.selected)
              }
              Ui.Button {
                visible: !!root.selected && (root.selected.stashes || 0) > 0
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: root.service && !root.service.localActing
                text: strings.t("local.stashPop")
                onClicked: root.service.runLocalAction("stash-pop", root.selected.path)
              }
            }

            // Merge conflicts resolved file-by-file.
            Rectangle {
              visible: !!(root.selected && root.selected.conflictFiles && root.selected.conflictFiles.length > 0)
              Layout.fillWidth: true
              implicitHeight: conflictCol.implicitHeight + Commons.Style.space(12)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(Commons.Color.urgent, 0.09)
              border.width: 1
              border.color: Qt.alpha(Commons.Color.urgent, 0.42)

              ColumnLayout {
                id: conflictCol
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(4)
                PlainText {
                  font.bold: true
                  font.pixelSize: Commons.Style.space(11)
                  color: Commons.Color.urgent
                  text: strings.t("local.conflicts")
                }
                Repeater {
                  model: root.selected ? (root.selected.conflictFiles || []) : []
                  RowLayout {
                    required property string modelData
                    Layout.fillWidth: true
                    spacing: Commons.Style.space(5)
                    PlainText {
                      Layout.fillWidth: true
                      font.pixelSize: Commons.Style.space(10)
                      text: modelData
                    }
                    Ui.Button {
                      foreground: root.ink; accent: root.accent; bordered: true
                      text: strings.t("local.resolveOurs")
                      onClicked: root.resolveConflict(root.selected, modelData, "ours")
                    }
                    Ui.Button {
                      foreground: root.ink; accent: root.accent; bordered: true
                      text: strings.t("local.resolveTheirs")
                      onClicked: root.resolveConflict(root.selected, modelData, "theirs")
                    }
                  }
                }
              }
            }

            // LFS track / migrate controls (migrate needs an explicit confirm).
            Rectangle {
              visible: !!(root.selected && root.selected.usesLfs === true)
              Layout.fillWidth: true
              implicitHeight: lfsOpsCol.implicitHeight + Commons.Style.space(12)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.ink, 0.035)
              border.width: 1
              border.color: Qt.alpha(root.ink, 0.14)

              ColumnLayout {
                id: lfsOpsCol
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(4)

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(6)
                  Ui.TextField {
                    id: lfsPatternInput
                    Layout.fillWidth: true
                    placeholderText: strings.t("local.lfsPattern")
                  }
                  Ui.Button {
                    foreground: root.ink; accent: root.accent; bordered: true
                    enabled: lfsPatternInput.text.trim().length > 0 && root.service && !root.service.localActing
                    text: strings.t("local.lfsTrack")
                    onClicked: root.trackLfs(root.selected)
                  }
                  Ui.Button {
                    foreground: root.pendingLfsMigrate === (root.selected ? root.selected.path + ":" + lfsPatternInput.text.trim() : "") ? Commons.Color.urgent : root.ink
                    accent: root.pendingLfsMigrate === (root.selected ? root.selected.path + ":" + lfsPatternInput.text.trim() : "") ? Commons.Color.urgent : root.accent
                    bordered: true
                    enabled: lfsPatternInput.text.trim().length > 0 && root.service && !root.service.localActing
                    text: root.pendingLfsMigrate === (root.selected ? root.selected.path + ":" + lfsPatternInput.text.trim() : "")
                      ? strings.t("local.lfsConfirm").arg(lfsPatternInput.text.trim())
                      : strings.t("local.lfsMigrate")
                    onClicked: root.migrateLfs(root.selected)
                  }
                }
              }
            }

            // Commit input
            RowLayout {
              Layout.fillWidth: true
              spacing: Commons.Style.space(6)
              Ui.TextField {
                id: commitInput
                Layout.fillWidth: true
                enabled: root.canCommit
                placeholderText: strings.t("local.commitPlaceholder")
                onAccepted: {
                  if (root.canCommit && text.trim()) {
                    root.service.runLocalAction("commit", root.selected.path, text.trim())
                    text = ""
                  }
                }
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: root.canCommit && commitInput.text.trim().length > 0
                text: strings.t("local.commit")
                onClicked: {
                  root.service.runLocalAction("commit", root.selected.path, commitInput.text.trim())
                  commitInput.text = ""
                }
              }
            }

            // Git Ops Row
            Flow {
              Layout.fillWidth: true
              spacing: Commons.Style.space(5)
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: root.canPush
                text: strings.t("local.push")
                onClicked: root.service.runLocalAction("push", root.selected.path)
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: root.canPull
                text: strings.t("local.pull")
                onClicked: root.service.runLocalAction("pull", root.selected.path)
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: !!root.selected && !!root.selected.hasRemote && root.service && !root.service.localActing
                text: strings.t("local.fetch")
                onClicked: root.service.runLocalAction("fetch", root.selected.path)
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: root.canMerge
                selected: root.mergeOpen
                text: strings.t("local.merge")
                onClicked: root.mergeOpen = !root.mergeOpen
              }
              Ui.Button {
                visible: !!root.selected && root.selected.merging
                foreground: Commons.Color.urgent; accent: Commons.Color.urgent; bordered: true
                text: strings.t("local.abortMerge")
                onClicked: root.service.runLocalAction("abort", root.selected.path)
              }
            }

            // Expandable Merge Branch Selector
            Flow {
              visible: root.mergeOpen && root.canMerge
              Layout.fillWidth: true
              spacing: Commons.Style.space(4)
              Repeater {
                model: root.selected ? root.selected.branches : []
                Ui.Button {
                  required property string modelData
                  foreground: root.ink; accent: root.accent; bordered: true
                  selected: root.pendingMerge === modelData
                  text: root.pendingMerge === modelData
                    ? strings.t("local.confirmMerge").arg(modelData)
                    : modelData
                  onClicked: {
                    if (root.pendingMerge === modelData) {
                      root.service.runLocalAction("merge", root.selected.path, modelData, root.selected.branch)
                      root.mergeOpen = false
                      root.pendingMerge = ""
                    } else {
                      root.pendingMerge = modelData
                    }
                  }
                }
              }
            }

            // Add Remote for local-only repo
            RowLayout {
              visible: !!root.selected && !root.selected.hasRemote
              Layout.fillWidth: true
              spacing: Commons.Style.space(6)
              Ui.TextField {
                id: remoteInput
                Layout.fillWidth: true
                placeholderText: strings.t("local.remotePlaceholder")
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                enabled: remoteInput.text.trim().length > 0 && root.service && !root.service.localActing
                text: strings.t("local.addRemote")
                onClicked: root.service.runLocalAction("remote", root.selected.path, remoteInput.text.trim())
              }
            }

            // Forge Web Links + Multi-Remote Switcher
            Flow {
              visible: !!(root.cardLinks.length > 0 || (root.selected && root.selected.remotes && root.selected.remotes.length > 1))
              Layout.fillWidth: true
              spacing: Commons.Style.space(4)

              Repeater {
                model: root.selected && root.selected.remotes && root.selected.remotes.length > 1 ? root.selected.remotes : []
                Ui.Button {
                  required property var modelData
                  foreground: root.ink; accent: root.accent; bordered: true
                  selected: root.cardRemote && root.cardRemote.name === modelData.name
                  text: modelData.name
                  onClicked: root.cardRemoteName = modelData.name
                }
              }

              Repeater {
                model: root.cardLinks
                Ui.Button {
                  required property var modelData
                  foreground: root.ink; accent: root.accent; bordered: true
                  text: modelData.label + " ↗"
                  onClicked: root.openUrl(modelData.url)
                }
              }
            }

            // Launchers: Terminal, Lazygit, File Manager
            Flow {
              Layout.fillWidth: true
              spacing: Commons.Style.space(5)
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                text: strings.t("local.lazygit")
                onClicked: if (root.selected) Quickshell.execDetached(["omarchy", "launch", "terminal", "lazygit", "-p", root.selected.path])
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                text: strings.t("local.terminal")
                onClicked: if (root.selected) Quickshell.execDetached(["omarchy", "launch", "terminal", "--working-directory", root.selected.path])
              }
              Ui.Button {
                foreground: root.ink; accent: root.accent; bordered: true
                text: strings.t("local.files")
                onClicked: if (root.selected) Quickshell.execDetached(["xdg-open", root.selected.path])
              }
            }

            // Action result feedback
            Rectangle {
              visible: !!(root.service && root.service.localResultText !== "")
              Layout.fillWidth: true
              implicitHeight: resTxt.implicitHeight + Commons.Style.space(12)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.service && root.service.localResultOk ? root.service.successColor : Commons.Color.urgent, 0.1)
              border.width: 1
              border.color: Qt.alpha(root.service && root.service.localResultOk ? root.service.successColor : Commons.Color.urgent, 0.4)

              PlainText {
                id: resTxt
                anchors.fill: parent
                anchors.margins: Commons.Style.space(6)
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: Commons.Style.space(11)
                color: root.service && root.service.localResultOk ? root.service.successColor : Commons.Color.urgent
                text: root.service ? root.service.localResultText : ""
              }
            }
          }
        }
      }
    }
  }
}
