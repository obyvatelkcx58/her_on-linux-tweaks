#!/usr/bin/env bash

INTERVAL=5
STEP=10
SIDE=3

DIRS=(
  "$STEP 0"
  "0 $STEP"
  "-$STEP 0"
  "0 -$STEP"
)

while true; do
  for vec in "${DIRS[@]}"; do
    read -r dx dy <<< "$vec"
    for ((n=0; n<SIDE; n++)); do
      xdotool mousemove_relative -- "$dx" "$dy"
      echo "move: dx=$dx dy=$dy ($((n+1))/$SIDE)"
      sleep "$INTERVAL"
    done
  done
done

