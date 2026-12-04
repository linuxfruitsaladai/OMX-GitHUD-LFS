import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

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
  signal copyText(string text)
  signal rippleAt(real px, real py, bool isError)

  property string subTab: "attention"
  property string inboxFilter: "unread"
  property string prFilter: "all"
  property int selectedIndex: -1
  property bool peekOpen: false
  property var peekRow: null
  property string pendingDone: ""
  property string copiedUrl: ""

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

  function moveSelection(delta) {
    if (rows.length === 0) return
    if (selectedIndex < 0) selectedIndex = 0
    else selectedIndex = Math.max(0, Math.min(rows.length - 1, selectedIndex + delta))
    listView.currentIndex = selectedIndex
    listView.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function currentRow() {
    return selectedIndex >= 0 && selectedIndex < rows.length ? rows[selectedIndex] : null
  }

  function activateSelection() {
    var row = currentRow()
    if (!row) { moveSelection(1); return }
    if (Model.rowReference(row)) openPeek(row)
    else if (row.url) openUrl(row.url)
  }

  function dismissOverlay() {
    if (!peekOpen) return false
    peekOpen = false
    pendingDone = ""
    if (service) service.closeDetail()
    return true
  }

  function openPeek(row) {
    if (!row || !service || !Model.rowReference(row)) return
    selectedIndex = rows.indexOf(row)
    peekRow = row
    peekOpen = true
    service.inspectRow(row)
  }

  function quickCopy(url) {
    copiedUrl = String(url || "")
    copyText(copiedUrl)
    copiedTimer.restart()
  }

  function confirmDone(row) {
    if (!row || !row.id || !service) return
    if (pendingDone === row.url) {
      pendingDone = ""
      service.triageInbox("done", row.id)
    } else {
      pendingDone = row.url || row.id
    }
  }

  onSubTabChanged: {
    selectedIndex = -1
    pendingDone = ""
  }
  onRowsChanged: {
    if (selectedIndex >= rows.length) selectedIndex = rows.length - 1
  }

  Timer {
    id: copiedTimer
    interval: 1600
    onTriggered: root.copiedUrl = ""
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

    // Sub-tab pill bar. Flow keeps all nine destinations visible when the HUD
    // is compact and reflows to fewer rows when it is expanded.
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
        required property int index
        readonly property bool isSel: root.selectedIndex === index
        readonly property bool hasRef: !!Model.rowReference(modelData)
        width: listView.width - Commons.Style.space(8)
        implicitHeight: rowCol.implicitHeight + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius
        color: Qt.alpha(isSel ? root.accent : root.ink, isSel ? 0.13 : (rowMouse.containsMouse ? 0.09 : 0.04))
        border.width: 1
        border.color: Qt.alpha(
          (modelData.attention && modelData.attention.length) ? Commons.Color.urgent
            : (isSel ? root.accent : (rowMouse.containsMouse ? root.accent : root.ink)),
          isSel ? 0.8 : (rowMouse.containsMouse ? 0.55 : 0.14)
        )
        opacity: 1
        scale: rowMouse.containsMouse ? 1.004 : 1.0
        Accessible.role: Accessible.ListItem
        Accessible.name: modelData.title || ""
        Behavior on color { ColorAnimation { duration: Commons.Style.duration(130) } }
        Behavior on border.color { ColorAnimation { duration: Commons.Style.duration(130) } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }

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
              text: root.pendingDone === (modelData.url || modelData.id) ? strings.t("quick.confirm") : strings.t("inbox.done")
              foreground: root.pendingDone === (modelData.url || modelData.id) ? Commons.Color.urgent : root.ink
              accent: root.pendingDone === (modelData.url || modelData.id) ? Commons.Color.urgent : root.accent
              bordered: true
              enabled: root.service && !root.service.ghTriaging
              onClicked: root.confirmDone(modelData)
            }
          }

          // Quick actions: peek at PR/issue details, open externally, or copy the link.
          Row {
            spacing: Commons.Style.space(4)
            z: 2
            Ui.Button {
              visible: hasRef
              text: strings.t("peek")
              foreground: root.ink
              accent: root.accent
              bordered: true
              onClicked: root.openPeek(modelData)
            }
            Ui.Button {
              text: root.copiedUrl === modelData.url ? "✓" : strings.t("quick.copy")
              foreground: root.ink
              accent: root.accent
              bordered: true
              onClicked: root.quickCopy(modelData.url)
            }
            Ui.Button {
              text: "↗"
              foreground: root.ink
              accent: root.accent
              bordered: true
              onClicked: root.openUrl(modelData.url)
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
            root.selectedIndex = index
            if (hasRef) root.openPeek(modelData)
            else root.openUrl(modelData.url)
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

  // PR / issue inspector peek. Slides over the list, keeps the queue context
  // underneath, and closes with Escape or the X button.
  Rectangle {
    id: peek
    anchors.top: parent.top
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    z: 10
    Accessible.role: Accessible.Dialog
    Accessible.name: strings.t("inspect.heading")
    width: root.peekOpen ? Math.min(root.width - Commons.Style.space(20), Commons.Style.space(430)) : 0
    visible: width > 1
    clip: true
    radius: Commons.Style.cornerRadius
    color: Qt.alpha(Commons.Color.popups.background, 0.97)
    border.width: 1
    border.color: Qt.alpha(root.accent, 0.45)
    opacity: root.peekOpen ? 1 : 0
    Behavior on width { NumberAnimation { duration: Commons.Style.duration(240); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
    Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(170); easing.type: Easing.OutCubic } }

    readonly property var detail: root.service ? root.service.detail : null
    readonly property bool loading: root.service ? root.service.detailLoading : false
    readonly property string error: root.service ? root.service.detailError : ""

    Flickable {
      anchors.fill: parent
      anchors.margins: Commons.Style.space(12)
      clip: true
      contentWidth: width
      contentHeight: peekCol.implicitHeight
      Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

      ColumnLayout {
        id: peekCol
        width: parent.width - Commons.Style.space(6)
        spacing: Commons.Style.space(8)

        RowLayout {
          Layout.fillWidth: true
          spacing: Commons.Style.space(6)
          PlainText {
            Layout.fillWidth: true
            font.bold: true
            font.pixelSize: Commons.Style.space(13)
            text: peek.detail ? Model.detailHeading(peek.detail) : strings.t("inspect.heading")
          }
          Ui.Button {
            text: "✕"
            foreground: root.ink
            accent: root.accent
            bordered: true
            tooltipText: strings.t("inspect.close")
            onClicked: root.dismissOverlay()
          }
        }

        PlainText {
          visible: peek.loading
          color: root.muted
          text: strings.t("inspect.loading")
        }
        PlainText {
          visible: !!peek.error
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          color: Commons.Color.urgent
          text: peek.error ? strings.t("error." + peek.error) : ""
        }

        PlainText {
          visible: !!peek.detail
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          font.bold: true
          font.pixelSize: Commons.Style.space(14)
          text: peek.detail ? peek.detail.title : ""
        }

        Flow {
          visible: !!peek.detail
          Layout.fillWidth: true
          spacing: Commons.Style.space(4)
          Repeater {
            model: peek.detail ? peek.detail.labels : []
            Rectangle {
              required property var modelData
              implicitWidth: labelTxt.implicitWidth + Commons.Style.space(10)
              implicitHeight: Commons.Style.space(18)
              radius: 3
              color: modelData.color ? Qt.alpha("#" + modelData.color, 0.22) : Qt.alpha(root.ink, 0.08)
              border.width: 1
              border.color: modelData.color ? Qt.alpha("#" + modelData.color, 0.7) : Qt.alpha(root.ink, 0.2)
              PlainText {
                id: labelTxt
                anchors.centerIn: parent
                font.pixelSize: Commons.Style.space(9)
                text: modelData.name
              }
            }
          }
        }

        PlainText {
          visible: !!peek.detail
          Layout.fillWidth: true
          font.pixelSize: Commons.Style.space(11)
          color: root.accent
          text: {
            if (!peek.detail) return ""
            var d = peek.detail
            return [
              d.state ? d.state.toUpperCase() : "",
              d.review || "",
              d.checks ? strings.t("inspect.checks") + ": " + d.checks : "",
              d.kind === "pr" ? "+" + d.additions + " −" + d.deletions + " · " + d.files + " files · " + d.commitCount + " commits" : "",
              d.comments ? strings.t("inspect.comments").arg(Commons.I18n.formatNumber(d.comments)) : ""
            ].filter(function(x) { return !!x }).join(" · ")
          }
        }

        PlainText {
          visible: !!(peek.detail && peek.detail.body)
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          font.pixelSize: Commons.Style.space(11)
          color: root.muted
          text: peek.detail ? peek.detail.body : ""
        }

        PlainText {
          visible: !!(peek.detail && peek.detail.reviews.length > 0)
          font.bold: true
          font.pixelSize: Commons.Style.space(11)
          color: root.muted
          text: strings.t("inspect.reviews")
        }
        Repeater {
          model: peek.detail ? peek.detail.reviews : []
          PlainText {
            required property var modelData
            Layout.fillWidth: true
            font.pixelSize: Commons.Style.space(10)
            color: modelData.state === "APPROVED" ? (root.service ? root.service.successColor : root.accent)
              : (modelData.state === "CHANGES_REQUESTED" ? Commons.Color.urgent : root.muted)
            text: modelData.author + " · " + modelData.state.replace(/_/g, " ")
          }
        }

        Flow {
          visible: !!peek.detail
          Layout.fillWidth: true
          spacing: Commons.Style.space(5)
          Ui.Button {
            text: strings.t("inspect.open")
            foreground: root.ink
            accent: root.accent
            bordered: true
            onClicked: if (peek.detail) root.openUrl(peek.detail.url)
          }
          Ui.Button {
            text: root.copiedUrl === (peek.detail ? peek.detail.url : "") ? "✓" : strings.t("inspect.copy")
            foreground: root.ink
            accent: root.accent
            bordered: true
            onClicked: if (peek.detail) root.quickCopy(peek.detail.url)
          }
          Ui.Button {
            visible: !!(root.peekRow && root.peekRow.id)
            text: root.pendingDone === (root.peekRow ? root.peekRow.url : "") ? strings.t("inspect.confirmDone") : strings.t("inspect.done")
            foreground: root.pendingDone === (root.peekRow ? root.peekRow.url : "") ? Commons.Color.urgent : root.ink
            accent: root.pendingDone === (root.peekRow ? root.peekRow.url : "") ? Commons.Color.urgent : root.accent
            bordered: true
            onClicked: root.confirmDone(root.peekRow)
          }
        }
      }
    }
  }
}
