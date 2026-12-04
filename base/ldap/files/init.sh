#!/bin/bash
# Container entrypoint for ldap. Starts the server, applies every LDIF file in
# /ldif-init over the local ldapi socket, and keeps the server running in the
# foreground until it receives SIGTERM.
#
# The LDIF files are applied on every start. Replace-style changes are safe to
# repeat, and "-a -c" lets add records for existing entries fail without stopping
# the rest of the import.
set -eu

log() {
  printf "%s %s: %s\n" "$(date -Iseconds)" "${0##*/}" "$*" >&2
}

die() {
  log "ERROR: $*"
  exit 1
}

# dscontainer lives in /usr/lib in 389ds and /usr/libexec in rhds
for try in /usr/lib/dirsrv/dscontainer /usr/libexec/dirsrv/dscontainer; do
  if [ -x "$try" ]; then
    dsc=$try
    break
  fi
done

if [ -z "${dsc:-""}" ]; then
  die "unable to find dscontainer"
fi

ldapi="$LDAPI_SOCKET"
dbdir="/etc/dirsrv/slapd-localhost"
container_marker="/data/config/container.inf"

start_server() {
  "$dsc" -r &
  pid=$!
}

# Wait until the server answers. This queries the server directly rather than
# using "dscontainer -H": running -H while the server is still starting launches
# a second instance, which stops the first one.
wait_healthy() {
  i=0
  log "waiting for directory server to become healthy"
  until ldapsearch -Y EXTERNAL -H "$ldapi" -b "" -s base >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
      kill -TERM "$pid" 2>/dev/null || true
      die "ldap did not become healthy"
    fi
    sleep 1
  done
  log "directory server is healthy"
}

# On first boot, dscontainer answers ldapsearch (inside wait_healthy) while it
# is still setting up the instance, and only writes container_marker once
# that setup finishes. Killing dscontainer before the marker exists leaves a
# fully created instance on disk with no marker, so the next boot tries to
# set up the instance again and fails ("Another instance ... may already
# exist"). Wait for the marker before anything is allowed to kill $pid.
wait_setup_complete() {
  i=0
  log "wait for server setup to finish"
  until [ -e "$container_marker" ]; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
      kill -TERM "$pid" 2>/dev/null || true
      die "ldap server setup did not complete"
    fi
    sleep 1
  done
  log "server setup is complete"
}

start_server
trap 'kill -TERM "$pid" 2>/dev/null || true' TERM INT
wait_healthy
wait_setup_complete

# On first boot, after writing container_marker, dscontainer still has to
# import the TLS cert/key we supply and restarts the server internally to
# pick it up, briefly dropping the ldapi socket. Wait for health again so we
# don't race that restart.
wait_healthy

# FIPS mode is a property of the NSS security database, not a
# cn=config attribute, so it can't be set via LDIF. When
# FIPS_ENABLED=1 we enable it with modutil and restart the server so
# it takes effect.
if [ "${FIPS_ENABLED:-0}" = "1" ] && ! modutil -dbdir "$dbdir" -chkfips true 2>/dev/null | grep -q "FIPS mode enabled"; then
  log "enabling FIPS mode"
  modutil -dbdir "$dbdir" -fips true -force
  kill -TERM "$pid"
  wait "$pid" || true
  start_server
  wait_healthy
fi

for f in /ldif-init/*.ldif; do
  [ -f "$f" ] || continue
  log "applying $f"
  ldapmodify -Y EXTERNAL -H "$ldapi" -a -c -f "$f" || echo "errors applying $f" >&2
done

wait "$pid"
