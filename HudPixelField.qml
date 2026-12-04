import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "PixelFieldModel.js" as Model

// Ultra-lightweight LinuxFruitSalad-HAZK animated Bayer-dithered HUD backdrop
// with drifting orbs, pointer glow, click/event shockwaves, and etched pixel wordmark.
Item {
  id: root

  property bool active: false
  property bool showWordmark: true
  property real pointerX: -10000
  property real pointerY: -10000
  property bool pointerInside: false

  readonly property string stateHome: Quickshell.env("HOME") + "/.local/state"
  property string themeName: ""
  // Explicit palette override from HUD settings; empty follows the Omarchy theme.
  property string paletteName: ""
  property var paletteData: Model.resolvePalette(
    paletteName || themeName,
    Commons.Color.background,
    Commons.Color.accent,
    Commons.Color.foreground,
    Commons.Color.urgent
  )

  readonly property var valueNoise: Model.buildValueNoise(Model.VALUE_SEED)
  readonly property var hashNoise: Model.buildHashNoise(Model.HASH_SEED)
  readonly property var sinLut: Model.buildSinLut()
  readonly property var rippleBitmap: Model.buildRippleBitmap()
  readonly property var wordmarkPixels: Model.buildWordmarkPixels(hashNoise)

  property real cellSize: 8
  property int gridCols: 1
  property int gridRows: 1

  property var cellThreshold: null
  property var cellSparklePhase: null
  property var cellVig: null
  property var cellCx: null
  property var cellCy: null
  property var cellU1: null
  property var cellU2: null
  property var cellV1: null
  property var cellV2: null
  property var vigIdx: null
  property var vigRow: null
  property var vigCol: null
  property var gridOut: null

  property real orbX: -10000
  property real orbY: -10000
  property real orbStrength: 0
  property double orbBornMs: 0
  property var ripples: []

  property int etchModeIndex: 0
  property string etchMode: "laseretch"
  property double etchStartMs: 0
  property double startTimeMs: Date.now()
  property double renderElapsedMs: 0

  readonly property var rplX: new Float32Array(8)
  readonly property var rplY: new Float32Array(8)
  readonly property var rplCellPx: new Float32Array(8)
  readonly property var rplAmp: new Float32Array(8)
  readonly property var rplError: new Uint8Array(8)

  property int frameRippleCount: 0
  property double frameTSec: 0
  property bool frameBusy: false

  clip: true

  FileView {
    path: root.stateHome + "/omarchy/current/theme.name"
    watchChanges: true
    printErrors: false
    onLoaded: root.themeName = String(text() || "").trim()
    onFileChanged: reload()
    onLoadFailed: root.themeName = ""
  }

  function refreshPalette() {
    root.paletteData = Model.resolvePalette(
      paletteName || themeName,
      Commons.Color.background,
      Commons.Color.accent,
      Commons.Color.foreground,
      Commons.Color.urgent
    )
    if (fieldCanvas.available) fieldCanvas.requestPaint()
    if (wordmarkCanvas.available && root.showWordmark) wordmarkCanvas.requestPaint()
  }

  onThemeNameChanged: refreshPalette()
  onPaletteNameChanged: refreshPalette()
  Connections {
    target: Commons.Color
    function onBackgroundChanged() { root.refreshPalette() }
    function onAccentChanged() { root.refreshPalette() }
    function onForegroundChanged() { root.refreshPalette() }
    function onUrgentChanged() { root.refreshPalette() }
  }

  function triggerEtch() {
    var modes = Model.ETCH_MODES
    etchModeIndex = (etchModeIndex + 1) % modes.length
    etchMode = modes[etchModeIndex]
    etchStartMs = Date.now()
    frameBusy = true
    if (wordmarkCanvas.available && showWordmark) wordmarkCanvas.requestPaint()
  }

  function triggerRipple(px, py, isError) {
    if (Style.reduceMotion || width < 10 || height < 10) return
    var next = ripples.slice(-6)
    next.push({
      x: isFinite(px) ? px : width * 0.5,
      y: isFinite(py) ? py : height * 0.15,
      startMs: Date.now(),
      isError: !!isError
    })
    ripples = next
    frameBusy = true
  }

  function triggerPulse(isError) {
    triggerRipple(width * (0.2 + Math.random() * 0.6), height * (0.1 + Math.random() * 0.35), isError)
  }

  function rebuildGrid() {
    if (width < 4 || height < 4) return
    var L = 8
    var cols = Math.max(1, Math.ceil(width / L))
    var rows = Math.max(1, Math.ceil(height / L))
    var total = cols * rows

    cellSize = L
    gridCols = cols
    gridRows = rows

    var thresh = new Float32Array(total)
    var sparklePhase = new Uint8Array(total)
    var vig = new Float32Array(total)
    var cxArr = new Float32Array(cols)
    var cyArr = new Float32Array(rows)
    var u1Arr = new Float32Array(cols)
    var u2Arr = new Float32Array(cols)
    var v1Arr = new Float32Array(rows)
    var v2Arr = new Float32Array(rows)

    var invScale = 1 / Model.NOISE_SCALE
    for (var ci = 0; ci < cols; ci++) {
      cxArr[ci] = (ci + 0.5) * L
      u1Arr[ci] = ci * invScale + 1024
      u2Arr[ci] = ci * invScale * 0.55 + 1024
    }
    for (var ri = 0; ri < rows; ri++) {
      cyArr[ri] = (ri + 0.5) * L
      v1Arr[ri] = ri * invScale + 1024
      v2Arr[ri] = ri * invScale * 0.55 + 1024
    }

    var bayer = Model.BAYER_8X8
    var hNoise = root.hashNoise
    var vIdxList = []
    var vRowList = []
    var vColList = []
    var halfW = width * 0.5
    var halfH = height * 0.5
    var maxDiag = Math.sqrt(halfW * halfW + halfH * halfH) || 1

    for (var r = 0; r < rows; r++) {
      var dy = cyArr[r] - halfH
      var topEdge = 1 - Math.min(1, cyArr[r] / Math.max(80, height * 0.28))
      for (var c = 0; c < cols; c++) {
        var idx = r * cols + c
        var dx = cxArr[c] - halfW
        var radial = Math.sqrt(dx * dx + dy * dy) / maxDiag
        var edgeWeight = Math.max(topEdge * 0.42, Math.max(0, radial - 0.52) * 0.72)
        vig[idx] = edgeWeight
        thresh[idx] = bayer[((r & 7) << 3) + (c & 7)] / 64 * 0.8 + 0.1
        sparklePhase[idx] = Math.floor(hNoise[(r * 131 + c * 59) & 4095] * 256)
        if (edgeWeight > 0.01) {
          vIdxList.push(idx)
          vRowList.push(r)
          vColList.push(c)
        }
      }
    }

    cellThreshold = thresh
    cellSparklePhase = sparklePhase
    cellVig = vig
    cellCx = cxArr
    cellCy = cyArr
    cellU1 = u1Arr
    cellU2 = u2Arr
    cellV1 = v1Arr
    cellV2 = v2Arr
    vigIdx = new Int32Array(vIdxList)
    vigRow = new Int32Array(vRowList)
    vigCol = new Int32Array(vColList)
    gridOut = new Uint8Array(total)

    if (fieldCanvas.available) fieldCanvas.requestPaint()
  }

  onWidthChanged: rebuildGrid()
  onHeightChanged: rebuildGrid()
  onActiveChanged: {
    if (active) {
      startTimeMs = Date.now()
      etchStartMs = Date.now()
      orbBornMs = Date.now()
      if (!gridOut) rebuildGrid()
      requestRender(0, Date.now())
    }
  }

  function requestRender(elapsedMs, nowMs) {
    var now = nowMs || Date.now()
    renderElapsedMs = elapsedMs
    frameTSec = elapsedMs / 1000

    // Drift orb in smooth Lissajous loop
    var t = frameTSec
    orbX = width * (0.5 + 0.38 * Math.sin(t * 0.55))
    orbY = height * (0.18 + 0.14 * Math.cos(t * 0.85))
    orbStrength = 0.58 + 0.16 * Math.sin(t * 1.3)

    // Update active ripples
    var activeRipples = []
    var rCount = 0
    for (var i = 0; i < ripples.length && rCount < 8; i++) {
      var rp = ripples[i]
      var age = (now - rp.startMs) / 1000
      if (age < 0.72) {
        activeRipples.push(rp)
        rplX[rCount] = rp.x
        rplY[rCount] = rp.y
        rplCellPx[rCount] = 8 + age * 34
        rplAmp[rCount] = (1 - age / 0.72) * 0.85
        rplError[rCount] = rp.isError ? 1 : 0
        rCount++
      }
    }
    if (activeRipples.length !== ripples.length) ripples = activeRipples
    frameRippleCount = rCount

    var etching = (now - etchStartMs) < ((Model.ETCH_DURATION_SEC + Model.ETCH_SETTLE_SEC) * 1000 + 80)
    frameBusy = etching || rCount > 0 || pointerInside

    if (fieldCanvas.available && gridOut) fieldCanvas.requestPaint()
    if (showWordmark && wordmarkCanvas.available) {
      var shimmerPhase = (frameTSec % Model.SHIMMER_PERIOD_SEC) / Model.SHIMMER_PERIOD_SEC
      if (etching || shimmerPhase < 0.25 || rCount > 0) wordmarkCanvas.requestPaint()
    }
  }

  // 1px-per-cell Bayer-dithered background field
  Canvas {
    id: fieldCanvas
    anchors.fill: parent
    width: Math.max(1, root.gridCols)
    height: Math.max(1, root.gridRows)
    smooth: false
    antialiasing: false
    renderTarget: Canvas.Image
    renderStrategy: Canvas.Immediate
    opacity: 0.75

    transform: Scale {
      origin.x: 0
      origin.y: 0
      xScale: root.cellSize
      yScale: root.cellSize
    }

    onPaint: {
      if (!root.gridOut || width < 1 || height < 1) return
      var ctx = getContext("2d")
      if (!ctx) return
      ctx.clearRect(0, 0, width, height)

      var cols = root.gridCols
      var rows = root.gridRows
      var out = root.gridOut
      out.fill(0)

      var L = root.cellSize
      var thresh = root.cellThreshold
      var vig = root.cellVig
      var spPhase = root.cellSparklePhase
      var cxArr = root.cellCx
      var cyArr = root.cellCy
      var u1Arr = root.cellU1
      var u2Arr = root.cellU2
      var v1Arr = root.cellV1
      var v2Arr = root.cellV2
      var vNoise = root.valueNoise
      var sLut = root.sinLut
      var sLutMask = Model.SIN_LUT_SIZE - 1
      var cssTable = root.paletteData.css
      var tSec = Style.reduceMotion ? 0 : root.frameTSec

      // Pass 1: sparse outer-vignette & top header shimmer
      var vIdx = root.vigIdx
      var vR = root.vigRow
      var vC = root.vigCol
      if (vIdx) {
        var drift1 = tSec * 0.22
        var drift2 = tSec * 0.16
        for (var vi = 0; vi < vIdx.length; vi++) {
          var idx = vIdx[vi]
          var r = vR[vi]
          var c = vC[vi]
          var n1 = Model.sampleValueNoise(vNoise, u1Arr[c] + drift1, v1Arr[r] + drift1 * 0.6)
          var n2 = Model.sampleValueNoise(vNoise, u2Arr[c] - drift2, v2Arr[r] + drift2 * 0.8)
          var sp = sLut[(spPhase[idx] + Math.floor(tSec * 14)) & sLutMask] * 0.18
          var val = (n1 * 0.6 + n2 * 0.4) * vig[idx] + sp * vig[idx]
          if (val > thresh[idx]) {
            out[idx] = val > 0.56 ? 3 : (val > 0.34 ? 2 : 1)
          }
        }
      }

      // Pass 2: ambient drifting orb + interactive pointer glow
      var lights = [
        { x: root.orbX, y: root.orbY, s: root.orbStrength, r: L * 12 }
      ]
      if (root.pointerInside) {
        lights.push({ x: root.pointerX, y: root.pointerY, s: 0.72, r: L * 11 })
      }

      for (var li = 0; li < lights.length; li++) {
        var lt = lights[li]
        var ors = lt.r * lt.r
        var minC = Math.max(0, Math.floor((lt.x - lt.r) / L))
        var maxC = Math.min(cols - 1, Math.ceil((lt.x + lt.r) / L))
        var minR = Math.max(0, Math.floor((lt.y - lt.r) / L))
        var maxR = Math.min(rows - 1, Math.ceil((lt.y + lt.r) / L))
        for (var rr = minR; rr <= maxR; rr++) {
          var dy = cyArr[rr] - lt.y
          var dySq = dy * dy
          var rBase = rr * cols
          for (var cc = minC; cc <= maxC; cc++) {
            var dx = cxArr[cc] - lt.x
            var dSq = dx * dx + dySq
            if (dSq >= ors) continue
            var pIdx = rBase + cc
            var lf = 1 - dSq / ors
            var lstr = lf * lf * lt.s
            if (lstr * 0.68 > thresh[pIdx]) {
              var role = lstr > 0.42 ? 3 : (lstr > 0.16 ? 2 : 1)
              if (role > out[pIdx]) out[pIdx] = role
            }
          }
        }
      }

      // Pass 3: 15x15 pixel-ring shockwave ripples
      var rCount = root.frameRippleCount
      var rX = root.rplX
      var rY = root.rplY
      var rPx = root.rplCellPx
      var rAmp = root.rplAmp
      var rErr = root.rplError
      var rBitmap = root.rippleBitmap
      var rSize = Model.RIPPLE_SIZE
      var rHalf = rSize * 0.5
      for (var rpi = 0; rpi < rCount; rpi++) {
        var rx0 = rX[rpi], ry0 = rY[rpi], rpx = rPx[rpi], ramp = rAmp[rpi], rerr = rErr[rpi] === 1
        var halfPx = rHalf * rpx
        var rMinC = Math.max(0, Math.floor((rx0 - halfPx) / L))
        var rMaxC = Math.min(cols - 1, Math.ceil((rx0 + halfPx) / L))
        var rMinR = Math.max(0, Math.floor((ry0 - halfPx) / L))
        var rMaxR = Math.min(rows - 1, Math.ceil((ry0 + halfPx) / L))
        for (var rrr = rMinR; rrr <= rMaxR; rrr++) {
          var bmY = Math.floor((cyArr[rrr] - ry0) / rpx + rHalf)
          if (bmY < 0 || bmY >= rSize) continue
          var bmRow = bmY * rSize
          var rrBase = rrr * cols
          for (var ccc = rMinC; ccc <= rMaxC; ccc++) {
            var bmX = Math.floor((cxArr[ccc] - rx0) / rpx + rHalf)
            if (bmX < 0 || bmX >= rSize || rBitmap[bmRow + bmX] !== 1) continue
            var qIdx = rrBase + ccc
            if (ramp * 1.15 > thresh[qIdx] || out[qIdx] > 0) {
              var rRole = (rerr && ramp > 0.18) ? 6 : (ramp > 0.42 ? 4 : (ramp > 0.16 ? 3 : 2))
              if (rRole > out[qIdx]) out[qIdx] = rRole
            }
          }
        }
      }

      // Pass 4: horizontal run-length emission
      var lastFill = ""
      for (var rowOut = 0; rowOut < rows; rowOut++) {
        var rowOff = rowOut * cols
        var colCur = 0
        while (colCur < cols) {
          var palId = out[rowOff + colCur]
          if (palId === 0) { colCur++; continue }
          var runEnd = colCur + 1
          while (runEnd < cols && out[rowOff + runEnd] === palId) runEnd++
          var css = cssTable[palId]
          if (css !== lastFill) { ctx.fillStyle = css; lastFill = css }
          ctx.fillRect(colCur, rowOut, runEnd - colCur, 1)
          colCur = runEnd
        }
      }
    }
  }

  // Etched pixel wordmark badge ("OMX·GITHUD") for header branding
  Canvas {
    id: wordmarkCanvas
    visible: root.showWordmark
    x: Style.space(6)
    y: Style.space(6)
    width: Model.WORDMARK_WIDTH * Model.WORDMARK_SUBCELL
    height: Model.WORDMARK_HEIGHT * Model.WORDMARK_SUBCELL
    smooth: false
    antialiasing: false
    renderTarget: Canvas.Image
    renderStrategy: Canvas.Immediate
    opacity: 0.92

    transform: Scale {
      origin.x: 0
      origin.y: 0
      xScale: 0.72
      yScale: 0.72
    }

    onPaint: {
      if (!root.showWordmark) return
      var ctx = getContext("2d")
      if (!ctx) return
      ctx.clearRect(0, 0, width, height)

      var S = Model.WORDMARK_SUBCELL
      var pixels = root.wordmarkPixels
      var cssTable = root.paletteData.solidCss
      var sLut = root.sinLut
      var sLutMask = Model.SIN_LUT_SIZE - 1
      var reduce = Style.reduceMotion
      var tSec = reduce ? 0 : root.frameTSec
      var nowMs = Date.now()

      var etchElapsed = reduce ? 10 : Math.max(0, (nowMs - root.etchStartMs) / 1000)
      var etchProg = Math.min(1, etchElapsed / Model.ETCH_DURATION_SEC)
      var settleProg = etchElapsed > Model.ETCH_DURATION_SEC
        ? Math.min(1, (etchElapsed - Model.ETCH_DURATION_SEC) / Model.ETCH_SETTLE_SEC)
        : 0
      var etching = !reduce && settleProg < 1
      var mode = root.etchMode
      var wmW = Model.WORDMARK_WIDTH
      var wmH = Model.WORDMARK_HEIGHT

      var shimmerPhase = (tSec % Model.SHIMMER_PERIOD_SEC) / Model.SHIMMER_PERIOD_SEC
      var shimmerActive = !reduce && !etching && shimmerPhase < 0.24
      var shimmerPos = shimmerActive ? (shimmerPhase / 0.24) * 1.4 - 0.2 : -10

      var lastFill = ""
      for (var i = 0; i < pixels.length; i++) {
        var pt = pixels[i]
        var col = pt.col
        var row = pt.row
        var x0 = col * S
        var y0 = row * S
        var boost = 0

        if (shimmerActive) {
          var diag = (col / wmW) * 0.78 + (row / wmH) * 0.22
          var dShim = Math.abs(diag - shimmerPos)
          if (dShim < 0.16) boost = (1 - dShim / 0.16) * 0.65
        }
        if (!reduce && !etching && boost < 0.12) {
          var twIdx = (Math.floor(tSec * 20 + pt.hash * 256)) & sLutMask
          if (sLut[twIdx] > 0.96) boost = 0.2
        }

        var finalRole = boost > 0.45 ? 5 : (boost > 0.14 ? 4 : pt.role)
        if (!etching) {
          var baseCss = cssTable[finalRole]
          if (baseCss !== lastFill) { ctx.fillStyle = baseCss; lastFill = baseCss }
          ctx.fillRect(x0, y0, S, S)
          continue
        }

        var cellTrigger = 0
        if (mode === "laseretch") cellTrigger = (col / wmW) * 0.72 + (row / wmH) * 0.14 + pt.hash * 0.08
        else if (mode === "beams") cellTrigger = (col / wmW) * 0.55 + (0.5 + 0.5 * Math.sin((row / wmH) * Math.PI * 2)) * 0.25 + pt.hash * 0.12
        else if (mode === "decrypt") cellTrigger = pt.hash * 0.65 + (col / wmW) * 0.2
        else if (mode === "middleout") cellTrigger = Math.abs(col / wmW - 0.5) * 1.45 + pt.hash * 0.18
        else cellTrigger = ((col / wmW) * 0.6 + (row / wmH) * 0.4) * 0.85 + pt.hash * 0.08

        var localT = (etchProg - cellTrigger * 0.78) / 0.28
        if (localT <= 0) {
          if (mode === "decrypt" && etchProg > 0.05) {
            var dCss = cssTable[1]
            if (dCss !== lastFill) { ctx.fillStyle = dCss; lastFill = dCss }
            ctx.fillRect(x0 + 1, y0 + 1, 1, 1)
          }
          continue
        }
        if (localT >= 1.0) {
          var sRole = (localT < 1.35 && settleProg < 0.7) ? 5 : finalRole
          var sCss = cssTable[sRole]
          if (sCss !== lastFill) { ctx.fillStyle = sCss; lastFill = sCss }
          ctx.fillRect(x0, y0, S, S)
          continue
        }
        var headRole = localT > 0.65 ? 5 : (localT > 0.3 ? 4 : 3)
        var hCss = cssTable[headRole]
        if (hCss !== lastFill) { ctx.fillStyle = hCss; lastFill = hCss }
        ctx.fillRect(x0, y0 + 1, S, Math.max(1, Math.round(localT * S)))
      }
    }
  }

  Timer {
    id: animTimer
    interval: root.frameBusy ? Model.FRAME_INTERVAL_ACTIVE_MS : Model.FRAME_INTERVAL_IDLE_MS
    repeat: true
    running: root.active && !Style.reduceMotion
    onTriggered: {
      var now = Date.now()
      root.requestRender(now - root.startTimeMs, now)
    }
  }
}
