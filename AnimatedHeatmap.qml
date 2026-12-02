import QtQuick
import qs.Commons
import qs.Commons as Commons

// Living animated 53-week GitHub Contribution Heatmap with:
// - Diagonal Bayer wave entrance animation on open / refresh
// - Continuous subtle breathing shimmer on active contribution squares
// - Hover row/col crosshair & neighbor glow ripple + live day badge
Item {
  id: root

  property var graph: null
  property bool active: true
  property color accentColor: Commons.Color.accent
  property color inkColor: Commons.Color.popups.text
  property color mutedColor: Qt.alpha(inkColor, 0.55)
  property var locale: Qt.locale(Commons.I18n.formatLocale)

  property string hoverDate: ""
  property int hoverCount: 0
  property int hoverCol: -1
  property int hoverRow: -1
  property real revealProgress: 1.0
  property real shimmerPhase: 0.0

  readonly property int weekCount: graph && graph.weeks ? graph.weeks.length : 0
  readonly property int gap: width >= 440 ? 2 : 1
  readonly property int monthHeight: Style.space(18)
  readonly property int cell: Math.max(3, Math.min(Style.space(13), Math.floor((width + gap) / Math.max(weekCount, 1)) - gap))
  readonly property int step: cell + gap
  readonly property int plotWidth: Math.max(1, weekCount * step - gap)

  implicitHeight: monthHeight + cell * 7 + gap * 6 + Style.space(4)

  function triggerWave() {
    if (Style.reduceMotion) {
      revealProgress = 1.0
      heatCanvas.requestPaint()
      return
    }
    revealAnim.restart()
  }

  onGraphChanged: triggerWave()
  onActiveChanged: {
    if (active) triggerWave()
  }
  onWidthChanged: heatCanvas.requestPaint()
  onAccentColorChanged: heatCanvas.requestPaint()
  onInkColorChanged: heatCanvas.requestPaint()

  NumberAnimation {
    id: revealAnim
    target: root
    property: "revealProgress"
    from: 0.0
    to: 1.0
    duration: Style.duration(440)
    easing.type: Easing.Bezier
    easing.bezierCurve: Style.easeOut
    onStopped: heatCanvas.requestPaint()
  }

  Timer {
    id: pulseTimer
    interval: 50
    repeat: true
    running: root.active && !Style.reduceMotion && root.weekCount > 0
    onTriggered: {
      root.shimmerPhase = (root.shimmerPhase + 0.032) % 1.0
      heatCanvas.requestPaint()
    }
  }

  onRevealProgressChanged: heatCanvas.requestPaint()

  function monthLabels(weeks) {
    if (!weeks || !weeks.length) return []
    var months = []
    var previous = ""
    for (var w = 0; w < weeks.length; w++) {
      var days = weeks[w]
      for (var d = 0; d < days.length; d++) {
        var m = String(days[d].date || "").slice(0, 7)
        if (!m || m === previous) continue
        previous = m
        months.push({ month: m, column: w })
      }
    }
    var labels = []
    var next = plotWidth
    for (var idx = months.length - 1; idx >= 0; idx--) {
      var entry = months[idx]
      var name = root.locale.standaloneMonthName(Number(entry.month.slice(5)) - 1, Locale.ShortFormat)
      var lw = Math.ceil(monthFont.advanceWidth(name))
      var left = Math.max(0, Math.min(entry.column * step, plotWidth - lw))
      if (labels.length && left + lw + Style.space(4) > next) continue
      labels.push({ month: entry.month, name: name, left: left, width: lw })
      next = left
    }
    return labels
  }

  FontMetrics {
    id: monthFont
    font.family: Style.font.family
    font.pixelSize: Style.space(11)
  }

  Repeater {
    model: root.monthLabels(root.graph ? root.graph.weeks : [])
    Text {
      required property var modelData
      textFormat: Text.PlainText
      x: root.LayoutMirroring.enabled ? root.width - modelData.left - width : modelData.left
      width: modelData.width
      color: root.mutedColor
      font: monthFont.font
      text: modelData.name
    }
  }

  Canvas {
    id: heatCanvas
    x: 0
    y: root.monthHeight
    width: Math.max(1, root.plotWidth)
    height: Math.max(1, root.cell * 7 + root.gap * 6)
    renderTarget: Canvas.Image
    renderStrategy: Canvas.Immediate

    onPaint: {
      var ctx = getContext("2d")
      if (!ctx) return
      ctx.clearRect(0, 0, width, height)
      var weeks = root.graph ? root.graph.weeks : null
      if (!weeks || !weeks.length) return

      var cell = root.cell
      var step = root.step
      var prog = root.revealProgress
      var wavePos = root.shimmerPhase * 1.4 - 0.2
      var acc = root.accentColor
      var ink = root.inkColor
      var hc = root.hoverCol
      var hr = root.hoverRow
      var reduce = Style.reduceMotion
      var radius = cell > 5 ? 2 : 0

      var levelAlpha = [0.12, 0.34, 0.56, 0.78, 1.0]

      for (var w = 0; w < weeks.length; w++) {
        var colDays = weeks[w]
        var cx = root.LayoutMirroring.enabled ? (weeks.length - 1 - w) * step : w * step
        for (var d = 0; d < colDays.length; d++) {
          var day = colDays[d]
          var row = day.row
          var cy = row * step
          var lvl = Math.max(0, Math.min(4, Number(day.level) || 0))

          // Staggered diagonal wave entrance
          var trigger = (w / Math.max(1, weeks.length)) * 0.72 + (row / 7) * 0.22
          var local = reduce ? 1.0 : Math.max(0, Math.min(1, (prog - trigger) / 0.26))
          if (local <= 0.01) continue

          var alpha = levelAlpha[lvl] * local
          var drawSize = cell * (0.55 + 0.45 * local)

          // Living diagonal shimmer wave across active squares
          var boost = 0
          if (!reduce && lvl > 0) {
            var diag = (w / Math.max(1, weeks.length)) * 0.8 + (row / 7) * 0.2
            var dist = Math.abs(diag - wavePos)
            if (dist < 0.12) boost = (1 - dist / 0.12) * 0.24
            var pulse = 0.5 + 0.5 * Math.sin(root.shimmerPhase * Math.PI * 2 + w * 0.35 + row * 0.7)
            alpha = Math.min(1.0, alpha + pulse * 0.09 + boost)
          }

          // Interactive hover halo + crosshair highlight
          var isHover = (hc === w && hr === row)
          var neighbor = false
          if (hc >= 0 && hr >= 0 && !isHover) {
            var md = Math.abs(hc - w) + Math.abs(hr - row)
            if (md <= 2) {
              alpha = Math.min(1.0, alpha + (3 - md) * 0.12)
              neighbor = true
            } else if (hc === w || hr === row) {
              alpha = Math.min(1.0, alpha + 0.08)
            }
          }

          var base = lvl > 0 ? acc : ink
          ctx.fillStyle = Qt.rgba(base.r, base.g, base.b, isHover ? 1.0 : alpha)

          var ox = cx + (cell - drawSize) * 0.5
          var oy = cy + (cell - drawSize) * 0.5
          if (radius > 0) {
            ctx.beginPath()
            ctx.roundedRect(ox, oy, drawSize, drawSize, radius, radius)
            ctx.fill()
          } else {
            ctx.fillRect(ox, oy, drawSize, drawSize)
          }

          if (isHover || neighbor) {
            ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, isHover ? 0.95 : 0.38)
            ctx.lineWidth = isHover ? 1.5 : 1
            ctx.strokeRect(ox + 0.5, oy + 0.5, Math.max(1, drawSize - 1), Math.max(1, drawSize - 1))
          }
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onPositionChanged: function(mouse) {
        var weeks = root.graph ? root.graph.weeks : null
        if (!weeks || !weeks.length) return
        var col = Math.floor(mouse.x / root.step)
        var row = Math.floor(mouse.y / root.step)
        if (root.LayoutMirroring.enabled) col = weeks.length - 1 - col
        if (col >= 0 && col < weeks.length && row >= 0 && row < 7) {
          var days = weeks[col]
          var found = null
          for (var i = 0; i < days.length; i++) {
            if (days[i].row === row) { found = days[i]; break }
          }
          if (found) {
            root.hoverCol = col
            root.hoverRow = row
            root.hoverDate = found.date
            root.hoverCount = found.count
            heatCanvas.requestPaint()
            return
          }
        }
        root.hoverCol = -1
        root.hoverRow = -1
        root.hoverDate = ""
        heatCanvas.requestPaint()
      }
      onExited: {
        root.hoverCol = -1
        root.hoverRow = -1
        root.hoverDate = ""
        heatCanvas.requestPaint()
      }
    }
  }
}
