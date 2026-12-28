#!/usr/bin/env bash
# Prints app=false for a pull request that can't affect the app, else app=true:
# the app's tests read nothing outside app/. Needs the merge commit and its
# parents (fetch-depth: 2). A git error counts as a change, so the tests run.
if [ "$GITHUB_EVENT_NAME" = pull_request ] &&
  git diff --quiet HEAD^1 HEAD -- :/app :/.github/workflows/ci.yml :/.github/actions :/.github/app-changed.sh; then
  echo app=false
else
  echo app=true
fi
