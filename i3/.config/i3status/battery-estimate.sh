#!/bin/bash
#
# Estimate battery time remaining (or time to full) for laptops whose firmware
# doesn't report a charge/discharge rate, so i3status' %remaining stays empty.
# e.g. HP EliteBook 850 G5: BAT0 has charge_now, but current_now returns ENODEV
# and there's no power_now.
#
# Every INTERVAL seconds it samples charge_now and fits a least-squares line
# over the last WINDOW seconds to get the rate. It writes "HH:MM" (or nothing
# while there isn't enough data) to $XDG_RUNTIME_DIR/battery-estimate, which
# i3status shows with a read_file block. The runtime dir is tmpfs, so the
# 20-second writes never touch the SSD.
#
# History resets on status changes (plug/unplug) and after suspend, so the
# estimate always reflects the current power draw.
#
# Usage: battery-estimate.sh [/sys/class/power_supply/BATx]
# Started from the i3 config (per host). Only one instance runs at a time.

BAT="${1:-$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -1)}"
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
OUT="$RUNTIME/battery-estimate"
INTERVAL=${INTERVAL:-20}   # seconds between samples (charge_now updates every ~25s)
WINDOW=${WINDOW:-600}      # seconds of history used for the rate
MIN_SPAN=${MIN_SPAN:-120}  # seconds of history needed before showing an estimate

if [ ! -r "$BAT/charge_now" ] && [ ! -r "$BAT/energy_now" ]; then
	echo "battery-estimate: no readable charge_now/energy_now in '$BAT'" >&2
	exit 1
fi

exec 9> "$RUNTIME/battery-estimate.lock"
flock -n 9 || exit 0

# energy_* (µWh) on some laptops, charge_* (µAh) on others; the maths is the same
if [ -r "$BAT/charge_now" ]; then NOW=charge_now FULL=charge_full; else NOW=energy_now FULL=energy_full; fi

write() {
	printf '%s' "$1" > "$OUT.tmp" && mv -f "$OUT.tmp" "$OUT"
}
trap 'rm -f "$OUT" "$OUT.tmp"; exit 0' INT TERM

samples=()   # "epoch charge" pairs, oldest first
last_status=""
last_t=0

while true; do
	read -r status < "$BAT/status"
	read -r now < "$BAT/$NOW"
	read -r full < "$BAT/$FULL"
	t=$EPOCHSECONDS

	# Start over when plugging/unplugging, or after a gap (suspend/hibernate)
	if [ "$status" != "$last_status" ] || (( t - last_t > 3 * INTERVAL )); then
		samples=()
	fi
	last_status=$status
	last_t=$t

	samples+=("$t $now")
	while (( ${#samples[@]} > 1 )) && (( t - ${samples[0]%% *} > WINDOW )); do
		samples=("${samples[@]:1}")
	done

	case "$status" in
		Discharging) target=0 ;;
		Charging) target=$full ;;
		*) target="" ;;   # Full / Not charging / Unknown: nothing to estimate
	esac

	estimate=""
	if [ -n "$target" ]; then
		estimate=$(printf '%s\n' "${samples[@]}" | awk -v now="$now" -v target="$target" -v min_span="$MIN_SPAN" '
			NR == 1 { t0 = $1 }
			{
				x = $1 - t0; y = $2
				n++; sx += x; sy += y; sxx += x * x; sxy += x * y
				span = x
				if (!(y in seen)) { seen[y] = 1; distinct++ }
			}
			END {
				# Need enough time and at least 3 distinct readings, because
				# charge_now moves in coarse steps
				if (n < 3 || span < min_span || distinct < 3) exit
				slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)   # units per second
				if (slope == 0) exit
				secs = (target - now) / slope
				if (secs <= 0) exit
				mins = int(secs / 60 + 0.5)
				if (mins > 5999) mins = 5999
				printf "%02d:%02d", int(mins / 60), mins % 60
			}')
	fi
	write "$estimate"

	sleep "$INTERVAL"
done
