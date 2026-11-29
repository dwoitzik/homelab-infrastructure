#!/usr/bin/env bash
# Before/after sampler for boot-NVMe writes (docs/HARDWARE.md): GB/day per host
# LV and kine rows/day per key over one window. Usage: script [seconds=600].

set -euo pipefail

SECONDS_TO_SAMPLE="${1:-600}"
PVE_HOST="${PVE_HOST:-root@10.0.10.10}"
K3S_SERVER="${K3S_SERVER:-10.0.20.11}"
KINE_DB=/var/lib/rancher/k3s/server/db/state.db

host_snapshot='for d in /sys/block/dm-* /sys/block/nvme0n1; do
  n=$(cat "$d/dm/name" 2>/dev/null || basename "$d"); echo "$n $(awk "{print \$7}" "$d/stat")"
done | sort'

kine_max_id() {
  ssh -o BatchMode=yes "$K3S_SERVER" "sudo -n sqlite3 -readonly $KINE_DB 'select max(id) from kine'"
}

host_before=$(ssh -o BatchMode=yes "$PVE_HOST" "$host_snapshot")
kine_before=$(kine_max_id)
sleep "$SECONDS_TO_SAMPLE"
host_after=$(ssh -o BatchMode=yes "$PVE_HOST" "$host_snapshot")
kine_after=$(kine_max_id)

echo "== host writes per device, GB/day (${SECONDS_TO_SAMPLE}s window)"
join <(echo "$host_before") <(echo "$host_after") \
  | awk -v s="$SECONDS_TO_SAMPLE" '{d=($3-$2)*512/s*86400/1e9; if (d>=0.05) printf "%8.2f  %s\n", d, $1}' \
  | sort -nr

rows=$((kine_after - kine_before))
echo
echo "== kine rows: $rows in ${SECONDS_TO_SAMPLE}s = $((rows * 86400 / SECONDS_TO_SAMPLE)) per day; top keys per day"
ssh -o BatchMode=yes "$K3S_SERVER" "sudo -n sqlite3 -readonly $KINE_DB \
  \"select count(*) * 86400 / $SECONDS_TO_SAMPLE, name from kine
    where id > $kine_before and id <= $kine_after
    group by name order by 1 desc limit 20\"" | tr '|' ' '
