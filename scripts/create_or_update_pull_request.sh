#!/usr/bin/env bash
# Commit one updated file to a branch on the bot's fork and open a pull request for it, or update the one already open.
# Delete the branch instead when the file matches the base branch, which closes any pull request left open for it.
#
# Usage, from a checkout of the base branch with the file already updated:
#   BODY="Updating foo" \
#   BRANCH="create-pull-request/upgrade-foo" \
#   COMMIT_MESSAGE="Update package foo" \
#   TITLE="Update foo" \
#       bash scripts/create_or_update_pull_request.sh "path/to/file"
#
# Read from the workflow environment:
#   GITHUB_OUTPUT      Receives pull-request-number and pull-request-url, or nothing when no pull request is needed.
#   GITHUB_REPOSITORY  Repository the pull request is opened against.
#   GITHUB_TOKEN       Bot token that can push to the fork.

set -euo pipefail

file="${1}"
head_repository="php-curl-class-helper/php-curl-class"
head_url="https://github.com/${head_repository}.git"
head_ref="refs/heads/${BRANCH}"
head_label="${head_repository%%/*}:${BRANCH}"
base_branch="$(git branch --show-current)"
pulls_endpoint="repos/${GITHUB_REPOSITORY}/pulls"

# Cut the body to the longest one GitHub accepts.
body="${BODY:0:65536}"

# Authenticate with GITHUB_TOKEN through gh, which keeps the token out of the arguments and git config.
push_to_fork() {
    git \
        -c credential.helper="" \
        -c credential.helper="!gh auth git-credential" \
        push \
        "$@"
}

# Compare content and parent rather than commit hashes, which change with every run's timestamp.
is_already_pushed() {
    if [[ -z "${remote_commit}" ]]; then
        return 1
    fi

    git fetch --quiet --depth=2 "${head_url}" "${head_ref}"
    [[ "$(git rev-parse "FETCH_HEAD^{tree}" "FETCH_HEAD^1")" == "$(git rev-parse "HEAD^{tree}" "HEAD^1")" ]]
}

remote_commit="$(git ls-remote "${head_url}" "${head_ref}" | cut -f 1)"

git add -- "${file}"
if git diff --cached --quiet; then
    echo "No changes to \"${file}\""

    if [[ -n "${remote_commit}" ]]; then
        push_to_fork --delete "${head_url}" "${head_ref}"
    fi

    exit 0
fi

GIT_COMMITTER_EMAIL="noreply@github.com" \
GIT_COMMITTER_NAME="GitHub" \
git commit \
    --author="github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>" \
    --message="${COMMIT_MESSAGE}"

# Leave an up-to-date branch alone, since a push restarts its checks.
if is_already_pushed; then
    echo "Branch \"${BRANCH}\" is already up to date"
else
    push_to_fork \
        --force-with-lease="${head_ref}:${remote_commit}" \
        "${head_url}" \
        "HEAD:${head_ref}"
fi

number="$(
    gh api \
        --method="GET" \
        --raw-field="base=${base_branch}" \
        --raw-field="head=${head_label}" \
        --raw-field="state=open" \
        --jq=".[0].number // empty" \
        "${pulls_endpoint}"
)"

if [[ -n "${number}" ]]; then
    url="$(
        gh api \
            --method="PATCH" \
            --raw-field="body=${body}" \
            --raw-field="title=${TITLE}" \
            --jq=".html_url" \
            "${pulls_endpoint}/${number}"
    )"
else
    url="$(
        gh api \
            --method="POST" \
            --raw-field="base=${base_branch}" \
            --raw-field="body=${body}" \
            --raw-field="head=${head_label}" \
            --raw-field="title=${TITLE}" \
            --field="maintainer_can_modify=true" \
            --jq=".html_url" \
            "${pulls_endpoint}"
    )"
    number="${url##*/}"
fi

gh api \
    --method="POST" \
    --raw-field="labels[]=cleanup-no-release-required" \
    --raw-field="labels[]=dependencies" \
    --raw-field="labels[]=github_actions" \
    --silent \
    "repos/${GITHUB_REPOSITORY}/issues/${number}/labels"

{
    echo "pull-request-number=${number}"
    echo "pull-request-url=${url}"
} >> "${GITHUB_OUTPUT}"
