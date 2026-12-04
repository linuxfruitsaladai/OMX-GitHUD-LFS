import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui as Ui
import "Hub.js" as Hub
import "Model.js" as Model

// Animated bar widget & smooth auto-expanding KeyboardPanel host for OMX-GitHUD-LFS.
Ui.BarWidget {
  id: root
  moduleName: "linuxfruitsaladai.omx-githud-lfs"

  property var service: null
  // Preview/look-tool overrides for testing states offscreen
  property int previewBadgeCount: -1
  property bool previewAlert: false
  property bool previewBusy: false
  property string previewLogin: ""

  readonly property string login: previewLogin || (service ? service.login : "")
  readonly property var accountStyle: (setting("accounts", {}) ?? {})[login] ?? {}
  readonly property string icon: accountStyle.icon || "\uf09b"
  readonly property string iconColor: accountStyle.color || ""
  readonly property int badgeCount: previewBadgeCount >= 0 ? previewBadgeCount : (service ? service.totalBadgeCount : 0)
  readonly property bool alertActive: previewAlert || (service ? service.hasUrgentAlert : false)
  readonly property bool isBusy: previewBusy || (service ? service.anyBusy : false)
  readonly property bool hideWhenQuiet: setting("hideWhenQuiet", false) === true
  readonly property bool opened: popup.open
  property bool popoutSwitchClosing: false

  // Last 14 days of traffic views rendered as a quiet footer sparkline behind
  // the icon. Hidden in vertical bars and when the user turns it off.
  readonly property var spark: (service && service.trafficView && service.trafficView.dailyViews)
    ? service.trafficView.dailyViews.slice(-14) : []
  readonly property real sparkMax: {
    var m = 1
    for (var i = 0; i < spark.length; i++) m = Math.max(m, Number(spark[i]) || 0)
    return m
  }
  readonly property bool sparkVisible: spark.length > 1 && !root.vertical && setting("barSparkline", true) !== false

  function resolveService() {
    var host = root.bar && root.bar.shell ? root.bar.shell : null
    var found = host && typeof host.serviceFor === "function" ? host.serviceFor(root.moduleName) : null
    if (!found) found = Hub.get()
    if (found !== root.service) root.service = found
  }

  function pushSettings() {
    if (root.service && typeof root.service.applySettings === "function") {
      root.service.applySettings(root.settings)
    }
  }

  function saveSettings(changes) {
    var entry = Object.assign({}, settings, { id: moduleName }, changes)
    var shell = bar && bar.shell ? bar.shell : null
    if (shell && typeof shell.updateEntryInline === "function"
        && shell.updateEntryInline(moduleName, entry)) {
      settings = entry
    }
    pushSettings()
  }

  function setAccountStyle(key, value) {
    if (!login) return
    var accounts = Object.assign({}, setting("accounts", {}) ?? {})
    accounts[login] = Object.assign({}, accounts[login], { [key]: value })
    saveSettings({ accounts: accounts })
  }

  function open() {
    if (!bar || opened) return
    popoutSwitchClosing = false
    popup.open = true
    if (service) service.setPanelOpen(true)
  }

  function close() {
    popup.open = false
    if (service) service.setPanelOpen(false)
  }

  function closeForPopoutSwitch() {
    popoutSwitchClosing = true
    close()
  }

  function toggle() {
    if (opened) close()
    else open()
  }

  function buildTooltip() {
    var lines = ["OMX-GitHUD-LFS"]
    if (login) lines[0] = "OMX-GitHUD-LFS · @" + Model.sanitizePlainText(login, 40)
    if (service) {
      if (service.commitsAs) lines.push(Model.sanitizePlainText(service.commitsAs, 80))
      var parts = []
      if (service.unreadInboxCount > 0) parts.push(service.unreadInboxCount + " unread")
      if (service.activeActionsRuns.length > 0) parts.push(service.activeActionsRuns.length + " CI")
      if (service.localStats.attention > 0) parts.push(service.localStats.attention + " local")
      if (parts.length > 0) lines.push(parts.join(" · "))
    } else if (badgeCount > 0) {
      lines.push(badgeCount + " active items")
    }
    return lines.join("\n")
  }

  onBarChanged: resolveService()
  onSettingsChanged: pushSettings()
  onServiceChanged: pushSettings()
  Component.onCompleted: {
    resolveService()
    pushSettings()
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.service === null && !!root.bar
    triggeredOnStart: true
    onTriggered: root.resolveService()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Behavior on implicitWidth {
    NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
  }

  Ui.BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.icon
    foreground: root.iconColor ? root.iconColor : ((root.bar && root.bar.barForeground) ? root.bar.barForeground : Commons.Color.foreground)
    useActiveColor: !root.iconColor
    active: root.badgeCount > 0
    dimmed: root.hideWhenQuiet && root.badgeCount === 0 && !root.alertActive && !root.isBusy
    labelText: root.badgeCount > 0 && !root.vertical ? I18n.formatNumber(root.badgeCount) : ""
    slotSize: Style.bar.statusSlot + (labelText ? Style.space(labelText.length > 1 ? 30 : 15) : 0)
    tooltipText: root.buildTooltip()

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) {
        if (root.service) {
          root.service.refreshGithub(true)
          root.service.scanLocal(false)
          root.service.tickActions()
        }
      } else if (mouseButton === Qt.RightButton) {
        Qt.openUrlExternally("https://github.com/notifications")
      } else {
        root.toggle()
      }
    }
  }

  // Quiet traffic sparkline along the bottom edge of the bar icon.
  Row {
    visible: root.sparkVisible
    anchors.left: button.left
    anchors.right: button.right
    anchors.bottom: button.bottom
    anchors.margins: Style.space(3)
    height: Style.space(3)
    spacing: 1

    Repeater {
      model: root.spark
      Rectangle {
        required property var modelData
        width: Math.max(1, (parent.width - (root.spark.length - 1)) / root.spark.length)
        height: Math.max(1, parent.height * (Math.max(0, Number(modelData) || 0) / root.sparkMax))
        anchors.bottom: parent.bottom
        radius: 0.5
        color: Qt.alpha(Commons.Color.accent, 0.55)
      }
    }
  }

  // Animated living status indicator dot (urgent / active CI / syncing)
  Rectangle {
    visible: !!(root.alertActive || root.isBusy || (root.service && root.service.activeActionsRuns.length > 0))
    width: Style.space(5)
    height: width
    radius: width / 2
    color: root.alertActive ? Commons.Color.urgent : Commons.Color.accent
    anchors.right: button.right
    anchors.top: button.top
    anchors.margins: Style.space(4)

    SequentialAnimation on opacity {
      running: visible && !Style.reduceMotion && !root.underFullscreen && !(root.bar && (root.bar.barHidden || root.bar.sessionLocked))
      loops: Animation.Infinite
      NumberAnimation { from: 1.0; to: 0.35; duration: 750; easing.type: Easing.OutCubic }
      NumberAnimation { from: 0.35; to: 1.0; duration: 750; easing.type: Easing.OutCubic }
    }
  }

  Commons.ShellIpc {
    target: root.moduleName
    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void {
      if (root.service) {
        root.service.refreshGithub(true)
        root.service.scanLocal(false)
        root.service.tickActions()
      }
    }
  }

  Ui.KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    focusTarget: loadedContent

    // Smooth horizontal & vertical auto-expansion
    property real targetWidth: loadedContent && loadedContent.desiredWidth ? loadedContent.desiredWidth : Style.space(740)
    property real animWidth: Style.space(740)
    onTargetWidthChanged: animWidth = targetWidth
    Behavior on animWidth {
      NumberAnimation {
        duration: Style.duration(230)
        easing.type: Easing.Bezier
        easing.bezierCurve: Style.easeOut
      }
    }

    contentWidth: fittedContentWidth(animWidth)
    contentHeight: fittedContentHeight(loadedContentHeight, loadedContent && loadedContent.maxPanelHeight ? loadedContent.maxPanelHeight : Style.space(720))

    content: HudPanel {
      id: hudPanel
      anchors.fill: parent
      service: root.service
      panelOpen: popup.open
      accountStyle: root.accountStyle
      onDismissed: root.close()
      onSaveSettings: function(changes) { root.saveSettings(changes) }
      onStyleChanged: function(key, val) { root.setAccountStyle(key, val) }
      onAccountAction: function(action) {
        if (root.service) root.service.launchAccountAction(action)
        hudPanel.settingsOpen = false
        root.close()
      }
    }
  }
}
