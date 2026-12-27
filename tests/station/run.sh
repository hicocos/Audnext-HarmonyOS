#!/usr/bin/env bash
# A fresh, loopback-only Audnext instance. Never runs compose in the source checkout.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
ffmpeg="$(command -v "${FFMPEG:-ffmpeg}")" || { echo 'Set FFMPEG to an FFmpeg executable.' >&2; exit 1; }
docker compose version
./node_modules/.bin/tsc -p tests/tsconfig.json
mode="${1:-https}"
case "$mode" in https|lan) ;; *) echo 'Expected https or lan' >&2; exit 2 ;; esac
workspace="$(mktemp -d)"
project="audnext-hmos-$(node -p 'require("node:crypto").randomBytes(8).toString("hex")')"
port="$(node -e "const s=require('node:net').createServer();s.listen(0,'127.0.0.1',()=>{console.log(s.address().port);s.close()})")"
for name in $(compgen -e); do
  case "$name" in AB_*|COMPOSE_*|AUDNEXT_IMAGE) unset "$name" ;; esac
done
export AB_WEB_PORT="$port" AB_WEB_BIND=127.0.0.1 AB_PUBLIC_ORIGIN="https://127.0.0.1:$port"
export AB_HTTP_ONLY=0 AB_THUMBNAIL_PREBUILD=0 AUDNEXT_IMAGE=ghcr.io/hicocos/audnext:v0.2.3
if [[ "$mode" == lan ]]; then
  # A virtual private address for the SDK test adapter only. Docker still
  # listens exclusively on loopback and no packet is routed to the LAN.
  export AB_HTTP_ONLY=1 AB_PUBLIC_ORIGIN="" TEST_LAN_ORIGIN="http://192.168.50.8:$port"
fi
function local_station_compose() {
  docker compose --project-name "$project" --file "$workspace/compose.yaml" --project-directory "$workspace" "$@"
}
function cleanup_local_station() {
  if [[ -e "$workspace/.started" ]]; then local_station_compose down --volumes --timeout 8; fi
  rm -rf -- "$workspace"
}
trap cleanup_local_station EXIT
trap 'exit 130' INT TERM
# The commit referenced by the annotated v0.2.3 tag, not the tag object's ID.
commit=2454f1a33207932908b882de2e915dc67b21508d
mkdir -p "$workspace/library/Currents" "$workspace/deploy/docker"
for file in compose.yaml deploy/postgresql.conf; do
  if [[ -n "${AUDNEXT_SOURCE:-}" ]]; then
    git -C "$AUDNEXT_SOURCE" show "$commit:$file" > "$workspace/$file"
  else
    curl --fail --silent --show-error --retry 2 \
      "https://raw.githubusercontent.com/hicocos/Audnext/$commit/$file" -o "$workspace/$file"
  fi
done
cd "$workspace"
sha256sum --check <<'HASHES'
4cb3947dfc11cdc8f2c11ff067ce76996ce7b41d67f5b26a3b8397e734b116e7  compose.yaml
858e800e8c875f8d0ee021e9c0f480949e4e4778d7f3c930bebc055e45b59af4  deploy/postgresql.conf
HASHES
node -p 'require("node:crypto").randomUUID()' > library/.audiobook-root
for part in 1 2; do
  "$ffmpeg" -nostdin -loglevel error -f lavfi -i "anoisesrc=color=pink:seed=$part:amplitude=0.008:duration=$((42+18*part))" \
    -ar 48000 -ac 1 -codec:a libmp3lame -b:a 96k "library/Currents/0$part.mp3"
done
"$ffmpeg" -nostdin -loglevel error -f lavfi -i color=c=0x00695c:size=512x512 -frames:v 1 -threads 1 library/Currents/cover.jpg
"$ffmpeg" -nostdin -loglevel error -f lavfi -i color=c=0x175E95:size=256x256 -frames:v 1 -threads 1 avatar.jpg
chmod -R a+rX library deploy
touch .started
local_station_compose up --detach --wait --wait-timeout 180
if [[ "$mode" == lan ]]; then
  FFMPEG="$ffmpeg" node "$root/tests/station/lan.cjs"
else
  local_station_compose exec -T edge cat /run/audiobook-tls/active/cert.pem > cert.pem
  FFMPEG="$ffmpeg" node "$root/tests/station/suite.cjs"
fi
