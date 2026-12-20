# LiteLLM Usage — Omarchy shell plugin

Token usage and spend from a LiteLLM gateway, in the Omarchy bar:
**Today / This week / This month**, with a per-model breakdown priced
with the gateway's own model prices.

The bar label shows today's spend (default), today's tokens, or both.
Click it for a popup card with the three periods, the top models for a
selected period, and the settings.

## Install

Copy the plugin into your plugins directory (it hot-reloads; no restart
needed):

```bash
cp -r . ~/.config/omarchy/plugins/io.github.caleb.litellm-usage
```

Then add the widget in the Omarchy settings panel (Bar → Widgets →
LiteLLM Usage), or drop it straight into the bar with the widget picker.

## Usage

1. Click the bar widget (shows a gear ⚙ until configured).
2. Enter the gateway URL (e.g. `https://gateway.example.com`) and a
   LiteLLM **virtual key** (read-only keys work; the plugin only calls
   `/user/daily/activity` and `/v2/model/info`).
3. Optionally set a user id to scope the data to one user, and choose
   what the bar label shows.
4. Save. The plugin polls the gateway on a refresh interval (widget
   setting, 60–3600 s, default 300).

### Where the config lives

`$XDG_CONFIG_HOME/io.github.caleb.litellm-usage/config.json`
(default `~/.config/…`), created with mode `0600` (the API key is in
it). The widget refresh-interval lives in the shell's standard widget
settings (Bar → Widgets → LiteLLM Usage → gear).

### Bar widget settings

- **Refresh interval** (seconds, 60–3600, default 300) — widget gear.

### Data shown

- Totals per period: spend (gateway-calculated), prompt+completion
  tokens, request count.
- Per model (top 8, sorted by spend): name, spend, tokens, and the
  gateway's configured price as `$in / $out` per million tokens.

## Dependencies

- Omarchy 4.6+ (Quickshell plugin API, `PluginBarApi`).
- LiteLLM proxy with the `spend_logs` table (the standard
  `/user/daily/activity` and `/v2/model/info` endpoints).

## Removal

Remove the widget from the bar in the settings panel, then delete the
plugin directory:

```bash
rm -rf ~/.config/omarchy/plugins/io.github.caleb.litellm-usage
rm -rf ~/.config/io.github.caleb.litellm-usage
```

## Security notes

- The API key is stored only in the 0600 file above and sent only to
  the configured gateway URL as a `Bearer` header.
- All remote JSON is parsed with caps on rows, sizes, and name lengths;
  every displayed text is `Text.PlainText`.
- No shell-outs to network tools; only `sh -c 'umask 077; …'` to write
  the config file atomically.

## Development

The plugin runs inside `omarchy-shell` (no second Quickshell process).
After editing QML in the installed directory, it hot-reloads; force
with `omarchy-shell shell reloadPlugins`. Checks:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/io.github.caleb.litellm-usage
qmllint -I "$OMARCHY_PATH/shell" \
  ~/.config/omarchy/plugins/io.github.caleb.litellm-usage/*.qml
omarchy-shell shell rescanPlugins && omarchy plugin list --json
omarchy agent look plugin io.github.caleb.litellm-usage
```

## License

MIT
