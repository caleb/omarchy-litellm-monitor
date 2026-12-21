import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "LiteLLM.js" as Api

// Bar widget: today's spend (or tokens) in the bar, popup card with
// daily/weekly/monthly totals, per-model breakdown, and settings.
Panel {
  id: root

  moduleName: "io.github.caleb.litellm-usage"
  ipcTarget: moduleName

  readonly property var svc: bar && bar.shell && moduleName
    ? bar.shell.serviceFor(moduleName) : null
  readonly property color foreground: bar ? bar.barForeground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property int listPeriod: 2
  property bool editing: false
  property string pickedLabel: "spend"

  function metricsOf(p) {
    if (!svc) return null
    return p === 0 ? svc.today : (p === 1 ? svc.week : svc.month)
  }

  function metricsText(m) {
    if (!m) return strings.t("panel.noData")
    return Api.fmtMoney(m.spend)
      + " · " + strings.tn("panel.tokens", m.total)
        .arg(Commons.I18n.formatNumber(m.total))
      + " · " + strings.tn("panel.requests", m.requests)
        .arg(Commons.I18n.formatNumber(m.requests))
  }

  function tooltipText() {
    if (!svc) return strings.t("panel.noService")
    if (!svc.configured) return strings.t("panel.clickSetup")
    var lines = ["LiteLLM"]
    lines.push(strings.t("panel.today") + ": " + metricsText(svc.today))
    lines.push(strings.t("panel.week") + ": " + metricsText(svc.week))
    lines.push(strings.t("panel.month") + ": " + metricsText(svc.month))
    return lines.join("\n")
  }

  function startEditing() {
    pickedLabel = svc ? svc.barLabel : "spend"
    urlField.text = svc ? svc.baseUrl : ""
    keyField.text = svc ? svc.apiKey : ""
    userField.text = svc ? svc.userId : ""
    editing = true
  }

  function save() {
    if (!svc) return
    if (svc.saveConfig({
      baseUrl: urlField.text,
      apiKey: keyField.text,
      userId: userField.text,
      barLabel: pickedLabel
    })) {
      editing = false
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onSvcChanged: configureService()
  onSettingsChanged: configureService()
  Component.onCompleted: configureService()
  onOpenedChanged: if (opened && svc && svc.configured && Date.now() - svc.lastFetchMs > 60000) {
    svc.refresh()
  }

  function configureService() {
    if (svc) svc.setRefreshInterval(root.setting("refreshIntervalSec", 300))
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.svc ? root.svc.labelText() : "\u2699"
    foreground: root.foreground
    active: root.svc ? !!root.svc.lastError : false
    tooltipText: root.tooltipText()
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(content.implicitHeight,
      Style.space(560))

    ColumnLayout {
      id: content
      width: parent.width
      spacing: Style.space(10)

      // ---------- Header ----------
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "LiteLLM"
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          color: root.foreground
        }
        Item { Layout.fillWidth: true }
        Button {
          iconText: "\u{F004E}" // nf-refresh
          tooltipText: strings.t("panel.refresh")
          foreground: root.foreground
          onClicked: if (root.svc) root.svc.refresh()
        }
        Button {
          iconText: "\u{F02F0}" // nf-cog
          tooltipText: strings.t("panel.settings")
          foreground: root.foreground
          active: root.editing
          onClicked: {
            if (root.editing) root.editing = false
            else root.startEditing()
          }
        }
      }

      Text {
        visible: !!root.svc && !!root.svc.lastError && !root.editing
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: root.svc ? String(root.svc.lastError) : ""
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        color: root.urgent
        wrapMode: Text.WordWrap
      }

      // ---------- Summary ----------
      PanelSeparator { visible: root.svc ? root.svc.configured : false }
      PanelSectionHeader {
        visible: root.svc ? root.svc.configured : false
        text: strings.t("panel.summary")
        foreground: root.foreground
        fontFamily: root.fontFamily
      }
      RowLayout {
        visible: root.svc ? root.svc.configured : false
        Layout.fillWidth: true
        spacing: Style.space(6)
        Repeater {
          model: [strings.t("panel.today"), strings.t("panel.week"),
            strings.t("panel.month")]
          delegate: ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)
            Text {
              textFormat: Text.PlainText
              text: modelData
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: Qt.darker(root.foreground, 1.5)
            }
            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: {
                var m = root.metricsOf(index)
                return m ? Api.fmtMoney(m.spend) : "\u2014"
              }
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              color: root.foreground
            }
            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: {
                var m = root.metricsOf(index)
                return m ? Api.fmtCompact(m.total) + " tok" : ""
              }
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: Qt.darker(root.foreground, 1.5)
            }
          }
        }
      }

      // ---------- Models ----------
      PanelSeparator { visible: root.svc ? root.svc.configured : false }
      RowLayout {
        visible: root.svc ? root.svc.configured : false
        Layout.fillWidth: true
        spacing: Style.space(6)
        PanelSectionHeader {
          text: strings.t("panel.models")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        Item { Layout.fillWidth: true }
        Repeater {
          model: [strings.t("panel.today"), strings.t("panel.week"),
            strings.t("panel.month")]
          delegate: Button {
            text: modelData
            foreground: root.foreground
            selected: root.listPeriod === index
            onClicked: root.listPeriod = index
          }
        }
      }
      ColumnLayout {
        visible: root.svc ? root.svc.configured : false
        Layout.fillWidth: true
        spacing: Style.space(3)

        Text {
          visible: root.modelRows().length === 0
          textFormat: Text.PlainText
          text: strings.t("panel.noData")
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          color: Qt.darker(root.foreground, 1.5)
        }
        Repeater {
          model: root.modelRows()
          delegate: RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)
            Text {
              Layout.fillWidth: true
              Layout.maximumWidth: Style.space(150)
              textFormat: Text.PlainText
              text: modelData.name
              elide: Text.ElideMiddle
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              color: root.foreground
            }
            Text {
              textFormat: Text.PlainText
              text: Api.fmtMoney(modelData.spend)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              color: root.foreground
            }
            Text {
              Layout.preferredWidth: Style.space(70)
              textFormat: Text.PlainText
              text: Api.fmtCompact(modelData.total)
              horizontalAlignment: Text.AlignRight
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: Qt.darker(root.foreground, 1.5)
            }
            Text {
              Layout.preferredWidth: Style.space(95)
              textFormat: Text.PlainText
              text: root.priceText(modelData.name)
              horizontalAlignment: Text.AlignRight
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: Qt.darker(root.foreground, 1.7)
            }
          }
        }
      }

      // ---------- Settings ----------
      PanelSeparator {
        visible: root.editing
          || (root.svc ? root.svc.ready && !root.svc.configured : false)
      }
      ColumnLayout {
        visible: root.editing
          || (root.svc ? root.svc.ready && !root.svc.configured : false)
        Layout.fillWidth: true
        spacing: Style.space(6)

        PanelSectionHeader {
          text: strings.t("panel.settings")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Text {
          visible: root.svc && root.svc.ready && !root.svc.configured
            && !root.editing
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: strings.t("panel.setupHint")
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          color: Qt.darker(root.foreground, 1.4)
          wrapMode: Text.WordWrap
        }

        TextField {
          id: urlField
          Layout.fillWidth: true
          placeholderText: "https://gateway.example.com"
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          foreground: root.foreground
        }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          TextField {
            id: keyField
            Layout.fillWidth: true
            placeholderText: strings.t("panel.apiKey")
            password: !revealed
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            foreground: root.foreground
          }
          Button {
            iconText: keyField.password ? "\u{F0208}" : "\u{F0209}"
            tooltipText: strings.t("panel.reveal")
            foreground: root.foreground
            onClicked: keyField.revealed = !keyField.revealed
          }
        }
        TextField {
          id: userField
          Layout.fillWidth: true
          placeholderText: strings.t("panel.userId")
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          foreground: root.foreground
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          Text {
            textFormat: Text.PlainText
            text: strings.t("panel.barLabel")
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            color: root.foreground
          }
          Item { Layout.fillWidth: true }
          Repeater {
            model: [["spend", strings.t("panel.labelSpend")],
              ["tokens", strings.t("panel.labelTokens")],
              ["both", strings.t("panel.labelBoth")]]
            delegate: Button {
              text: modelData[1]
              foreground: root.foreground
              selected: root.pickedLabel === modelData[0]
              onClicked: root.pickedLabel = modelData[0]
            }
          }
        }

        Text {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: strings.t("panel.storedAt").arg(root.configPathHint())
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          color: Qt.darker(root.foreground, 1.7)
          wrapMode: Text.WordWrap
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          Text {
            visible: root.svc ? !!root.svc.lastError && root.editing : false
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.svc ? String(root.svc.lastError) : ""
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            color: root.urgent
            wrapMode: Text.WordWrap
          }
          Item { Layout.fillWidth: true }
          Button {
            text: strings.t("panel.cancel")
            foreground: root.foreground
            onClicked: root.editing = false
          }
          Button {
            text: strings.t("panel.save")
            foreground: root.foreground
            active: true
            onClicked: root.save()
          }
        }
      }

      Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignRight
        text: root.statusLine()
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        color: Qt.darker(root.foreground, 1.7)
      }
    }
  }

  function configPathHint() {
    return "$XDG_CONFIG_HOME/io.github.caleb.litellm-usage/config.json"
  }

  function statusLine() {
    if (!svc) return strings.t("panel.noService")
    if (svc.fetching) return strings.t("panel.fetching")
    if (svc.lastFetch) return strings.t("panel.updated").arg(svc.lastFetch)
    return strings.t("panel.never")
  }

  function modelRows() {
    var m = metricsOf(listPeriod)
    return m && m.modelList ? m.modelList.slice(0, 8) : []
  }

  function priceText(name) {
    if (!svc || !svc.pricing || !svc.pricing[name]) return "\u2014"
    var p = svc.pricing[name]
    return Api.fmtPrice(p.inPerMtok) + " / " + Api.fmtPrice(p.outPerMtok)
  }
}
