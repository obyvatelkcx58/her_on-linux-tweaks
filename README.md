# her_on-linux-tweaks

Shell scripts for tweaking, configuring my Linux OS (Fedora/Ubuntu support).

## audio

| File | What it does |
| --- | --- |
| `audio/audioctl` | Get sound out of the right speaker with one command that asks nothing. |
| `audio/wireplumber/` | Turn off the SBC-XQ Bluetooth codec (some speakers buzz with it). |

```bash
audioctl                      # no sound? run this
audioctl switch               # go to the next Bluetooth speaker that answers
audioctl charge               # play on the JBL Charge 5 instead (connects it if needed)
audioctl blomprakt 30         # the IKEA speaker, at 30%
audioctl mic                  # nobody hears you? run this
```

Plain `audioctl` picks the Bluetooth speaker or headset that is connected (otherwise the
current output) and gets it playing: it switches the Bluetooth audio profile off and on,
reconnects if that is not enough, unmutes, raises a volume that is close to zero and puts
Easy Effects back on that output. Sound stops for 2-3 seconds while it does that.
If the speaker stays silent, switch the speaker itself off and on and run it again.

`audioctl switch` needs no name. It goes through the paired Bluetooth speakers and headsets and
plays on the first one that answers: first the ones that are connected already, in the order of
their names after the one that plays now, then the others, starting with the one that played most
recently. Run it again for the next one. One that is switched off takes a few seconds to give up
on. If no other one answers, nothing changes.

`audioctl mic` is the same kind of repair for the microphone. It is a command of its own, so that
getting a speaker to play never switches a microphone on. It unmutes the microphone in use, also
the recording switch of its sound card, which is what `alsamixer` shows as muted, and raises a
volume that is close to zero.

Ctrl+C stops any of these at once. A speaker that was in the middle of the repair gets its sound
back first.

`audioctl list` shows devices and volumes, `audioctl help` the rest (microphones, volumes, `doctor`).

The same through `make` from this directory, no install needed: `make audio-X` is `audioctl X`.

```bash
make audio                    # no sound? run this
make audio-switch             # go to the next Bluetooth speaker that answers
make audio-mic                # nobody hears you? run this
make audio-charge             # play on the JBL Charge 5 instead
make audio-blomprakt VOL=30   # the IKEA speaker, at 30%
make audio-list               # devices and volumes
```

Install for the whole system (asks for the sudo password):

```bash
make install
```

After that these work in any directory, in bash and zsh, on Fedora and Ubuntu:

```bash
audioctl                      # no sound? run this
aus                           # go to the next Bluetooth speaker that answers (long name: audio-switch)
auc                           # play on the JBL Charge 5 (long name: audio-use-charge)
aub                           # play on the IKEA BLOMPRAKT (long name: audio-use-blomprakt)
aum                           # nobody hears you? run this (long name: audio-mic)
```

They are links to `audioctl` in `/usr/local/bin`, not shell aliases, so nothing is added to
`.bashrc` or `.zshrc`. A name that the system already has is skipped. `make uninstall` removes them.
Run `make install` again when a newer version of this repo has more commands.

`make` alone lists the other targets.

Needs `pactl` (`pulseaudio-utils` on Ubuntu and Fedora). Optional: `bluez`, `alsa-utils`,
PipeWire tools (`pipewire-bin` on Ubuntu, `pipewire-utils` on Fedora), Easy Effects.

If a Bluetooth speaker buzzes, try `make sbc-xq-off`, then log out and back in. `make sbc-xq-on` undoes it.
It adds one settings file for WirePlumber, the service that picks the output and the Bluetooth codec
for PipeWire. The service itself is part of Fedora and Ubuntu, and there is no sound without it.
