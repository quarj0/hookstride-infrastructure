#!/usr/bin/env bash
# No running API or old VPS required. Build from a reviewed application commit.
set -euo pipefail
[[ $# == 2 && $2 =~ ^[a-f0-9]{40}$ ]] || {
  echo 'Usage: build-operator.sh APPLICATION_CHECKOUT REVIEWED_COMMIT_SHA' >&2; exit 2;
}
app=$(realpath "$1")
revision=$2
[[ $(git -C "$app" rev-parse HEAD) == "$revision" ]]
[[ -z $(git -C "$app" status --porcelain --untracked-files=all) ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git -C "$app" archive "$revision" | tar -xf - -C "$tmp"
docker build -t "hookstride-ops-app:$revision" "$tmp"
docker build --build-arg "APP_IMAGE=hookstride-ops-app:$revision" \
  -f "$tmp/deploy/database/Dockerfile" -t "hookstride-ops:$revision" "$tmp"
docker run --rm --network none "hookstride-ops:$revision" pg_dump --version
docker run --rm --network none "hookstride-ops:$revision" pg_restore --version
docker image inspect "hookstride-ops:$revision" --format '{{.Id}}'
