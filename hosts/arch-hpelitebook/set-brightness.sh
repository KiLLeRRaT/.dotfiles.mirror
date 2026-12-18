#!/bin/bash
# Step the screen brightness by a percentage and show a dunst progress notification.
# Usage: set-brightness.sh +5 | -5
#
# Uses brightnessctl (pacman), which sets brightness through systemd-logind, so no
# udev rule or "video" group membership is needed.
set -e

# Never let the screen go fully black (raw value, max is 1500 on this panel)
min_raw=15

if [[ ! $1 =~ ^([+-])([0-9]+)$ ]]; then
	echo "Usage: $0 +N | -N (percent)" >&2
	exit 1
fi

direction="${BASH_REMATCH[1]}"
step="${BASH_REMATCH[2]}"

if [[ $direction == "+" ]]; then
	brightnessctl -q set "${step}%+"
else
	brightnessctl -q -n"$min_raw" set "${step}%-"
fi

# -m output: device,class,current,percent%,max
brightness_percent=$(brightnessctl -m | cut -d, -f4 | tr -d '%')

dunstify \
	-a "set-brightness" \
	-u low \
	-h string:x-dunst-stack-tag:mybrightness \
	-h int:value:"$brightness_percent" "Brightness: ${brightness_percent}%"
