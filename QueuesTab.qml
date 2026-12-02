import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui as Ui

// Unified GitHub Queues, Projects v2, Inbox Triage, and Search
Item {
  id: root

  property var service: null
  property bool active: true
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent
  property var locale: Qt.locale(Commons.I18n.formatLocale)

  signal openUrl(string url)
  signal rippleAt(real px, real py, bool isError)

  property string subTab: "attention"
  property string inboxFilter: "unread"
  property string prFilter: "all"

  readonly property var subTabs: ["attention", "assigned", "filed", "pulls", "reviews", "projects", "inbox", "repos", "search"]
  readonly property var report: service ? service.report : ({})
  readonly property var sections: report.sections || ({})
  readonly property var selectedSection: subTab === "search" ? (service ? service.searchResult : null) : sections[subTab]
  readonly property var rows: selectedSection && Array.isArray(selectedSection.rows) ? selectedSection.rows.filter(matches) : []

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function focusSearch() {
    subTab = "search"
    searchField.forceActiveFocus()
  }

  function matches(row) {
    if (subTab === "search") return true
    if (subTab === "inbox" && inboxFilter !== "all") {
      if (inboxFilter === "unread" && !row.unread) return false
      if (inboxFilter === "mentions" && !["mention", "team_mention"].includes(row.reason)) return false
      if (inboxFilter === "reviews" && row.reason !== "review_requested") return false
    }
    if (subTab === "pulls" && prFilter !== "all") {
      var ready = ["ready", "readyForQueue", "queued"].includes(row.readiness)
      if ((prFilter === "ready") !== ready) return false
    }
    var q = filterInput.text.trim().toLowerCase()
    if (!q) return true
    return ((row.title || "") + " " + rowDetails(row)).toLowerCase().indexOf(q) >= 0
  }

  function subTabLabel(key) {
    var sec = sections[key]
    if (!sec || sec.error || key === "repos" || key === "projects" || key === "search") return strings.t("tab." + key)
    var count = key === "inbox" ? (sec.unread ?? 0) : (sec.count ?? 0)
    return strings.t("tab.count").arg(strings.t("tab." + key)).arg(Commons.I18n.formatNumber(count) + (sec.capped ? "+" : ""))
  }

  function rowDetails(row) {
    var parts = []
    if (row.kind) parts.push(strings.t("search.kind." + row.kind))
    if (row.detail) parts.push(row.detail)
    if (row.number) parts.push("#" + Commons.I18n.formatNumber(row.number))
    if (row.attention) parts.push(row.attention.map(function(a) { return strings.t("attention." + a) }).join(", "))
    if (row.due) parts.push(strings.t("attention.due").arg(row.due))
    if (row.readiness && row.readiness !== "draft") parts.push(strings.t("readiness." + row.readiness))
    else if (row.draft) parts.push(strings.t("item.draft"))
    if (row.reason) parts.push(row.reason.replace(/_/g, " "))
    if (row.items !== undefined) parts.push(strings.tn("project.items", row.items).arg(Commons.I18n.formatNumber(row.items)))
    if (row.status) parts.push(row.status)
    if (row.stars !== undefined) parts.push("★ " + Commons.I18n.formatNumber(row.stars))
    return parts.join(" · ")
  }

  function openListOnWeb() {
    if (!report.login) return
    var destinations = {
      assigned: "/issues/assigned",
      filed: "/issues",
      pulls: "/pulls",
      reviews: "/pulls/review-requested",
      projects: "/users/" + report.login + "/projects",
      inbox: "/notifications",
      repos: "/" + report.login + "?tab=repositories"
    }
    if (destinations[subTab]) openUrl("https://github.com" + destinations[subTab])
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

    // Sub-tab pill bar
    Flow {
      Layout.fillWidth: true
      spacing: Commons.Style.space(4)

      Repeater {
        model: root.subTabs
        Ui.Button {
          required property string modelData
          foreground: root.ink
          accent: root.accent
          bordered: true
          selected: root.subTab === modelData
          text: root.subTabLabel(modelData)
          onClicked: {
            root.subTab = modelData
            filterInput.text = ""
            listView.contentY = 0
          }
        }
      }
    }

    // Filter / Search / Inbox controls
    RowLayout {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)
      visible: !!root.report.login

      Ui.TextField {
        id: searchField
        visible: root.subTab === "search"
        Layout.fillWidth: true
        placeholderText: strings.t("search.placeholder")
        onAccepted: if (root.service) root.service.searchGithub(text)
      }

      Ui.Button {
        visible: root.subTab === "search"
        text: strings.t("search.go")
        foreground: root.ink
        accent: root.accent
        bordered: true
        enabled: root.service && !root.service.ghSearching && searchField.text.trim().length > 0
        onClicked: if (root.service) root.service.searchGithub(searchField.text)
      }

      Ui.TextField {
        id: filterInput
        visible: root.subTab !== "search"
        Layout.fillWidth: true
        foreground: root.ink
        accent: root.accent
        placeholderText: strings.t("filter.placeholder")
      }

      Row {
        visible: root.subTab === "pulls"
        spacing: Commons.Style.space(4)
        Repeater {
          model: ["all", "ready"]
          Ui.Button {
            required property string modelData
            foreground: root.ink
            accent: root.accent
            bordered: true
            selected: root.prFilter === modelData
            text: strings.t("pulls.filter." + modelData)
            onClicked: root.prFilter = modelData
          }
        }
      }

      Row {
        visible: root.subTab === "inbox"
        spacing: Commons.Style.space(4)
        Repeater {
          model: ["unread", "mentions", "reviews", "all"]
          Ui.Button {
            required property string modelData
            foreground: root.ink
            accent: root.accent
            bordered: true
            selected: root.inboxFilter === modelData
            text: strings.t("inbox.filter." + modelData)
            onClicked: root.inboxFilter = modelData
          }
        }
      }

      Ui.Button {
        visible: root.subTab !== "search" && root.subTab !== "attention"
        text: strings.t("openOnGithub")
        foreground: root.ink
        accent: root.accent
        bordered: true
        onClicked: root.openListOnWeb()
      }
    }

    PlainText {
      visible: !!(root.subTab === "inbox" && root.service && root.service.inboxMessage !== "")
      color: root.service && root.service.inboxError ? Commons.Color.urgent : root.accent
      font.pixelSize: Commons.Style.space(12)
      text: root.service && root.service.inboxMessage ? strings.t(root.service.inboxMessage) : ""
    }

    // Main List
    ListView {
      id: listView
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      spacing: Commons.Style.space(5)
      model: root.rows
      Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

      delegate: Rectangle {
        required property var modelData
        required property int index
        width: listView.width - Commons.Style.space(8)
        implicitHeight: rowCol.implicitHeight + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(root.ink, rowMouse.containsMouse ? 0.09 : 0.04)
        border.width: 1
        border.color: Qt.alpha(
          (modelData.attention && modelData.attention.length) ? Commons.Color.urgent
            : (rowMouse.containsMouse ? root.accent : root.ink),
          rowMouse.containsMouse ? 0.55 : 0.14
        )
        opacity: 1
        Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }
        Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(130) } }

        // Left status indicator bar
        Rectangle {
          width: 3
          height: parent.height - Commons.Style.space(8)
          anchors.left: parent.left
          anchors.leftMargin: 3
          anchors.verticalCenter: parent.verticalCenter
          radius: 1.5
          color: (modelData.attention && modelData.attention.length) ? Commons.Color.urgent
            : (modelData.unread ? root.accent : Qt.alpha(root.ink, 0.25))
        }

        RowLayout {
          id: rowCol
          anchors.fill: parent
          anchors.margins: Commons.Style.space(8)
          anchors.leftMargin: Commons.Style.space(12)
          spacing: Commons.Style.space(8)

          ColumnLayout {
            Layout.fillWidth: true
            spacing: 2
            PlainText {
              Layout.fillWidth: true
              font.bold: modelData.unread !== false
              text: modelData.title || ""
            }
            PlainText {
              Layout.fillWidth: true
              font.pixelSize: Commons.Style.space(11)
              color: root.muted
              text: root.rowDetails(modelData)
            }
          }

          Row {
            visible: root.subTab === "inbox" && !!modelData.id
            spacing: Commons.Style.space(4)
            z: 2
            Ui.Button {
              visible: modelData.unread === true
              text: strings.t("inbox.markRead")
              foreground: root.ink
              accent: root.accent
              bordered: true
              enabled: root.service && !root.service.ghTriaging
              onClicked: if (root.service) root.service.triageInbox("read", modelData.id)
            }
            Ui.Button {
              text: strings.t("inbox.done")
              foreground: root.ink
              accent: root.accent
              bordered: true
              enabled: root.service && !root.service.ghTriaging
              onClicked: if (root.service) root.service.triageInbox("done", modelData.id)
            }
          }
        }

        MouseArea {
          id: rowMouse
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

      PlainText {
        anchors.centerIn: parent
        visible: root.rows.length === 0
        color: root.muted
        text: !root.report.login ? strings.t("loading")
          : (root.selectedSection && root.selectedSection.error ? strings.t("error." + root.selectedSection.error)
          : (root.subTab === "search" ? strings.t("search.empty") : strings.t("empty.section")))
      }
    }
  }
}
