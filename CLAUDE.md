# CLAUDE.md

This file provides guidance to Claude Code when working with this repository.

## Repository Overview

This project builds Debian packages for multiple Autoware versions and creates a local APT repository. It combines:
- **ROS packages** built via colcon2deb (in Docker)
- **Meta-packages** built with debhelper. Package names carry a version suffix (e.g., `-1-5-0`, `-1-7-1`) so multiple Autoware versions can coexist:
  - autoware-config, autoware-theme, autoware-data
  - autoware-ros-packages, autoware-maps
  - autoware-full, autoware-localrepo

## Released Versions

| Version | Tag | Release | Notes |
|---------|-----|---------|-------|
| 1.5.0-2 | https://github.com/NEWSLabNTU/autoware/tree/1.5.0-2 | https://github.com/NEWSLabNTU/autoware-localrepo/releases/tag/1.5.0-2 | Single bundled deb (~1.85 GiB) |
| 1.7.1-1 | https://github.com/NEWSLabNTU/autoware/tree/1.7.1-1 | https://github.com/NEWSLabNTU/autoware-localrepo/releases/tag/1.7.1-1 | autoware-data shipped separately |
| 1.9.0 (unreleased) | NEWSLabNTU/autoware @ 1.9.0-ws | amd64 built E2E 2026-08 (493-pkg bundle) | models not bundled: fetched by `autoware-download-models-1-9-0`; autoware-data debs optional for offline; acados as own deb |

