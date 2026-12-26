#!/usr/bin/env bash
# Prints api=false for a pull request that can't affect the API, else api=true.
# The API's jobs read neither app/ nor any Markdown, except docs/backend/api
# (src/openapi.spec.ts). Needs the merge commit and its parents (fetch-depth: 2).
# A git error counts as a change, so the tests run.
if [ "$GITHUB_EVENT_NAME" = pull_request ] &&
  git diff --quiet HEAD^1 HEAD -- . ':!app' ':!docs' ':!*.md' &&
  git diff --quiet HEAD^1 HEAD -- docs/backend/api; then
  echo api=false
else
  echo api=true
fi
