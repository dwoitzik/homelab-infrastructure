#!/bin/bash
# Update the playit agent while nobody is online; go back to the old version if it does not connect.
set -euo pipefail
container=$1

connected() {
  local since=$1
  for _ in $(seq 1 30); do
    if tail -n 200 /var/log/playit/playit.log | sed 's/\x1b\[[0-9;]*m//g' |
      awk -v since="$since" '$1 >= since && /tunnels loaded/ { found = 1 } END { exit !found }'; then
      return 0
    fi
    sleep 2
  done
  return 1
}

install_version() {
  local since
  since=$(date -u +%Y-%m-%dT%H:%M:%S)
  DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades \
    -o Dpkg::Options::=--force-confold "playit=$1"
  systemctl restart playit
  connected "$since"
}

apt-get update -qq
old=$(dpkg-query -W -f '${Version}' playit)
new=$(apt-cache policy playit | awk '/Candidate:/ { print $2 }')
if [ "$old" = "$new" ]; then
  echo "up to date: $old"
  exit 0
fi

failed=/var/lib/playit-update.failed
if [ "$(cat "$failed" 2>/dev/null)" = "$new" ]; then
  echo "skipping $new, it failed before"
  exit 0
fi

if [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null)" = true ]; then
  if ! docker exec "$container" rcon-cli minecraft:list | grep -q 'There are 0 of'; then
    echo "players online or count unknown, trying again later"
    exit 0
  fi
fi

if install_version "$new"; then
  echo "updated $old -> $new"
  exit 0
fi
echo "$new does not connect, going back to $old" >&2
echo "$new" >"$failed"
install_version "$old" || true
exit 1
