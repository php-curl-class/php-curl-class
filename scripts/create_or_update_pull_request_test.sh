#!/usr/bin/env bash
# Check create_or_update_pull_request.sh with a local repository standing in for the fork and a stub standing in for gh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${SCRIPT_DIR}/create_or_update_pull_request.sh"

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT
base="${work_dir}/base"
forks="${work_dir}/forks"
fork="${forks}/fork-owner/fork-repo.git"

# Send the script's github.com traffic to the local fork.
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0="url.file://${forks}/.insteadOf"
export GIT_CONFIG_VALUE_0="https://github.com/"

export BODY="the body"
export BRANCH="create-pull-request/foo"
export COMMIT_MESSAGE="Update foo"
export GITHUB_REPOSITORY="base-owner/base-repo"
export HEAD_REPOSITORY="fork-owner/fork-repo"
export LABELS="bar,baz"
export TITLE="the title"
export GH_CALLS="${work_dir}/gh_calls"
export GITHUB_OUTPUT="${work_dir}/output"

# Record each call and answer the way the GitHub API would. OPEN_PULL_REQUEST holds the number of the open one, if any.
mkdir "${work_dir}/bin"
cat > "${work_dir}/bin/gh" << 'EOF'
#!/usr/bin/env bash
echo "$*" >> "${GH_CALLS}"
case "$*" in
    *"--method=GET"*)
        echo "${OPEN_PULL_REQUEST}"
        ;;
    *"/labels")
        ;;
    *"--method=PATCH"*)
        echo "https://github.com/base-owner/base-repo/pull/${OPEN_PULL_REQUEST}"
        ;;
    *"--method=POST"*)
        echo "https://github.com/base-owner/base-repo/pull/12"
        ;;
esac
EOF
chmod +x "${work_dir}/bin/gh"
export PATH="${work_dir}/bin:${PATH}"

fail() {
    echo "❌ ${1}"
    exit 1
}

# Run the script over the given paths in a fresh checkout whose tracked files hold the given content.
run_script() {
    local content="${1}"
    shift
    local clone

    clone="$(mktemp -d "${work_dir}/clone.XXXXXX")"
    : > "${GH_CALLS}"
    : > "${GITHUB_OUTPUT}"
    git clone --quiet "file://${base}" "${clone}"
    echo "${content}" > "${clone}/file.txt"
    echo "${content}" > "${clone}/other.txt"
    echo "stray" > "${clone}/stray.txt"
    (cd "${clone}" && bash "${script}" "$@") > "${work_dir}/log" 2>&1 ||
        fail "script failed: $(cat "${work_dir}/log")"
}

fork_commit() {
    git -C "${fork}" rev-parse --quiet --verify "refs/heads/${BRANCH}" || true
}

git init --quiet --initial-branch="master" "${base}"
echo "old" > "${base}/file.txt"
echo "old" > "${base}/other.txt"
git -C "${base}" add -- "file.txt" "other.txt"

# Pass an identity for this commit alone, since a CI runner has none and the script has to work without one.
git \
    -C "${base}" \
    -c commit.gpgsign="false" \
    -c user.email="test@example.com" \
    -c user.name="Test" \
    commit \
    --message="Add file" \
    --quiet

mkdir -p "$(dirname "${fork}")"
git clone --quiet --bare "file://${base}" "${fork}"

export OPEN_PULL_REQUEST=""
run_script "old" "file.txt"
[[ -z "$(fork_commit)" ]] || fail "unchanged file: pushed a branch"
[[ ! -s "${GITHUB_OUTPUT}" ]] || fail "unchanged file: reported a pull request"
echo "✅ unchanged file does nothing"

run_script "new" "file.txt"
created_commit="$(fork_commit)"
[[ "$(git -C "${fork}" show "${BRANCH}:file.txt")" == "new" ]] || fail "changed file: not pushed"
[[ "$(git -C "${fork}" diff --name-only "master" "${BRANCH}")" == "file.txt" ]] || fail "changed file: pushed other files"
[[ "$(git -C "${fork}" log -1 --format="%an, %cn, %s" "${BRANCH}")" == "github-actions[bot], GitHub, Update foo" ]] ||
    fail "changed file: wrong commit details"
grep --quiet -- "--method=POST .*base=master .*body=the body .*head=fork-owner:${BRANCH} .*title=the title" "${GH_CALLS}" ||
    fail "changed file: pull request not created"
grep --quiet -- "labels\[\]=bar .*labels\[\]=baz .*issues/12/labels" "${GH_CALLS}" || fail "changed file: labels not added"
grep --quiet "pull-request-number=12" "${GITHUB_OUTPUT}" || fail "changed file: number not reported"
grep --quiet "pull-request-url=https://github.com/base-owner/base-repo/pull/12" "${GITHUB_OUTPUT}" || fail "changed file: url not reported"
echo "✅ changed file creates a pull request"

export OPEN_PULL_REQUEST="34"
run_script "new" "file.txt"
[[ "$(fork_commit)" == "${created_commit}" ]] || fail "same change again: pushed again"
grep --quiet "pull-request-number=34" "${GITHUB_OUTPUT}" || fail "same change again: number not reported"
echo "✅ same change again leaves the branch alone"

run_script "newer" "file.txt"
[[ "$(git -C "${fork}" show "${BRANCH}:file.txt")" == "newer" ]] || fail "newer change: not pushed"
[[ "$(git -C "${fork}" rev-list --count "master..${BRANCH}")" == "1" ]] || fail "newer change: stacked on the old commit"
grep --quiet -- "--method=PATCH .*pulls/34" "${GH_CALLS}" || fail "newer change: pull request not updated"
echo "✅ newer change updates the pull request"

run_script "old" "file.txt"
[[ -z "$(fork_commit)" ]] || fail "change no longer needed: branch not deleted"
echo "✅ change no longer needed deletes the branch"

export OPEN_PULL_REQUEST=""
run_script "new" "."
changed_files="$(git -C "${fork}" diff --name-only "master" "${BRANCH}")"
[[ "${changed_files}" == $'file.txt\nother.txt' ]] || fail "every tracked file: pushed \"${changed_files}\""
echo "✅ every changed tracked file is pushed, untracked ones left out"

export LABELS=""
run_script "new" "."
! grep --quiet "/labels" "${GH_CALLS}" || fail "no labels: called the labels endpoint"
grep --quiet "pull-request-number=12" "${GITHUB_OUTPUT}" || fail "no labels: number not reported"
echo "✅ no labels skips labeling"

export HEAD_REPOSITORY="${GITHUB_REPOSITORY}"
fork="${forks}/${HEAD_REPOSITORY}.git"
mkdir -p "$(dirname "${fork}")"
git clone --quiet --bare "file://${base}" "${fork}"
run_script "new" "file.txt"
[[ -n "$(fork_commit)" ]] || fail "same repository: not pushed"
grep --quiet -- "head=base-owner:${BRANCH}" "${GH_CALLS}" || fail "same repository: wrong pull request head"
echo "✅ base repository as head pushes the branch there"
