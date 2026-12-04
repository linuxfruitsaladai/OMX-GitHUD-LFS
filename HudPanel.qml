import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

FocusScope {
  id: root

  property var service: null
  property bool panelOpen: false
  property var accountStyle: ({})

  signal dismissed()
  signal saveSettings(var changes)
  signal accountAction(string action)
  signal styleChanged(string key, string value)

  property string tab: "overview"
  property bool expandAll: false
  property bool settingsOpen: false

  readonly property var tabIds: ["overview", "queues", "actions", "traffic", "local"]
  readonly property int activeTabIndex: Math.max(0, tabIds.indexOf(tab))
  // Panel chrome fades and lifts in as one piece; the tab deck below does the
  // directional cross-slide. Keeping this separate avoids double-fading the
  // whole panel when KeyboardPanel is already animating its own open.
  property real chromeReveal: panelOpen ? 1 : 0
  Behavior on chromeReveal {
    NumberAnimation { duration: Commons.Style.duration(220); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
  }

  readonly property bool autoExpand: service ? service.setting("autoExpandLayout", true) !== false : true
  readonly property bool showWordmark: service ? service.setting("showWordmark", true) !== false : true
  readonly property color ink: Commons.Color.popups.text
  readonly property color muted: Qt.alpha(ink, service && service.highContrast ? 0.82 : 0.58)
  readonly property color accent: Commons.Color.accent
  readonly property real density: service ? service.densityScale : 1
  readonly property bool textFieldFocused: {
    var win = Window.window
    var item = win ? win.activeFocusItem : null
    return !!item && typeof item.text === "string"
  }

  function copyText(value) {
    var text = String(value || "")
    if (text) Quickshell.execDetached(["wl-copy", text])
  }

  function dismissActiveOverlay() {
    if (tab === "queues" && queuesTab.dismissOverlay()) return true
    if (tab === "actions" && actionsTab.dismissOverlay()) return true
    if (tab === "local" && localTab.dismissOverlay()) return true
    return false
  }

  function moveSelection(delta) {
    if (tab === "queues") queuesTab.moveSelection(delta)
    else if (tab === "actions") actionsTab.moveSelection(delta)
    else if (tab === "local") localTab.moveSelection(delta)
  }

  function activateSelection() {
    if (tab === "queues") queuesTab.activateSelection()
    else if (tab === "actions") actionsTab.activateSelection()
    else if (tab === "local") localTab.activateSelection()
  }

  function tabIndex(id) {
    var idx = tabIds.indexOf(id)
    return idx < 0 ? 0 : idx
  }

  // Incoming tabs enter from the direction of travel; outgoing tabs leave the
  // opposite way. Comparing indexes keeps the motion correct in both
  // directions without storing a previous-tab property.
  function slideOffset(id) {
    var delta = tabIndex(id) - activeTabIndex
    if (delta === 0) return 0
    return delta < 0 ? Commons.Style.space(-10) : Commons.Style.space(10)
  }

  function selectTab(id) {
    if (!id || id === tab) return
    tab = id
    pixelField.triggerPulse(false)
  }

  // Smooth auto-expanding horizontal & vertical dimensions based on active view & data
  readonly property real baseWidth: {
    if (expandAll) return Commons.Style.space(1160)
    if (!autoExpand) return Commons.Style.space(700)
    if (tab === "traffic") return Commons.Style.space(980)
    if (tab === "local") return localTab.hasInspector ? Commons.Style.space(980) : Commons.Style.space(720)
    if (tab === "actions") return Commons.Style.space(880)
    if (tab === "queues") return Commons.Style.space(820)
    return Commons.Style.space(740)
  }

  readonly property real baseHeight: {
    var headerH = headerRow.implicitHeight + tabBar.implicitHeight + settingsDrawer.implicitHeight + footerRow.implicitHeight + Commons.Style.space(48)
    if (expandAll) return Commons.Style.space(820)
    if (!autoExpand) return Commons.Style.space(560)
    if (tab === "overview") return Math.max(Commons.Style.space(510), headerH + Commons.Style.space(360))
    if (tab === "traffic") return Math.max(Commons.Style.space(560), headerH + Commons.Style.space(420))
    if (tab === "local") return Math.max(Commons.Style.space(540), headerH + Commons.Style.space(400))
    if (tab === "actions") return Math.max(Commons.Style.space(520), headerH + Commons.Style.space(380))
    return Math.max(Commons.Style.space(520), headerH + Commons.Style.space(380))
  }

  readonly property real desiredWidth: Math.round(baseWidth * density)
  readonly property real desiredHeight: Math.round(baseHeight * density)

  readonly property real maxPanelHeight: Math.round((expandAll ? Commons.Style.space(860) : Commons.Style.space(720)) * density)

  implicitHeight: desiredHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function openWebUrl(url) {
    var safe = Model.safeHttpsUrl(url)
    if (safe && Qt.openUrlExternally(safe)) dismissed()
  }

  function refreshActive() {
    pixelField.triggerPulse(false)
    if (!service) return
    if (tab === "overview" || tab === "queues") service.refreshGithub(true)
    else if (tab === "actions") service.tickActions()
    else if (tab === "traffic") service.refreshTraffic(false)
    else if (tab === "local") service.scanLocal(false)
  }

  function refreshAll() {
    pixelField.triggerPulse(false)
    if (!service) return
    service.refreshGithub(true)
    service.tickActions()
    service.scanLocal(false)
    if (tab === "traffic") service.refreshTraffic(false)
  }

  Keys.onEscapePressed: {
    if (settingsOpen) settingsOpen = false
    else if (!dismissActiveOverlay()) dismissed()
  }

  Keys.onPressed: function(event) {
    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_R) {
      refreshActive()
      event.accepted = true
    } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E) {
      expandAll = !expandAll
      pixelField.triggerPulse(false)
      event.accepted = true
    } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_K) {
      selectTab("queues")
      queuesTab.focusSearch()
      event.accepted = true
    } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Tab) {
      var count = tabIds.length
      var next = (activeTabIndex + (event.modifiers & Qt.ShiftModifier ? count - 1 : 1)) % count
      selectTab(tabIds[next])
      event.accepted = true
    } else if (event.modifiers & Qt.AltModifier) {
      if (event.key === Qt.Key_1) { selectTab("overview"); event.accepted = true }
      else if (event.key === Qt.Key_2) { selectTab("queues"); event.accepted = true }
      else if (event.key === Qt.Key_3) { selectTab("actions"); event.accepted = true }
      else if (event.key === Qt.Key_4) { selectTab("traffic"); event.accepted = true }
      else if (event.key === Qt.Key_5) { selectTab("local"); event.accepted = true }
    } else if (!textFieldFocused) {
      if (event.key === Qt.Key_J || event.key === Qt.Key_Down) {
        moveSelection(1)
        event.accepted = true
      } else if (event.key === Qt.Key_K || event.key === Qt.Key_Up) {
        moveSelection(-1)
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        activateSelection()
        event.accepted = true
      } else if (event.key === Qt.Key_Slash) {
        if (tab === "queues") queuesTab.focusSearch()
        else if (tab === "local") localTab.focusSearch()
        event.accepted = true
      }
    }
  }

  onPanelOpenChanged: {
    if (panelOpen) {
      pixelField.triggerEtch()
      pixelField.triggerPulse(false)
    }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.body
    elide: Text.ElideRight
  }

  // Living LinuxFruitSalad-HAZK Bayer-Dithered PixelField Backdrop
  HudPixelField {
    id: pixelField
    anchors.fill: parent
    active: root.panelOpen
    showWordmark: root.showWordmark
    paletteName: root.service ? root.service.pixelPalette : ""
    z: 0
  }

  // Interactive Pointer Tracking for Pixel Glow & Click Shockwaves
  MouseArea {
    anchors.fill: parent
    z: 0
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    propagateComposedEvents: true
    onPositionChanged: function(m) {
      pixelField.pointerX = m.x
      pixelField.pointerY = m.y
      pixelField.pointerInside = true
    }
    onExited: pixelField.pointerInside = false
    onPressed: function(m) {
      pixelField.triggerRipple(m.x, m.y, false)
      if (root.showWordmark && m.y < Commons.Style.space(34) && m.x < Commons.Style.space(160)) {
        pixelField.triggerEtch()
      }
      m.accepted = false
    }
  }

  ColumnLayout {
    id: mainLayout
    width: parent.width / root.density
    height: parent.height / root.density
    scale: root.density
    transformOrigin: Item.TopLeft
    z: 1
    spacing: Commons.Style.space(10)

    // Header Row
    RowLayout {
      id: headerRow
      Layout.fillWidth: true
      Layout.topMargin: root.showWordmark ? Commons.Style.space(18) : 0
      spacing: Commons.Style.space(8)
      opacity: root.chromeReveal
      transform: Translate { y: (1 - root.chromeReveal) * Commons.Style.space(4) }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2
        RowLayout {
          spacing: Commons.Style.space(8)
          // The only wordmark is the etched OMX·GITHUD PixelField above; this
          // row deliberately carries live status instead of repeating a name.
          Rectangle {
            implicitWidth: Commons.Style.space(8)
            implicitHeight: implicitWidth
            radius: implicitWidth / 2
            color: root.service && root.service.hasUrgentAlert ? Commons.Color.urgent
              : (root.service && root.service.anyBusy ? root.accent
              : (root.service ? root.service.successColor : root.accent))
            SequentialAnimation on scale {
              running: root.panelOpen && !Commons.Style.reduceMotion
              loops: Animation.Infinite
              NumberAnimation { from: 1.0; to: 1.35; duration: 900; easing.type: Easing.OutCubic }
              NumberAnimation { from: 1.35; to: 1.0; duration: 900; easing.type: Easing.OutCubic }
            }
          }
          PlainText {
            font.pixelSize: Commons.Style.space(12)
            color: root.muted
            text: root.service && root.service.login ? "@" + root.service.login : strings.t("account")
          }
          PlainText {
            visible: !!(root.service && (root.service.anyBusy || root.service.hasUrgentAlert))
            font.pixelSize: Commons.Style.space(11)
            color: root.service && root.service.hasUrgentAlert ? Commons.Color.urgent : root.accent
            text: root.service && root.service.hasUrgentAlert ? strings.t("header.attention")
              : (root.service && root.service.anyBusy ? strings.t("header.syncing") : "")
          }
        }
      }

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.expandAll
        text: root.expandAll ? strings.t("hud.compact") : strings.t("hud.expandAll")
        tooltipText: strings.t("hud.expandTip")
        onClicked: {
          root.expandAll = !root.expandAll
          pixelField.triggerPulse(false)
        }
      }

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: root.service && root.service.anyBusy ? strings.t("refreshing") : strings.t("refresh")
        onClicked: root.refreshAll()
      }

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.settingsOpen
        text: strings.t("hud.settings")
        onClicked: root.settingsOpen = !root.settingsOpen
      }

      Ui.Button {
        visible: !!(root.service && root.service.login)
        foreground: root.ink; accent: root.accent; bordered: true
        text: strings.t("profile")
        onClicked: root.openWebUrl("https://github.com/" + root.service.login)
      }
    }

    // Smooth Collapsible Account & Settings Drawer
    SettingsDrawer {
      id: settingsDrawer
      service: root.service
      open: root.settingsOpen
      accountStyle: root.accountStyle
      ink: root.ink
      muted: root.muted
      accent: root.accent
      onSaveSettings: function(changes) { root.saveSettings(changes) }
      onAccountAction: function(action) { root.accountAction(action) }
      onStyleChanged: function(k, v) { root.styleChanged(k, v) }
    }

    // Offline snapshot notice. The banner collapses after the refresh clears
    // the stale state instead of making the whole tab deck jump.
    Rectangle {
      readonly property bool needed: !!(root.service && root.service.reportStale)
      visible: opacity > 0.01
      opacity: needed ? 1 : 0
      Layout.fillWidth: true
      implicitHeight: needed ? Commons.Style.space(34) : 0
      clip: true
      radius: Commons.Style.cornerRadius
      color: Qt.alpha(root.service ? root.service.warningColor : root.accent, 0.12)
      border.width: 1
      border.color: Qt.alpha(root.service ? root.service.warningColor : root.accent, 0.45)
      Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(170); easing.type: Easing.OutCubic } }
      Behavior on implicitHeight { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }

      RowLayout {
        anchors.fill: parent
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(8)
        Accessible.role: Accessible.AlertMessage
        Accessible.name: staleText.text
        PlainText {
          id: staleText
          Layout.fillWidth: true
          font.pixelSize: Commons.Style.space(11)
          color: root.service ? root.service.warningColor : root.accent
          text: strings.t("header.stale").arg(Model.snapshotAge(root.service ? root.service.reportLoadedAt : 0, root.service ? root.service.clockNow : 0))
        }
        Ui.Button {
          foreground: root.ink; accent: root.accent; bordered: true
          text: strings.t("refresh")
          onClicked: root.refreshAll()
        }
      }
    }

    // Animated Top-Level HUD Navigation Tabs with Sliding Active Indicator
    Item {
      id: tabBar
      Layout.fillWidth: true
      implicitHeight: tabRow.implicitHeight + Commons.Style.space(6)
      opacity: root.chromeReveal
      transform: Translate { y: (1 - root.chromeReveal) * Commons.Style.space(3) }

      readonly property var tabDefs: [
        { id: "overview", glyph: "󰣖", label: strings.t("hud.tab.overview"), badge: 0 },
        { id: "queues", glyph: "󰈙", label: strings.t("hud.tab.queues"), badge: root.service ? (root.service.attentionCount + root.service.unreadInboxCount) : 0 },
        { id: "actions", glyph: "󰐊", label: strings.t("hud.tab.actions"), badge: root.service ? root.service.activeActionsRuns.length : 0 },
        { id: "traffic", glyph: "󰄪", label: strings.t("hud.tab.traffic"), badge: 0 },
        { id: "local", glyph: "󰊢", label: strings.t("hud.tab.local"), badge: root.service ? root.service.localStats.attention : 0 }
      ]

      Row {
        id: tabRow
        spacing: Commons.Style.space(6)

        Repeater {
          id: tabRep
          model: tabBar.tabDefs
          Ui.Button {
            required property var modelData
            required property int index
            foreground: root.ink
            accent: root.accent
            bordered: true
            selected: root.tab === modelData.id
            text: modelData.glyph + " " + modelData.label + (modelData.badge > 0 ? " (" + Commons.I18n.formatNumber(modelData.badge) + ")" : "")
            Accessible.role: Accessible.PageTab
            Accessible.name: modelData.label
            onClicked: root.selectTab(modelData.id)
          }
        }
      }

      // Sliding active underline bar
      Rectangle {
        id: activeBar
        height: 2
        radius: 1
        y: tabRow.implicitHeight + Commons.Style.space(3)
        color: root.accent
        readonly property Item activeBtn: {
          var idx = 0
          for (var i = 0; i < tabBar.tabDefs.length; i++) {
            if (tabBar.tabDefs[i].id === root.tab) { idx = i; break }
          }
          return tabRep.itemAt(idx)
        }
        x: activeBtn ? activeBtn.x : 0
        width: activeBtn ? activeBtn.width : 0
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on width { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
      }
    }

    Rectangle {
      Layout.fillWidth: true
      implicitHeight: 1
      color: Qt.alpha(root.ink, 0.16)
    }

    // Animated Tab Content Deck (Crossfade + Subtle Horizontal Slide)
    Item {
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true

      OverviewTab {
        id: overviewTab
        anchors.fill: parent
        service: root.service
        active: root.panelOpen && root.tab === "overview"
        expanded: root.expandAll
        ink: root.ink
        muted: root.muted
        accent: root.accent
        visible: opacity > 0.01
        opacity: root.tab === "overview" ? 1 : 0
        x: root.slideOffset("overview")
        scale: root.tab === "overview" ? 1 : 0.985
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
        onRippleAt: function(px, py, err) { pixelField.triggerRipple(px, py, err) }
      }

      QueuesTab {
        id: queuesTab
        anchors.fill: parent
        service: root.service
        active: root.panelOpen && root.tab === "queues"
        ink: root.ink
        muted: root.muted
        accent: root.accent
        visible: opacity > 0.01
        opacity: root.tab === "queues" ? 1 : 0
        x: root.slideOffset("queues")
        scale: root.tab === "queues" ? 1 : 0.985
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
        onCopyText: function(t) { root.copyText(t) }
        onRippleAt: function(px, py, err) { pixelField.triggerRipple(px, py, err) }
      }

      ActionsTab {
        id: actionsTab
        anchors.fill: parent
        service: root.service
        active: root.panelOpen && root.tab === "actions"
        ink: root.ink
        muted: root.muted
        accent: root.accent
        visible: opacity > 0.01
        opacity: root.tab === "actions" ? 1 : 0
        x: root.slideOffset("actions")
        scale: root.tab === "actions" ? 1 : 0.985
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
        onRippleAt: function(px, py, err) { pixelField.triggerRipple(px, py, err) }
      }

      TrafficTab {
        id: trafficTab
        anchors.fill: parent
        service: root.service
        active: root.panelOpen && root.tab === "traffic"
        expanded: root.expandAll
        ink: root.ink
        muted: root.muted
        accent: root.accent
        visible: opacity > 0.01
        opacity: root.tab === "traffic" ? 1 : 0
        x: root.slideOffset("traffic")
        scale: root.tab === "traffic" ? 1 : 0.985
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
        onSaveSettings: function(c) { root.saveSettings(c) }
        onRippleAt: function(px, py, err) { pixelField.triggerRipple(px, py, err) }
      }

      LocalGitTab {
        id: localTab
        anchors.fill: parent
        service: root.service
        active: root.panelOpen && root.tab === "local"
        expanded: root.expandAll
        ink: root.ink
        muted: root.muted
        accent: root.accent
        visible: opacity > 0.01
        opacity: root.tab === "local" ? 1 : 0
        x: root.slideOffset("local")
        scale: root.tab === "local" ? 1 : 0.985
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(190); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        Behavior on scale { NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
        onSaveSettings: function(c) { root.saveSettings(c) }
        onRippleAt: function(px, py, err) { pixelField.triggerRipple(px, py, err) }
      }
    }

    // Footer Status Strip
    RowLayout {
      id: footerRow
      Layout.fillWidth: true
      spacing: Commons.Style.space(10)
      opacity: root.chromeReveal
      transform: Translate { y: (1 - root.chromeReveal) * Commons.Style.space(2) }

      PlainText {
        Layout.fillWidth: true
        font.pixelSize: Commons.Style.space(11)
        color: root.muted
        text: {
          if (!root.service) return strings.t("footer.ready")
          var parts = []
          if (root.service.localStats.all > 0)
            parts.push(strings.t("footer.localCount").arg(Commons.I18n.formatNumber(root.service.localStats.all)))
          if (root.service.activeActionsRuns.length > 0)
            parts.push(strings.t("footer.ciCount").arg(Commons.I18n.formatNumber(root.service.activeActionsRuns.length)))
          if (root.service.unreadInboxCount > 0)
            parts.push(strings.t("footer.inboxCount").arg(Commons.I18n.formatNumber(root.service.unreadInboxCount)))
          if (root.service.trafficView)
            parts.push(strings.t("footer.trafficCount").arg(Model.compactNum(root.service.trafficView.views || root.service.trafficView.stars || 0)))
          return parts.join("  ·  ") || strings.t("footer.shortcuts")
        }
      }

      PlainText {
        font.pixelSize: Commons.Style.space(10)
        color: root.muted
        text: "Ctrl+R · Ctrl+K · Ctrl+E · Alt+1..5"
      }
    }
  }
}
