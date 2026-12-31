#!/bin/bash
# Hover on GNOME with Wayland, as a person meets it: the package on a bare system, its question, then a task with a stand-in for Holo.
# Usage: Tests/Linux/wayland/run.sh PATH/TO/hover_VERSION_ARCH.deb [ubuntu:24.04]. Needs Docker 28 or later.
set -eu
here=$(cd "$(dirname "$0")" && pwd) deb=$(cd "$(dirname "$1")" && pwd)/$(basename "$1") from=${2:-ubuntu:26.04}
arch=$(basename "$deb" .deb) arch=${arch##*_}
image=hover-wayland:${from//:/-}-$arch box=hover-wayland-$$
docker build -q --platform "linux/$arch" -t "$image" --build-arg FROM="$from" "$here" >/dev/null
# systemd runs the session, as on a real system.
docker run -d -t --platform "linux/$arch" --name "$box" -e container=docker --cgroupns=private --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt writable-cgroups=true \
    --tmpfs /run --tmpfs /run/lock --shm-size 1g -v "$here/..":/tests:ro -v "$deb":/hover.deb:ro "$image" /sbin/init >/dev/null
trap 'docker rm -f "$box" >/dev/null' EXIT
for _ in $(seq 50); do docker exec "$box" loginctl >/dev/null 2>&1 && break; sleep 0.2; done
docker exec "$box" bash -c 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends /hover.deb >/tmp/apt.log 2>&1 || { tail -20 /tmp/apt.log; exit 1; }
    mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix
    systemd-run -q --unit=desk -p User=person -p PAMName=login -p WorkingDirectory=/home/person /tests/wayland/session.sh'
code=0
terms=$(sed -n 's/.*static let version = "\(terms [^"]*\)".*/\1/p' "$here/../../../Sources/DiveKit/Terms.swift")
docker exec -u person -e TERMS="$terms" "$box" timeout 90 /tests/wayland/session.sh python3 -B /tests/wayland/check.py || code=$?
[ $code = 0 ] || docker exec "$box" bash -c 'tail -20 /tmp/hover.log; grep told: /tmp/fake.log; grep -A8 "hover@hcompany.ai" /tmp/shell.log | head -30'
exit $code
