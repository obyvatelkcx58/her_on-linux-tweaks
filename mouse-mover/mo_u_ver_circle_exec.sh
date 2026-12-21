#!/usr/bin/env bash

timeout --foreground --signal=INT ${1:-30m} ./mo_u_ver_circle.sh || true
