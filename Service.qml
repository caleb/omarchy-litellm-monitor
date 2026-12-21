import QtQuick
import Quickshell
import Quickshell.Io
import "LiteLLM.js" as Api

// LiteLLM gateway usage service: config at
// $XDG_CONFIG_HOME/io.github.caleb.litellm-usage/config.json (0600),
// /user/daily/activity polling, /v2/model/info pricing.
QtObject {
  id: root

  // Published state (widgets read these).
  property bool ready: false
  property bool configured: false
  property bool fetching: false
  property string lastError: ""
  property string lastFetch: ""
  property real lastFetchMs: 0
  property string barLabel: "spend"
  property var today: null
  property var week: null
  property var month: null
  property var pricing: ({})

  property int refreshIntervalSec: 300
  property string baseUrl: ""
  property string apiKey: ""
  property string userId: ""

  readonly property string configDir:
    (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
    + "/io.github.caleb.litellm-usage"
  readonly property string configPath: configDir + "/config.json"

  property int _generation: 0

  function cfg() {
    return { baseUrl: root.baseUrl, userId: root.userId }
  }

  function labelText() {
    if (!root.configured) return "\u{F02E2}" // gear: open settings
    if (root.lastError) return "\u26A0"
    if (!root.today) return Api.fmtCompact(0)
    return Api.barLabel(root.barLabel, root.today)
  }

  function setRefreshInterval(seconds) {
    var v = parseInt(String(seconds), 10)
    if (!isFinite(v)) v = 300
    root.refreshIntervalSec = Math.max(60, Math.min(3600, v))
  }

  function saveConfig(raw) {
    var res = Api.validateConfig(raw)
    if (!res.ok) {
      root.lastError = res.error
      return false
    }
    root.lastError = ""
    root.baseUrl = res.config.baseUrl
    root.apiKey = res.config.apiKey
    root.userId = res.config.userId
    root.barLabel = res.config.barLabel
    root.configured = true
    root.ready = true
    persist()
    refresh()
    return true
  }

  function persist() {
    root._pendingJson = JSON.stringify({
      baseUrl: root.baseUrl,
      apiKey: root.apiKey,
      userId: root.userId,
      barLabel: root.barLabel
    }) + "\n"
    saveProc.running = true
  }

  function parseConfig(text) {
    var raw
    try {
      raw = JSON.parse(String(text))
    } catch (e) {
      root.ready = true
      return
    }
    var res = Api.validateConfig(raw)
    if (res.ok) {
      root.baseUrl = res.config.baseUrl
      root.apiKey = res.config.apiKey
      root.userId = res.config.userId
      root.barLabel = res.config.barLabel
      root.configured = true
    }
    root.ready = true
  }

  function refresh() {
    if (!root.configured || root.fetching) return
    var generation = ++root._generation
    root.fetching = true
    var w = Api.windows(Date.now())
    Api.request(Api.activityUrl(root.cfg(), w), root.apiKey, 20000,
      function (err, text) {
        if (generation !== root._generation) return
        root.fetching = false
        if (err) {
          root.lastError = err
          return
        }
        var rows = Api.parseActivity(text)
        if (rows === null) {
          root.lastError = "Unexpected response from gateway"
          return
        }
        root.lastError = ""
        var agg = Api.aggregate(rows, w)
        root.today = agg.today
        root.week = agg.week
        root.month = agg.month
        root.lastFetchMs = Date.now()
        root.lastFetch = Qt.formatDateTime(new Date(), "yyyy-MM-dd hh:mm:ss")
        refreshPricing()
      })
  }

  property int _pricingPage: 1
  property var _pricingMap: ({})

  function refreshPricing() {
    root._pricingPage = 1
    root._pricingMap = ({})
    fetchPricingPage()
  }

  function fetchPricingPage() {
    var generation = root._generation
    Api.request(Api.modelInfoUrl(root.cfg(), root._pricingPage), root.apiKey,
      15000,
      function (err, text) {
        if (generation !== root._generation) return
        var page = err ? null : Api.parseModelInfo(text)
        if (page) {
          var map = root._pricingMap
          for (var i = 0; i < page.rows.length; i++) {
            map[page.rows[i].name] = page.rows[i]
          }
          root._pricingMap = map
          root.pricing = map
        }
        if (page && !page.done && root._pricingPage < Api.MAX_PAGES) {
          root._pricingPage += 1
          fetchPricingPage()
        }
      })
  }

  property string _pendingJson: ""

  property Process saveProc: Process {
    command: ["sh", "-c",
      "umask 077; mkdir -p \"$1\"; IFS= read -r json; printf '%s\\n' \"$json\" > \"$1/config.json.tmp\" && mv \"$1/config.json.tmp\" \"$1/config.json\"",
      "sh", root.configDir]
    stdinEnabled: true
    onStarted: {
      write(root._pendingJson)
      root._pendingJson = ""
    }
  }

  property FileView configFile: FileView {
    path: root.configPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseConfig(text())
    onLoadFailed: root.ready = true
  }

  property Timer timer: Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: root.configured
    onTriggered: root.refresh()
  }

  onConfiguredChanged: if (root.configured) refresh()
}
