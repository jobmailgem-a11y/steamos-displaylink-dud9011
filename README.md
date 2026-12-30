# DisplayLink on SteamOS (self-repairing evdi setup)

Fork of [BellaNissl/displaylink-steamos](https://github.com/BellaNissl/displaylink-steamos) (MIT),
adapted and verified with a **ThinkPad Hybrid USB-C Dock DUD9011** driving **three 1080p monitors**
over DisplayLink on a Steam Deck (SteamOS 3).

Desktop Mode only — DisplayLink (evdi virtual displays) is not supported in Gaming Mode/gamescope.

Survives every SteamOS update automatically: the driver rebuilds itself on first boot after an
update swaps the kernel.

## How it works

- `displaylink-repair.service` (oneshot, at boot):
  - if the artifact store already has `evdi.ko` for the running kernel → loads it (`depmod` +
    `modprobe`), done in milliseconds, no network, no writes;
  - if not (right after an OS update swapped the kernel) → builds it inside a disposable podman
    container, caches it, then loads it.
- `displaylink.service` runs `DisplayLinkManager` from the store, with the store's `libevdi` /
  `libusb` on `LD_LIBRARY_PATH`.
- The store lives under `/home` — a partition SteamOS updates never touch. Artifacts for older
  kernels are never deleted, so an A/B rollback still has a working module.
- The build never touches the host package state, `/usr`, or `steamos-readonly`.

## Layout

    Containerfile   build sandbox image: Arch base, SteamOS kernel headers (linux-neptune-72) fetched
                    directly from the Valve package mirror and baked into the image
    build.sh        runs INSIDE the container: builds evdi.ko + libevdi from the vendored sources,
                    stages the DisplayLink payload
    repair.sh       runs as root on the HOST via repair.service: load-or-build; never installs
                    anything on the host
    bootstrap.sh    one-time root setup: creates the artifact store, installs the units + sudoers
                    rule, enables and starts both services
    staging/        the systemd units + sudoers fragment bootstrap.sh installs
    src/VERSIONS    provenance of the vendored payload (source, version, sha256)

`vendor/` (gitignored, proprietary) holds the payload `build.sh` consumes, flat:

    evdi.tar.gz           evdi module + library sources, as bundled by the DisplayLink driver package
    DisplayLinkManager    the closed-source userspace daemon
    libusb-1.0.so.0.6.0   the libusb build the Manager dlopens (symlinked to libusb-1.0.so.0)
    *.spkg                dock/monitor firmware packages

Runtime locations on the host (outside this repo):

- `/home/.displaylink/store/` — artifact store (evdi.ko per kernel, libevdi, DisplayLinkManager + firmware)
- `/home/.displaylink/containers-storage/` — podman storage (redirected off `/var`, see gotchas)
- `/etc/systemd/system/{displaylink-repair,displaylink}.service`
- `/etc/sudoers.d/zzz-displaylink-repair` — narrowly scoped, see the comment in the file

## Assumes the deck user

This repo lives at `/home/deck/displaylink-build` and hardcodes that username/path in several
places — it is not written to be portable to a different account name:

- `staging/sudoers.d/zzz-displaylink-repair` — the `deck ALL=(root) NOPASSWD: ...` line names `deck` explicitly
- `staging/etc/systemd/system/displaylink-repair.service` — `ExecStart` points at
  `/home/deck/displaylink-build/repair.sh`
- `bootstrap.sh` and `repair.sh` — both set `BUILD=/home/deck/displaylink-build`

Renaming the account would break the repair path silently. SteamOS also isn't built to expect the
default `deck` account being renamed (Gaming Mode autologin targets it by name). If you ever do
rename the account, update the three files above (and re-run `bootstrap.sh`) to match.

## Getting this repo

Clone it **exactly** to the hardcoded path:

    git clone https://github.com/jobmailgem-a11y/steamos-displaylink-dud9011.git /home/deck/displaylink-build

## Preparing the vendor payload

Not committed (proprietary vendor binaries, gitignored). Driver version used in this fork:
**DisplayLink 6.4.0-22**.

1. Download the Ubuntu driver package from Synaptics (EULA click-through):
   https://www.synaptics.com/products/displaylink-graphics/downloads/ubuntu
   Save `DisplayLink USB Graphics Software for Ubuntu 6.4-EXE.zip` to `src/` and record its
   sha256 in `src/VERSIONS`.

2. Extract the payload without running the install script:

       unzip -o 'DisplayLink USB Graphics Software for Ubuntu6.4-EXE.zip' -d /tmp/dl-zip
       chmod +x /tmp/dl-zip/run/displaylink-driver-6.4.0-22.run
       /tmp/dl-zip/run/displaylink-driver-6.4.0-22.run --noexec --keep --target /tmp/dl-extract

3. Copy the pieces `build.sh` needs into the flat `vendor/` directory:

       mkdir -p vendor
       cp /tmp/dl-extract/x64-ubuntu-*/DisplayLinkManager   vendor/
       cp /tmp/dl-extract/x64-ubuntu-*/libusb-1.0.so.0.6.0  vendor/
       cp /tmp/dl-extract/*.spkg                            vendor/
       cp /tmp/dl-extract/evdi.tar.gz                       vendor/

   Check the actual inner paths with `ls -R /tmp/dl-extract` — Synaptics reshuffles them
   between driver releases.


## Install / re-install

    sudo /home/deck/displaylink-build/bootstrap.sh

Idempotent — safe to re-run.

## Known gotchas (read before "fixing" these again)

- `/var` on a Steam Deck is a small dedicated partition, nowhere near enough for podman's container
  storage. Both the podman graphroot (`/etc/containers/storage.conf`) and the artifact store live
  under `/home` instead.
- Podman storage driver is `vfs`, not overlay: `/home`'s ext4 has casefold enabled and overlayfs
  refuses casefold-capable directories as layers
  (`overlay: case-insensitive capable filesystem ... not supported` in dmesg). Not fixable via
  mount options; vfs doesn't need the feature.
- The evdi build hits `cannot load plugin ./scripts/gcc-plugins/structleak_plugin.so`: the SteamOS
  kernel enables GCC plugins the container's toolchain can't satisfy. Fixed by building with
  `CONFIG_GCC_PLUGINS=` (see `build.sh`).
- SteamOS kernel headers are not in any Arch repo under the name pacman expects. The Containerfile
  downloads `linux-neptune-72-headers` (pinned version) directly from
  `steamdeck-packages.steamos.cloud` with plain `curl` — no pacman signature bootstrap needed, and
  the build output is verified independently (vermagic against the running kernel). After a SteamOS
  update that moves to a different kernel line, bump the pinned version in the Containerfile.
- `KVER` comes from `uname -r` inside the container — containers share the host kernel, so it
  matches the running kernel automatically. `build.sh` re-points the baked headers at that KVER and
  rewrites `UTS_RELEASE` accordingly.
- `pacman -Syu --overwrite '*'` — Valve's pinned snapshot has different package splits than
  `archlinux:latest`'s base image (hit as a gcc-libs/libubsan conflict). Safe since every build
  starts from a clean base image.
- Sudoers rule is named `zzz-displaylink-repair`, not `displaylink-repair` — sudoers uses
  last-match-wins across `/etc/sudoers.d/*` in filename order, and SteamOS's default
  `/etc/sudoers.d/wheel` ((ALL) ALL) would otherwise silently shadow a narrower NOPASSWD rule that
  sorts before it. The rule only whitelists start/stop/status of these two units, `daemon-reload`
  and their journal — not general root access.
- Pacman mirrors in the Containerfile are set to Russian mirrors (yandex, truenetwork,
  repository.su) — swap in mirrors close to your location if you're elsewhere.

## Verification

    systemctl status displaylink-repair.service displaylink.service
    journalctl -u displaylink-repair.service -u displaylink.service
    systemd-analyze blame | grep displaylink   # single-digit ms in the normal (no-rebuild) case
    sudo steamos-readonly status               # should always read "enabled" - never touched

To test the rebuild path without waiting for a real SteamOS update: move the current kernel's
directory out of `/home/.displaylink/store/lib/modules/` and reboot.

## Uninstall

    sudo systemctl disable --now displaylink.service displaylink-repair.service
    sudo rm /etc/systemd/system/displaylink.service /etc/systemd/system/displaylink-repair.service
    sudo rm /etc/sudoers.d/zzz-displaylink-repair
    sudo rm -rf /home/.displaylink

## Credits

Adapted from [BellaNissl/displaylink-steamos](https://github.com/BellaNissl/displaylink-steamos)
(MIT). Differences in this fork: validated on the ThinkPad DUD9011 with three monitors, kernel
headers fetched directly from the Valve mirror instead of repo trust bootstrap, `CONFIG_GCC_PLUGINS=`
fix, flat `vendor/` layout.
