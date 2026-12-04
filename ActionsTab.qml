import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

// Live GitHub Actions CI Monitor: Running (live job segments + expandable steps), Recent (24h), Repos & Notify Rules
Item {
  id: root

  property var service: null
  property bool active: true
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent

  signal openUrl(string url)
  signal rippleAt(real px, real py, bool isError)

  property string subTab: "running"
  property string expandedKey: ""
  property string logsKey: ""
  property string pendingAction: ""
  property int selectedIndex: -1
  property string repoQuery: ""

  function activeList() {
    return subTab === "running" ? liveRuns : recentRuns
  }

  function moveSelection(delta) {
    var list = activeList()
    if (list.length === 0) return
    if (selectedIndex < 0) selectedIndex = 0
    else selectedIndex = Math.max(0, Math.min(list.length - 1, selectedIndex + delta))
    runList.currentIndex = selectedIndex
    runList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function currentRun() {
    var list = activeList()
    return selectedIndex >= 0 && selectedIndex < list.length ? list[selectedIndex] : null
  }

  function activateSelection() {
    var run = currentRun()
    if (!run) { moveSelection(1); return }
    if (expandedKey === run.key) expandedKey = ""
    else {
      expandedKey = run.key
      if (service) service.fetchRunJobs(run)
    }
  }

  function dismissOverlay() {
    if (logsKey !== "") { logsKey = ""; return true }
    if (pendingAction !== "") { pendingAction = ""; return true }
    if (expandedKey !== "") { expandedKey = ""; return true }
    return false
  }

  function requestRunAction(action, run) {
    if (!service || !run) return
    var token = run.key + ":" + action
    if (pendingAction === token) {
      pendingAction = ""
      service.controlRun(action, run.repo, run.id)
    } else {
      pendingAction = token
    }
  }

  function toggleLogs(run) {
    if (logsKey === run.key) { logsKey = ""; return }
    logsKey = run.key
    expandedKey = run.key
    if (service) {
      if (!service.runJobs[run.key]) service.fetchRunJobs(run)
      if (!service.failedLogs[run.key]) service.fetchFailedLogs(run.repo, run.id)
    }
  }

  onSubTabChanged: {
    selectedIndex = -1
    logsKey = ""
    pendingAction = ""
  }

  readonly property var st: service ? service.actionsState : Model.emptyActionsState()
  readonly property var activeRuns: service ? service.activeActionsRuns : []
  readonly property var liveRuns: {
    var list = activeRuns
    if (st.mineOnly && st.me) {
      list = list.filter(function(r) { return r.actor === st.me || !!(st.watched && st.watched[r.key]) })
    }
    return list
  }
  readonly property var recentRuns: {
    var list = st.recent || []
    if (st.mineOnly && st.me) {
      list = list.filter(function(r) { return r.actor === st.me || !!(st.watched && st.watched[r.key]) })
    }
    return list
  }
  readonly property var filteredChoices: {
    var q = repoQuery.trim().toLowerCase()
    var sub = {}
    for (var i = 0; i < (st.repos || []).length; i++) sub[st.repos[i].name] = true
    var choices = (service ? service.repoChoices : []).filter(function(name) {
      return !sub[name] && (!q || name.toLowerCase().indexOf(q) >= 0)
    })
    return choices.slice(0, 24)
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function statusColor(phaseName) {
    if (phaseName === "failed") return Commons.Color.urgent
    if (phaseName === "passed") return root.service ? root.service.successColor : root.accent
    if (phaseName === "waiting") return root.service ? root.service.warningColor : root.accent
    if (phaseName === "running") return root.accent
    return root.muted
  }

  function segmentColor(state) {
    if (state === "done") return root.service ? root.service.successColor : root.accent
    if (state === "failed") return Commons.Color.urgent
    if (state === "active") return root.accent
    return Qt.alpha(root.ink, 0.18)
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

    RowLayout {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Repeater {
        model: [
          { id: "running", label: strings.t("actions.tab.running") + " (" + root.liveRuns.length + ")" },
          { id: "recent", label: strings.t("actions.tab.recent") + " (" + root.recentRuns.length + ")" },
          { id: "repos", label: strings.t("actions.tab.repos") + " (" + (root.st.repos ? root.st.repos.length : 0) + ")" }
        ]
        Ui.Button {
          required property var modelData
          foreground: root.ink
          accent: root.accent
          bordered: true
          selected: root.subTab === modelData.id
          text: modelData.label
          onClicked: {
            root.subTab = modelData.id
            if (modelData.id === "repos" && root.service) root.service.refreshActionsChoices()
          }
        }
      }

      Item { Layout.fillWidth: true }

      Ui.Button {
        visible: root.subTab !== "repos"
        foreground: root.ink
        accent: root.accent
        bordered: true
        selected: !!root.st.mineOnly
        text: root.st.mineOnly ? strings.t("actions.filter.mine") : strings.t("actions.filter.all")
        onClicked: if (root.service) root.service.setMineOnlyRuns(!root.st.mineOnly)
      }

      Ui.Button {
        visible: root.subTab === "running" && root.liveRuns.length > 0
        foreground: root.ink
        accent: root.accent
        bordered: true
        text: strings.t("actions.watchAll")
        onClicked: if (root.service) root.service.watchAllRuns()
      }

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        text: strings.t("refresh")
        onClicked: if (root.service) root.service.tickActions()
      }
    }

    // Auth / problem banner. Fade first, then collapse, so a sign-in prompt
    // never makes the run list jump while the banner is still visible.
    Rectangle {
      readonly property bool needed: !!(root.service && (root.service.actionsProblem === "auth" || root.service.actionsProblem === "missing"))
      visible: opacity > 0.01
      opacity: needed ? 1 : 0
      Layout.fillWidth: true
      implicitHeight: needed ? Commons.Style.space(38) : 0
      clip: true
      radius: Commons.Style.cornerRadius
      color: Qt.alpha(Commons.Color.urgent, 0.12)
      border.width: 1
      border.color: Qt.alpha(Commons.Color.urgent, 0.5)
      Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on implicitHeight { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
      Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(160) } }

      RowLayout {
        anchors.fill: parent
        anchors.margins: Commons.Style.space(8)
        PlainText {
          Layout.fillWidth: true
          color: Commons.Color.urgent
          text: root.service && root.service.actionsProblem === "missing"
            ? strings.t("error.missingGh") : strings.t("error.auth")
        }
        Ui.Button {
          text: strings.t("account.signIn")
          foreground: root.ink
          accent: root.accent
          bordered: true
          onClicked: if (root.service) root.service.signInGh()
        }
      }
    }

    // Run control feedback (cancel / rerun requests)
    PlainText {
      visible: !!(root.service && (root.service.runActionMessage !== "" || root.service.runActionError !== ""))
      Layout.fillWidth: true
      font.pixelSize: Commons.Style.space(11)
      color: root.service && root.service.runActionError !== "" ? Commons.Color.urgent : (root.service ? root.service.successColor : root.accent)
      text: root.service && root.service.runActionError !== ""
        ? strings.t("actions.runError").arg(root.service.runActionError)
        : (root.service ? strings.t("actions.runMessage").arg(root.service.runActionMessage) : "")
    }

    // RUNNING & RECENT RUNS VIEW
    ListView {
      id: runList
      visible: root.subTab !== "repos"
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      spacing: Commons.Style.space(6)
      model: root.subTab === "running" ? root.liveRuns : root.recentRuns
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
        id: runCard
        required property var modelData
        required property int index
        readonly property string ph: Model.phase(modelData)
        readonly property bool isWatched: !!(root.st.watched && root.st.watched[modelData.key])
        readonly property bool isExpanded: root.expandedKey === modelData.key
        readonly property bool isSelected: root.selectedIndex === index
        readonly property bool logsOpen: root.logsKey === modelData.key
        readonly property var jobInfo: root.service && root.service.runJobs ? root.service.runJobs[modelData.key] : null
        readonly property var logInfo: root.service && root.service.failedLogs ? root.service.failedLogs[modelData.key] : null
        readonly property bool failed: ph === "failed"

        width: ListView.view.width - Commons.Style.space(8)
        implicitHeight: runCol.implicitHeight + Commons.Style.space(16)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(isSelected ? root.accent : root.ink, isSelected ? 0.11 : (runHover.containsMouse ? 0.085 : 0.04))
        border.width: 1
        border.color: Qt.alpha(root.statusColor(ph), isSelected || isExpanded || runHover.containsMouse ? 0.65 : 0.25)
        Accessible.role: Accessible.ListItem
        Accessible.name: modelData.repo + " " + modelData.name + " " + ph

        Behavior on implicitHeight {
          NumberAnimation { duration: Commons.Style.duration(200); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
        }
        Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }
        Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(160) } }

        ColumnLayout {
          id: runCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Commons.Style.space(8)
          spacing: Commons.Style.space(6)

          RowLayout {
            Layout.fillWidth: true
            spacing: Commons.Style.space(8)

            // Pulsing phase dot
            Rectangle {
              implicitWidth: Commons.Style.space(8)
              implicitHeight: implicitWidth
              radius: implicitWidth / 2
              color: root.statusColor(runCard.ph)
              Behavior on color { ColorAnimation { duration: Commons.Style.duration(200) } }
              SequentialAnimation on opacity {
                running: root.active && !Commons.Style.reduceMotion && (runCard.ph === "running" || runCard.ph === "waiting")
                loops: Animation.Infinite
                NumberAnimation { from: 1.0; to: 0.35; duration: 750; easing.type: Easing.OutCubic }
                NumberAnimation { from: 0.35; to: 1.0; duration: 750; easing.type: Easing.OutCubic }
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: 2
              PlainText {
                Layout.fillWidth: true
                font.bold: true
                text: modelData.repo + " · " + modelData.name
              }
              PlainText {
                Layout.fillWidth: true
                font.pixelSize: Commons.Style.space(11)
                color: root.muted
                text: [
                  runCard.ph.toUpperCase(),
                  modelData.branch || "",
                  modelData.actor || "",
                  Model.ago(Date.now() - (modelData.updated || modelData.started || Date.now()))
                ].filter(function(x) { return !!x }).join(" · ")
              }
            }

            // Segmented animated job progress bar
            Row {
              visible: !!(runCard.jobInfo && runCard.jobInfo.segments && runCard.jobInfo.segments.length > 0)
              Layout.preferredWidth: implicitWidth
              Layout.preferredHeight: implicitHeight
              spacing: 2
              Repeater {
                model: runCard.jobInfo ? runCard.jobInfo.segments : []
                Rectangle {
                  required property string modelData
                  width: Commons.Style.space(8)
                  height: Commons.Style.space(10)
                  radius: 2
                  color: root.segmentColor(modelData)
                  SequentialAnimation on opacity {
                    running: root.active && !Commons.Style.reduceMotion && modelData === "active"
                    loops: Animation.Infinite
                    NumberAnimation { from: 1.0; to: 0.45; duration: 600 }
                    NumberAnimation { from: 0.45; to: 1.0; duration: 600 }
                  }
                }
              }
            }

            Ui.Button {
              visible: root.subTab === "running"
              foreground: root.ink
              accent: root.accent
              bordered: true
              selected: runCard.isWatched
              text: runCard.isWatched ? strings.t("actions.watching") : strings.t("actions.watch")
              onClicked: if (root.service) root.service.toggleWatchRun(modelData)
            }

            Ui.Button {
              visible: runCard.failed
              foreground: root.ink
              accent: root.accent
              bordered: true
              selected: runCard.logsOpen
              text: strings.t("actions.logs")
              onClicked: root.toggleLogs(modelData)
            }

            Ui.Button {
              visible: runCard.ph === "running" || runCard.ph === "waiting"
              foreground: root.pendingAction === (modelData.key + ":cancel") ? Commons.Color.urgent : root.ink
              accent: root.pendingAction === (modelData.key + ":cancel") ? Commons.Color.urgent : root.accent
              bordered: true
              text: root.pendingAction === (modelData.key + ":cancel") ? strings.t("actions.confirmCancel") : strings.t("actions.cancel")
              enabled: !root.service || !root.service.runControlBusy
              onClicked: root.requestRunAction("cancel", modelData)
            }

            Ui.Button {
              visible: !runCard.failed && runCard.ph !== "running" && runCard.ph !== "waiting" && root.subTab === "recent"
              foreground: root.ink
              accent: root.accent
              bordered: true
              text: root.pendingAction === (modelData.key + ":rerun") ? strings.t("actions.confirmRerun") : strings.t("actions.rerun")
              enabled: !root.service || !root.service.runControlBusy
              onClicked: root.requestRunAction("rerun", modelData)
            }

            Ui.Button {
              visible: runCard.failed
              foreground: root.pendingAction === (modelData.key + ":rerun-failed-jobs") ? Commons.Color.urgent : root.ink
              accent: root.pendingAction === (modelData.key + ":rerun-failed-jobs") ? Commons.Color.urgent : root.accent
              bordered: true
              text: root.pendingAction === (modelData.key + ":rerun-failed-jobs") ? strings.t("actions.confirmRerunFailed") : strings.t("actions.rerunFailed")
              enabled: !root.service || !root.service.runControlBusy
              onClicked: root.requestRunAction("rerun-failed-jobs", modelData)
            }

            Ui.Button {
              foreground: root.ink
              accent: root.accent
              bordered: true
              text: runCard.isExpanded ? "▾" : "▸"
              onClicked: {
                if (runCard.isExpanded) {
                  root.expandedKey = ""
                } else {
                  root.expandedKey = modelData.key
                  if (root.service) root.service.fetchRunJobs(modelData)
                }
              }
            }

            Ui.Button {
              foreground: root.ink
              accent: root.accent
              bordered: true
              text: "↗"
              onClicked: root.openUrl(modelData.url)
            }
          }

          // Smooth expandable Job Details list. The fade finishes before the
          // ColumnLayout stops reporting height, so expanding and collapsing
          // both read as one continuous motion.
          ColumnLayout {
            visible: runCard.isExpanded || opacity > 0.01
            Layout.fillWidth: true
            spacing: Commons.Style.space(4)
            opacity: runCard.isExpanded ? 1 : 0
            transform: Translate {
              y: runCard.isExpanded ? 0 : -Commons.Style.space(3)
              Behavior on y { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
            }
            Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(170); easing.type: Easing.OutCubic } }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(root.ink, 0.12) }

            PlainText {
              visible: !runCard.jobInfo
              color: root.muted
              font.pixelSize: Commons.Style.space(11)
              text: strings.t("actions.loadingJobs")
            }

            Repeater {
              model: runCard.jobInfo ? runCard.jobInfo.jobs : []
              RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: Commons.Style.space(6)
                Rectangle {
                  implicitWidth: 6; implicitHeight: 6; radius: 3
                  color: root.segmentColor(modelData.state)
                }
                PlainText {
                  Layout.fillWidth: true
                  font.pixelSize: Commons.Style.space(11)
                  text: modelData.name + (modelData.step ? " — failed at: " + modelData.step : "")
                }
                PlainText {
                  font.pixelSize: Commons.Style.space(10)
                  color: root.muted
                  text: modelData.started && modelData.completed
                    ? Model.durationText(modelData.completed - modelData.started)
                    : modelData.status
                }
              }
            }
          }

          // Failed-job log tail with explicit rerun-failed action.
          Rectangle {
            visible: runCard.logsOpen
            Layout.fillWidth: true
            implicitHeight: logCol.implicitHeight + Commons.Style.space(12)
            radius: Commons.Style.cornerRadius
            color: Qt.alpha(root.ink, 0.055)
            border.width: 1
            border.color: Qt.alpha(root.failed ? Commons.Color.urgent : root.ink, 0.3)

            ColumnLayout {
              id: logCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Commons.Style.space(6)
              spacing: Commons.Style.space(3)

              RowLayout {
                Layout.fillWidth: true
                spacing: Commons.Style.space(6)
                PlainText {
                  Layout.fillWidth: true
                  font.bold: true
                  font.pixelSize: Commons.Style.space(10)
                  color: root.muted
                  text: strings.t("actions.logTail")
                }
                PlainText {
                  visible: !runCard.logInfo
                  font.pixelSize: Commons.Style.space(10)
                  color: root.muted
                  text: strings.t("actions.loadingLogs")
                }
                Ui.Button {
                  visible: root.pendingAction === (modelData.key + ":rerun-failed-jobs")
                  text: strings.t("quick.confirm")
                  foreground: Commons.Color.urgent
                  accent: Commons.Color.urgent
                  bordered: true
                  onClicked: root.requestRunAction("rerun-failed-jobs", modelData)
                }
              }

              PlainText {
                visible: !!(runCard.logInfo && runCard.logInfo.error && !runCard.logInfo.available)
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: Commons.Style.space(10)
                color: Commons.Color.urgent
                text: runCard.logInfo ? strings.t("actions.logError").arg(runCard.logInfo.error) : ""
              }

              Repeater {
                model: runCard.logInfo && runCard.logInfo.available ? runCard.logInfo.lines : []
                PlainText {
                  required property string modelData
                  Layout.fillWidth: true
                  font.family: "monospace"
                  font.pixelSize: Commons.Style.space(9)
                  color: root.muted
                  text: modelData
                }
              }

              PlainText {
                visible: !!(runCard.logInfo && !runCard.logInfo.available && !runCard.logInfo.error)
                font.pixelSize: Commons.Style.space(10)
                color: root.muted
                text: strings.t("actions.noLogs")
              }
            }
          }
        }

        MouseArea {
          id: runHover
          anchors.fill: parent
          z: -1
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.selectedIndex = index
        }
      }

      PlainText {
        anchors.centerIn: parent
        visible: (root.subTab === "running" ? root.liveRuns : root.recentRuns).length === 0
        color: root.muted
        text: (root.st.repos || []).length === 0 ? strings.t("actions.emptyRepos")
          : (root.subTab === "running" ? strings.t("actions.noRunning") : strings.t("actions.noRecent"))
      }
    }

    // REPOS SUBSCRIPTIONS VIEW
    ColumnLayout {
      visible: root.subTab === "repos"
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Commons.Style.space(8)

      RowLayout {
        Layout.fillWidth: true
        spacing: Commons.Style.space(6)
        Ui.TextField {
          id: repoInput
          Layout.fillWidth: true
          placeholderText: strings.t("actions.addRepoPlaceholder")
          onTextChanged: root.repoQuery = text
          onAccepted: {
            if (Model.validRepo(text.trim()) && root.service) {
              root.service.addActionsRepo(text.trim())
              text = ""
              root.repoQuery = ""
            }
          }
        }
        Ui.Button {
          text: strings.t("actions.addRepo")
          foreground: root.ink
          accent: root.accent
          bordered: true
          enabled: Model.validRepo(repoInput.text.trim())
          onClicked: {
            if (root.service) root.service.addActionsRepo(repoInput.text.trim())
            repoInput.text = ""
            root.repoQuery = ""
          }
        }
      }

      Flickable {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: width
        contentHeight: reposCol.implicitHeight
        Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

        ColumnLayout {
          id: reposCol
          width: parent.width - Commons.Style.space(8)
          spacing: Commons.Style.space(6)

          PlainText {
            visible: (root.st.repos || []).length > 0
            font.bold: true
            font.pixelSize: Commons.Style.space(11)
            color: root.muted
            text: strings.t("actions.subscribed")
          }

          Repeater {
            model: root.st.repos || []
            Rectangle {
              required property var modelData
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(38)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.ink, 0.045)
              border.width: 1
              border.color: Qt.alpha(root.ink, 0.16)

              RowLayout {
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(8)
                PlainText { Layout.fillWidth: true; font.bold: true; text: modelData.name }
                Ui.Button {
                  foreground: root.ink
                  accent: root.accent
                  bordered: true
                  text: strings.t("actions.rule." + modelData.rule)
                  onClicked: if (root.service) root.service.cycleActionsRule(modelData.name)
                }
                Ui.Button {
                  foreground: Commons.Color.urgent
                  accent: Commons.Color.urgent
                  bordered: true
                  text: "✕"
                  onClicked: if (root.service) root.service.removeActionsRepo(modelData.name)
                }
              }
            }
          }

          PlainText {
            visible: root.filteredChoices.length > 0
            font.bold: true
            font.pixelSize: Commons.Style.space(11)
            color: root.muted
            text: strings.t("actions.suggestions")
          }

          Flow {
            Layout.fillWidth: true
            spacing: Commons.Style.space(5)
            Repeater {
              model: root.filteredChoices
              Ui.Button {
                required property string modelData
                foreground: root.ink
                accent: root.accent
                bordered: true
                text: "+ " + modelData
                onClicked: if (root.service) root.service.addActionsRepo(modelData)
              }
            }
          }
        }
      }
    }
  }
}
