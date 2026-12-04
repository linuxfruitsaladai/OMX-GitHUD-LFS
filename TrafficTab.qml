import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

// GitHub Traffic Board & Public User Inspector:
// - Animated 14-day dual Views & Clones bar chart with hover crosshair
// - Living 14-day Per-Repo Traffic Heatmap Matrix (hovering any day highlights chart & all repo columns)
// - Referrers breakdown, trend deltas (▲/▼ %), HTML Export, and Public Light mode
Item {
  id: root

  property var service: null
  property bool active: true
  property bool expanded: false
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent

  signal openUrl(string url)
  signal saveSettings(var changes)
  signal rippleAt(real px, real py, bool isError)

  property int shownCount: Model.TOP_TRAFFIC_REPOS
  property int hoverDay: -1
  property int hoverRow: -1
  property real chartReveal: 0.0
  property real pulsePhase: 0.0

  function playReveal() {
    if (Commons.Style.reduceMotion) {
      chartReveal = 1.0
      chartCanvas.requestPaint()
      return
    }
    chartRevealAnim.restart()
  }

  readonly property var view: service ? service.trafficView : null
  readonly property bool isLight: service ? service.trafficMode === "light" : false
  readonly property var shownRepos: view && view.repos ? view.repos.slice(0, root.expanded ? view.repos.length : Math.min(shownCount, view.repos.length)) : []
  readonly property var nextPage: view && !root.expanded ? Model.nextTrafficStep(shownRepos.length, view.repoCount) : null

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  NumberAnimation {
    id: chartRevealAnim
    target: root
    property: "chartReveal"
    from: 0.0
    to: 1.0
    duration: Commons.Style.duration(360)
    easing.type: Easing.Bezier
    easing.bezierCurve: Commons.Style.easeOut
    onStopped: chartCanvas.requestPaint()
  }

  onViewChanged: {
    if (active) playReveal()
    chartCanvas.requestPaint()
  }
  onHoverDayChanged: chartCanvas.requestPaint()
  onActiveChanged: {
    if (active) playReveal()
    chartCanvas.requestPaint()
  }
  // Canvas does not repaint on property changes by itself, and the pulse timer
  // is off in light mode, so drive the reveal from its own value changes.
  onChartRevealChanged: chartCanvas.requestPaint()
  Component.onCompleted: if (active) playReveal()

  Timer {
    interval: 33
    repeat: true
    running: root.active && !Commons.Style.reduceMotion && !!root.view && !root.isLight
    onTriggered: {
      root.pulsePhase = (root.pulsePhase + 0.022) % 1.0
      chartCanvas.requestPaint()
    }
  }

  function trendText(t) {
    if (t === null || t === undefined) return ""
    return (t >= 0 ? "▲ +" : "▼ ") + Commons.I18n.formatNumber(t) + "%"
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

    // Mode & Actions toolbar
    RowLayout {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        selected: !root.isLight
        text: strings.t("traffic.mode.traffic")
        onClicked: if (root.service) { root.service.trafficMode = "traffic"; root.saveSettings({ trafficLightUser: "" }) }
      }

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        selected: root.isLight
        text: strings.t("traffic.mode.light")
        onClicked: if (root.service) root.service.trafficMode = "light"
      }

      Row {
        visible: !root.isLight
        spacing: Commons.Style.space(4)
        Repeater {
          model: Model.trafficWindows()
          Ui.Button {
            required property int modelData
            foreground: root.ink
            accent: root.accent
            bordered: true
            selected: root.service && root.service.trafficWindow === modelData
            text: modelData + "d"
            onClicked: {
              if (!root.service) return
              root.service.setTrafficWindow(modelData)
              root.saveSettings({ trafficWindow: modelData })
            }
          }
        }
      }

      Ui.TextField {
        id: lightUserInput
        visible: root.isLight
        Layout.preferredWidth: Commons.Style.space(180)
        placeholderText: strings.t("traffic.userPlaceholder")
        text: root.service ? root.service.lightUser : ""
        onAccepted: {
          var u = text.trim().replace(/^@/, "")
          if (u && root.service) {
            root.service.lightUser = u
            root.saveSettings({ trafficLightUser: u })
            root.service.refreshTraffic(true)
          }
        }
      }

      Item { Layout.fillWidth: true }

      Ui.Button {
        visible: !!root.view
        foreground: root.ink
        accent: root.accent
        bordered: true
        text: strings.t("traffic.exportHtml")
        onClicked: if (root.service) root.service.exportTrafficReport()
      }

      Ui.Button {
        visible: !!root.view && !root.isLight
        foreground: root.ink
        accent: root.accent
        bordered: true
        text: strings.t("traffic.exportCsv")
        onClicked: if (root.service) root.service.exportTrafficData("csv")
      }

      Ui.Button {
        visible: !!root.view && !root.isLight
        foreground: root.ink
        accent: root.accent
        bordered: true
        text: strings.t("traffic.exportJson")
        onClicked: if (root.service) root.service.exportTrafficData("json")
      }

      Ui.Button {
        foreground: root.ink
        accent: root.accent
        bordered: true
        enabled: root.service && !root.service.trafficBusy
        text: root.service && root.service.trafficBusy ? strings.t("traffic.refreshing") : strings.t("refresh")
        onClicked: {
          if (!root.service) return
          if (root.isLight && lightUserInput.text.trim()) {
            root.service.lightUser = lightUserInput.text.trim().replace(/^@/, "")
            root.saveSettings({ trafficLightUser: root.service.lightUser })
          }
          root.service.refreshTraffic(false)
        }
      }
    }

    // Confirm >200 API requests prompt
    Rectangle {
      readonly property bool needed: !!(root.service && root.service.trafficError === "confirm")
      visible: opacity > 0.01
      opacity: needed ? 1 : 0
      Layout.fillWidth: true
      implicitHeight: needed ? Commons.Style.space(42) : 0
      clip: true
      radius: Commons.Style.cornerRadius
      color: Qt.alpha(root.accent, 0.12)
      border.width: 1
      border.color: Qt.alpha(root.accent, 0.5)
      Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on implicitHeight { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
      Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(160) } }

      RowLayout {
        anchors.fill: parent
        anchors.margins: Commons.Style.space(8)
        PlainText {
          Layout.fillWidth: true
          text: root.service ? root.service.trafficErrorMsg : ""
        }
        Ui.Button {
          foreground: root.ink
          accent: root.accent
          bordered: true
          text: strings.t("traffic.loadAnyway")
          onClicked: if (root.service) root.service.refreshTraffic(true)
        }
      }
    }

    // Token setup / Error banner
    Rectangle {
      readonly property bool needed: !!(root.service && root.service.trafficError !== "" && root.service.trafficError !== "confirm")
      visible: opacity > 0.01
      opacity: needed ? 1 : 0
      Layout.fillWidth: true
      implicitHeight: needed ? (errRow.implicitHeight + Commons.Style.space(16)) : 0
      clip: true
      radius: Commons.Style.cornerRadius
      color: Qt.alpha(Commons.Color.urgent, 0.1)
      border.width: 1
      border.color: Qt.alpha(Commons.Color.urgent, 0.45)
      Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on implicitHeight { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
      Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(160) } }

      ColumnLayout {
        id: errRow
        anchors.fill: parent
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(6)
        PlainText {
          Layout.fillWidth: true
          color: Commons.Color.urgent
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          text: root.service ? (root.service.trafficErrorMsg || root.service.trafficError) : ""
        }
        RowLayout {
          visible: !!(root.service && root.service.trafficError === "no-token")
          Layout.fillWidth: true
          spacing: Commons.Style.space(6)
          Ui.TextField {
            id: tokenInput
            Layout.fillWidth: true
            echoMode: TextInput.Password
            placeholderText: strings.t("traffic.tokenPlaceholder")
          }
          Ui.Button {
            text: strings.t("traffic.saveToken")
            foreground: root.ink
            accent: root.accent
            bordered: true
            onClicked: {
              if (root.service && tokenInput.text.trim()) {
                root.service.saveTrafficToken(tokenInput.text.trim())
                tokenInput.text = ""
              }
            }
          }
        }
      }
    }

    PlainText {
      visible: !!(root.service && root.service.trafficConfirmation !== "")
      color: root.accent
      font.pixelSize: Commons.Style.space(11)
      text: root.service ? root.service.trafficConfirmation : ""
    }

    Flickable {
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      contentWidth: width
      contentHeight: tfBody.implicitHeight
      Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

      ColumnLayout {
        id: tfBody
        width: parent.width - Commons.Style.space(8)
        spacing: Commons.Style.space(10)

        PlainText {
          visible: !root.view
          color: root.muted
          text: root.isLight ? strings.t("traffic.lightEmpty") : strings.t("traffic.empty")
        }

        // Summary KPI + 14-Day Animated Dual Chart (Traffic mode)
        Rectangle {
          visible: !!root.view && !root.isLight
          Layout.fillWidth: true
          implicitHeight: summaryCol.implicitHeight + Commons.Style.space(16)
          radius: Commons.Style.cornerRadius
          color: Qt.alpha(root.ink, 0.035)
          border.width: 1
          border.color: Qt.alpha(root.ink, 0.14)

          ColumnLayout {
            id: summaryCol
            anchors.fill: parent
            anchors.margins: Commons.Style.space(8)
            spacing: Commons.Style.space(8)

            RowLayout {
              Layout.fillWidth: true
              spacing: Commons.Style.space(14)

              ColumnLayout {
                spacing: 1
                PlainText { font.pixelSize: Commons.Style.space(10); color: root.muted; text: strings.t("traffic.viewsRange").arg(root.view ? root.view.dailyViews.length : 14) }
                RowLayout {
                  spacing: Commons.Style.space(6)
                  PlainText {
                    font.bold: true; font.pixelSize: Commons.Style.space(16); color: root.accent
                    text: root.view ? Model.fmtNum(root.view.views) : "0"
                  }
                  PlainText {
                    visible: !!(root.view && root.view.viewTrend !== null)
                    font.pixelSize: Commons.Style.space(11)
                    color: root.view && root.view.viewTrend >= 0 ? (root.service ? root.service.successColor : root.accent) : Commons.Color.urgent
                    text: root.view ? root.trendText(root.view.viewTrend) : ""
                  }
                }
              }

              ColumnLayout {
                spacing: 1
                PlainText { font.pixelSize: Commons.Style.space(10); color: root.muted; text: strings.t("traffic.clonesRange").arg(root.view ? root.view.dailyViews.length : 14) }
                RowLayout {
                  spacing: Commons.Style.space(6)
                  PlainText {
                    font.bold: true; font.pixelSize: Commons.Style.space(16)
                    text: root.view ? Model.fmtNum(root.view.clones) : "0"
                  }
                  PlainText {
                    visible: !!(root.view && root.view.cloneTrend !== null)
                    font.pixelSize: Commons.Style.space(11)
                    color: root.view && root.view.cloneTrend >= 0 ? (root.service ? root.service.successColor : root.accent) : Commons.Color.urgent
                    text: root.view ? root.trendText(root.view.cloneTrend) : ""
                  }
                }
              }

              Item { Layout.fillWidth: true }

              Rectangle {
                visible: root.hoverDay >= 0 && !!root.view && !root.isLight
                implicitWidth: dayTip.implicitWidth + Commons.Style.space(12)
                implicitHeight: Commons.Style.space(22)
                radius: Commons.Style.cornerRadius
                color: Qt.alpha(root.accent, 0.16)
                border.width: 1
                border.color: Qt.alpha(root.accent, 0.45)
                PlainText {
                  id: dayTip
                  anchors.centerIn: parent
                  font.pixelSize: Commons.Style.space(11)
                  color: root.accent
                  text: root.view && root.hoverDay >= 0 && root.hoverDay < root.view.dayLabels.length
                    ? root.view.dayLabels[root.hoverDay] + " · " + Model.fmtNum(root.view.dailyViews[root.hoverDay]) + "v / " + Model.fmtNum(root.view.dailyClones[root.hoverDay]) + "c"
                    : ""
                }
              }
            }

            // Animated 14-day Dual Bar Chart
            Canvas {
              id: chartCanvas
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(76)
              renderTarget: Canvas.Image
              renderStrategy: Canvas.Immediate

              onPaint: {
                var ctx = getContext("2d")
                if (!ctx) return
                ctx.clearRect(0, 0, width, height)
                var v = root.view
                if (!v || v.light || !v.dailyViews) return

                var n = Math.max(1, v.dailyViews.length)
                var colW = width / n
                var barW = Math.max(2, Math.min(Commons.Style.space(9), colW * 0.34))
                var maxVal = Math.max(1, v.maxDay)
                var acc = root.accent
                var ink = root.ink
                var prog = root.chartReveal
                var wave = root.pulsePhase

                for (var i = 0; i < n; i++) {
                  var x0 = i * colW
                  var isHov = (root.hoverDay === i)
                  if (isHov) {
                    ctx.fillStyle = Qt.rgba(acc.r, acc.g, acc.b, 0.12)
                    ctx.fillRect(x0 + 1, 0, colW - 2, height)
                  }
                  var vh = (v.dailyViews[i] / maxVal) * (height - 8) * prog
                  var ch = (v.dailyClones[i] / maxVal) * (height - 8) * prog
                  var pulse = Commons.Style.reduceMotion ? 0 : (0.5 + 0.5 * Math.sin(wave * Math.PI * 2 + i * 0.45)) * 0.12

                  ctx.fillStyle = Qt.rgba(acc.r, acc.g, acc.b, isHov ? 1.0 : (0.72 + pulse))
                  ctx.fillRect(x0 + colW * 0.5 - barW - 1, height - Math.max(2, vh), barW, Math.max(2, vh))

                  ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, isHov ? 0.9 : 0.45)
                  ctx.fillRect(x0 + colW * 0.5 + 1, height - Math.max(2, ch), barW, Math.max(2, ch))
                }
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onPositionChanged: function(m) {
                  var n = root.view && root.view.dailyViews ? Math.max(1, root.view.dailyViews.length) : 14
                  root.hoverDay = Math.max(0, Math.min(n - 1, Math.floor(m.x / (width / n))))
                }
                onExited: root.hoverDay = -1
              }
            }
          }
        }

        // Light mode summary
        Rectangle {
          visible: !!root.view && root.isLight
          Layout.fillWidth: true
          implicitHeight: Commons.Style.space(42)
          radius: Commons.Style.cornerRadius
          color: Qt.alpha(root.ink, 0.04)
          border.width: 1
          border.color: Qt.alpha(root.ink, 0.16)
          RowLayout {
            anchors.fill: parent
            anchors.margins: Commons.Style.space(8)
            spacing: Commons.Style.space(16)
            PlainText { font.bold: true; color: root.accent; text: root.view ? "@" + root.view.user : "" }
            PlainText { text: root.view ? "★ " + Model.fmtNum(root.view.stars) : "" }
            PlainText { color: root.muted; text: root.view ? Model.fmtNum(root.view.followers) + " followers" : "" }
            PlainText { color: root.muted; text: root.view ? Model.fmtNum(root.view.repoCount) + " repos" : "" }
          }
        }

        // API budget meter (fine-grained PAT hourly allowance)
        Rectangle {
          visible: !!(root.view && !root.isLight && root.view.budget && root.view.budget.limit > 0)
          Layout.fillWidth: true
          implicitHeight: budgetCol.implicitHeight + Commons.Style.space(14)
          radius: Commons.Style.cornerRadius
          color: Qt.alpha(root.ink, 0.035)
          border.width: 1
          border.color: Qt.alpha(root.ink, 0.14)

          ColumnLayout {
            id: budgetCol
            anchors.fill: parent
            anchors.margins: Commons.Style.space(8)
            spacing: Commons.Style.space(5)

            RowLayout {
              Layout.fillWidth: true
              spacing: Commons.Style.space(8)
              PlainText {
                Layout.fillWidth: true
                font.pixelSize: Commons.Style.space(10)
                color: root.muted
                text: strings.t("traffic.budget") + " · " + (root.view ? root.view.budget.remaining : 0) + "/" + (root.view ? root.view.budget.limit : 0) + " left"
              }
              PlainText {
                visible: !!(root.view && root.view.budget && root.view.budget.reset > 0)
                font.pixelSize: Commons.Style.space(10)
                color: root.muted
                text: root.view && root.view.budget.reset > 0
                  ? strings.t("traffic.budgetReset").arg(Qt.formatDateTime(new Date(root.view.budget.reset * 1000), "HH:mm"))
                  : ""
              }
            }
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(5)
              radius: implicitHeight / 2
              color: Qt.alpha(root.ink, 0.1)
              Rectangle {
                width: parent.width * (root.view ? Model.budgetPct(root.view.budget) : 0)
                height: parent.height
                radius: parent.radius
                color: root.view && root.view.budget.remaining <= 10 ? Commons.Color.urgent : root.accent
                Behavior on width { NumberAnimation { duration: Commons.Style.duration(260); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
                Behavior on color { ColorAnimation { duration: Commons.Style.duration(160) } }
              }
            }
          }
        }

        // Referrer & path depth tables
        RowLayout {
          visible: !!(root.view && !root.isLight)
          Layout.fillWidth: true
          spacing: Commons.Style.space(8)

          Rectangle {
            Layout.fillWidth: true
            implicitHeight: refTable.implicitHeight + Commons.Style.space(12)
            radius: Commons.Style.cornerRadius
            color: Qt.alpha(root.ink, 0.035)
            border.width: 1
            border.color: Qt.alpha(root.ink, 0.14)
            ColumnLayout {
              id: refTable
              anchors.fill: parent
              anchors.margins: Commons.Style.space(8)
              spacing: Commons.Style.space(3)
              PlainText { font.bold: true; font.pixelSize: Commons.Style.space(10); color: root.muted; text: strings.t("traffic.referrers") }
              PlainText {
                visible: !root.view || !root.view.referrers || root.view.referrers.length === 0
                font.pixelSize: Commons.Style.space(10)
                color: root.muted
                text: "—"
              }
              Repeater {
                model: root.view && root.view.referrers ? root.view.referrers : []
                RowLayout {
                  required property var modelData
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(6)
                  PlainText { Layout.fillWidth: true; font.pixelSize: Commons.Style.space(10); text: modelData.name }
                  PlainText { font.pixelSize: Commons.Style.space(10); color: root.accent; font.bold: true; text: Model.compactNum(modelData.count) }
                }
              }
            }
          }

          Rectangle {
            Layout.fillWidth: true
            implicitHeight: pathTable.implicitHeight + Commons.Style.space(12)
            radius: Commons.Style.cornerRadius
            color: Qt.alpha(root.ink, 0.035)
            border.width: 1
            border.color: Qt.alpha(root.ink, 0.14)
            ColumnLayout {
              id: pathTable
              anchors.fill: parent
              anchors.margins: Commons.Style.space(8)
              spacing: Commons.Style.space(3)
              PlainText { font.bold: true; font.pixelSize: Commons.Style.space(10); color: root.muted; text: strings.t("traffic.paths") }
              PlainText {
                visible: !root.view || !root.view.paths || root.view.paths.length === 0
                font.pixelSize: Commons.Style.space(10)
                color: root.muted
                text: "—"
              }
              Repeater {
                model: root.view && root.view.paths ? root.view.paths : []
                RowLayout {
                  required property var modelData
                  Layout.fillWidth: true
                  spacing: Commons.Style.space(6)
                  PlainText { Layout.fillWidth: true; font.pixelSize: Commons.Style.space(10); text: modelData.name }
                  PlainText { font.pixelSize: Commons.Style.space(10); color: root.accent; font.bold: true; text: Model.compactNum(modelData.count) }
                }
              }
            }
          }
        }

        // Per-Repo Animated 14-Day Heatmap Rows
        Repeater {
          model: root.shownRepos
          Rectangle {
            id: repoRow
            required property var modelData
            required property int index
            Layout.fillWidth: true
            implicitHeight: Commons.Style.space(34)
            radius: Commons.Style.cornerRadius
            color: Qt.alpha(root.ink, rowHoverArea.containsMouse ? 0.09 : 0.035)
            border.width: 1
            border.color: Qt.alpha(rowHoverArea.containsMouse ? root.accent : root.ink, rowHoverArea.containsMouse ? 0.45 : 0.12)
            Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }

            RowLayout {
              anchors.fill: parent
              anchors.margins: Commons.Style.space(6)
              spacing: Commons.Style.space(8)

              PlainText {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: Commons.Style.space(12)
                text: repoRow.modelData.name + (repoRow.modelData.private ? " 🔒" : "")
              }

              // 14-day animated heatmap cells
              Row {
                id: heatRow
                visible: !root.isLight && !!repoRow.modelData.levels && repoRow.modelData.levels.length > 0
                Layout.preferredWidth: implicitWidth
                Layout.preferredHeight: implicitHeight
                Layout.alignment: Qt.AlignVCenter
                spacing: 2
                Repeater {
                  model: repoRow.modelData.levels || []
                  Rectangle {
                    required property int modelData
                    required property int index
                    readonly property bool colHov: root.hoverDay >= 0 && root.view &&
                      root.hoverDay === (root.view.dailyViews.length - (repoRow.modelData.levels.length) + index)
                    width: Commons.Style.space(12)
                    height: Commons.Style.space(15)
                    radius: 2
                    color: modelData <= 0
                      ? Qt.alpha(root.ink, colHov ? 0.24 : 0.08)
                      : Qt.alpha(root.accent, [0, 0.36, 0.56, 0.78, 1.0][modelData])
                    border.width: colHov ? 1 : 0
                    border.color: root.ink
                    scale: colHov ? 1.15 : 1.0
                    Behavior on scale { NumberAnimation { duration: Commons.Style.duration(120); easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: Commons.Style.duration(140) } }

                    MouseArea {
                      anchors.fill: parent
                      hoverEnabled: true
                      acceptedButtons: Qt.NoButton
                      onEntered: root.hoverDay = index
                      onExited: if (root.hoverDay === index) root.hoverDay = -1
                    }
                  }
                }
              }

              PlainText {
                visible: !root.isLight
                Layout.preferredWidth: Commons.Style.space(58)
                horizontalAlignment: Text.AlignRight
                color: root.accent
                font.bold: true
                font.pixelSize: Commons.Style.space(11)
                text: Model.compactNum(repoRow.modelData.views || 0) + "v"
              }

              PlainText {
                visible: !root.isLight
                Layout.preferredWidth: Commons.Style.space(48)
                horizontalAlignment: Text.AlignRight
                color: root.muted
                font.pixelSize: Commons.Style.space(11)
                text: Model.compactNum(repoRow.modelData.clones || 0) + "c"
              }

              PlainText {
                visible: root.isLight
                color: root.muted
                font.pixelSize: Commons.Style.space(11)
                text: [repoRow.modelData.language || "", repoRow.modelData.updated || ""].filter(function(x) { return !!x }).join(" · ")
              }

              PlainText {
                visible: root.isLight
                color: root.accent
                font.bold: true
                font.pixelSize: Commons.Style.space(11)
                text: "★ " + Model.fmtNum(repoRow.modelData.stars || 0)
              }
            }

            MouseArea {
              id: rowHoverArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: function(m) {
                var p = mapToItem(root, m.x, m.y)
                root.rippleAt(p.x, p.y, false)
                var u = root.view ? root.view.user : ""
                if (u) root.openUrl("https://github.com/" + u + "/" + modelData.name)
              }
            }
          }
        }

        // Pagination
        RowLayout {
          visible: !!root.nextPage || (root.view && root.shownCount > Model.TOP_TRAFFIC_REPOS && !root.expanded)
          Layout.fillWidth: true
          Ui.Button {
            visible: !!root.nextPage
            foreground: root.ink
            accent: root.accent
            bordered: true
            text: root.nextPage ? root.nextPage.label : ""
            onClicked: if (root.nextPage) root.shownCount = root.nextPage.count
          }
          Item { Layout.fillWidth: true }
          Ui.Button {
            visible: root.shownCount > Model.TOP_TRAFFIC_REPOS && !root.expanded
            foreground: root.ink
            accent: root.accent
            bordered: true
            text: strings.t("traffic.showTop")
            onClicked: root.shownCount = Model.TOP_TRAFFIC_REPOS
          }
        }
      }
    }
  }
}
