#!/usr/bin/env bash
# Check list_changed_python_files.sh against pull request merges built in a temporary repository.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${SCRIPT_DIR}/list_changed_python_files.sh"

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT
repo="${work_dir}/repo"

commit_all() {
    git -C "${repo}" add --all
    git -C "${repo}" -c commit.gpgsign="false" commit --quiet --message "${1}"
}

merge_branch() {
    git -C "${repo}" checkout --quiet "main"
    git -C "${repo}" -c commit.gpgsign="false" merge --quiet --no-ff --message "Merge ${1}" "${1}"
}

# Clone the way actions/checkout does, then compare the script's output with what's expected.
assert_listed() {
    local name="${1}"
    local expected="${2}"
    local clone="${work_dir}/${name}"
    local actual

    git clone --quiet --depth 2 "file://${repo}" "${clone}"
    actual="$(cd "${clone}" && bash "${script}")"

    if [[ "${actual}" != "${expected}" ]]; then
        echo "❌ ${name}"
        diff <(echo "${expected}") <(echo "${actual}") || true
        exit 1
    fi

    echo "✅ ${name}"
}

git init --quiet --initial-branch="main" "${repo}"

# Set an identity for the test commits, since a CI runner has none.
git -C "${repo}" config user.email "test@example.com"
git -C "${repo}" config user.name "Test"

mkdir "${repo}/nested"
seq 1 20 > "${repo}/deleted.py"
seq 30 60 > "${repo}/old_name.py"
echo "before" > "${repo}/nested/edited.py"
echo "before" > "${repo}/untouched.py"
commit_all "Add files"

git -C "${repo}" checkout --quiet -b "python-changes"
rm "${repo}/deleted.py"
mv "${repo}/old_name.py" "${repo}/new_name.py"
echo "after" > "${repo}/nested/edited.py"
echo "after" > "${repo}/added é.py"
echo "after" > "${repo}/notes.txt"
commit_all "Change Python files"

# Move the base branch on, so the merge also holds a change the pull request didn't make.
git -C "${repo}" checkout --quiet "main"
echo "after" > "${repo}/base_only.py"
commit_all "Change base branch"
merge_branch "python-changes"

expected="added é.py"
expected+=$'\nnested/edited.py'
expected+=$'\nnew_name.py'
assert_listed "python_files_changed" "${expected}"

git -C "${repo}" checkout --quiet -b "text-changes"
echo "again" > "${repo}/notes.txt"
commit_all "Change text file"
merge_branch "text-changes"

assert_listed "no_python_files_changed" ""
