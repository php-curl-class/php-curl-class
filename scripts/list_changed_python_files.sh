#!/usr/bin/env bash
# List the Python files a pull request changes, one per line, leaving out deleted ones.
# Run from a checkout of the pull request's merge commit that includes the commit's parents.

set -euo pipefail

git \
    -c core.quotePath="false" \
    diff \
    --diff-filter="ACMR" \
    --name-only \
    "HEAD^1" \
    "HEAD" \
    -- \
    "*.py"
