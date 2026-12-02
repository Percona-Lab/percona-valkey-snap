#!/bin/bash
# Valkey Admin web console (percona-valkey-admin-server), run as snap_daemon.
# Ships disabled. Enable with:
#   sudo snap start --enable _NAME_.valkey-admin
#
# Settings (sudo snap set _NAME_ <key>=<value>, then
# sudo snap restart _NAME_.valkey-admin):
#   admin.bind             listen address          (default 127.0.0.1)
#   admin.port             listen port             (default 8080)
#   admin.valkey-host      Valkey to manage        (default 127.0.0.1)
#   admin.valkey-port      its port                (default 6379)
#   admin.valkey-username  ACL user                (default: none)
#   admin.valkey-password  password / requirepass  (default: none)
#
# WARNING: the web UI has no login beyond a session cookie. Anyone who can
# reach admin.bind:admin.port can manage the Valkey it is connected to.
# Only bind to a non-loopback address behind an authenticating proxy.
set -euo pipefail

ADMIN_ROOT="${SNAP}/usr/lib/percona-valkey-admin-server"
DATA="${SNAP_COMMON}/admin"
COLLECTOR_CONFIG="${DATA}/metrics-config.yml"

# `snapctl get` prints an empty line for an unset key; $(...) strips it, so
# an unset key and an empty value both fall back to the default.
setting() {
    local value
    value="$(snapctl get "admin.$1" 2>/dev/null || true)"
    printf '%s' "${value:-$2}"
}

require_port() {
    # No leading zeros (node rejects them) and at most 5 digits (no overflow).
    if ! [[ "$2" =~ ^[1-9][0-9]{0,4}$ ]] || (( $2 > 65535 )); then
        echo "valkey-admin: invalid admin.$1: $2" >&2
        exit 1
    fi
}

BIND="$(setting bind 127.0.0.1)"
PORT="$(setting port 8080)"
VALKEY_HOST="$(setting valkey-host 127.0.0.1)"
VALKEY_PORT="$(setting valkey-port 6379)"
VALKEY_USERNAME="$(setting valkey-username '')"
VALKEY_PASSWORD="$(setting valkey-password '')"
require_port port "${PORT}"
require_port valkey-port "${VALKEY_PORT}"

# The install hook creates DATA; a refresh from a revision that predates
# valkey-admin does not rerun it, so create it here too. One post-creation
# touch per path (mkdir -m, then a single chown), as in the install hook.
if [ ! -d "${DATA}" ]; then
    mkdir -m 750 "${DATA}"
    if id snap_daemon >/dev/null 2>&1; then chown snap_daemon:root "${DATA}"; fi
fi
# The server copies this file per connection and the UI writes it back, so
# it must exist and be writable; seed it once and keep user edits after.
# Write it as snap_daemon: under snap confinement root has no
# CAP_DAC_OVERRIDE, so it cannot create files in the 0750 snap_daemon dir.
if [ ! -f "${COLLECTOR_CONFIG}" ]; then
    if id snap_daemon >/dev/null 2>&1; then
        "${SNAP}/usr/bin/setpriv" --clear-groups --reuid snap_daemon --regid snap_daemon -- \
            cp "${ADMIN_ROOT}/apps/metrics/config.yml" "${COLLECTOR_CONFIG}"
    else
        cp "${ADMIN_ROOT}/apps/metrics/config.yml" "${COLLECTOR_CONFIG}"
    fi
fi

# Each metrics collector registers back with the server at
# SERVER_HOST:SERVER_PORT (upstream defaults: localhost:8080) and exits if it
# can't, so they must follow admin.port and admin.bind.
case "${BIND}" in
    127.0.0.1 | 0.0.0.0 | :: ) SERVER_HOST=127.0.0.1 ;;
    *:* ) SERVER_HOST="[${BIND}]" ;;
    * ) SERVER_HOST="${BIND}" ;;
esac

export DEPLOYMENT_MODE=Web
export PORT SERVER_BIND_HOST="${BIND}"
export SERVER_PORT="${PORT}" SERVER_HOST
export DATA_DIR="${DATA}" CONFIG_PATH="${COLLECTOR_CONFIG}"
export VALKEY_HOST VALKEY_PORT
if [ -n "${VALKEY_USERNAME}" ]; then export VALKEY_USERNAME; else unset VALKEY_USERNAME; fi
if [ -n "${VALKEY_PASSWORD}" ]; then export VALKEY_PASSWORD; else unset VALKEY_PASSWORD; fi

# VALKEY_ADMIN_EXEC replaces setpriv only in tests, to capture the environment.
exec "${VALKEY_ADMIN_EXEC:-${SNAP}/usr/bin/setpriv}" --clear-groups --reuid snap_daemon --regid snap_daemon -- \
    "${SNAP}/usr/bin/node" "${ADMIN_ROOT}/apps/server/dist/index.cjs"