arm64 server (SBSA) builds exist for 1.5.0, 1.7.1 and 1.9.0 in `<ver>/arm64/`,
pinned to the same workspace commit as amd64, with the version suffix
`ubuntu2204sbsa`. They are not yet attached to any release. See
[arm64 server builds](#arm64-server-builds-sbsa).

## Installation (User-facing)

### 1.5.0

From `1.5.0-3` the localrepo no longer bundles the ML models (~1.85 GiB before,
~0.2 GiB now); they are downloaded afterwards as the user, as for 1.9.0 below.
`1.5.0-2` and earlier bundle them in `/opt/autoware/1.5.0/data`.

```bash
sudo dpkg -i autoware-localrepo-1-5-0_1.5.0-4ubuntu2204_all.deb  # or 4jetpack62 for Jetson, 4ubuntu2204sbsa for arm64 servers
sudo /usr/share/autoware/1.5.0/setup-prerequisites.sh
sudo apt update
sudo apt install autoware-full-1-5-0
sudo /usr/share/autoware/1.5.0/activate-dds-config.sh  # AFTER install -- see note below
autoware-download-models-1-5-0                # no sudo; ML models into ~/autoware_data
source /opt/autoware/1.5.0/setup.bash         # workspace env (ament + ROS)
source /opt/autoware/1.5.0/autoware-env.bash  # DDS/CycloneDDS/Qt config
```

### 1.7.1

From 1.7.1-2 the ML models are downloaded per user, as for 1.5.0-3 and 1.9.0
(see "ML models" below). 1.7.1-1 instead needed the separate `autoware-data` deb
installed beside the localrepo.

```bash
sudo dpkg -i autoware-localrepo-1-7-1_1.7.1-2ubuntu2204_all.deb
sudo /usr/share/autoware/1.7.1/setup-prerequisites.sh
sudo apt update
sudo apt install autoware-full-1-7-1
sudo /usr/share/autoware/1.7.1/activate-dds-config.sh  # AFTER install -- see note below
autoware-download-models-1-7-1                          # as your own user, not sudo
source /opt/autoware/1.7.1/setup.bash
source /opt/autoware/1.7.1/autoware-env.bash
```

### 1.9.0

The localrepo carries every package except the ML models (~0.2 GiB). The
models are downloaded afterwards, **as the user who launches Autoware, without
sudo** — see "ML models (1.5.0-3+, 1.7.1-2+, 1.9.0)" below for why.

```bash
sudo dpkg -i autoware-localrepo-1-9-0_1.9.0-1jetpack62_all.deb  # or 1ubuntu2204 for amd64
sudo /usr/share/autoware/1.9.0/setup-prerequisites.sh
sudo apt update
sudo apt install autoware-full-1-9-0        # ROS packages, maps, model downloader
sudo /usr/share/autoware/1.9.0/activate-dds-config.sh
autoware-download-models-1-9-0              # no sudo; into ~/autoware_data/ml_models
source /opt/autoware/1.9.0/setup.bash
source /opt/autoware/1.9.0/autoware-env.bash
```

### ML models (1.5.0-3+, 1.7.1-2+, 1.9.0)

`autoware-full-1-9-0` depends on `autoware-model-downloader-1-9-0`, which
installs `autoware-download-models-1-9-0` (a stdlib-only Python script in
`/opt/autoware/1.9.0/bin/`) and the manifest it reads,
`/opt/autoware/1.9.0/share/autoware-model-downloader/models.tsv`: one line
per file with its topic group, path, sha256 and upstream URL. `genpkg.py`
writes the manifest from the same `tasks.yaml` that generates the
`autoware-data` packages, so the two always list the same files.

**Why a user-owned directory, not the deb.** Autoware's launch files default
`data_path` to `$HOME/autoware_data` (up to 1.7.1) or
`$HOME/autoware_data/ml_models` (from 1.9.0), and every TensorRT node writes its
compiled `.engine` next to the `.onnx` it reads
(`autoware_tensorrt_common`, `TrtCommonConfig`: the engine path defaults to the
onnx path with the extension replaced). A deb installs into root-owned
`/opt/autoware/1.9.0/data`, where that write fails with
`Fail to open engine file`, the node exits, and the engine build is repeated on
every launch. Nothing points `data_path` at `/opt` either. Downloaded into the
user's default `data_path`, the models are where the launch looks by default and
the engines can be cached beside them.

What the script guarantees:

- **Refuses to run as root** unless `--dir` is given. `sudo` would write into
  `/root` or leave root-owned files where TensorRT cannot write.
- **Verifies every file** against the manifest's sha256, resumes partial
  downloads (`.part` files), and skips files that already verify, so a re-run
  is cheap. Tarballs are extracted, deleted, and remembered with a
  `.<name>.sha256` stamp.
- **Removes a stale engine** (`<stem>.engine`, `<stem>.json`) when it replaces
  an `.onnx`. TensorRT only checks that a cached engine matches its own
  version, not the model it was built from, so an old engine would otherwise
  be loaded in place of the new model.
- **Stamps the directory** with `.autoware-version` and refuses to mix versions
  without `--force`, because several models differ between releases. Keep a
  second version apart with `--dir ~/autoware_data-<ver>` and launch with
  `data_path:=`.
- **Follows the version's default `data_path`**: `~/autoware_data` for 1.5.0
  and 1.7.1, `~/autoware_data/ml_models` from 1.9.0 (`DATA_SUBDIR`, from the
  install prefix's version). Until 1.9.0-humble-3 / 2.1.0-humble-2 /
  2.1.0-jazzy-2 it used `~/autoware_data` for every version, which 1.9.0+
  launches never read. If it finds this version's models there (by the
  stamp) and nothing at the new default, it stops with the `mv` command.
- **Subsets**: `--list`, `--group vision|perception3d|planning`,
  `--only lidar_centerpoint,tensorrt_yolox`. A lidar-only vehicle needs tens
  of MB, not 2.4 GB.
- **Offline**: install the `autoware-data-1-9-0*` debs (release assets) with
  `dpkg -i`, then `autoware-download-models-1-9-0 --link-from
  /opt/autoware/1.9.0/data` builds a writable tree of symlinks to them.

Hosts: 74 files on `awf.ml.dev.web.auto`, 3 on `autoware-files.s3`, and
CenterPoint from Hugging Face (`AutowareFoundation/lidar_centerpoint`,
revision `v3.0`, public, no token). Upstream fetches CenterPoint with
`hf download` rather than `get_url`; `genpkg.py` resolves such snapshots to
per-file URLs and checksums through the Hugging Face API, and now aborts on any
download command it cannot translate. Before that, the 1.9.0 `autoware-data`
debs silently lacked `lidar_centerpoint`.

### `activate-dds-config.sh` must run AFTER `apt install`

It applies `/etc/sysctl.d/10-cyclone-max-<ver>.conf` and enables
`multicast-lo-<ver>.service` — both shipped by **autoware-config**, which
arrives with `autoware-full`. Run before that, it finds neither file.

Until 1.9.0 the docs and every `test/Dockerfile` had it in the wrong position,
where it warned twice and exited 0 — so it looked like it had worked while
applying nothing, and users ran without the CycloneDDS buffer and fragment
tuning that large messages (point clouds, images) depend on. The 1.9.0 script
now exits non-zero with an explanatory message if the config files are absent,
so the mistake cannot pass silently again. 1.5.0 and 1.7.1 ship the old
warn-and-continue script; their ordering is corrected above.

### Testing the install

```bash
ros2 launch autoware_launch planning_simulator.launch.xml \
  map_path:=/opt/autoware/<version>/share/autoware_maps/sample-map-planning \
  vehicle_model:=sample_vehicle \
  sensor_model:=sample_sensor_kit
```

### Uninstallation

```bash
sudo /usr/share/autoware/<version>/uninstall-autoware.sh            # packages; keeps config + localrepo
sudo /usr/share/autoware/<version>/uninstall-autoware.sh --purge    # also config, localrepo, /opt/autoware/<version>
rm -rf ~/autoware_data                                                # models: per user, never touched by the script
```

The script is generated from one template for every version and platform; edit
all copies together (`<ver>/<platform>/packages/autoware-localrepo/src/`). It
matches packages by its own version suffix only (there is deliberately no
option to remove other versions), so acados, autoware-data parts and the
downloader are covered without a list. Autoremove is offered separately,
after listing what it would take, because it also removes the system
packages Autoware pulled in (over 1,100 in a clean container).

Versions coexist: package names and install prefixes carry the version. The
one shared path, `/usr/bin/apply-autoware-theme`, is per version from
autoware-theme 1.5.0-2 / 1.7.1-2 / 1.9.0-1 on.

## Directory Structure

```
autoware-localrepo/
├── 1.5.0/                        # Autoware 1.5.0 version
│   ├── amd64/                    # colcon2deb build for x86_64
│   │   ├── packages/             # Debhelper meta-packages (all have -1-5-0 suffix)
│   │   │   ├── autoware-config/      # CycloneDDS config, setup scripts
│   │   │   ├── autoware-theme/       # RViz theme/icons (bundled)
│   │   │   ├── autoware-data/        # ML models (bundled, split files)
│   │   │   ├── autoware-ros-packages/# Meta-package for ALL ROS debs
│   │   │   ├── autoware-maps/        # Sample maps for planning sim
│   │   │   ├── autoware-localrepo/   # Bundled APT repo package
│   │   │   └── autoware-full/        # Complete install meta-package
│   │   ├── test/                 # Test infrastructure
│   │   │   ├── sim/              # Planning simulation scripts
│   │   │   ├── run.sh            # Docker test launcher
│   │   │   └── Dockerfile        # Test container
│   │   ├── build/                # colcon2deb output (ROS .debs)
│   │   └── justfile
│   ├── jp62/                     # colcon2deb build for JetPack 6.2 (arm64)
│   │   └── ...                   # Same structure as amd64/
│   ├── arm64/                    # arm64 server (SBSA, not Jetson); same structure
│   ├── amd64-cpu/                # GPU-free x86_64; GENERATED from amd64/ by scripts/derive-cpu.py
│   └── arm64-cpu/                # GPU-free arm64;  GENERATED from arm64/ by scripts/derive-cpu.py
├── 1.7.1/                        # Autoware 1.7.1 version (same layout)
│   ├── amd64/
│   ├── jp62/
│   ├── arm64/
│   ├── amd64-cpu/
│   └── arm64-cpu/
├── 1.9.0/                        # Autoware 1.9.0 version
│   ├── amd64/                    # built E2E (2026-08); see 1.9.0/HANDOFF.md
│   │   ├── debian-overrides/     # 19 targeted patches (LTO, Replaces, acados deps)
│   │   └── packages/autoware-acados-1-9-0/  # acados runtime deb (not a ROS pkg)
│   ├── jp62/
│   ├── arm64/                    # arm64 server (SBSA, not Jetson)
│   ├── amd64-cpu/
│   └── arm64-cpu/
├── 2025.02/                      # rolling snapshot layout
└── justfile                      # Top-level build automation
```

Each version/arch directory is self-contained with its own packages/, build/, and justfile.

**Never edit a `*-cpu/` directory by hand.** It is the CUDA sibling with the
GPU parts removed (base image, NVIDIA libraries, NVCC flags, test image), plus a
headless planning-simulator smoke test. Fix the sibling, then run
`scripts/derive-cpu.py <ver>/<arch>`; `scripts/derive-cpu.py --check-all` fails
on drift. See BUILDING.md, "GPU-free (CPU-only) builds".

### JetPack Directory Naming

Jetson builds use JetPack version suffixes instead of architecture:
- `jp60/` - JetPack 6.0 (L4T R36.3, CUDA 12.2)
- `jp62/` - JetPack 6.2 (L4T R36.4, CUDA 12.6)

Non-Jetson arm64 servers (SBSA: Grace, Ampere Altra with A100/H100) use an
`arm64/` directory instead. See [arm64 server builds](#arm64-server-builds-sbsa).

### arm64 server builds (SBSA)

Each `<ver>/arm64/` is the version's amd64 recipe with these differences, and
nothing else; every directory's README.md has the table:

- **Same base image.** The ghcr `autoware-base` tags are multi-arch, so the
  `FROM` line is unchanged. The arm64 variants pull CUDA, cuDNN and TensorRT
  from NVIDIA's `ubuntu2204/sbsa` repo.
- **TensorRT 10.3.0.26-1+cuda12.5.** It is the newest TensorRT in the sbsa
  repo (amd64 uses 10.8) and the version upstream Autoware's own `arm64.env`
  picks. The Dockerfile pins it with `--allow-downgrades`, and
  `setup-prerequisites.sh` installs the same runtime.
- **`NVCC_APPEND_FLAGS` adds sm_80, sm_90 and compute_75 PTX.** Upstream's
  CUDA packages hardcode sm_75/86/87/89 (plus 101/120 on CUDA 12.8), which
  leaves out A100 and H100/GH200: the packages install and then fail at the
  first kernel launch. The env var adds the architectures without patching
  any source. compute_75 PTX is there because an explicit `-gencode` drops
  nvcc's default PTX for packages that set no architecture of their own
  (trt_batched_nms), which would otherwise run on sm_80/sm_90 only.
- **Version suffix `ubuntu2204sbsa`** in the localrepo changelog, so the
  arm64 bundle does not share a file name with the amd64 one in a release.
- **`setup-prerequisites.sh`** uses the sbsa CUDA repo and the
  `_arm64-sbsa.deb` spconv/cumm assets, and refuses to run on a Jetson
  (`/etc/nv_tegra_release`). It reads the ros-apt-source version from the
  release redirect, not the GitHub API, whose 60 requests/hour limit a
  shared address exhausts.
- `python3-torch` is dropped from `rosdep-packages.txt` (no arm64 apt
  package). 1.5.0 carries the jp62 LTO overrides; 1.9.0 builds acados
  natively (`Architecture: any`) and uses the arm64 tera renderer.

Build natively on an arm64 host. QEMU cross-builds are a last resort (see
BUILDING.md for the ASLR workaround).

**colcon2deb must be at 13b4138 or later on Ubuntu 5.15 hosts.** Before it,
phase 8 ran `fakeroot-sysv`, whose SysV message queues are freed with the
container's IPC namespace on exit; on 5.15.0-176 that path (`free_ipc`,
`freeque`) oopsed in `percpu_counter_add_batch` and panicked an arm64 build
host twice, each time as a colcon2deb container exited.

## Key Commands

### Build Everything (ROS + Meta-packages + Localrepo)

```bash
# From version/arch directory (e.g., 1.5.0/amd64/)
just all        # Runs: ros → meta → localrepo
```

### Build ROS Packages (requires Docker + colcon2deb)

```bash
# x86_64 build
cd 1.5.0/amd64
just ros

# ARM64/Jetson build (requires QEMU on x86 host - very slow)
cd 1.5.0/jp62
just ros

# Monitor build progress (colcon2deb >= 0.4 log layout)
tail -f build/logs/latest/phases/phase4_build_src.log   # colcon compile
ls build/logs/latest/packages/<pkg>/                    # per-package dh logs
cat build/logs/latest/reports/summary.txt               # final tally
```

### Build Meta-Packages

```bash
# Build all meta-packages (auto-generates autoware-ros-packages deps)
just meta

# Or individually
cd packages/autoware-config && dpkg-buildpackage -us -uc -b
```

The `just meta` recipe:
1. Runs `packages/autoware-ros-packages/genpkg.sh` to auto-generate dependencies from `build/debs/`
2. Builds packages in parallel: autoware-config, autoware-theme, autoware-data, autoware-ros-packages, autoware-maps
3. Builds autoware-full last (depends on others)

**Note:** Package names have version suffix (e.g., `autoware-full-1-5-0`) to allow multiple Autoware versions to coexist.

### Build Bundled Localrepo Package

```bash
# Creates autoware-localrepo with all packages bundled inside
just localrepo
```

This copies all .debs into `packages/autoware-localrepo/repo/`, generates Packages index, and builds the final autoware-localrepo package.

### Clean Commands

```bash
# Clean meta-package artifacts only (preserves build/ with ROS packages)
just clean

# Clean ROS build (WARNING: takes hours to rebuild!)
just clean-ros   # Prompts for confirmation
```

### Run Installation Test

```bash
# Test autoware-localrepo installation in clean Docker container
just test
```

The test verifies:
1. Prerequisites install correctly (ROS2, CUDA libs, TensorRT, SpConv)
2. autoware-full installs without package conflicts
3. `setup.bash` and `autoware-env.bash` source correctly
4. Env vars set: `AUTOWARE_HOME`, `RMW_IMPLEMENTATION`, `CYCLONEDDS_URI`
5. ROS2 can see all Autoware packages

### Stage and Publish a Release

Releases are built and published by hand, on the machine that built them;
there is no CI (a cold build needs hours and ~100 GB, beyond GitHub's hosted
runners). The x86 host builds amd64; the arm64 server builds arm64 and jp62.

```bash
# On each build host, per <version>/<platform> it built:
just download-data download-theme   # once; fetches what downloads.txt lists
just all && just test && just release   # stages packages/release/ + SHA256SUMS.txt

# Then, from the repository root, attach them to a DRAFT release:
scripts/publish-release.sh --dry-run 1.9.0-1 1.9.0/arm64 1.9.0/jp62   # see what it would do
scripts/publish-release.sh 1.9.0-1 1.9.0/arm64 1.9.0/jp62             # arm64 server
scripts/publish-release.sh 1.9.0-1 1.9.0/amd64                        # x86 host
```

Each version gets two releases, so visitors do not take the offline model
packages for part of the install:

- `<version>-<rev>` (`1.9.0-1`): the localrepo debs, one per platform.
- `data-<dataver>` (`data-1.9.0-1`): the optional `autoware-data` debs, for
  offline installs. `<dataver>` is the data debs' own version, which changes
  only when the models do, so localrepo revisions share a data release; the
  script reuses a published one whose debs match.

Notes come from `release-notes/<tag>.md` for both, and must be committed
first. `publish-release.sh` verifies the staged files against their
`SHA256SUMS.txt`, creates each draft at HEAD (which must be on origin) if it
does not exist, and uploads each platform's localrepo deb. It refuses to
overwrite a localrepo deb that differs unless given `--replace`. The
`autoware-data` debs are architecture-independent, so whichever host
publishes first attaches them and later hosts keep those. After every run it
rewrites each release's `SHA256SUMS.txt` from the digests GitHub records, so
the file covers all platforms. It never publishes: review the drafts, then
publish on GitHub or with `gh release edit <tag> --draft=false`.

Publishing is outward-facing: run it only when the maintainer has asked for
that release.

### Run Planning Simulation Test

```bash
# From version/arch directory
./test/sim/run.sh [map_path]
```

## Build Practices (learned on 1.9.0)

### colcon2deb behavior to rely on

- **Pipelined phases**: colcon (phase 4) runs concurrently with debian
  generation, and each package's .deb build starts as soon as colcon
  finishes that package. Wall-clock ≈ max(compile, packaging), not sum.
- **Fingerprint caching**: unchanged packages skip phases 7/8. Changing
  the builder image invalidates *all* fingerprints (image ID is a
  fingerprint input) — one full repackaging pass after any Dockerfile
  change is expected. Warm no-change rerun: ~1-6 min; one-package
  change: ~10-20 min; cold amd64 1.9.0: ~2-2.5 h (dominated by the dh
  pass and the throttled ghcr image pull).
- **Exit codes are trustworthy**: phase failures and per-package
  failures both exit non-zero; packages colcon finished before a
  failure still produce debs.
- **Never run two builds against the same version/arch dir** (no lock
  yet): stopping a log monitor does not stop the container — check
  `docker ps` before relaunching, or two containers will race in the
  shared workspace and corrupt each other's dh builds.

### debian-overrides are targeted patches, not a cache

colcon2deb (>= current main) regenerates debian metadata itself and
never writes into `debian-overrides/`. Keep only real deltas there —
each override is a complete `debian/` dir harvested from
`build/packaging/<pkg>/debian/` and then patched. 1.9.0 carries 19:
17 CUDA packages with `optimize=-lto` in rules (fatbin conflicts), 2
with `Replaces:`/`Depends:` edits. Do **not** freeze all packages'
bloom output as overrides — it goes stale on any version/prefix change.

### Upstream workspace bugs → fork patch branches

Carry source fixes on `NEWSLabNTU/autoware_universe` branches named
`<version>-patches` (pinned tag + fixes), then repin the `<version>-ws`
submodule and bump the localrepo submodule pointer. Existing branches:
`1.5.0-patches` (system_monitor missing rclcpp includes),
`1.9.0-patches` (acados codegen flock-serialized — CMake duplicates
custom-command recipes per consuming target, so parallel make ran the
generator twice; a stamp file alone is NOT sufficient).

**Build bugs only.** A `<version>-patches` branch carries what stops the
build on this workspace and nothing else: missing includes, codegen
races, toolchain incompatibilities. Not features, not behaviour changes,
not backports of pending upstream PRs — even correct ones, even ones a
downstream project is waiting on.

The reason is what these Debians are for. `/opt/autoware/<version>`
being official Autoware is what makes it a baseline anyone can reason
about: what it does is what upstream does, and a bug reproduced against
it is reportable. A behaviour patch in here is invisible from every
launch file and every `apt` listing on the vehicle, so the next person
to hit the difference has no thread to pull. Vehicle-side patches belong
in the vehicle repository (AutoSDV, 2026-golf-cart) or a submodule of
it, where they are named in the source tree that ships them.

This is not hypothetical: three commits adding CUDA crop box and random
downsample filters (autowarefoundation/autoware_universe#13301) and one
fixing a log flood were cherry-picked onto `1.5.0-patches` and the ws
submodule repinned, to let AutoSDV drop a submodule before the PR
merged. Reverted; the commits live on `1.5.0-cuda-filters`, which
nothing pins.

Because the documented flow is "commit on `<version>-patches`, then
repin `<version>-ws`", a branch carrying extra commits hands them to the
next person who follows it correctly. Keep the branch equal to
tag + build fixes so repinning to its tip is always safe.

### Non-ROS build dependencies

If a workspace package needs a non-ROS library (no package.xml, no
official deb), give it its own debhelper package dir under `packages/`
and add `Depends:` to the consumers via debian-overrides. Example:
`packages/autoware-acados-1-9-0/` builds acados v0.5.3 from the pinned
tag into `/opt/autoware/<version>` (dh_shlibdeps needs
`-l$(DESTROOT)/opt/autoware/<version>/lib` for intra-package sonames).
The builder image additionally needs the full upstream layout at
`/opt/acados` (source + venv + tera renderer) because the codegen step
hardcodes those paths.

## Release Practices (learned on 1.5.0-humble-4 / -5, 2026-11)

### Tags name the distro; Debian versions do not

Release tags are `<version>-<distro>-<rev>` (`1.5.0-humble-4`,
`2.1.0-jazzy-1`). The localrepo deb's version stays `<version>-<rev><suffix>`
(`1.5.0-4ubuntu2204`). Anything that turns a tag into a deb file name or
compares installed versions must drop the distro first; comparing
`1.5.0-4` against `1.5.0-humble-4` with `dpkg --compare-versions` calls the
install older forever (the golf cart's installer had exactly that bug).
`scripts/publish-release.sh` accepts the old `<version>-<rev>` form only for
releases that already exist.

### A rebuild must change the ROS packages' versions

colcon2deb always writes Debian revision 0 (`0.48.0-0jammy`). Rebuilt ROS
debs under an unchanged version are invisible to `apt upgrade`: 1.5.0-humble-4
fixed six libraries, yet a 1.5.0-3 host that upgraded kept all of them broken
(75 packages with new files under old versions). Set `ros-revision` (see
"Publishing a Release") whenever the ROS packages are rebuilt, and never for
a meta-only release.

### CMake exports must not name the build container

colcon2deb builds against `/output/workspace/install/<pkg>`. A package that
passes `${dep_INCLUDE_DIRS}` or a source directory to a PUBLIC include exports
that path, and CMake then refuses every project that links to it ("Imported
target ... includes non-existent path"). Running the nodes is not affected, so
every release up to 1.5.0-humble-5, 1.7.1-2, 1.9.0-humble-3, 2.1.0-humble-2
and 2.1.0-jazzy-2 shipped it and `just test` passed. Every version's
`just localrepo` now rewrites the paths with `scripts/fix-export-paths.py`,
and `test/check-exports.sh` builds a small project against each affected
package. The script gives only the packages it changes the revision named in
the justfile: the localrepo revision the fix first shipped in (1.5.0: 6,
1.7.1: 3, 1.9.0: 4, 2.1.0: 3, 2.1.0-jazzy: 3, on its branch). Raise that
number only when what it writes into them changes; `ros-revision` stays for
real rebuilds. The affected set differs by version (nebula split its packages
between 1.5.0 and 1.7.1), so a new version needs its own check list: run the
script, and give `check-exports.sh` one line per package it reports.

### Test the upgrade, not only the fresh install

`just test` installs into a clean container, so it cannot see the problem
above. Before publishing a revision, install the previous published release
in an `ubuntu:22.04` container, then `dpkg -i` the new localrepo,
`apt update && apt upgrade`, and run the check that proves the fix. The
release notes' upgrade section must be the commands that test ran.

### Gate every release on a link check of the installed tree

ROS Humble dependencies change ABI underneath us: diagnostic_updater 4.0.7
(2026-07) moved `Updater`'s vtable into `libdiagnostic_updater.so`, and every
package that used `Updater` without `ament_target_dependencies(diagnostic_updater)`
built fine and failed at dlopen, depending on load order. `just test` passed.
What catches it: after a clean install with the deb's own
`setup-prerequisites.sh`, run `ldd -r` over every ELF under
`/opt/autoware/<version>` and classify undefined symbols. Undefined functions
in plugin libraries are normal (resolved by the loader); an undefined DATA
symbol (vtable, typeinfo) is a load failure. Compare against the previous
release's baseline and explain every new file. The same check found the
missing `cuda-cudart` (below).

### setup-prerequisites.sh must install the CUDA runtime

Twice a release shipped CUDA packages without `cuda-cudart-<ver>` in
`setup-prerequisites.sh` (1.9.0-1, 1.5.0-3): the math libraries were there,
`libcudart.so.12` was not, and every GPU node failed on a host without its
own toolkit. In the link check it shows as `libcudart.so.12 => not found` in
dozens of files. JetPack ships the runtime; only x86_64 and SBSA need it.

### Tie launch defaults to what the packages install

Autoware 1.9.0 moved `data_path`'s default to `~/autoware_data/ml_models`
while the downloader kept writing `~/autoware_data`; nothing noticed for
three releases. The install test now greps `autoware.launch.xml`'s
`data_path` default and checks the downloader wrote there. When packaging
something a launch file consumes, assert the two agree in `test/Dockerfile`.

### Publishing across build hosts

- Create the draft from one host (`scripts/publish-release.sh TAG DIRS...`);
  the other hosts run the same script into it, and it merges
  `SHA256SUMS.txt`. Never publish from a host that did not create the draft.
- Before `--draft=false`, list the assets through the API
  (`gh api repos/NEWSLabNTU/autoware-localrepo/releases --jq ...`) and match
  every size and `digest` against the values recorded when each deb passed
  its gate, then download and read `SHA256SUMS.txt`.
- A draft's `untagged-...` URL changes whenever it is edited; identify drafts
  by `tag_name`, not by URL.
- Retarget the draft to the commit that has the final notes
  (`gh release edit TAG --target <sha> --notes-file ...`) when publishing,
  so the tag carries them.

### Shared build server hygiene

- `/home` is shared and fills up (it hit 0 bytes free on 2026-11-18). A
  set's `build/` is ~60 GB; move old trees aside only briefly, and delete them
  once the release they belong to is published. Check `df` before a build.
- Other users' jobs can push the host into memory reaping, which kills a
  build mid-way. On a busy host set `parallel_jobs: 8` in `config.yaml`, and
  move a killed build's partial `build/` aside before restarting.
- `just meta` rebuilds `autoware-data` and re-downloads its ~2.4 GB of
  models (from S3 this ran at ~68 KiB/s for over an hour). When only one meta
  package changed, build that one and reuse the rest, since `just localrepo`
  takes the newest deb of each from `packages/`:
  `(cd packages/autoware-model-downloader && dpkg-buildpackage -us -uc -b) && just localrepo`.
  The `data-*` release stays as published.

### Committing

Stage explicit paths. `git add -A` on a glob also takes untracked build
outputs that match it (debhelper's `debian/<pkg>/opt/...` staging trees);
check `git diff --cached --stat` for added files before committing. History
is linear and never force-pushed: undo a slip with a follow-up commit.

## Package Types

Each version has the same set of meta-packages. The package name carries the version suffix (e.g., `autoware-full-1-5-0`, `autoware-full-1-7-1`).

| Package                | Arch | Size (1.5.0 / 1.7.1) | Description                              |
|------------------------|------|----------------------|------------------------------------------|
| autoware-config        | all  | 4 KB                 | CycloneDDS config, setup/autoware-env scripts |
| autoware-theme         | all  | 11 KB                | RViz icons and Qt theme (bundled)        |
| autoware-data          | all  | 1.7 GB / 2.0 GB      | ML model files (bundled ONNX files)      |
| autoware-ros-packages  | any  | 4 KB                 | Meta-package depending on ALL ROS debs   |
| autoware-maps          | all  | 17 MB                | Sample maps for planning simulator       |
| autoware-full          | any  | 1 KB                 | Complete Autoware installation           |
| autoware-localrepo     | all  | ~1.9 GB / ~210 MB    | Bundled APT repo. 1.7.1+ excludes autoware-data — see "GitHub 2 GiB Asset Limit". |

### Setup Scripts (in autoware-config)

Scripts installed to `/opt/autoware/1.5.0/`:

| Script                  | Purpose                                              |
|-------------------------|------------------------------------------------------|
| setup.$shell            | Pure ament workspace env (sources ROS + Autoware local_setup). Silent, no subprocesses. Safe for CI/scripts. |
| autoware-env.$shell     | Autoware runtime config (RMW_IMPLEMENTATION, CYCLONEDDS_URI, QT_QPA_PLATFORMTHEME). Requires setup.$shell first. |
| local_setup.$shell      | Standard ament local_setup (generated by colcon2deb) |
| _local_setup_util.py    | Standard ament utility (generated by colcon2deb)     |

**setup.sh AMENT_CURRENT_PREFIX fix**: ROS's `setup.sh` leaks `AMENT_CURRENT_PREFIX=/opt/ros/humble` when `AMENT_SHELL=sh` (sets it in its local_setup loop but never unsets it). Our `setup.sh` explicitly unsets it before sourcing Autoware's `local_setup.sh`. The bash/zsh variants are unaffected because `local_setup.bash`/`local_setup.zsh` determine their own path via `${BASH_SOURCE[0]}` and `${(%):-%N}`.

### Helper Scripts (in autoware-localrepo)

Scripts installed to `/usr/share/autoware/1.5.0/`:

| Script                  | Purpose                                              |
|-------------------------|------------------------------------------------------|
| setup-prerequisites.sh  | Interactive installer for prerequisites (platform-specific) |
| activate-dds-config.sh  | Applies sysctl settings and enables multicast        |
| uninstall-autoware.sh   | Removes all Autoware 1.5.0 packages                  |

**setup-prerequisites.sh** features (common):
- Interactive prompts with y/n/q options (q or Ctrl-C to cancel)
- ROS 2 Humble: Default **Yes** `[Y/n/q]`
- Confirmation step with retry option before installation
- `-y/--yes` flag for non-interactive mode (installs everything)
- `--non-interactive` flag skips all prompts (unspecified components are skipped)
- Uses `mktemp` for temporary files (prevents conflicts between concurrent runs)

**Platform-specific differences:**

| Feature | amd64 | jp62 (JetPack 6.2) |
|---------|-------|---------------------|
| ROS 2 Humble | Optional (default: Yes) | Optional (default: Yes) |
| CUDA runtime | Optional via NVIDIA repo | Pre-installed (not offered) |
| cuDNN | Optional via NVIDIA repo | Pre-installed (not offered) |
| TensorRT | Optional via NVIDIA repo | Pre-installed (not offered) |
| SpConv/Cumm | Optional (default: No) | Optional (default: No) |
| NVIDIA multi-select menu | Yes (4 components) | No (only SpConv) |

**amd64 command-line options:**
`--ros`, `--no-ros`, `--cuda`, `--no-cuda`, `--cudnn`, `--no-cudnn`, `--tensorrt`, `--no-tensorrt`, `--spconv`, `--no-spconv`, `--all-nvidia`, `--no-nvidia`, `--non-interactive`, `-y/--yes`

**jp62 command-line options:**
`--ros`, `--no-ros`, `--spconv`, `--no-spconv`, `--non-interactive`, `-y/--yes`

Note: JetPack 6.2 includes CUDA 12.6, cuDNN 9.3, and TensorRT 10.3 out of the box, so these don't need to be installed separately.

**activate-dds-config.sh** activates the DDS/network configuration installed by autoware-config:
- Applies sysctl settings from `/etc/sysctl.d/10-cyclone-max-1-5-0.conf`
- Enables multicast on loopback via `multicast-lo-1-5-0.service` or direct `ip link` (for Docker)
- Required for optimal CycloneDDS performance with large messages (point clouds, images)

**uninstall-autoware.sh** removes all Autoware 1.5.0 packages:
- Detects all installed packages with `-1-5-0` suffix
- Shows package list and confirms before removal
- Does not remove autoware-localrepo or prerequisites (ROS2, CUDA libs)

## Important Files

### Bundled Source Files (track in git)

Source files are bundled in the package directories instead of downloading during build:

**autoware-data/downloads/** - ML model files (ONNX, tar.gz):
- Large files (>100MB) are split for GitHub: `*.part-aa`, `*.part-ab`, etc.
- Reassembled during build via `cat *.part-* > original_file`
- Split files to track: ptv3.onnx, bevfusion_camera_lidar.onnx, transfusion.onnx, tensorrt_bevdet.tar.gz, tensorrt_rtmdet_onnx_models.tar.gz

**autoware-theme/downloads/** - Theme files (qss, icons)

**autoware-maps/src/** - Sample map zip files

### Generated Files

- `packages/autoware-ros-packages/debian/control` - Auto-generated by `genpkg.sh` from `build/dist/`
- `*/rosdep-packages.txt` - List of rosdep-resolved packages

### Jetson Build Files

Files specific to Jetson/ARM64 builds in `*/jp*/` directories:
- `cuda_init.cmake` - Ensures CUDA is found early for cudnn_cmake_module compatibility
- `opencv-preferences` - APT pinning to prefer Ubuntu OpenCV over L4T version
- `rosdep-packages.txt` - ARM64-specific rosdep packages (some differ from amd64)

### Debhelper Packaging

Each package in `packages/` contains standard debian/ directory:
- `debian/control` - Package metadata and dependencies
- `debian/rules` - Build instructions (uses dh)
- `debian/changelog` - Version history
- `debian/compat` or `debian/debhelper-compat` - Debhelper version
- `debian/postrm` - Post-removal script (for autoware-localrepo: cleans up versioned APT sources)

### Versioned System Paths

All files installed outside `/opt/autoware/1.5.0/` use version suffixes to allow multiple Autoware versions to coexist without dpkg file conflicts:

| File | Installed Path |
|------|---------------|
| Helper scripts | `/usr/share/autoware/1.5.0/` |
| APT source list | `/etc/apt/sources.list.d/autoware-localrepo-1-5-0.list` |
| APT preferences | `/etc/apt/preferences.d/autoware-localrepo-1-5-0.pref` |
| Sysctl config | `/etc/sysctl.d/10-cyclone-max-1-5-0.conf` |
| Systemd service | `/etc/systemd/system/multicast-lo-1-5-0.service` |

### genpkg.sh Script (autoware-ros-packages)

`packages/autoware-ros-packages/genpkg.sh`:
- Auto-generates `debian/control` with dependencies on ALL ROS packages
- Scans `build/dist/` directory for .deb files
- Extracts package names and adds them to Depends field
- Run automatically by `just meta`

### Legacy genpkg.py Scripts

`autoware-data/genpkg.py` and `autoware-theme/genpkg.py`:
- Originally used to generate aria2c download lists
- Now obsolete for 1.5.0 builds (files are bundled)
- May still be useful for generating initial download lists for new versions

## Common Development Tasks

### Adding a New Autoware Version

1. **Prepare workspace in `~/repos/autoware/`**: pull from upstream, create a `<version>-ws` branch, convert vcs repos to submodules with `vcs2git`, push to NEWSLab remote.
2. Copy an existing localrepo version directory (e.g., `1.5.0/`) and rename to the new version.
3. Update version strings: package suffixes (`-1-7-1`), install paths (`/opt/autoware/1.7.1`), file names (sysctl, APT source, etc.).
4. Regenerate `autoware-data` and `autoware-theme` packages with
   `python3 genpkg.py --suffix <x-y-z> --install-dir /opt/autoware/<version>`
   (both genpkg scripts take these flags now; the old "restore the suffix
   by hand afterwards" step is obsolete).
5. Update justfile if needed.
6. Check the new workspace for upstream build bugs; carry fixes on a
   NEWSLabNTU/autoware_universe `<version>-patches` branch and repin the
   ws submodule (see Build Practices below).

### Publishing a Release

1. **Tag the autoware repo** at the workspace commit the build used
   (`git -C <version>/<arch>/source rev-parse HEAD`), with the release tag
   `<version>-<distro>-<rev>`. Skip it when the sources did not change: a
   meta-only release names the previous source tag in its notes.
   ```bash
   cd ~/repos/autoware
   git tag -a 1.5.0-humble-4 <commit> -m "Autoware 1.5.0-humble-4 (NEWSLab build)"
   git push newslab 1.5.0-humble-4
   ```
2. **If the release rebuilds the ROS packages**, set each set's
   `ros-revision` to the new localrepo revision (1.5.0 justfiles only so
   far). colcon2deb always writes revision 0 (`0.48.0-0jammy`); rebuilt debs
   under the old version are invisible to `apt upgrade`, which is how
   1.5.0-humble-4 left 1.5.0-3 hosts broken. `just localrepo` restamps them
   with `scripts/restamp-ros-debs.sh` (control Version only, files byte for
   byte). Leave it unchanged for a meta-only release (1.9.0-humble-3), or
   every host reinstalls ~450 unchanged packages.
3. **Build, test, stage** (per arch):
   ```bash
   cd <version>/<arch>
   just all       # ROS debs → meta → localrepo
   just test      # verify install in clean Docker
   just release   # stage artifacts under packages/release/
   ```
4. **Publish to `NEWSLabNTU/autoware-localrepo`**:
   ```bash
   gh release create <version>-<rev> --repo NEWSLabNTU/autoware-localrepo \
     --title "Autoware <version>-<rev>" \
     --notes-file release-notes.md \
     <staged-artifacts>
   ```

### Release asset hosting (the 2 GiB limit)

GitHub release assets are capped at 2 GiB each. The three releases handle this differently:

| Version | Shape | Assets |
|---------|-------|--------|
| 1.5.0 | bundled to 1.5.0-2; downloaded by the user from 1.5.0-3 | one ~1.85 GiB localrepo deb; from 1.5.0-3 ~0.2 GiB plus an optional `autoware-data-1-5-0` (~1.7 GiB) for offline sites |
| 1.7.1 | data split out | `autoware-localrepo` (~210 MiB) + `autoware-data` (~1.9 GiB), both `dpkg -i`'d |
| 1.9.0 | models downloaded by the user | `autoware-localrepo` (~0.2 GiB); optional `autoware-data-{vision,perception3d,planning}` debs for offline sites, each < 1 GiB |

1.9.0 briefly bundled the three data payload debs into `pool/main/` (commit
`00f17729`), which took the localrepo to ~2.43 GiB and needed split parts.
That was reverted in favour of `autoware-download-models-1-9-0` (see "ML models
(1.9.0+)"): the models are 2.4 GB of a 2.6 GB bundle and cannot be used from a
root-owned `/opt` directory anyway. `just release` stages the localrepo, the
data debs and `SHA256SUMS.txt`, and fails if any asset reaches 2 GiB.

### Deploying to a hosted APT repository (Synology NAS)

The bundled repo tree is already a valid *flat* apt repository — `Packages` +
`Packages.gz` at the root, `pool/main/` beneath, `Filename:` paths relative to
the root. Serving it over HTTP needs no re-layout; only the source line changes
from `file:/opt/autoware/<ver>/repo` to an `https://` URL.

**One-time setup** (per build host):

```bash
cd 1.9.0/jp62
cp deploy.env.example deploy.env       # gitignored -- this repo is PUBLIC
$EDITOR deploy.env                     # NAS host/user/path, public URL, GPG key id
```

Generate a signing key if you don't have one. Keep the private half on the
build host and back it up — losing it forces every client to re-import:

```bash
gpg --quick-generate-key "NEWSLab Autoware Repository <you@example.com>" rsa4096 sign never
gpg --list-secret-keys --keyid-format=long     # copy the key id into deploy.env
```

On the NAS: DSM → Control Panel → Terminal & SNMP → **Enable SSH service**,
then `ssh-copy-id user@nas`. Serve `NAS_PATH` with Web Station, and issue a
certificate via DSM's built-in Let's Encrypt client so the URL is `https://`.

**Each release:**

```bash
just all                # ros -> meta -> localrepo (assembles repo/)
just deploy             # sign + rsync + atomic publish
just localrepo-remote   # thin bootstrap deb pointing at the NAS
```

`just deploy` generates `Release` with `apt-ftparchive`, signs `InRelease` and
`Release.gpg`, exports the **public** key beside them, then rsyncs into
`<target>.staging` and swaps a symlink. The swap matters: without it a client
running `apt update` mid-upload fetches a `Packages` index referencing `.deb`
files that have not landed yet. Uploads are incremental — the staging dir is
seeded from the published tree with `cp -al`, so a rebuild that changes three
packages transfers three packages, not 2.5 GB.

**Two localrepo variants, deliberately:**

| Package | Size | Use |
|---------|------|-----|
| `autoware-localrepo-1-9-0` | ~0.2 GiB | offline / air-gapped; carries every package except the models |
| `autoware-localrepo-remote-1-9-0` | ~6 KB | networked; source line + public key + helper scripts |

They declare `Conflicts:`/`Replaces:` on each other, so a machine has one or
the other. Neither carries the models; users run
`autoware-download-models-1-9-0` with either.

**Never commit `deploy.env`, a private key, or NAS credentials.** This
repository is public on GitHub; `.gitignore` covers `deploy.env`, `*.private.key`,
`*.gpg-private` and `secring.*`, but the guard is only as good as the habit.
Only the public key is ever shipped.

**Verified end to end** (against a local HTTP server standing in for the NAS):
apt fetches `InRelease`, validates the signature, resolves all 497 packages,
and installs over HTTP. Tampering with `Packages.gz` makes `apt-get update`
exit 100 with a hash mismatch and the injected package never becomes visible —
so the signature chain is actually enforced, not merely present.

### Modifying Package Dependencies

Edit `debian/control` in the respective package directory.

**Note:** `autoware-ros-packages/debian/control` is auto-generated by `genpkg.sh` - do not edit manually. For autoware-full, update the `Depends:` field directly.

### Debugging Build Failures

```bash
# Check build logs
cat packages/autoware-config/debian/autoware-config/*.log

# Build with verbose output
DH_VERBOSE=1 dpkg-buildpackage -us -uc -b
```

### Cleaning Build Cache for Specific Packages

To rebuild specific packages after fixing issues, clean their CMake cache inside the container:
```bash
# Clean specific package build cache (run inside container to avoid permission issues)
docker run --rm --platform linux/arm64 \
  -v "$(pwd)/build:/output" IMAGE_NAME \
  rm -rf /output/sources/build/PACKAGE_NAME

# Then rebuild with skip flags to speed up
colcon2deb --workspace source --config config.yaml \
  --skip-rosdep-install --skip-copy-src --skip-gen-rosdep-list
```

## Known Issues

### Makefile Heredoc Syntax

Don't use heredoc (`<< 'EOF'`) in debian/rules - it causes "missing separator" errors. Write content to files separately instead.

### Install Path in debian/rules

Always use `$(CURDIR)/debian/<package-name>/` for install destinations, not `$(DESTDIR)/`. Use version-specific paths under `/opt/autoware/<version>/`. Example:
```makefile
install -d $(CURDIR)/debian/autoware-config/opt/autoware/1.5.0/config
```

### Build Performance with Gzip Compression

For large packages (autoware-data, autoware-localrepo, autoware-maps, autoware-rosbag-sample), use gzip instead of xz compression for faster builds:
```makefile
override_dh_builddeb:
	dh_builddeb -- -Zgzip
```

### Splitting Large Files for GitHub (100MB limit)

Files larger than 100MB must be split for GitHub. Use `split` command:
```bash
# Split into 50MB chunks
split -b 50M large-file.onnx large-file.onnx.part-

# Results in: large-file.onnx.part-aa, large-file.onnx.part-ab, etc.
```

In `debian/rules`, reassemble before use:
```makefile
override_dh_auto_build:
	cat downloads/large-file.onnx.part-* > downloads/large-file.onnx
```

Add reassembled files to `.gitignore` (track only split parts):
```gitignore
downloads/large-file.onnx
```

### Unzip Non-Interactive Mode

When extracting zip files during rebuild, use `-o` flag to prevent prompts:
```makefile
override_dh_auto_build:
	unzip -qo src/sample-map.zip -d src/
```

## Jetson/ARM64 Build Issues

### Multi-Arch Setup (QEMU on x86 Host)

Building ARM64 Docker images on an x86_64 host requires QEMU user-mode emulation. This is a one-time setup.

**Install QEMU:**
```bash
sudo apt install qemu-user-static
```

**Register QEMU with Docker (with credential support for setuid binaries):**
```bash
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes --credential yes
```

The `--credential yes` flag is critical - it sets binfmt flags to `OCF` which allows setuid binaries like `sudo` to work properly inside emulated containers. Without it, you'll see:
```
sudo: effective uid is not 0, is /usr/bin/sudo on a file system with the 'nosuid' option set...
```

**Verify registration:**
```bash
cat /proc/sys/fs/binfmt_misc/qemu-aarch64
# Should show: flags: OCF
```

**Note:** The registration persists across reboots on most systems, but may need to be re-run after kernel updates or Docker daemon restarts.

### Cross-Compilation Platform Flag

When building arm64 Docker images on amd64 host, `--platform linux/arm64` is required. The `config.yaml` must include:
```yaml
docker:
  platform: linux/arm64
```

### OpenCV Version Conflict (L4T vs Ubuntu)

NVIDIA L4T base images have OpenCV 4.8.0 pre-installed (NOT via APT). Ubuntu provides 4.5.4. This causes CMake conflicts:
```
The imported target "opencv_core" references the file "/usr/lib/libopencv_core.so.4.8.0" but this file does not exist.
```

**Solution in Dockerfile**: Remove L4T OpenCV files and use APT preferences to force Ubuntu's version:
```dockerfile
RUN rm -rf /usr/lib/libopencv* /usr/lib/cmake/opencv4 /usr/include/opencv4 \
           /usr/local/lib/libopencv* /usr/local/lib/cmake/opencv4 /usr/local/include/opencv4 \
           /usr/share/OpenCV /usr/share/opencv4 /opt/opencv*
COPY opencv-preferences /etc/apt/preferences.d/opencv-preferences
RUN apt update && apt install -y libopencv-dev
```

The `opencv-preferences` file contains APT pinning rules to prefer Ubuntu's OpenCV packages.

### L4T Base Image Has Old CMake

L4T base images ship with CMake 3.14.4 in `/usr/local/bin`, which is too old for Autoware (requires 3.16+).

**Solution**: Remove the old CMake and install from Ubuntu repos:
```dockerfile
RUN rm -f /usr/local/bin/cmake /usr/local/bin/ctest /usr/local/bin/cpack /usr/local/bin/ccmake
RUN apt update && apt install -y cmake
```

Ubuntu 22.04 provides CMake 3.22.1, which:
- Meets Autoware's minimum requirement (3.16+)
- Has working FindCUDA module (deprecated in 3.27+, causes issues in 3.28+)
- Avoids CMake 4.x compatibility issues with older ROS packages

### python3-torch Not Available via APT

`python3-torch` is not in Ubuntu repos for arm64. Comment it out in `rosdep-packages.txt`:
```
# python3-torch  # Not available via apt on arm64/Jetson
```

PyTorch must be installed separately on target using NVIDIA Jetson wheels.

### Docker Volumes and sudo (nosuid)

Docker volume mounts use `nosuid` by default. The colcon2deb helper scripts use `run_privileged()` to handle this - running commands directly when uid=0 instead of using sudo.

### CMake Can't Find CUDA

CMake needs help finding CUDA on L4T images. Add CUDA environment variables to the Dockerfile:
```dockerfile
ENV CUDA_HOME=/usr/local/cuda
ENV CMAKE_CUDA_COMPILER=/usr/local/cuda/bin/nvcc
ENV PATH=/usr/local/cuda/bin:${PATH}
ENV LD_LIBRARY_PATH=/usr/local/cuda/lib64:${LD_LIBRARY_PATH}
```

### cuda_init.cmake for CUDNN Detection

The ROS `cudnn_cmake_module` provides `FindCUDNN.cmake` that requires `CUDA_FOUND` and `find_cuda_helper_libs` macro to be already defined. However, it doesn't call `find_package(CUDA)` first. This causes errors like:

```
Could NOT find CUDNN (missing: CUDNN_LIBRARY CUDNN_INCLUDE_DIR)
```

**Solution**: Use `CMAKE_PROJECT_INCLUDE` to inject CUDA initialization early:

```cmake
# cuda_init.cmake - validates nvcc before calling find_package(CUDA)
if(NOT CUDA_FOUND)
  find_program(_CUDA_NVCC_EXECUTABLE nvcc
    HINTS ENV CUDA_PATH ENV CUDA_HOME
    PATH_SUFFIXES bin
    PATHS /usr/local/cuda/bin
  )

  if(_CUDA_NVCC_EXECUTABLE)
    execute_process(
      COMMAND "${_CUDA_NVCC_EXECUTABLE}" --version
      OUTPUT_VARIABLE _nvcc_version_output
      ERROR_QUIET
      RESULT_VARIABLE _nvcc_result
    )

    # Only call find_package(CUDA) if nvcc output matches expected format
    # FindCUDA.cmake expects "release X.Y" in the version output
    if(_nvcc_result EQUAL 0 AND _nvcc_version_output MATCHES "release [0-9]+\\.[0-9]+")
      find_package(CUDA QUIET)
    endif()
  endif()
endif()
```

**Important**: The nvcc output validation is critical under QEMU emulation. Without it, CMake's `FindCUDA.cmake` may fail with:
```
CMake Error at /usr/share/cmake-3.22/Modules/FindCUDA.cmake:929 (string):
  string sub-command REGEX, mode REPLACE needs at least 6 arguments
```

Configure via `/colcon2deb-setup.sh`:
```dockerfile
COPY cuda_init.cmake /cuda_init.cmake
RUN echo 'export COLCON2DEB_CMAKE_ARGS="-DCMAKE_PROJECT_INCLUDE=/cuda_init.cmake"' >> /colcon2deb-setup.sh
```

### CUDA Architecture Detection Fails in QEMU

When building arm64 Docker images under QEMU emulation, CUDA architecture detection fails:
```
nvcc fatal : Unsupported gpu architecture 'compute_native'
```

This happens because `CUDA_ARCHITECTURES native` tries to detect the GPU but QEMU doesn't expose one.

**Solution**: Set explicit architecture via environment variable in Dockerfile:
```dockerfile
ENV CUDAARCHS=87  # Orin for JetPack 6.x
```

### ASLR Causes Segfaults in QEMU (Kernel ≥6.8.0-50)

On Linux kernels ≥6.8.0-50, QEMU user-mode emulation has a known incompatibility with ASLR (Address Space Layout Randomization) that causes random segmentation faults during C++ compilation:

```
c++: internal compiler error: Segmentation fault signal terminated program cc1plus
```

**Solution**: Temporarily disable ASLR on the host during the build:
```bash
# Disable ASLR before build
sudo sysctl kernel.randomize_va_space=0

# Run the build
just ros

# Re-enable ASLR after build completes
sudo sysctl kernel.randomize_va_space=2
```

**Security note:** Disabling ASLR reduces system security. Only disable it temporarily during builds and re-enable immediately after. For security-critical environments, consider building on native ARM64 hardware instead.

**References:**
- https://github.com/docker/buildx/issues/3170
- https://gitlab.com/qemu-project/qemu/-/issues/1325

### LTO Conflicts with CUDA (fatbinData Symbol)

Ubuntu 22.04 enables LTO (Link Time Optimization) by default via `dpkg-buildflags`. This conflicts with CUDA's fatbin symbols during linking:

```
Error: symbol `fatbinData' is already defined
lto-wrapper: fatal error: make returned 2 exit status
```

**Solution**: Disable LTO in `debian/rules` for CUDA packages only. Add to `debian-overrides/<cuda-package>/debian/rules`:

```makefile
# Disable LTO - causes conflicts with CUDA fatbin symbols
export DEB_BUILD_MAINT_OPTIONS = hardening=+all reproducible=+fixfilepath optimize=-lto
```

CUDA packages requiring this fix (24 packages):
- autoware_bevfusion, autoware_calibration_status_classifier, autoware_camera_streampetr
- autoware_cuda_pointcloud_preprocessor, autoware_cuda_utils, autoware_diffusion_planner
- autoware_image_projection_based_fusion, autoware_lidar_centerpoint, autoware_lidar_frnet
- autoware_lidar_transfusion, autoware_probabilistic_occupancy_grid_map, autoware_ptv3
- autoware_shape_estimation, autoware_simpl_prediction, autoware_tensorrt_bevformer
- autoware_tensorrt_classifier, autoware_tensorrt_common, autoware_tensorrt_plugins
- autoware_tensorrt_yolox, autoware_traffic_light_classifier, autoware_traffic_light_fine_detector
- bevdet_vendor, cuda_blackboard, trt_batched_nms

### spconv/cumm Required for Perception Packages

`autoware_tensorrt_plugins` requires spconv (sparse convolution) and cumm libraries for BEVFusion and other perception models:
```
Target "autoware_tensorrt_plugins" links to: spconv::spconv but the target was not found.
```

**Solution**: Install pre-built packages from autowarefoundation/spconv_cpp:
```dockerfile
RUN wget -q https://github.com/autowarefoundation/spconv_cpp/releases/download/spconv_v2.3.8%2Bcumm_v0.5.3%2Bcu128/cumm_0.5.3_arm64-jetson.deb && \
    wget -q https://github.com/autowarefoundation/spconv_cpp/releases/download/spconv_v2.3.8%2Bcumm_v0.5.3%2Bcu128/spconv_2.3.8_arm64-jetson.deb && \
    apt-get install -y ./cumm_0.5.3_arm64-jetson.deb ./spconv_2.3.8_arm64-jetson.deb && \
    rm -f cumm_0.5.3_arm64-jetson.deb spconv_2.3.8_arm64-jetson.deb
```

### Build Directory Permission Issues

If you see `Permission denied` errors when trying to `rm -rf build/`:
```
rm: cannot remove 'build/sources/src': Permission denied
```

This indicates that Docker created files owned by root in the mounted build directory.

**Workaround**: Use `sudo rm -rf build/` to clean up, then restart the build.

**Better approach**: Run rm commands inside the container to avoid permission issues:
```bash
docker run --rm --platform linux/arm64 -v "$(pwd)/build:/output" IMAGE_NAME rm -rf /output/sources/build/PACKAGE_NAME
```

**Root cause**: The build runs as root inside the container. The colcon2deb `entry.sh` script uses a `trap` handler to run `chown -R` on exit (success, failure, or interrupt), but in rare cases files may still be left owned by root.

### Debhelper State Files Causing Build Phase Skips

If deb package builds fail with `.obj-aarch64-linux-gnu: No such file or directory`, it means debhelper skipped the configure/build phases because it found stale state files from a previous build.

**Root cause**: Files like `debian/debhelper-build-stamp` and `debian/.debhelper/` directory from previous builds make `dh` think the package is already configured/built.

**Solution**: colcon2deb now automatically cleans these files before copying debian directories. If using an older version, manually clean:
```bash
find build/build -name "debhelper-build-stamp" -delete
find build/build -path "*/debian/.debhelper" -type d -exec rm -rf {} +
```

## Test Infrastructure

The `test/` directory contains Docker-based installation testing:

```
test/
├── Dockerfile      # Test container definition
├── run.sh          # Test launcher script
└── sim/            # Planning simulation test scripts
```

### Running Tests

```bash
# From version/arch directory (e.g., 1.5.0/amd64/)
just test
```

The test builds a Docker container that:
1. Runs `setup-prerequisites.sh -y` (non-interactive, installs everything)
2. Installs `autoware-localrepo-1-5-0.deb`
3. Runs `activate-dds-config.sh`
4. Installs `autoware-full-1-5-0`
5. Verifies `setup.bash` sources correctly and ROS2 sees all packages

### Docker Layer Caching Optimization

The test Dockerfile is structured for optimal layer caching:
1. **Step 1**: Copy and run `setup-prerequisites.sh -y` (cached when unchanged)
2. **Step 2**: Install `autoware-localrepo.deb`
3. **Step 3**: Run `activate-dds-config.sh`
4. **Step 4**: Install `autoware-full-1-5-0`

This design allows Docker to reuse the prerequisites layer when only `autoware-localrepo.deb` changes, avoiding expensive re-downloads of ROS2, CUDA, and TensorRT packages.

`run.sh` copies `setup-prerequisites.sh` separately to the Docker context for this optimization.

## Development Practices

### Temporary Files

Always create temporary files in the project's `tmp/` directory instead of system `/tmp`:
```bash
mkdir -p tmp/
# Use tmp/ for intermediate build artifacts, logs, etc.
```

## Related Projects

- **colcon2deb** (`~/repos/colcon2deb`): Builds ROS packages into .deb files in Docker containers. Used by `*/amd64/` and `*/jp*/` directories. Modified to support `platform` config for cross-compilation. After modifying colcon2deb, reinstall: `cd ~/repos/colcon2deb && just build && pip install --user --force-reinstall dist/*.whl`

### colcon2deb Dockerfile Requirements

colcon2deb is distro-agnostic. If `/colcon2deb-setup.sh` exists in the Docker image, it will be sourced before building. This allows users to set up ROS environment or any other dependencies:

```dockerfile
# Simple ROS setup
RUN echo 'source /opt/ros/humble/setup.bash' > /colcon2deb-setup.sh

# Or for multiple sources / custom setup
COPY my-setup.sh /colcon2deb-setup.sh
```

This approach:
- Optional - works without the script
- Flexible - source anything you need
- Clean - no ENV clutter in Dockerfile
