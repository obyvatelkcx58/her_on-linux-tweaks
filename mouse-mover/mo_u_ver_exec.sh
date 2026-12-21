#!/usr/bin/env bash

timeout --foreground --signal=INT ${1:-25m} ./mo_u_ver.sh || true
