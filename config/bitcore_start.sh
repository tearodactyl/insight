#!/usr/bin/env bash
## ~/zero/mynode/bitcore_start.sh (ubuntu, 750). Hand launch, for diagnostics only: InsightSetup §4.4 (untested).
# Keeps the previous run's start.out: call it without a redirect, which would truncate that log first.
[ -s start.out ] && mv start.out "start_$(date +%Y%m%d-%H%M%S).out"
./node_modules/bitcore-node-zero/bin/bitcore-node start > start.out 2>&1 &
