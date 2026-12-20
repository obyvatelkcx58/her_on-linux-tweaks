#!/bin/bash

# Random Mouse Mover Script using xdotool
# Moves the mouse to a random location every 10 seconds

# Set the interval (in seconds)
INTERVAL=10

# Get screen dimensions
SCREEN_WIDTH=$(xdotool getdisplaygeometry | awk '{print $1}')
SCREEN_HEIGHT=$(xdotool getdisplaygeometry | awk '{print $2}')

# Function to move the mouse to a random location
move_mouse_random() {
    # Generate random coordinates within the screen dimensions
    RANDOM_X=$((RANDOM % SCREEN_WIDTH))
    RANDOM_Y=$((RANDOM % SCREEN_HEIGHT))

    # Move the mouse to the random coordinates
    echo "[$RANDOM_X, $RANDOM_Y]"
    xdotool mousemove $RANDOM_X $RANDOM_Y
}

# Main loop
while true; do
    move_mouse_random
    sleep $INTERVAL
done
