#!/usr/bin/env bash
# rebuild-ros-deb.sh SETDIR PACKAGE REVISION [IMAGE]
#
# Rebuild one ROS package of a set's last release and put it in
# SETDIR/build/debs with Debian revision REVISION, in place of the deb
# colcon2deb wrote. For a patch release that changes one package's packaging,
# where rebuilding all 450 with colcon2deb would take hours.
#
#   SETDIR    e.g. 1.5.0/amd64
#   PACKAGE   the ROS package name, e.g. nebula_examples
#   REVISION  the localrepo revision the fix ships in, e.g. 7
#   IMAGE     build image, default ros:humble-ros-base-jammy (native arch)
#
# The package is built from SETDIR/source with SETDIR/debian-overrides/PACKAGE
# as its debian/, in IMAGE with the set's newest packages/autoware-localrepo
# deb installed, so it compiles against the released packages under
# /opt/autoware/<version> (the override rules' fallback when no colcon
# workspace is given). The replaced deb is kept in build/debs-replaced/.
#
# scripts/restamp-ros-debs.sh and scripts/fix-export-paths.py keep a revision
# higher than their own, so `just localrepo` then bundles the rebuilt deb as
# it is. The rebuilt deb must name no build path in its CMake exports; this
# fails if it does.
set -euo pipefail

[ $# -ge 3 ] || { sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
SET=$(cd "$1" && pwd) PKG=$2 REV=$3 IMAGE=${4:-ros:humble-ros-base-jammy}
[[ "$REV" =~ ^[0-9]+$ ]] || { echo "error: revision must be a number, not $REV" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)

src=$(grep -rlZ --include=package.xml "<name>$PKG</name>" "$SET/source/src" | xargs -0 -n1 dirname)
[ "$(printf '%s\n' "$src" | grep -c .)" = 1 ] || { echo "error: $PKG: found '$src' in $SET/source/src" >&2; exit 1; }
override="$SET/debian-overrides/$PKG/debian"
[ -f "$override/rules" ] || { echo "error: no $override/rules" >&2; exit 1; }
localrepo=$(ls "$SET"/packages/autoware-localrepo-*_all.deb | sort -V | tail -1)
deb_pkg=$(sed -n 's/^Package: //p' "$override/control" | head -1)
old=$(ls "$SET/build/debs/${deb_pkg}_"*.deb)
[ "$(printf '%s\n' "$old" | grep -c .)" = 1 ] || { echo "error: $deb_pkg: build/debs has '$old'" >&2; exit 1; }
echo "  $PKG from ${src#"$SET/"}, against $(basename "$localrepo"), in $IMAGE"

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/out"
docker run --rm -i \
    -v "$src:/in/src:ro" -v "$override:/in/debian:ro" -v "$localrepo:/in/localrepo.deb:ro" \
    -v "$work/out:/out" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    "$IMAGE" bash -euo pipefail <<'EOF'
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential dpkg-dev debhelper fakeroot >/dev/null
dpkg -i /in/localrepo.deb >/dev/null
apt-get update -qq
mkdir -p /b && cp -r /in/src /b/pkg && rm -rf /b/pkg/debian && cp -r /in/debian /b/pkg/debian
cd /b/pkg
apt-get build-dep -y -qq . >/dev/null
DEB_BUILD_OPTIONS="nocheck parallel=$(nproc)" dpkg-buildpackage -b -us -uc >/b/build.log 2>&1 \
    || { tail -50 /b/build.log; exit 1; }
cp /b/*.deb /out/
chown -R "$HOST_UID:$HOST_GID" /out
EOF

built=$(ls "$work/out/${deb_pkg}_"*.deb)
exports=$(dpkg-deb --fsys-tarfile "$built" | tar -xO --wildcards --ignore-failed-read '*.cmake' '*.pc' 2>/dev/null || true)
if grep -qE '/b/pkg|/output/workspace' <<<"$exports"; then
    echo "error: $(basename "$built") names a build path in its CMake exports" >&2; exit 1
fi
"$HERE/restamp-ros-debs.sh" "$REV" "$work/out" "$work/stamped" >/dev/null
new=$(ls "$work/stamped/${deb_pkg}_"*.deb)

echo "  $(basename "$old") -> $(basename "$new"); file list change (< old, > new):"
diff <(dpkg-deb -c "$old" | awk '{print $6}' | sort) <(dpkg-deb -c "$new" | awk '{print $6}' | sort) \
    | sed -n 's/^[<>] .*/    &/p' || true
mkdir -p "$SET/build/debs-replaced"
mv "$old" "$SET/build/debs-replaced/"
cp "$new" "$SET/build/debs/"
