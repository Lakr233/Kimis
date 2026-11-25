#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  '') ;;
  --swift-fixtures) test -s fixtures.json || { echo 'Missing Swift-exported fixtures.json' >&2; exit 2; } ;;
  *) echo 'Usage: bash run.sh [--swift-fixtures]' >&2; exit 2 ;;
esac
test "$(uname -sm)" = 'Linux x86_64' || { echo 'Requires an x86_64 Linux Builder' >&2; exit 2; }
r=$(mktemp -d "${TMPDIR:-/tmp}/misskey-schema.XXXXXXXX")
trap 'rm -rf "$r"' EXIT
curl -fLsS --retry 2 https://github.com/google/go-containerregistry/releases/download/v0.20.6/go-containerregistry_Linux_x86_64.tar.gz -o "$r/crane.tar.gz"
printf '%s  %s\n' c1d593d01551f2c9a3df5ca0a0be4385a839bd9b86d4a76e18d7b17d16559127 "$r/crane.tar.gz" | sha256sum -c --status
tar xzf "$r/crane.tar.gz" --no-same-owner -C "$r" crane
pull(){ mkdir "$r/$1"; "$r/crane" export --platform linux/amd64 "$2" - | tar --no-same-owner --no-same-permissions --exclude='./dev/*' --exclude='dev/*' -xf - -C "$r/$1"; }
pull mk docker.io/misskey/misskey@sha256:308f8f1980ae2e7d43209923190dcbbdbece428a0fb1c22060d3576d7bcd2d69 & a=$!
pull pg docker.io/library/postgres@sha256:c699303802144847d238196173655dbbecf7a96aeca1565f2b02eb671a1f0b6b & b=$!
pull rd docker.io/library/redis@sha256:6b645a37f49b0546582468706b32e71a8b7fbb5ba4583d0f9e27a8004716b738 & c=$!
wait "$a"; wait "$b"; wait "$c"
cp ./smoke.py ./enter.py "$r/"
if [[ ${1:-} == --swift-fixtures ]]; then cp fixtures.json "$r/"; fi
mkdir -p "$r/mk/misskey/.config"
cat > "$r/mk/misskey/.config/default.yml" <<'YAML'
url: http://127.0.0.1:3000/
port: 3000
id: aidx
db:
  host: 127.0.0.1
  port: 5432
  db: misskey
  user: misskey
  pass: local-test-only
redis:
  host: 127.0.0.1
  port: 6379
YAML
cd "$r"
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
unshare --user --map-root-user --net --mount --pid --fork --kill-child --mount-proc bash -s <<'INNER'
set -euo pipefail
ip link set lo up
ip -brief address
for image in mk pg rd; do
  mkdir -p "$image/dev" "$image/proc" "$image/tmp"
  chmod 1777 "$image/tmp"
  mount --bind /proc "$image/proc"
  for dev in null zero random urandom; do
    touch "$image/dev/$dev"
    mount --bind "/dev/$dev" "$image/dev/$dev"
  done
done
mkdir -p pg/data mk/misskey/files
puid=$(awk -F: '$1=="postgres" {print $3}' pg/etc/passwd)
pgid=$(awk -F: '$1=="postgres" {print $4}' pg/etc/passwd)
muid=$(awk -F: '$1=="misskey" {print $3}' mk/etc/passwd)
mgid=$(awk -F: '$1=="misskey" {print $4}' mk/etc/passwd)
pg(){ python3 enter.py pg / "$puid" "$pgid" "/usr/lib/postgresql/18/bin/$1" "${@:2}"; }
mk(){ NODE_ENV=production python3 enter.py mk /misskey "$muid" "$mgid" /usr/local/bin/node "$@"; }
cleanup(){ rc=$?; if ((rc)); then for log in pg.log redis.log misskey.log; do if [[ -f $log ]]; then printf '\n--- %s ---\n' "$log"; tail -n 60 "$log"; fi; done; fi; }
trap cleanup EXIT
printf '%s\n' local-test-only > pg/tmp/pw
pg initdb -D /data -U misskey --auth=scram-sha-256 --pwfile=/tmp/pw --no-locale -E UTF8
pg postgres -D /data -h 127.0.0.1 -k /tmp > pg.log 2>&1 &
python3 enter.py rd /data 0 0 /usr/local/bin/redis-server --bind 127.0.0.1 --save '' --appendonly no >redis.log 2>&1 &
for i in $(seq 1 30); do pg pg_isready -h 127.0.0.1 -U misskey >/dev/null && break; sleep 1; done
PGPASSWORD=local-test-only pg createdb -h 127.0.0.1 -U misskey misskey
mk scripts/start.mjs --migrate >misskey.log 2>&1 &
python3 -E smoke.py
INNER
