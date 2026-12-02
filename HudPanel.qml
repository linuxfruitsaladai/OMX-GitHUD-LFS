import QtQuick
import QtQuick.Layouts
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

  readonly property bool autoExpand: service ? service.setting("autoExpandLayout", true) !== false : true
  readonly property bool showWordmark: service ? service.setting("showWordmark", true) !== false : true
  readonly property color ink: Commons.Color.popups.text
  readonly property color muted: Qt.alpha(ink, 0.58)
  readonly property color accent: Commons.Color.accent

  // Smooth auto-expanding horizontal & vertical dimensions based on active view & data
  readonly property real desiredWidth: {
    if (expandAll) return Commons.Style.space(1160)
    if (!autoExpand) return Commons.Style.space(700)
    if (tab === "traffic") return Commons.Style.space(980)
    if (tab === "local") return localTab.hasInspector ? Commons.Style.space(980) : Commons.Style.space(720)
    if (tab === "actions") return Commons.Style.space(860)
    if (tab === "queues") return Commons.Style.space(760)
    return Commons.Style.space(740)
  }

  readonly property real desiredHeight: {
    var headerH = headerRow.implicitHeight + tabBar.implicitHeight + settingsDrawer.implicitHeight + footerRow.implicitHeight + Commons.Style.space(48)
    if (expandAll) return Commons.Style.space(820)
    if (!autoExpand) return Commons.Style.space(560)
    if (tab === "overview") return Math.max(Commons.Style.space(510), headerH + Commons.Style.space(360))
    if (tab === "traffic") return Math.max(Commons.Style.space(560), headerH + Commons.Style.space(420))
    if (tab === "local") return Math.max(Commons.Style.space(540), headerH + Commons.Style.space(400))
    if (tab === "actions") return Math.max(Commons.Style.space(500), headerH + Commons.Style.space(360))
    return Math.max(Commons.Style.space(520), headerH + Commons.Style.space(380))
  }

  readonly property real maxPanelHeight: expandAll ? Commons.Style.space(860) : Commons.Style.space(720)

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
    else dismissed()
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
      tab = "queues"
      queuesTab.focusSearch()
      event.accepted = true
    } else if (event.modifiers & Qt.AltModifier) {
      if (event.key === Qt.Key_1) { tab = "overview"; event.accepted = true }
      else if (event.key === Qt.Key_2) { tab = "queues"; event.accepted = true }
      else if (event.key === Qt.Key_3) { tab = "actions"; event.accepted = true }
      else if (event.key === Qt.Key_4) { tab = "traffic"; event.accepted = true }
      else if (event.key === Qt.Key_5) { tab = "local"; event.accepted = true }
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
    anchors.fill: parent
    z: 1
    spacing: Commons.Style.space(10)

    // Header Row
    RowLayout {
      id: headerRow
      Layout.fillWidth: true
      Layout.topMargin: root.showWordmark ? Commons.Style.space(18) : 0
      spacing: Commons.Style.space(8)

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2
        RowLayout {
          spacing: Commons.Style.space(8)
          PlainText {
            font.bold: true
            font.pixelSize: Commons.Style.space(18)
            text: "OMX-GitHUD-LFS"
          }
          // Live pulsing activity indicator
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

    // Animated Top-Level HUD Navigation Tabs with Sliding Active Indicator
    Item {
      id: tabBar
      Layout.fillWidth: true
      implicitHeight: tabRow.implicitHeight + Commons.Style.space(6)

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
            onClicked: {
              root.tab = modelData.id
              pixelField.triggerPulse(false)
            }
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
        x: root.tab === "overview" ? 0 : Commons.Style.space(-8)
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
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
        x: root.tab === "queues" ? 0 : Commons.Style.space(8)
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
        onOpenUrl: function(u) { root.openWebUrl(u) }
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
        x: root.tab === "actions" ? 0 : Commons.Style.space(8)
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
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
        x: root.tab === "traffic" ? 0 : Commons.Style.space(8)
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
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
        x: root.tab === "local" ? 0 : Commons.Style.space(8)
        Behavior on opacity { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on x { NumberAnimation { duration: Commons.Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut } }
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
