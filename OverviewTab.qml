import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.Commons as Commons
import "Model.js" as Model

Item {
  id: root

  property var service: null
  property bool active: true
  property bool expanded: false
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent
  property var locale: Qt.locale(Commons.I18n.formatLocale)

  signal openUrl(string url)
  signal rippleAt(real px, real py, bool isError)

  readonly property var report: service ? service.report : ({})
  readonly property var graph: report.calendar || null
  readonly property var weekly: report.weekly || null
  readonly property var repos: (report.sections && report.sections.repos && report.sections.repos.rows) || []
  readonly property var pinned: report.pinned || []
  readonly property var releases: report.releases || []
  readonly property var comparison: graph ? graph.comparison : null
  readonly property var compare: comparison ? Model.compareDelta(comparison.recent, comparison.prior) : null
  readonly property var goal: Model.goalProgress(weekly, service ? service.weeklyGoal : 0)

  implicitHeight: flick.contentHeight
  property real reveal: active ? 1 : 0
  Behavior on reveal {
    NumberAnimation { duration: Commons.Style.duration(240); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
  }

  // Cascading entrance: sections arrive in reading order instead of all at
  // once whenever the Overview page opens or comes back from another tab.
  function revealAt(delay) {
    if (reveal <= delay) return 0
    return Math.min(1, (reveal - delay) / Math.max(0.001, 1 - delay))
  }

  function plural(strings, key, count) {
    return strings.tn(key, count).arg(Commons.I18n.formatNumber(count))
  }

  function shortDate(day) {
    return Date.fromLocaleDateString(Qt.locale("en_US"), String(day || ""), "yyyy-MM-dd")
      .toLocaleDateString(locale, Locale.ShortFormat)
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.body
    elide: Text.ElideRight
  }

  // Counts up on first paint and eases between refreshed totals. PlainText is
  // deliberately not used as a base because QML cannot extend inline
  // components; the few shared text tokens are repeated here instead.
  component AnimatedCount: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.space(14)
    elide: Text.ElideRight
    property real target: 0
    property real shown: 0
    text: Commons.I18n.formatNumber(Math.round(shown))
    Behavior on shown {
      NumberAnimation { duration: Commons.Style.duration(340); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
    }
    Component.onCompleted: shown = target
    onTargetChanged: shown = target
  }

  Flickable {
    id: flick
    anchors.fill: parent
    clip: true
    contentWidth: width
    contentHeight: col.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

    ColumnLayout {
      id: col
      width: flick.width - Commons.Style.space(8)
      spacing: Commons.Style.space(12)

      // Loading / Error notice when not yet connected
      Rectangle {
        Layout.fillWidth: true
        visible: !root.report.login
        implicitHeight: statusMsg.implicitHeight + Commons.Style.space(20)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, 0.04)
        border.width: 1
        border.color: Qt.alpha(root.report.error ? Commons.Color.urgent : root.accent, 0.3)

        PlainText {
          id: statusMsg
          anchors.centerIn: parent
          width: parent.width - Commons.Style.space(20)
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          color: root.report.error ? Commons.Color.urgent : root.muted
          text: root.report.error ? strings.t("error." + root.report.error) : strings.t("loading")
        }
      }

      // Weekly Velocity Strip
      ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.report.login
        spacing: Commons.Style.space(8)
        opacity: root.revealAt(0.0)
        transform: Translate { y: (1 - root.revealAt(0.0)) * Commons.Style.space(6) }

        PlainText {
          Layout.fillWidth: true
          font.bold: true
          text: root.weekly && root.weekly.start
            ? strings.t("week.since").arg(root.shortDate(root.weekly.start))
            : strings.t("week.heading")
        }

        GridLayout {
          Layout.fillWidth: true
          columns: root.width > Commons.Style.space(760) ? 4 : 2
          columnSpacing: Commons.Style.space(8)
          rowSpacing: Commons.Style.space(8)

          Repeater {
            model: [
              { key: "commits", glyph: "󰜘", val: root.weekly ? (root.weekly.commits ?? 0) : 0, hi: true },
              { key: "merged", glyph: "󰓁", val: root.weekly ? (root.weekly.merged ?? 0) : 0, hi: true },
              { key: "reviews", glyph: "󰍉", val: root.weekly ? (root.weekly.reviews ?? 0) : 0, hi: false },
              { key: "closed", glyph: "󰄬", val: root.weekly ? (root.weekly.closed ?? 0) : 0, hi: false }
            ]

            Rectangle {
              required property var modelData
              required property int index
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(46)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(modelData.hi ? root.accent : root.ink, cardHover.containsMouse ? 0.11 : 0.05)
              border.width: 1
              border.color: Qt.alpha(modelData.hi ? root.accent : root.ink, cardHover.containsMouse ? 0.45 : 0.16)
              scale: cardHover.containsMouse ? 1.015 : 1.0
              Behavior on color { ColorAnimation { duration: Commons.Style.duration(140) } }
              Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(140) } }
              Behavior on scale { NumberAnimation { duration: Commons.Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }

              // Animated bottom accent meter
              Rectangle {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                height: 2
                radius: 1
                width: root.active ? Math.min(parent.width, Math.max(Commons.Style.space(18), parent.width * Math.min(1, (modelData.val + 1) / 14))) : 0
                color: modelData.hi ? root.accent : Qt.alpha(root.ink, 0.5)
                Behavior on width { NumberAnimation { duration: Commons.Style.duration(260); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
              }

              RowLayout {
                anchors.fill: parent
                anchors.margins: Commons.Style.space(10)
                spacing: Commons.Style.space(8)

                PlainText {
                  text: modelData.glyph
                  font.pixelSize: Commons.Style.space(16)
                  color: modelData.hi ? root.accent : root.muted
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 1
                  AnimatedCount {
                    font.bold: true
                    color: modelData.hi ? root.accent : root.ink
                    target: modelData.val
                  }
                  PlainText {
                    font.pixelSize: Commons.Style.space(11)
                    color: root.muted
                    text: strings.t("week.label." + modelData.key)
                  }
                }
              }

              MouseArea {
                id: cardHover
                anchors.fill: parent
                hoverEnabled: true
              }
            }
          }
        }
      }

      // Weekly goal progress + 7-day comparison
      Rectangle {
        Layout.fillWidth: true
        visible: !!root.report.login && root.goal.target > 0
        implicitHeight: goalCol.implicitHeight + Commons.Style.space(16)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, 0.04)
        border.width: 1
        border.color: Qt.alpha(root.goal.met ? (root.service ? root.service.successColor : root.accent) : root.accent, 0.3)
        opacity: root.revealAt(0.06)
        transform: Translate { y: (1 - root.revealAt(0.06)) * Commons.Style.space(6) }

        ColumnLayout {
          id: goalCol
          anchors.fill: parent
          anchors.margins: Commons.Style.space(10)
          spacing: Commons.Style.space(7)

          RowLayout {
            Layout.fillWidth: true
            spacing: Commons.Style.space(8)
            PlainText {
              font.bold: true
              text: strings.t("overview.goal")
            }
            Item { Layout.fillWidth: true }
            PlainText {
              font.pixelSize: Commons.Style.space(11)
              color: root.goal.met ? (root.service ? root.service.successColor : root.accent) : root.muted
              text: strings.t("overview.goalProgress").arg(Commons.I18n.formatNumber(root.goal.done)).arg(Commons.I18n.formatNumber(root.goal.target))
            }
          }

          Rectangle {
            Layout.fillWidth: true
            implicitHeight: Commons.Style.space(7)
            radius: implicitHeight / 2
            color: Qt.alpha(root.ink, 0.1)
            Rectangle {
              width: parent.width * root.goal.pct
              height: parent.height
              radius: parent.radius
              color: root.goal.met ? (root.service ? root.service.successColor : root.accent) : root.accent
              Behavior on width { NumberAnimation { duration: Commons.Style.duration(320); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
            }
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        visible: !!root.report.login && !!root.comparison
        implicitHeight: cmpRow.implicitHeight + Commons.Style.space(16)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, 0.04)
        border.width: 1
        border.color: Qt.alpha(root.ink, 0.14)
        opacity: root.revealAt(0.09)
        transform: Translate { y: (1 - root.revealAt(0.09)) * Commons.Style.space(6) }

        RowLayout {
          id: cmpRow
          anchors.fill: parent
          anchors.margins: Commons.Style.space(10)
          spacing: Commons.Style.space(8)

          PlainText {
            font.bold: true
            text: strings.t("overview.compare")
          }
          PlainText {
            Layout.fillWidth: true
            font.pixelSize: Commons.Style.space(11)
            color: root.muted
            text: root.comparison
              ? strings.t("overview.compareLabel")
                  .arg(Commons.I18n.formatNumber(root.comparison.recent))
                  .arg(Commons.I18n.formatNumber(root.comparison.prior))
              : ""
          }
          PlainText {
            font.bold: true
            font.pixelSize: Commons.Style.space(12)
            color: root.compare && root.compare.delta >= 0
              ? (root.service ? root.service.successColor : root.accent)
              : Commons.Color.urgent
            text: root.compare
              ? (root.compare.delta >= 0 ? "▲ +" : "▼ ") + Commons.I18n.formatNumber(root.compare.pct) + "%"
              : ""
          }
        }
      }

      // Living Animated 53-Week Contribution Heatmap
      Rectangle {
        Layout.fillWidth: true
        visible: !!root.report.login
        implicitHeight: heatCol.implicitHeight + Commons.Style.space(20)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, 0.035)
        border.width: 1
        border.color: Qt.alpha(root.ink, 0.14)
        opacity: root.revealAt(0.12)
        transform: Translate { y: (1 - root.revealAt(0.12)) * Commons.Style.space(6) }
        Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(160) } }

        ColumnLayout {
          id: heatCol
          anchors.fill: parent
          anchors.margins: Commons.Style.space(10)
          spacing: Commons.Style.space(8)

          RowLayout {
            Layout.fillWidth: true
            spacing: Commons.Style.space(8)

            PlainText {
              font.bold: true
              text: strings.t("activity.heading")
            }

            Item { Layout.fillWidth: true }

            Rectangle {
              visible: heatmap.hoverDate !== ""
              implicitWidth: hoverBadge.implicitWidth + Commons.Style.space(12)
              implicitHeight: Commons.Style.space(22)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.accent, 0.16)
              border.width: 1
              border.color: Qt.alpha(root.accent, 0.45)

              PlainText {
                id: hoverBadge
                anchors.centerIn: parent
                font.pixelSize: Commons.Style.space(11)
                color: root.accent
                text: heatmap.hoverDate
                  ? root.shortDate(heatmap.hoverDate) + " · " + root.plural(strings, "activity.day", heatmap.hoverCount)
                  : ""
              }
            }
          }

          Flow {
            visible: !!root.graph
            Layout.fillWidth: true
            spacing: Commons.Style.space(12)
            Repeater {
              model: root.graph ? [
                { key: "activity.total", val: root.graph.total, hi: true },
                { key: "activity.commits", val: root.graph.commits, hi: true },
                { key: "activity.streak", val: root.graph.streak, hi: false },
                { key: "activity.best", val: root.graph.longest, hi: false }
              ] : []
              PlainText {
                required property var modelData
                color: modelData.hi ? root.accent : root.muted
                font.bold: modelData.hi
                font.pixelSize: Commons.Style.space(12)
                text: root.plural(strings, modelData.key, modelData.val)
              }
            }
          }

          AnimatedHeatmap {
            id: heatmap
            visible: !!root.graph
            Layout.fillWidth: true
            active: root.active
            graph: root.graph
            accentColor: root.accent
            inkColor: root.ink
            mutedColor: root.muted
            locale: root.locale
          }

          PlainText {
            visible: !root.graph
            color: root.muted
            text: strings.t("error." + (root.report.calendarError || "unavailable"))
          }
        }
      }

      // Recent GitHub Repositories Grid
      ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.report.login && root.repos.length > 0
        spacing: Commons.Style.space(6)
        opacity: root.revealAt(0.24)
        transform: Translate { y: (1 - root.revealAt(0.24)) * Commons.Style.space(6) }

        PlainText {
          font.bold: true
          text: strings.t("overview.recentRepos")
        }

        GridLayout {
          Layout.fillWidth: true
          columns: root.width > Commons.Style.space(760) ? 3 : 2
          columnSpacing: Commons.Style.space(8)
          rowSpacing: Commons.Style.space(6)

          Repeater {
            model: root.expanded ? root.repos : root.repos.slice(0, 6)

            Rectangle {
              required property var modelData
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(42)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.ink, repoHover.containsMouse ? 0.09 : 0.04)
              border.width: 1
              border.color: Qt.alpha(repoHover.containsMouse ? root.accent : root.ink, repoHover.containsMouse ? 0.5 : 0.14)
              Behavior on color { ColorAnimation { duration: Commons.Style.duration(140) } }
              Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(140) } }

              RowLayout {
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(6)

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 1
                  PlainText {
                    Layout.fillWidth: true
                    font.bold: true
                    font.pixelSize: Commons.Style.space(12)
                    text: modelData.title
                  }
                  PlainText {
                    Layout.fillWidth: true
                    font.pixelSize: Commons.Style.space(10)
                    color: root.muted
                    text: [
                      modelData.detail || "",
                      modelData.private ? "private" : "",
                      modelData.fork ? "fork" : ""
                    ].filter(function(x) { return !!x }).join(" · ") || "public"
                  }
                }

                PlainText {
                  font.pixelSize: Commons.Style.space(11)
                  color: root.accent
                  text: "★ " + Commons.I18n.formatNumber(modelData.stars || 0)
                }
              }

              MouseArea {
                id: repoHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: function(m) {
                  var p = mapToItem(root, m.x, m.y)
                  root.rippleAt(p.x, p.y, false)
                  root.openUrl(modelData.url)
                }
              }
            }
          }
        }
      }

      // Pinned repositories
      ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.report.login && root.pinned.length > 0
        spacing: Commons.Style.space(6)
        opacity: root.revealAt(0.28)
        transform: Translate { y: (1 - root.revealAt(0.28)) * Commons.Style.space(6) }

        PlainText {
          font.bold: true
          text: strings.t("overview.pinned")
        }

        GridLayout {
          Layout.fillWidth: true
          columns: root.width > Commons.Style.space(760) ? 3 : 2
          columnSpacing: Commons.Style.space(8)
          rowSpacing: Commons.Style.space(6)

          Repeater {
            model: root.pinned

            Rectangle {
              required property var modelData
              Layout.fillWidth: true
              implicitHeight: Commons.Style.space(42)
              radius: Commons.Style.cornerRadius
              color: Qt.alpha(root.accent, pinHover.containsMouse ? 0.12 : 0.05)
              border.width: 1
              border.color: Qt.alpha(pinHover.containsMouse ? root.accent : root.ink, pinHover.containsMouse ? 0.5 : 0.14)
              Behavior on color { ColorAnimation { duration: Commons.Style.duration(140) } }
              Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(140) } }

              RowLayout {
                anchors.fill: parent
                anchors.margins: Commons.Style.space(8)
                spacing: Commons.Style.space(6)

                PlainText {
                  text: "󰐃"
                  font.pixelSize: Commons.Style.space(13)
                  color: root.accent
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 1
                  PlainText {
                    Layout.fillWidth: true
                    font.bold: true
                    font.pixelSize: Commons.Style.space(12)
                    text: modelData.title
                  }
                  PlainText {
                    Layout.fillWidth: true
                    font.pixelSize: Commons.Style.space(10)
                    color: root.muted
                    text: modelData.detail || ""
                  }
                }

                PlainText {
                  font.pixelSize: Commons.Style.space(11)
                  color: root.accent
                  text: "★ " + Commons.I18n.formatNumber(modelData.stars || 0)
                }
              }

              MouseArea {
                id: pinHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: function(m) {
                  var p = mapToItem(root, m.x, m.y)
                  root.rippleAt(p.x, p.y, false)
                  root.openUrl(modelData.url)
                }
              }
            }
          }
        }
      }

      // Latest releases digest
      ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.report.login && root.releases.length > 0
        spacing: Commons.Style.space(6)
        opacity: root.revealAt(0.32)
        transform: Translate { y: (1 - root.revealAt(0.32)) * Commons.Style.space(6) }

        PlainText {
          font.bold: true
          text: strings.t("overview.releases")
        }

        Repeater {
          model: root.releases

          Rectangle {
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: relRow.implicitHeight + Commons.Style.space(12)
            radius: Commons.Style.cornerRadius
            color: Qt.alpha(root.ink, relHover.containsMouse ? 0.09 : 0.04)
            border.width: 1
            border.color: Qt.alpha(relHover.containsMouse ? root.accent : root.ink, relHover.containsMouse ? 0.45 : 0.14)
            Behavior on color { ColorAnimation { duration: Commons.Style.duration(140) } }
            Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(140) } }

            RowLayout {
              id: relRow
              anchors.fill: parent
              anchors.margins: Commons.Style.space(8)
              spacing: Commons.Style.space(8)

              ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                PlainText {
                  Layout.fillWidth: true
                  font.bold: true
                  font.pixelSize: Commons.Style.space(12)
                  text: modelData.repo + (modelData.title ? " · " + modelData.title : "")
                }
                PlainText {
                  Layout.fillWidth: true
                  font.pixelSize: Commons.Style.space(10)
                  color: root.muted
                  text: [
                    modelData.tag || "",
                    modelData.published ? strings.t("overview.published").arg(Qt.formatDate(new Date(modelData.published), "MMM d")) : ""
                  ].filter(function(x) { return !!x }).join(" · ")
                }
              }

              Rectangle {
                visible: modelData.prerelease === true
                implicitWidth: preTxt.implicitWidth + Commons.Style.space(10)
                implicitHeight: Commons.Style.space(18)
                radius: 3
                color: Qt.alpha(root.service ? root.service.warningColor : root.accent, 0.16)
                border.width: 1
                border.color: Qt.alpha(root.service ? root.service.warningColor : root.accent, 0.5)
                PlainText {
                  id: preTxt
                  anchors.centerIn: parent
                  font.pixelSize: Commons.Style.space(9)
                  color: root.service ? root.service.warningColor : root.accent
                  text: strings.t("overview.prerelease")
                }
              }

              PlainText {
                text: "↗"
                font.pixelSize: Commons.Style.space(12)
                color: root.accent
              }
            }

            MouseArea {
              id: relHover
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: function(m) {
                var p = mapToItem(root, m.x, m.y)
                root.rippleAt(p.x, p.y, false)
                root.openUrl(modelData.url)
              }
            }
          }
        }
      }
    }
  }
}
