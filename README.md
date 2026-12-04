# Omascout

Current blood glucose in the bar, coloured using your own Nightscout server's
thresholds, with a popup showing the reading's age and, where it can be
derived, how much sensor life is left.

## images

### Top Bar and Panel
![preview](preview.png)


## Install

```bash
omarchy plugin add https://github.com/vulturetone/omascout.git --enable --yes
```

Then set at least the site URL on the widget's entry in
`~/.config/omarchy/shell.json`:

```json
{ 
  "id": "vulturetone.omascout", 
  "url": "https://mysite.example.com:1337", 
  "sensorDays": 15,
  ...
}
```

Without a `url` the pill shows an error.

## Settings

Every setting is inline on the widget's `shell.json` entry. There is no
second config file.

| Key | Default | What it does |
|---|---|---|
| `url` | *(none)* | Base URL of your Nightscout site. **Required.** |
| `intervalSec` | `60` | Poll interval. Most uploaders post about once a minute; faster only adds load. |
| `tokenFile` | `~/.config/nightscout-token` | File holding a read-only access token. Optional; see below. |
| `allowInsecureAuth` | `false` | Permit sending the token to an `http://` site. See below before enabling. |
| `sensorDays` | `0` | Sensor wear time in days. `0` turns sensor tracking off entirely. |
| `warmupMins` | `60` | Warmup before a sensor's first reading, backdated to estimate activation. |
| `warnHours` | `24` | Outline the pill once this little wear time remains. |
| `staleMins` | `5` | Minutes without a reading before the pill greys out. |
| `graphHours` | `3` | Starting range of the popup's history graph: `1`, `3` or `6`. The popup's buttons change it for the session. |
| `showTreatments` | `true` | Draw recorded insulin and carbs under the graph. See below. |
| `graphFont` | *(system font)* | Font family for the graph's labels, e.g. `JetBrainsMono Nerd Font`. Empty follows the system font. |
| `timeoutSec` | `4` | HTTP timeout. |


## Interactions

| | |
|---|---|
| left click | popup with delta, reading age, a 1/3/6 hour history graph (click it to enlarge), and sensor life |
| right click | open your Nightscout site |
| middle click | refresh |

Also on IPC: `omarchy-shell vulturetone.omascout refresh|open|close|show|hide|toggle|demo`.

`omarchy-shell vulturetone.omascout demo` opens the popup and cycles the bar and panel through every state on a loop: each glucose class, the sensor warnings, and the error states, with ‹ › buttons to step by hand. Handy for checking a custom palette without waiting for real glucose to go there. Polling pauses while it runs, and closing the popup ends it, so a fake reading can't be left sitting on the bar.

## Insulin and carbs on the graph

The graph's time axis is in clock times, with a faint line at each label. Click the graph (or the **Larger** button) for a bigger chart with more value lines, and hover it to read off the value and time of the nearest reading.

The popup also draws the doses recorded in Nightscout's treatments for the same window, as dotted vertical lines with the number at the top. It is display only: the numbers are exactly what your uploader posted, and nothing is calculated from them (no insulin on board, no suggestions).

- A short-dotted line in the theme's accent colour is bolus insulin, labelled with the units.
- A long-dashed line is long-acting (basal) insulin. Some uploaders, Juggluco among them, post these with no insulin value and the dose in a note, such as `Tresiba 24`. A note that is exactly a name and a number, on a treatment with no insulin, is read as a basal dose. Any other note is ignored.
- A dotted line in the high colour, labelled with grams, is carbs.

The hero also shows insulin on board (`IOB 1.07 U`) when your site's `iob` plugin is enabled. That is Nightscout's own figure, computed by the server from your profile and insulin settings; this widget calculates nothing and shows nothing if the server reports none. It is hidden along with the dose lines when `showTreatments` is `false`.

The profile's scheduled basal rate is deliberately not drawn: on injections it is a placeholder rather than something delivered. Set `showTreatments` to `false` to hide all of it, and the extra requests with it.

## Thresholds and units

Thresholds are read from your site's own `/api/v1/status.json`, so changing
them in Nightscout changes every client at once. Nightscout publishes them in
mg/dL and the properties endpoint returns raw mgdl alongside the
display-scaled value, so classification happens in mg/dL and the pill shows
whatever unit your site displays. If the site has never been reachable,
Nightscout's own defaults are used. Units come from the server for the same
reason, so there's no unit setting here.

