#!/usr/bin/env python3
"""Rewrite build-container paths in the CMake exports of the ROS debs.

    scripts/fix-export-paths.py REVISION PREFIX DEBDIR

    REVISION  Debian revision given to each deb that is changed, e.g. 3
    PREFIX    where the packages install, e.g. /opt/autoware/2.1.0
    DEBDIR    the ROS debs, fixed in place (`just localrepo` passes its pool,
              so build/debs keeps what colcon2deb wrote)

Why: colcon2deb builds each package against the isolated colcon workspace in
/output/workspace. A package whose CMakeLists.txt passes ${dep_INCLUDE_DIRS}
or a source directory to a PUBLIC include, without $<BUILD_INTERFACE:...>,
exports that absolute path. It exists only in the build container, so on a
user's machine CMake stops with "Imported target ... includes non-existent
path" as soon as something links to the package. Running the nodes is not
affected, which is why the install test did not see it.

What it does, for every *.cmake and *.pc file in the debs:

    /output/workspace/install/<pkg>/<path>   -> PREFIX/<path>
    /output/workspace/src/<...>/include      -> PREFIX/include

Every rewritten path must be a file or directory that one of the debs
installs, and no build path may be left; otherwise the script fails and the
localrepo is not built.

Only debs that needed a change get a new version, so `apt upgrade` replaces
those and leaves the rest installed as they are. A deb that already has a
higher revision (scripts/restamp-ros-debs.sh) keeps it. Files that are not
rewritten are unchanged.
"""
import hashlib
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

BUILD_ROOT = "/output/workspace"
JOBS = min(8, os.cpu_count() or 1)
END = r"(?=[;\"'\s)>:]|$)"
INSTALL = re.compile(re.escape(BUILD_ROOT) + r"/install/[^/;\"'\s)>:]+((?:/[^;\"'\s)>:]*)?)" + END)
SOURCE = re.compile(re.escape(BUILD_ROOT) + r"/src/[^;\"'\s)>:]*/include" + END)


def die(msg: str) -> None:
    sys.exit(f"error: {msg}")


def run(*cmd: str) -> str:
    return subprocess.run(cmd, check=True, stdout=subprocess.PIPE, text=True).stdout


def scan(deb: Path) -> tuple[set[str], bool]:
    """The paths a deb installs, and whether an export file names the build root."""
    listing = run("dpkg-deb", "--contents", str(deb)).splitlines()
    # "drwxr-xr-x root/root 0 2026-11-15 00:00 ./opt/..." with " -> target" on links
    paths = {l.split(None, 5)[5].split(" -> ")[0][1:].rstrip("/") for l in listing}
    if not any(p.endswith((".cmake", ".pc")) for p in paths):
        return paths, False
    tar = subprocess.Popen(["dpkg-deb", "--fsys-tarfile", str(deb)], stdout=subprocess.PIPE)
    out = subprocess.run(
        ["tar", "-xO", "--wildcards", "--ignore-failed-read", "*.cmake", "*.pc"],
        stdin=tar.stdout, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    ).stdout
    tar.stdout.close()
    tar.wait()
    return paths, BUILD_ROOT.encode() in out


def fix(deb: Path, revision: int, prefix: str, installed: set[str]) -> str:
    version = run("dpkg-deb", "-f", str(deb), "Version").strip()
    m = re.fullmatch(r"(.+)-(\d+)([a-z]+)", version)
    if not m:
        die(f"{deb.name}: version {version} is not <upstream>-<n><dist>")
    new_version = f"{m[1]}-{max(revision, int(m[2]))}{m[3]}"
    # Keep the compression colcon2deb used: data.tar.zst -> zstd, data.tar.xz -> xz
    member = next(l for l in run("ar", "t", str(deb)).split() if l.startswith("data.tar"))
    compression = {"zst": "zstd", "xz": "xz", "gz": "gzip"}[member.rsplit(".", 1)[1]]

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "x"
        run("dpkg-deb", "--raw-extract", str(deb), str(root))
        md5sums = root / "DEBIAN/md5sums"
        sums = md5sums.read_text()
        changed = []
        for f in sorted(p for p in root.rglob("*") if p.suffix in (".cmake", ".pc") and p.is_file()):
            text = f.read_text()
            if BUILD_ROOT not in text:
                continue
            rel = f.relative_to(root).as_posix()
            results = set()

            def install(match: re.Match) -> str:
                results.add(prefix + match[1])
                return prefix + match[1]

            def source(_: re.Match) -> str:
                results.add(f"{prefix}/include")
                return f"{prefix}/include"

            text = SOURCE.sub(source, INSTALL.sub(install, text))
            if BUILD_ROOT in text:
                left = re.search(re.escape(BUILD_ROOT) + r"[^;\"'\s)]*", text)[0]
                die(f"{deb.name}: {rel}: no rule for {left}")
            missing = sorted(results - installed)
            if missing:
                die(f"{deb.name}: {rel}: no package installs {', '.join(missing)}")
            stat = f.stat()
            old = hashlib.md5(f.read_bytes()).hexdigest()
            f.write_text(text)
            os.utime(f, ns=(stat.st_atime_ns, stat.st_mtime_ns))
            if f"{old}  {rel}\n" not in sums:
                die(f"{deb.name}: {rel} is not in md5sums as expected")
            sums = sums.replace(f"{old}  {rel}\n", f"{hashlib.md5(f.read_bytes()).hexdigest()}  {rel}\n")
            changed.append(f"{Path(rel).name} ({len(results)} paths)")
        control = root / "DEBIAN/control"
        # Keep their mtimes, so fixing the same deb twice gives the same bytes
        # and a patch release does not change unchanged packages' hashes
        times = {p: p.stat() for p in (md5sums, control)}
        md5sums.write_text(sums)
        control.write_text(re.sub(r"(?m)^Version: .*$", f"Version: {new_version}", control.read_text()))
        for p, st in times.items():
            os.utime(p, ns=(st.st_atime_ns, st.st_mtime_ns))

        package, arch = (run("dpkg-deb", "-f", str(deb), k).strip() for k in ("Package", "Architecture"))
        out = Path(tmp) / f"{package}_{new_version}_{arch}.deb"
        # dpkg-deb stamps the ar members and ./ with the build time unless given one
        epoch = str(int(times[control].st_mtime))
        subprocess.run(["dpkg-deb", "--root-owner-group", f"-Z{compression}", "--build", str(root), str(out)],
                       check=True, stdout=subprocess.DEVNULL, env={**os.environ, "SOURCE_DATE_EPOCH": epoch})
        deb.unlink()
        subprocess.run(["cp", str(out), str(deb.parent / out.name)], check=True)
    return f"  {package} {version} -> {new_version}: {', '.join(changed)}"


def main() -> None:
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    revision, prefix, debdir = sys.argv[1], sys.argv[2].rstrip("/"), Path(sys.argv[3])
    if not re.fullmatch(r"\d+", revision):
        die(f"revision must be a number, not {revision}")
    debs = sorted(debdir.glob("*.deb"))
    if not debs:
        die(f"no debs in {debdir}")
    with ThreadPoolExecutor(JOBS) as pool:
        scans = dict(zip(debs, pool.map(scan, debs)))
    installed = set().union(*(paths for paths, _ in scans.values()))
    affected = [deb for deb, (_, bad) in scans.items() if bad]
    for deb in affected:
        print(fix(deb, int(revision), prefix, installed))
    print(f"  fixed build paths in {len(affected)} of {len(debs)} ROS packages")


if __name__ == "__main__":
    main()
