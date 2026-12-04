import QtQuick
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui as Ui
import "Model.js" as Model

// Smooth Animated Account & HUD Settings Drawer
Rectangle {
  id: root

  property var service: null
  property bool open: false
  property var accountStyle: ({})
  property color ink: Commons.Color.popups.text
  property color muted: Qt.alpha(ink, 0.58)
  property color accent: Commons.Color.accent

  signal saveSettings(var changes)
  signal accountAction(string action)
  signal styleChanged(string key, string value)

  readonly property var styleIcons: ["\uf09b", "\uf0b1", "\uf015", "\uf007", "\uf1ad", "\uf121", "\uf005", "\uf0e7"]
  readonly property var styleColors: ["", "#7aa2f7", "#82fb9c", "#e5a50a", "#2ec27e", "#e66100", "#c061cb", "#f7768e"]
  readonly property string login: service ? service.login : ""
  readonly property var gitId: service ? service.gitIdentity : ({ name: "", email: "" })
  readonly property string expectedEmail: service ? service.expectedEmail(login, accountStyle.email || "") : ""
  readonly property bool gitMatches: !!login && gitId.name === login && (!expectedEmail || gitId.email === expectedEmail)
  readonly property real density: service ? service.densityScale : 1
  readonly property string paletteName: service ? service.pixelPalette : ""
  readonly property var palettes: Model.paletteNames()

  function cyclePalette(step) {
    if (!root.service) return
    var list = root.palettes
    var idx = Math.max(0, list.indexOf(root.paletteName))
    var next = list[(idx + step + list.length) % list.length]
    root.saveSettings({ pixelPalette: next })
  }

  function paletteLabel(name) {
    return name || strings.t("settings.paletteAuto")
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Layout.fillWidth: true
  implicitHeight: open ? (drawerCol.implicitHeight + Commons.Style.space(18)) : 0
  opacity: open ? 1 : 0
  visible: opacity > 0.01
  clip: true
  radius: Commons.Style.cornerRadius
  color: Qt.alpha(root.ink, 0.045)
  border.width: open ? 1 : 0
  border.color: Qt.alpha(root.accent, 0.35)

  Behavior on implicitHeight {
    NumberAnimation { duration: Commons.Style.duration(210); easing.type: Easing.Bezier; easing.bezierCurve: Commons.Style.easeOut }
  }
  Behavior on opacity {
    NumberAnimation { duration: Commons.Style.duration(170); easing.type: Easing.OutCubic }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.body
    elide: Text.ElideRight
  }

  ColumnLayout {
    id: drawerCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Commons.Style.space(10)
    spacing: Commons.Style.space(8)

    // Account switching & git identity sync
    Flow {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: strings.t("account.signIn")
        onClicked: root.accountAction("login")
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: strings.t("account.switch")
        onClicked: root.accountAction("switch")
      }
      Ui.Button {
        visible: !!root.login
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service && root.service.syncGitEnabled
        text: strings.t(root.service && root.service.syncGitEnabled ? "git.sync.on" : "git.sync.off")
        onClicked: if (root.service) root.saveSettings({ syncGitIdentity: !root.service.syncGitEnabled })
      }
      PlainText {
        visible: !!root.login
        height: Commons.Style.space(28)
        verticalAlignment: Text.AlignVCenter
        font.pixelSize: Commons.Style.space(11)
        color: root.gitMatches ? root.muted : Commons.Color.urgent
        text: root.service && root.service.identityFailed ? strings.t("git.failed")
          : (root.gitId.name ? strings.t("git.commitsAs").arg(root.gitId.name).arg(root.gitId.email) : strings.t("git.unset"))
      }
    }

    // Per-account bar icon & color
    Flow {
      visible: !!root.login
      Layout.fillWidth: true
      spacing: Commons.Style.space(4)

      PlainText { height: Commons.Style.space(26); verticalAlignment: Text.AlignVCenter; color: root.muted; font.pixelSize: Commons.Style.space(11); text: strings.t("account.icon") }
      Repeater {
        model: root.styleIcons
        Ui.Button {
          required property string modelData
          foreground: root.ink; accent: root.accent; bordered: true
          iconText: modelData
          selected: (root.accountStyle.icon || root.styleIcons[0]) === modelData
          onClicked: root.styleChanged("icon", modelData)
        }
      }

      PlainText { height: Commons.Style.space(26); verticalAlignment: Text.AlignVCenter; color: root.muted; font.pixelSize: Commons.Style.space(11); text: strings.t("account.color") }
      Repeater {
        model: root.styleColors
        Ui.Button {
          required property string modelData
          text: "\u25cf"
          foreground: modelData || root.ink
          accent: root.accent; bordered: true
          selected: (root.accountStyle.color || "") === modelData
          onClicked: root.styleChanged("color", modelData)
        }
      }
    }

    // HUD & Automation toggles
    Flow {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.setting("autoExpandLayout", true) !== false : true
        text: strings.t("settings.autoExpand")
        onClicked: if (root.service) root.saveSettings({ autoExpandLayout: !(root.service.setting("autoExpandLayout", true) !== false) })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.setting("showWordmark", true) !== false : true
        text: strings.t("settings.wordmark")
        onClicked: if (root.service) root.saveSettings({ showWordmark: !(root.service.setting("showWordmark", true) !== false) })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.backgroundRefresh : false
        text: strings.t("settings.bgRefresh")
        onClicked: if (root.service) root.saveSettings({ backgroundRefresh: !root.service.backgroundRefresh })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.inotifyEnabled : true
        text: strings.t("settings.inotify")
        onClicked: if (root.service) root.saveSettings({ inotifyEnabled: !root.service.inotifyEnabled })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.autoFetchLocal : false
        text: strings.t("settings.autoFetch")
        onClicked: if (root.service) root.saveSettings({ autoFetchLocal: !root.service.autoFetchLocal })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.setting("barSparkline", true) !== false : true
        text: strings.t("settings.barSparkline")
        onClicked: if (root.service) root.saveSettings({ barSparkline: !(root.service.setting("barSparkline", true) !== false) })
      }
    }

    // Density, contrast & pixel palette
    Flow {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      PlainText {
        height: Commons.Style.space(26)
        verticalAlignment: Text.AlignVCenter
        color: root.muted
        font.pixelSize: Commons.Style.space(11)
        text: strings.t("settings.density") + ": " + Math.round(root.density * 100) + "%"
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: "A−"
        tooltipText: strings.t("settings.densityDown")
        onClicked: if (root.service) root.saveSettings({ densityScale: Model.nextScale(root.density, -0.05) })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: "A+"
        tooltipText: strings.t("settings.densityUp")
        onClicked: if (root.service) root.saveSettings({ densityScale: Model.nextScale(root.density, 0.05) })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.highContrast : false
        text: strings.t("settings.highContrast")
        onClicked: if (root.service) root.saveSettings({ highContrast: !root.service.highContrast })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: "◀"
        tooltipText: strings.t("settings.palette")
        onClicked: root.cyclePalette(-1)
      }
      PlainText {
        height: Commons.Style.space(26)
        verticalAlignment: Text.AlignVCenter
        font.pixelSize: Commons.Style.space(11)
        color: root.accent
        text: strings.t("settings.palette") + ": " + root.paletteLabel(root.paletteName)
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        text: "▶"
        tooltipText: strings.t("settings.palette")
        onClicked: root.cyclePalette(1)
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.weeklyGoal > 0 : false
        text: strings.t("settings.weeklyGoal") + ": " + (root.service ? root.service.weeklyGoal : 0)
        onClicked: {
          if (!root.service) return
          var goals = [0, 7, 14, 21, 30, 50]
          var idx = Math.max(0, goals.indexOf(root.service.weeklyGoal))
          root.saveSettings({ weeklyGoal: goals[(idx + 1) % goals.length] })
        }
      }
    }

    // Quiet hours and per-kind notification switches
    Flow {
      Layout.fillWidth: true
      spacing: Commons.Style.space(6)

      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.quietHoursEnabled : false
        text: strings.t("settings.quiet")
        onClicked: if (root.service) root.saveSettings({ quietHoursEnabled: !root.service.quietHoursEnabled })
      }
      Ui.TextField {
        id: quietStartInput
        visible: root.service ? root.service.quietHoursEnabled : false
        implicitWidth: Commons.Style.space(84)
        text: root.service ? root.service.quietStart : "22:00"
        placeholderText: strings.t("settings.quietStart")
        onEditingFinished: if (root.service && Model.parseClock(text) >= 0) root.saveSettings({ quietStart: text.trim() })
      }
      Ui.TextField {
        id: quietEndInput
        visible: root.service ? root.service.quietHoursEnabled : false
        implicitWidth: Commons.Style.space(84)
        text: root.service ? root.service.quietEnd : "07:00"
        placeholderText: strings.t("settings.quietEnd")
        onEditingFinished: if (root.service && Model.parseClock(text) >= 0) root.saveSettings({ quietEnd: text.trim() })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.notifyReview : true
        text: strings.t("settings.notifyReview")
        onClicked: if (root.service) root.saveSettings({ notifyReview: !root.service.notifyReview })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.notifyCi : true
        text: strings.t("settings.notifyCi")
        onClicked: if (root.service) root.saveSettings({ notifyCi: !root.service.notifyCi })
      }
      Ui.Button {
        foreground: root.ink; accent: root.accent; bordered: true
        selected: root.service ? root.service.notifyTraffic : true
        text: strings.t("settings.notifyTraffic")
        onClicked: if (root.service) root.saveSettings({ notifyTraffic: !root.service.notifyTraffic })
      }
    }

    PlainText {
      visible: root.service ? root.service.quietHoursEnabled : false
      Layout.fillWidth: true
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
      color: root.muted
      font.pixelSize: Commons.Style.space(10)
      text: strings.t("settings.quietHint")
    }
  }
}
