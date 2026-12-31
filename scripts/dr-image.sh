#!/usr/bin/env bash
# Build + push the DR site image (R&D 7) to ECR in eu-central-1, only if this version is
# not there yet. The tag is a hash of every file that goes into the image (dr/ + site/),
# so the same files always give the same tag (and ECR tags are immutable).
#   scripts/dr-image.sh tag              -> print the tag only
#   scripts/dr-image.sh push <repo_url>  -> build + push if missing
set -euo pipefail
cd "$(dirname "$0")/../app/retro-site"
REGION=eu-central-1

tag() {
  find dr site -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16
}

case "${1:-}" in
  tag) tag ;;
  push)
    REPO_URL="${2:?usage: $0 push <repo_url>}"
    TAG=$(tag)
    REPO_NAME="${REPO_URL#*/}"
    if aws ecr describe-images --region "$REGION" --repository-name "$REPO_NAME" \
         --image-ids imageTag="$TAG" >/dev/null 2>&1; then
      echo "DR image $REPO_URL:$TAG already in ECR, nothing to do"; exit 0
    fi
    # the registry password goes straight from the CLI into docker, never to the screen
    aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${REPO_URL%%/*}"
    docker build --platform linux/amd64 -t "$REPO_URL:$TAG" -f dr/Dockerfile .
    docker push "$REPO_URL:$TAG"
    docker logout "${REPO_URL%%/*}" >/dev/null
    echo "pushed $REPO_URL:$TAG"
    ;;
  *) echo "usage: $0 tag | push <repo_url>"; exit 1 ;;
esac
