# miinii

English · [한국어](README.ko.md)

CPU load and temperature, memory, SSD and network in **one small framed item** of the macOS menu bar, for screens where there is
little room for it. It can also turn the fans up and keep the screen on.

<img src="docs/grid.png" width="268" alt="Two rows with icons: CPU and temperature, memory and SSD, network up and down">

- **Narrow.** Two rows to a column, sized to the menu bar it is in.
- **Light.** No dependencies; nothing is redrawn unless what it shows has changed.
- **No privileges.** The app has none. Only setting the fans needs a helper that runs as root, and that is installed only if you ask.

Apple silicon only.

## Install

It is built on your Mac, which needs Xcode or its command line tools.

    git clone https://github.com/joonhoekim/miinii.git
    miinii/scripts/install.sh

or, without keeping the source,

    curl -fsSL https://raw.githubusercontent.com/joonhoekim/miinii/main/scripts/install.sh | sh

It goes into `~/Applications`, or where `APPS` says. Run the same again to update it. `install.sh --uninstall` removes the app and
the fan helper.

It asks once whether to open at login. Open at Login in its menu changes that at any time.

## Layouts

Choose one in the menu under Layout. Which items are shown and how often they are read is in the same menu.

| | |
| --- | --- |
| Two Rows, Icons (default) | <img src="docs/grid.png" width="268" alt=""> |
| Two Rows, Meters | <img src="docs/meters.png" width="238" alt=""> |
| Two Rows, Captions | <img src="docs/captions.png" width="350" alt=""> |
| One Row | <img src="docs/row.png" width="410" alt=""> |

Where the menu bar has no room left, macOS hides the item. Hide some items or choose a narrower layout.
While it is hidden, opening the app again shows a window with its menu.

## What the numbers are

- **CPU temperature**: the hottest point of the CPU (`TCMz` of the SMC), or the hottest core sensor on chips without it. It
  reads well above the cores' average and jumps about, and macOS lets it run hot for a while before it turns the fans up.
- **Memory**: app memory, wired and compressed, as Activity Monitor's Memory Used.
- **SSD**: as Finder counts it. What macOS can purge on demand is free.
- **Network**: all physical interfaces (`en*`), in bits a second.

## Keep Screen On

Keep Screen On in the menu keeps the display from turning off while the Mac is idle, for an hour, three hours, as many minutes
as you type, or until you turn it off. The Mac does not sleep by itself meanwhile, and as the display stays on, the screen is not
locked for it turning off. Locking, sleeping or closing the lid by hand works as before.

While it is on, a cup at the end of the item says so. It ends when miinii quits, however it quits. It needs no privileges.

## Fans

For turning the fans up **more than macOS would**. Where it has to be quiet, less load is the better way than slower fans.

> [!WARNING]
> This writes undocumented keys of the SMC, which any macOS update may change. While the helper holds the fans, **macOS does not
> manage the temperature.** It comes with no warranty; see the [license](LICENSE). Do not use it together with another program
> that controls the fans.

Choose Fans › Install Fan Helper… and enter an administrator's password. Update and Uninstall are in the same menu; uninstall the
helper before deleting the app. From the terminal, the same is

    scripts/install-fand.sh               # build, and install or replace
    scripts/install-fand.sh --uninstall

Automatic leaves the fans to macOS. Otherwise they follow a curve or turn at a fixed speed. Percentages are shares of the range
between a fan's lowest and highest speed.

### Curves

A curve gives a speed for each CPU temperature, in straight lines or in steps. Below its first point the fans are left to macOS,
and they go back to it some time after the chip has cooled, so they can stop. Spikes are evened out, and the fans slow down more
gradually than they speed up. Three curves are there to begin with; Edit Curves… changes, copies, renames and deletes them.

A curve that ends at full speed is **not** given back for heat, which would only slow the fans down. One that ends below full
speed is up to you: it is followed until it is too hot, and then the fans go back to macOS, as at a fixed speed.

### At the next launch

The app goes on with the curve or speed chosen last, also after a restart of the Mac. When it quits, the fans go back to macOS;
the choice is forgotten only by choosing Automatic.

### Fixed speeds

Raised, Strong, Full or any other share. What happens once it is hot all the same is a choice:

- **When Hot: Full Speed** (default): all the way up, and back to what was chosen once it has cooled. At a higher limit the fans
  go back to macOS.
- **When Hot: Give Back to macOS**: at once.
- **When Hot: Keep the Speed**: as chosen, until the higher limit; there the fans go back to macOS.

**Give Back to macOS When Too Hot** is on to begin with. Turned off, after a question, the higher limit is gone: curves that end
below full speed, Full Speed and Keep the Speed hold the fans however hot it gets, and macOS does not manage the temperature.
Give Back to macOS still gives them back.

Taking the fans over can take several seconds, in which they turn slowly or not at all. Turn them up before the work that heats.

### How the fans are given back

On many chips a key (`Ftst`) has to be set before macOS lets go of the fans. If what holds them dies then, the fans stay as they
are. So the helper gives them back

- when the app stops renewing its request, quits or crashes
- when it gets too hot at a fixed speed or on a curve that ends below full speed, unless that was turned off, or the temperature
  cannot be read
- when a curve's first point is well above the temperature for some time, or the fans do not reach the speed it asks for
- before the Mac sleeps, and when the helper stops. If it is killed, launchd starts it again, and that is the first thing it does
- when macOS takes the fans, or the speed set does not take

What it wrote is read back before it counts as given back. The helper takes a few requests only, from root and from the
user at the console: a share of the range, or a curve that rises. No speeds or keys.

## Development

    swift test              # needs no root, and does not touch the fans
    scripts/coverage.sh
    miinii --print          # what is read now
    miinii --render out.png # the item, drawn (--style, --bar, --awake)

| | |
| --- | --- |
| `SMCKit` | reads and writes the SMC |
| `FanControl` | when the fans are held and given back, and the helper's protocol |
| `miinii-fand` | the helper that runs as root |
| `MiiniiUI` | reads the values, draws the item, the menu, installs the helper |
| `scripts/fand-root.sh` | what of the installation runs as root, for the menu and the terminal |

Rules for changes are in [AGENTS.md](AGENTS.md) (Korean).

## Thanks

- [Stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy, which this is a smaller take on, and whose source shows how the
  fans are controlled on Apple silicon.
- [macos-smc-fan](https://github.com/agoodkind/macos-smc-fan) by Alex Goodkind, the research into `Ftst` and how macOS holds on to
  the fans.
- [fanctl](https://github.com/itswl/fanctl) and [FanShift](https://github.com/KrisWonka/FanShift), whose notes on reading writes
  back, leases and sleep shaped how the fans are given back here.

## License

[MIT](LICENSE)
