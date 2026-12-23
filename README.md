# Omarchy AirPlay Mirror

An Omarchy bar plugin for discovering AirPlay receivers and mirroring a Wayland
desktop through [DoubleTake](https://github.com/omarroth/doubletake).

**This fork** ([ne0vo1d/omarchy-airplay](https://github.com/ne0vo1d/omarchy-airplay))
is actively maintained by [ne0vo1d](https://github.com/ne0vo1d). It is based on
[ETroll/omarchy-airplay](https://github.com/ETroll/omarchy-airplay) (MIT), with
upstream fixes and features integrated here while that repository is inactive.

Changes in this fork include DoubleTake 0.7 pairing, the AirPlay port and
device-id flags, UTF-8 receiver names, stream timeout and discovery fixes, and a
4K **Extend** mode that turns the TV into a separate second desktop. From
version 0.4.0 the plugin uses its own ID, `io.github.ne0vo1d.omarchy-airplay`.
Version 0.4.5 hardens virtual-output ownership further (claim-before-create,
runtime lock, bounded hyprctl capture, private state dirs) on top of 0.4.4's
unique `AIRPLAY-<8 hex>` headless names that stop Hyprland monitor-ID reuse
from retargeting ownership. Earlier 0.4.x work locks DoubleTake credential
updates, delivers PINs on stdin instead of process environment, redacts
secrets from stream error UI, and adds the ownership marker plus input
validation. If you installed ETroll's original, see
[Moving from ETroll's original](#moving-from-etrolls-original) before installing.

Companion receiver plugin:
[ne0vo1d/omarchy-airplay-mirror](https://github.com/ne0vo1d/omarchy-airplay-mirror)
(Omarchy as an AirPlay receiver, built on UxPlay). Tested once with an iPhone
sender; Omarchy-to-Omarchy mirroring is not yet tested.

It is designed for Apple TV and compatible AirPlay receivers on the local
network. The plugin discovers receivers, keeps a chosen receiver handy, and
lets you pair, start, stop, or forget a receiver from the Omarchy bar.

![The mirrored desktop and the AirPlay Mirror panel on a TV](preview.jpg)

## Features

- Discovers AirPlay receivers through mDNS/Avahi.
- Starts and stops desktop mirroring from the bar.
- Extends the desktop onto a headless 4K virtual monitor (`AIRPLAY-<hex>`), so
  the TV becomes a separate display instead of a copy of your screen.
- Pairs new receivers with the PIN displayed by the receiver.
- Lets you select, unselect, and forget individual receivers.
- Shows the Wayland screen/window/region picker for every new session by
  default.
- Supports configurable codec, encoder, FPS, latency, audio, and UDP port
  range settings.
- Includes English text and Norwegian Bokmål/Nynorsk locale support.
- Exposes `io.github.ne0vo1d.omarchy-airplay` IPC commands for keybindings and scripts.

## Requirements

This is an Omarchy/Arch Linux plugin. It needs:

- Omarchy 4.5 or newer (tested on Omarchy 4.6) with a plugin-capable
  `omarchy-shell`.
- A working Wayland capture portal. Omarchy normally provides PipeWire and
  `xdg-desktop-portal-hyprland`.
- [DoubleTake](https://github.com/omarroth/doubletake) 0.7 or newer, the
  AirPlay sender. Older DoubleTake releases use a different pairing flow and
  are not supported.
- Avahi for receiver discovery, including the `avahi-daemon` service.
- Python 3 (provided by a standard Omarchy/Arch installation) for bounded,
  descriptor-safe local state and process supervision.
- Optional `jq` for troubleshooting commands in this README only.
- GStreamer runtime plugins required by DoubleTake.
- Optional firewall assistance: `ufw` and Polkit's `pkexec`.

Install the required repository packages:

```sh
sudo pacman -S --needed \
  avahi \
  gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad \
  gst-plugins-ugly gst-libav gst-plugin-va \
  pipewire xdg-desktop-portal xdg-desktop-portal-hyprland
```

`gst-plugin-va` provides `vapostproc` and `vah264enc`. Arch ships these in
their own package rather than in `gst-plugins-bad`. Without it DoubleTake may
fall back to software conversion and encoding.

Install the stable DoubleTake package from the AUR with your AUR helper:

```sh
yay -S --needed doubletake
```

`doubletake-git` is an alternative for users who specifically need the newest
upstream changes. Do not install it together with `doubletake`.

Check the installed DoubleTake version with `doubletake --version`.

Enable receiver discovery:

```sh
sudo systemctl enable --now avahi-daemon
```

Verify the essentials before installing the plugin:

```sh
command -v doubletake
command -v avahi-browse
systemctl is-active avahi-daemon
```

### Extend mode and the screen picker

Extend creates a headless output with a unique name (`AIRPLAY-` plus eight
hex digits from `secrets.token_hex`) and asks the Hyprland portal's screen
picker to capture it. The panel shows the exact output name in the virtual
display banner so you can select that entry in the share dialog. The stock
[hyprland-preview-share-picker](https://github.com/WhySoBad/hyprland-preview-share-picker)
crashes on headless outputs, so Extend cannot start with it. A fix is proposed
upstream in
[WhySoBad/hyprland-preview-share-picker#41](https://github.com/WhySoBad/hyprland-preview-share-picker/pull/41).
Until that is merged and packaged, build the patched picker and point
`~/.config/hypr/xdph.conf` at it:

```ini
screencopy {
    custom_picker_binary = /home/USER/.local/bin/hyprland-preview-share-picker-patched
}
```

Regular mirroring does not need the patched picker.

### Firewall

No manual firewall rule is normally required. DoubleTake uses at least three
local UDP ports for each active receiver; the plugin defaults to
`60000-60010`.

When UFW blocks incoming media traffic, select the receiver and choose
**Allow selected receiver** in the widget. The plugin detects the active
Wi-Fi/Ethernet network and opens the configured UDP range only for that
receiver's current IPv4 address. Polkit shows the system administrator prompt
before anything changes.

The plugin records only rules it created and removes that rule when you choose
**Forget** for the receiver. This is optional and requires `ufw` and `pkexec`
(Polkit). If UFW or Polkit is unavailable, configure the firewall according to
your system's documentation instead; do not open the range to untrusted
networks.

## Install

### From GitHub

Install the plugin with Omarchy:

```sh
omarchy plugin add https://github.com/ne0vo1d/omarchy-airplay.git --enable
omarchy bar move io.github.ne0vo1d.omarchy-airplay --section right
```

The first command installs a user-owned copy below
`~/.config/omarchy/plugins/`; it does not modify Omarchy's packaged files.

### From the Omarchy Plugin Marketplace

Once the listing has been approved, install it from the Omarchy plugin browser
or with the marketplace-provided install command. The marketplace listing
points to the same public GitHub repository; it does not host a separate copy
of the plugin.

### Moving from ETroll's original

ETroll's original plugin uses the ID `io.github.etroll.omarchy-airplay`. This
fork now uses `io.github.ne0vo1d.omarchy-airplay`, so Omarchy treats them as two
different plugins. If you have the original (or an earlier build of this fork)
installed:

1. Stop any active mirror.
2. Remove the old plugin:

   ```sh
   omarchy plugin remove io.github.etroll.omarchy-airplay
   ```

   If it was linked in as a development checkout, disable it with
   `omarchy plugin disable io.github.etroll.omarchy-airplay` and delete the link
   `~/.config/omarchy/plugins/io.github.etroll.omarchy-airplay` instead.
3. Install this fork:

   ```sh
   omarchy plugin add https://github.com/ne0vo1d/omarchy-airplay.git --enable
   ```

Your selected receiver, saved pairings and any firewall rules the plugin
created are kept. They live in `~/.config/omarchy-airplay/` and
`~/.config/doubletake/credentials.json`, which are not tied to the plugin ID.

Widget settings (codec, encoder, FPS and so on) are stored in the bar entry in
`~/.config/omarchy/shell.json` under the plugin ID. If you changed any from the
defaults, set them again in the widget settings after switching. Keybindings or
scripts that call `omarchy-shell io.github.etroll.omarchy-airplay ...` need the
new ID.

### Development checkout

For local development, clone the repository and link it into your user plugin
directory:

```sh
git clone https://github.com/ne0vo1d/omarchy-airplay.git
cd omarchy-airplay
ln -s "$PWD" ~/.config/omarchy/plugins/io.github.ne0vo1d.omarchy-airplay
omarchy-shell shell rescanPlugins
omarchy bar move io.github.ne0vo1d.omarchy-airplay --section right
```

Saved changes under `~/.config/omarchy/plugins/` normally reload
automatically. If the plugin does not appear after a manifest change, run
`omarchy-shell shell rescanPlugins`.

## Use

Click the AirPlay icon in the bar to open or close the receiver list. Click a
receiver row to select it; click that row again to clear the selection.

Each receiver row has two one-click actions. The screen icon starts regular
mirroring to that receiver. The extend icon creates a dedicated headless 4K
virtual monitor with a unique `AIRPLAY-<hex>` name and then starts DoubleTake
so the TV becomes a separate extended desktop. Stop ends the session. If the
session created that virtual monitor, stopping also removes it, so no ghost
display is left behind. A leftover plain `AIRPLAY` output from older plugin
versions is never reconfigured or removed; the helper prints how to delete it
manually with `hyprctl output remove AIRPLAY` if one is still present.

For a new receiver, start either action once. The PIN field appears at the top
of the panel as soon as the receiver shows its PIN. Enter the four digits and
choose **Pair & connect**; DoubleTake stays running while you type. DoubleTake
stores the receiver credential in `~/.config/doubletake/credentials.json` for
later use.

The trash icon is shown only for paired receivers. It removes that receiver's
saved DoubleTake credential, so the next connection must pair again. It does
not change the receiver itself.

By default, **Choose capture source every time** is enabled. A new mirroring
session opens the portal picker so you can choose a screen, window, or region.
It clears only the saved capture selection for that receiver and keeps its
AirPlay pairing intact.

## Configure

Open the widget's settings in Omarchy to configure the DoubleTake executable,
video codec, hardware encoder, FPS, target latency, audio, and UDP port range.

`h264` is the compatibility default. On current Intel graphics, `vaapi` with
the VAAPI driver set to `iHD` is often a good low-latency option. On hybrid-GPU
systems, explicitly selecting the working encoder can be more reliable than
`auto`.

Useful IPC calls:

```sh
omarchy-shell io.github.ne0vo1d.omarchy-airplay status
omarchy-shell io.github.ne0vo1d.omarchy-airplay toggle
omarchy-shell io.github.ne0vo1d.omarchy-airplay discover
omarchy-shell io.github.ne0vo1d.omarchy-airplay select "Living Room" 192.168.1.50 AA:BB:CC:DD:EE:FF
omarchy-shell io.github.ne0vo1d.omarchy-airplay unselect
omarchy-shell io.github.ne0vo1d.omarchy-airplay startMirror
omarchy-shell io.github.ne0vo1d.omarchy-airplay startExtend
omarchy-shell io.github.ne0vo1d.omarchy-airplay stop
```

## Troubleshooting

### No receivers are listed

Confirm Avahi is running, then test discovery:

```sh
systemctl is-active avahi-daemon
avahi-browse --resolve --terminate _airplay._tcp
```

The computer and receiver must be on the same network, and multicast DNS must
not be blocked by the network.

### The portal picker does not appear or mirroring is black

Check that PipeWire and the Hyprland portal are running, then stop the mirror
and start it again from the receiver row. Selecting a source in the portal is
required before video can begin.

### Mirroring connects but does not update

Try `h264` at 30 FPS, then explicitly select the encoder that matches your GPU
(`vaapi`, `nvenc`, or software). If UFW is enabled, use **Allow selected
receiver** for the selected receiver and retry.

### Inspect plugin validation and logs

```sh
omarchy plugin validate ~/.config/omarchy/plugins/io.github.ne0vo1d.omarchy-airplay
omarchy plugin list --json | jq '.[] | select(.id == "io.github.ne0vo1d.omarchy-airplay")'
qs log -p "$OMARCHY_PATH/shell" --tail 100
```

## Remove

Stop any active mirror, then remove the plugin by its manifest ID:

```sh
omarchy plugin remove io.github.ne0vo1d.omarchy-airplay
```

This removes only the installed plugin copy. It does not uninstall DoubleTake,
remove Avahi, or delete saved receiver credentials. If you also want to remove
all DoubleTake pairings, delete `~/.config/doubletake/credentials.json`
yourself after checking that it contains no credentials you want to keep.

## Security and privacy

Plugins run with the user's permissions. Review this repository and its
dependencies before installing it. Screen contents are sent to the selected
AirPlay receiver on the local network. Pair only with receivers you trust, and
keep firewall rules limited to trusted receiver addresses.

Receiver discovery is bounded to 32 IPv4 receivers with sanitized, length-
limited names. Local state and DoubleTake credentials are opened nonblocking
without following links, then read only when they are regular, user-owned
files with private permissions (no group/other bits); writers create them
mode `0600` under umask `077`. Stream output is forwarded with a per-line
length cap so the shell's delimiter parser cannot retain an unbounded
unterminated line. Extend records a private JSON ownership marker under
`$XDG_RUNTIME_DIR` with the exact unique output name,
`HYPRLAND_INSTANCE_SIGNATURE`, and the monitor id (diagnostics only). The
marker is claimed before `hyprctl output create`, under an exclusive flock,
so a crash cannot leave an untracked orphan and concurrent ctl calls cannot
race. Stop and extend only reconfigure or remove an output whose exact unique
name is in a marker for the current signature and which currently exists;
they never touch any other output, including a plain `AIRPLAY` from older
versions. Legacy or fixed-name markers are treated as stale and cleared.
Missing or malformed `HYPRLAND_INSTANCE_SIGNATURE` refuses ownership claims.
hyprctl/ip helper output is size-capped; state directories must be user-owned
with mode `0700`. Receiver addresses,
device ids, port ranges, VAAPI driver names, and the DoubleTake path are
validated before stream or `pkexec`/`ufw` use. Credential file updates take an
exclusive flock on a private lock file then write atomically. Pairing PINs and
passwords go to DoubleTake on stdin (never `DOUBLETAKE_CODE` / process env);
stream error text is redacted before display. External helpers have timeouts,
output limits, and process-group cleanup.

### Marketplace capability notes

Automated marketplace scanning may flag these capabilities; they are
intentional and bounded:

- **privilege** — optional UFW allow/delete for the selected receiver only,
  via Polkit `pkexec` after an interactive admin prompt. Not used for
  mirroring itself.
- **package-manager** / **service-management** / **remote-build** — appear
  only in README install documentation (`pacman`/`yay`, enabling
  `avahi-daemon`, and a development `git clone`). The plugin runtime does
  not install packages, manage services, or build remote sources.

## Languages

The plugin uses English by default and selects Norwegian Bokmål text for `nb`,
`nn`, and `no` system locales. Translations live in `i18n/I18n.js`; add another
language there by supplying the same message keys as the English map.

## License

[MIT](LICENSE)


## Credits

- [ETroll](https://github.com/ETroll) (Karl Løland): original plugin
- [ne0vo1d](https://github.com/ne0vo1d) (Steve): stream timeout, discovery, pairing fixes
- [mhudack](https://github.com/mhudack) (Mike Hudack): UTF-8 Avahi receiver names
- [aaronkhawkins](https://github.com/aaronkhawkins) (Aaron K. Hawkins): 4K Extend display and DoubleTake 0.7 pairing
- [koenvb](https://github.com/koenvb) (Koen van Besien): discovered AirPlay port and device-id flags
- [x3m](https://github.com/x3m) (Plamen Petkov): pin selected receiver; `gst-plugin-va` docs
- [mivaldi](https://github.com/mivaldi): refresh panel on mirror start/stop
- [moellenbeck](https://github.com/moellenbeck) (Martin Moellenbeck): AirPlay password support and diagnostics
