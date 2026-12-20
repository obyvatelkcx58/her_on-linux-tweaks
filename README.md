# her_on-linux-tweaks
Shell scripts for tweaking, configuring my Linux OS (Fedora/Ubuntu support).

## audio

| File | What it does |
| --- | --- |
| `audio/audioctl` | Switch speakers and microphones by name, set volumes, find and fix silence. Calls `spotify-fix` when needed. |
| `audio/spotify-fix` | Bring Spotify back when it says "playing" but is silent. |
| `audio/wireplumber/` | Turn off the SBC-XQ Bluetooth codec (some speakers buzz with it). |

```bash
audioctl list                 # devices and volumes
audioctl out charge 30        # everything to JBL Charge 5 at 30%
audioctl out blomprakt 30     # everything to the IKEA speaker
audioctl doctor               # why is it silent?
audioctl fix                  # repair it
```

Install (links both scripts into `~/.local/bin`):

```bash
make install
```

`make` alone lists the other targets.

Needs `pactl` (`pulseaudio-utils` on Ubuntu and Fedora). Optional: `bluez`, `alsa-utils`,
PipeWire tools (`pipewire-bin` on Ubuntu, `pipewire-utils` on Fedora), Easy Effects.

If a Bluetooth speaker buzzes, try `make sbc-xq-off`, then log out and back in. `make sbc-xq-on` undoes it.