Colours follow the current Omarchy theme and update live when the theme changes. In range, low and error come from the theme's `colors.toml` (`green`/`color2`, `orange`/`color9`, `magenta`/`color5`), high from its yellow, urgent from its red, and stale from its accent. A theme's green can be teal or cyan, and the reading follows it. To pin any of them, set `colorInRange`, `colorHigh`, `colorLow`, `colorUrgent`, `colorStale` or `colorError` to a hex value on the widget's `shell.json` entry; empty means the theme.

## Authentication

If reading your nightscout instance need a token, it should be placed in a file somewhere and that path should be set in shell.json using `"tokenFile":"~/path/to/tokenFile"`

Alternatively, a site running `AUTH_DEFAULT_ROLES=readable` needs no credential and works
with no `tokenFile` at all (this is how I run, as the nightscout instance is only exposed to the local network)

### Tokens require HTTPS

A token is only sent over a transport that can keep it secure i.e. `https://` (or a
loopback address). If you point a token at a plain `http://` site anywhere else and the widget refuses to poll, showing
**⚠️ Insecure** rather than putting your token (and readings) on the wire in clear text for anyone sharing the network.

Two solutions depending on what you actually want:

- **Put the site behind HTTPS.** this is the safest option.
- **`"allowInsecureAuth": true`** sends it anyway. Only really sensible on a network
  you genuinely trust, and it protects nothing the readings were already
  travelling in the clear, and now the token is too.

If your site needs no token, none of this applies: an open `readable` site polls over
plain `http` exactly as it always did. Note that the token file is picked up
from `~/.config/nightscout-token` even if you never set `tokenFile`, so a
leftover file there is enough to trigger the refusal - delete it if the token
is not actually in use.

### Why the token is in the URL

Where a token is sent it goes in the `?token=` query string, which does mean
it reaches your Nightscout's access logs. That is not a choice this widget
gets to make: `?token=` is the only credential its endpoints accept.

Nightscout's `Authorization: Bearer` support is real, but it is api/v3-only
and expects a JWT from `/api/v2/authorization/request/<token>`, not the access
token itself. On the endpoints we currently read, the header is
ignored

## Sensor expiry

Not every uploader reports it. Juggluco, for one, forwards only the sensor
serial (in each entry's `device` field) and posts no Sensor Start/Change
treatments, so there is nothing to read. Where `sensorDays` is set, expiry
is *derived* instead: the oldest reading carrying a given serial is that
sensor's first post-warmup reading, which dates the activation. Uploaders
that backfill history on connect make this hold for sensors that predate
the Nightscout install.

Finding the oldest reading takes two small queries (the oldest reading for the
serial, asked for twice to prove the server honoured the sort), and the result
is cached per serial, so it runs once per sensor rather than once per poll. If
the server does not honour the sort the sensor is left undated, not dated from
the wrong end. Thresholds are cached for 30 minutes.

Every request is bounded: a response over 1 MiB is refused, history is capped
at 2000 readings and 500 treatments, and one run may take at most 15 seconds
in total (`--deadline` when run by hand).

Set `sensorDays` to `0` where the derivation does not apply, such as a site
whose uploader posts real sensor treatments, or a sensor with no fixed wear
time. The whole sensor section then disappears from the popup.

Wear times that I am aware of:  Libre 2: 14, Libre 2 Plus: 15

## Design notes

The sensor warning is additive: an outline around the pill and a suffix on
its text, not a colour change. The glucose class keeps the text colour, so an
urgent low can't be masked by a sensor that happens to be expiring at the
same time.

On a vertical bar the pill drops the trend arrow and the expiry suffix and
shrinks the number to fit the slot.

The reading is fetched by `scripts/nightscout.py`, which prints one JSON
object and is runnable by hand:

```bash
./scripts/nightscout.py --url https://mysite.example.com --sensor-days 15
```

# Disclaimer

Omascout is not a medical application and is not approved or certified by any healthcare regulator. It displays data you already have, for information only.

Do not use it to diagnose, treat, or make dosing decisions. Check your healthcare provider recommended methods.

Provided as is, without warranty of any kind, and used at your own risk. Not
affiliated with or endorsed by any other company or organization.
