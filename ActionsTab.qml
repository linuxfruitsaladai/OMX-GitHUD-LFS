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
  property string repoQuery: ""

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

    // Auth / problem banner
    Rectangle {
      visible: !!(root.service && (root.service.actionsProblem === "auth" || root.service.actionsProblem === "missing"))
      Layout.fillWidth: true
      implicitHeight: Commons.Style.space(38)
      radius: Commons.Style.cornerRadius
      color: Qt.alpha(Commons.Color.urgent, 0.12)
      border.width: 1
      border.color: Qt.alpha(Commons.Color.urgent, 0.5)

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

    // RUNNING & RECENT RUNS VIEW
    ListView {
      visible: root.subTab !== "repos"
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      spacing: Commons.Style.space(6)
      model: root.subTab === "running" ? root.liveRuns : root.recentRuns
      Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

      delegate: Rectangle {
        id: runCard
        required property var modelData
        readonly property string ph: Model.phase(modelData)
        readonly property bool isWatched: !!(root.st.watched && root.st.watched[modelData.key])
        readonly property bool isExpanded: root.expandedKey === modelData.key
        readonly property var jobInfo: root.service && root.service.runJobs ? root.service.runJobs[modelData.key] : null

        width: ListView.view.width - Commons.Style.space(8)
        implicitHeight: runCol.implicitHeight + Commons.Style.space(16)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, runHover.containsMouse ? 0.085 : 0.04)
        border.width: 1
        border.color: Qt.alpha(root.statusColor(ph), isExpanded || runHover.containsMouse ? 0.65 : 0.25)

        Behavior on implicitHeight {
          NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
        }
        Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }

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

          // Smooth expandable Job Details list
          ColumnLayout {
            visible: runCard.isExpanded
            Layout.fillWidth: true
            spacing: Commons.Style.space(4)
            opacity: runCard.isExpanded ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(160) } }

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
        }

        MouseArea {
          id: runHover
          anchors.fill: parent
          z: -1
          hoverEnabled: true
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
