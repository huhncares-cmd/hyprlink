#!/usr/bin/env bash
# Runs a command up to four times, for steps that only download and build: Maven Central and
# pub.dev now and then refuse a runner for a minute ("429 Too Many Requests").
# Never use it for tests, a test that only passes the second time is broken.
#
#   retry.sh <command> [args...]
set -uo pipefail

for pause in 30 60 120 0; do
  "$@" && exit 0
  code=$?
  if ((pause)); then
    echo "Failed with exit code $code, next try in $pause seconds"
    sleep "$pause"
  fi
done
echo "::error::Still failing after 4 attempts: $*"
exit "$code"
