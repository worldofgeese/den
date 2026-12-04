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
      width: Style.bar.iconSize
      height: Style.bar.iconSize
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

        // Top harness straps curving over the brow toward the temples.
        ctx.lineWidth = 1.8
        ctx.beginPath()
        ctx.moveTo(4.0, 10.5)
        ctx.quadraticCurveTo(5.0, 3.8, 12.0, 3.2)
        ctx.quadraticCurveTo(19.0, 3.8, 20.0, 10.5)
        ctx.stroke()

        // Center brow-to-nose strap.
        ctx.lineWidth = 1.9
        ctx.beginPath()
        ctx.moveTo(12.0, 3.2)
        ctx.lineTo(12.0, 11.2)
        ctx.stroke()

        // Angled eye-ridge straps separating the brow from the respirator.
        ctx.lineWidth = 1.6
        ctx.beginPath()
        ctx.moveTo(4.2, 10.2)
        ctx.lineTo(9.2, 11.4)
        ctx.lineTo(12.0, 10.4)
        ctx.lineTo(14.8, 11.4)
        ctx.lineTo(19.8, 10.2)
        ctx.stroke()

        // Side cheek intake tubes curving into the lower jaw respirator.
        ctx.lineWidth = 2.0
        ctx.beginPath()
        ctx.moveTo(4.0, 10.5)
        ctx.quadraticCurveTo(3.6, 16.5, 7.6, 20.4)
        ctx.moveTo(20.0, 10.5)
        ctx.quadraticCurveTo(20.4, 16.5, 16.4, 20.4)
        ctx.stroke()

        // Lower jaw respirator frame.
        ctx.lineWidth = 1.7
        ctx.beginPath()
        ctx.moveTo(7.4, 12.4)
        ctx.lineTo(16.6, 12.4)
        ctx.lineTo(15.6, 20.6)
        ctx.quadraticCurveTo(12.0, 22.0, 8.4, 20.6)
        ctx.closePath()
        ctx.stroke()

        // Three crisp vertical respirator grille pipes for small-size legibility.
        ctx.lineWidth = 1.35
        var pipes = [9.4, 12.0, 14.6]
        for (var i = 0; i < pipes.length; i++) {
          ctx.beginPath()
          ctx.moveTo(pipes[i], 12.8)
          ctx.lineTo(pipes[i], 20.4)
          ctx.stroke()
        }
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
