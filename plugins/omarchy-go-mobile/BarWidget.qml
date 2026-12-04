import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "worldofgeese.go-mobile"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool mobileActive: false
  property bool busy: false
  property bool popupOpen: false
  property real watts: 0
  property int capacity: 0
  property real hours: 0
  property string platformProfile: "balanced"
  property int noTurbo: 0
  property string epp: "balance_performance"
  property string refreshHz: "60"
  property int brightnessPct: 0
  property bool bluetoothBlocked: false

  function close() {
    popupOpen = false
  }

  function refreshStatus() {
    if (!statusProc.running) statusProc.running = true
  }

  function toggleMobile() {
    if (busy || toggleProc.running) return
    busy = true
    toggleProc.running = true
  }

  function applyStatus(raw) {
    var trimmed = String(raw || "").trim()
    if (!trimmed) return
    try {
      var data = JSON.parse(trimmed)
      root.mobileActive = Boolean(data.active)
      root.watts = Number(data.watts) || 0
      root.capacity = Number(data.capacity) || 0
      root.hours = Number(data.hours) || 0
      root.platformProfile = String(data.platform_profile || "unknown").slice(0, 32)
      root.noTurbo = Number(data.no_turbo) ? 1 : 0
      root.epp = String(data.epp || "unknown").slice(0, 32)
      root.refreshHz = String(data.refresh_hz || "0").slice(0, 12)
      root.brightnessPct = Number(data.brightness_pct) || 0
      root.bluetoothBlocked = Boolean(data.bluetooth_blocked)
    } catch (e) {
      // Ignore malformed status output and keep the last valid state.
    }
  }

  Component.onCompleted: refreshStatus()

  onPopupOpenChanged: {
    if (popupOpen) refreshStatus()
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: statusProc
    command: ["omarchy-go-mobile", "status"]
    stdout: StdioCollector {
      onStreamFinished: root.applyStatus(this.text)
    }
  }

  Process {
    id: toggleProc
    command: ["omarchy-go-mobile", "toggle"]
    onExited: {
      root.busy = false
      root.refreshStatus()
    }
  }

  // Poll live power draw only while the details card is open.
  Timer {
    id: liveTimer
    interval: 3000
    repeat: true
    running: root.popupOpen
    onTriggered: root.refreshStatus()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: root.bar && root.bar.vertical ? root.bar.barSize : Style.bar.iconSlot
    fixedHeight: root.bar && root.bar.vertical ? Style.bar.iconSlot : (root.bar ? root.bar.barSize : Style.bar.sizeHorizontal)
    active: root.mobileActive
    dimmed: root.busy
    tooltipText: root.busy
      ? strings.t("tooltipBusy")
      : (root.mobileActive
        ? strings.t("tooltipOn").arg(Commons.I18n.formatNumber(root.watts, 1))
        : strings.t("tooltipOff").arg(Commons.I18n.formatNumber(root.watts, 1)))

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.popupOpen = !root.popupOpen
      } else if (mouseButton === Qt.LeftButton) {
        root.toggleMobile()
      }
    }

    Canvas {
      id: maskCanvas
      readonly property color iconColor: button.active && button.useActiveColor
        ? button.activeColor
        : button.foreground
      readonly property int canvasSize: Math.min(
        Math.round(Style.bar.iconSize * 1.25),
        Math.max(Style.bar.iconSize, button.fixedHeight - 3)
      )
      width: canvasSize
      height: canvasSize
      anchors.centerIn: parent
      scale: button.pressScale
      antialiasing: true
      renderStrategy: Canvas.Cooperative

      onIconColorChanged: requestPaint()
      onWidthChanged: requestPaint()
      onHeightChanged: requestPaint()
      Component.onCompleted: requestPaint()

      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        ctx.clearRect(0, 0, width, height)

        var sx = width / 24.0
        var sy = height / 24.0
        ctx.scale(sx, sy)

        var colorStr = iconColor.toString()
        ctx.strokeStyle = colorStr
        ctx.fillStyle = colorStr
        ctx.lineCap = "round"
        ctx.lineJoin = "round"

        // 90s Knightfall luchador Bane mask: outer cowl outline + center seam.
        ctx.lineWidth = 1.4
        ctx.beginPath()
        ctx.moveTo(3.2, 11.4)
        ctx.quadraticCurveTo(3.0, 2.0, 12.0, 1.6)
        ctx.quadraticCurveTo(21.0, 2.0, 20.8, 11.4)
        ctx.lineTo(19.0, 19.0)
        ctx.quadraticCurveTo(15.8, 22.4, 12.0, 22.4)
        ctx.quadraticCurveTo(8.2, 22.4, 5.0, 19.0)
        ctx.closePath()
        ctx.stroke()

        ctx.lineWidth = 1.3
        ctx.beginPath()
        ctx.moveTo(12.0, 1.6)
        ctx.lineTo(12.0, 4.6)
        ctx.stroke()

        // Bold solid luchador X-marking: large fierce slanted eye frames
        // meeting at the nose bridge + solid triangular lower-face/mouth shield.
        ctx.beginPath()
        ctx.moveTo(3.2, 4.6)
        ctx.lineTo(12.0, 9.2)
        ctx.lineTo(20.8, 4.6)
        ctx.lineTo(20.6, 12.6)
        ctx.lineTo(15.2, 14.4)
        ctx.lineTo(17.2, 20.0)
        ctx.lineTo(14.6, 22.2)
        ctx.lineTo(9.4, 22.2)
        ctx.lineTo(6.8, 20.0)
        ctx.lineTo(8.8, 14.4)
        ctx.lineTo(3.4, 12.6)
        ctx.closePath()
        ctx.fill()

        // Punch out large fierce angled eye lenses inside the white frames.
        ctx.globalCompositeOperation = "destination-out"
        ctx.fillStyle = "#000000"
        ctx.beginPath()
        ctx.moveTo(4.7, 6.8)
        ctx.lineTo(10.6, 10.2)
        ctx.lineTo(9.5, 13.0)
        ctx.lineTo(4.6, 11.2)
        ctx.closePath()
        ctx.moveTo(19.3, 6.8)
        ctx.lineTo(13.4, 10.2)
        ctx.lineTo(14.5, 13.0)
        ctx.lineTo(19.4, 11.2)
        ctx.closePath()
        ctx.fill()

        ctx.globalCompositeOperation = "source-over"
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(290))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(6)

      Row {
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        Text {
          textFormat: Text.PlainText
          text: root.mobileActive ? strings.t("stateOn") : strings.t("stateOff")
          color: root.mobileActive ? Commons.Color.urgent : Commons.Color.popups.text
          opacity: root.mobileActive ? 1.0 : 0.7
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: root.mobileActive
        }
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: root.hours > 0
          ? strings.t("batteryLine")
              .arg(Commons.I18n.formatNumber(root.capacity))
              .arg(Commons.I18n.formatNumber(root.watts, 1))
              .arg(Commons.I18n.formatNumber(root.hours, 1))
          : strings.t("batteryLineNoHours")
              .arg(Commons.I18n.formatNumber(root.capacity))
              .arg(Commons.I18n.formatNumber(root.watts, 1))
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: strings.t("detailProfile")
          .arg(root.platformProfile)
          .arg(root.noTurbo ? strings.t("turboOff") : strings.t("turboOn"))
          .arg(root.epp)
        color: Commons.Color.popups.text
        opacity: 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: strings.t("detailDisplay")
          .arg(root.refreshHz)
          .arg(Commons.I18n.formatNumber(root.brightnessPct))
          .arg(root.bluetoothBlocked ? strings.t("btOff") : strings.t("btOn"))
        color: Commons.Color.popups.text
        opacity: 0.85
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: strings.t("hint")
        color: Commons.Color.popups.text
        opacity: 0.65
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }
}
