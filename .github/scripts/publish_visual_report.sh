#!/usr/bin/env bash
#
# Publishes a directory to the reports repository, or removes one from it.
#
#   publish_visual_report.sh <destination> <source-dir>   replace <destination> with the directory's contents
#   publish_visual_report.sh <destination> --remove       delete <destination>
#
# Environment:
#   REPORTS_REPO                 owner/name of the reports repository
#   VISUAL_REPORTS_DEPLOY_KEY    private half of a deploy key with write access to it
#   COMMIT_MESSAGE               optional commit message
#   REPORTS_REMOTE               optional git URL, overriding the SSH URL built from REPORTS_REPO
#
# Without the key (pull requests from forks and Dependabot cannot read secrets)
# nothing is published and the script succeeds. `published=true|false` is
# written to $GITHUB_OUTPUT so later steps know which links to show.
#
# Several workflow runs may publish at once, so a rejected push is retried on
# top of the latest state of the reports repository.
set -euo pipefail

destination=${1:?destination path within the reports repository}
source=${2:?source directory, or --remove}
output=${GITHUB_OUTPUT:-/dev/null}

if [ -z "${VISUAL_REPORTS_DEPLOY_KEY:-}" ]; then
  echo "No deploy key available; skipping publication to ${REPORTS_REPO:-the reports repository}."
  echo "published=false" >> "$output"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

key="$work/deploy_key"
(umask 077 && printf '%s\n' "$VISUAL_REPORTS_DEPLOY_KEY" > "$key")
export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

for attempt in 1 2 3 4 5; do
  rm -rf "$work/repo"
  git clone --quiet --depth 1 "${REPORTS_REMOTE:-git@github.com:${REPORTS_REPO}.git}" "$work/repo"

  rm -rf "${work:?}/repo/$destination"
  if [ "$source" != "--remove" ]; then
    mkdir -p "$work/repo/$destination"
    cp -R "$source"/. "$work/repo/$destination/"
  fi

  git -C "$work/repo" add --all
  if git -C "$work/repo" diff --cached --quiet; then
    echo "$destination is already up to date."
    echo "published=true" >> "$output"
    exit 0
  fi

  git -C "$work/repo" \
    -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit --quiet --message "${COMMIT_MESSAGE:-Update $destination}"

  if git -C "$work/repo" push --quiet origin HEAD; then
    echo "Published $destination to $REPORTS_REPO."
    echo "published=true" >> "$output"
    exit 0
  fi

  echo "Push was rejected (attempt $attempt); retrying on top of the latest commit."
  sleep $((attempt * 2))
done

echo "::error::Could not publish $destination to $REPORTS_REPO after 5 attempts."
exit 1
