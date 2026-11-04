#!/bin/sh
# portled - control Ethernet port LEDs (green/amber) driven by PHY LED
#           hardware control, e.g. RTL8211F LEDCR (page 0xd04 reg 0x10).
#
# On such PHYs the sysfs 'brightness' file is inert (no led_brightness_set
# in the phy driver); real control is the 'netdev' trigger's mode bitmap
# which is written into the PHY LED control register (hw offload).
#
# Usage:
#   portled status
#   portled <port> [color] <mode>
#
#   port:  wan | lan | all
#   color: green | amber | yellow | all   (yellow = amber)
#   mode:  off         LED off            (LCR field = 0)
#          on          solid on           (link indication, any speed)
#          linkact     solid + blink on rx/tx activity
#          activity    blink on rx/tx activity only
#          link10      on while linked at 10M
#          link100     on while linked at 100M
#          link1000    on while linked at 1000M
#          default     green=on(link), amber=activity
#
# Examples:
#   portled wan green on        # WAN green solid on while linked
#   portled lan off             # all LAN port LEDs off
#   portled all all default

LED_CLASS=/sys/class/leds

usage() {
	sed -n '2,30p' "$0" | sed 's/^# \?//'
	exit "${1:-0}"
}

err() {
	echo "portled: $*" >&2
	exit 1
}

leds_for() { # <port> <color> -> led dirs
	local port="$1" color="$2" ports colors p c d
	case "$port" in
		all) ports="wan lan" ;;
		wan|lan) ports="$port" ;;
		*) return 1 ;;
	esac
	case "$color" in
		all) colors="amber green" ;;
		yellow) colors="amber" ;;
		amber|green) colors="$color" ;;
		*) return 1 ;;
	esac
	for p in $ports; do
		for c in $colors; do
			for d in "$LED_CLASS"/*:"$c":"$p"; do
				[ -d "$d" ] && echo "$d"
			done
		done
	done
}

led_netdev() { # led dir -> attached netdev via mdio device symlink
	local phydev
	phydev=$(readlink "$1/device/attached_dev" 2>/dev/null) && {
		basename "$phydev"; return
	}
	# fall back to whatever the trigger currently binds
	cat "$1/device_name" 2>/dev/null
}

wattr() { # <led> <attr> <val> — tolerate transient EOPNOTSUPP/EINVAL
	echo "$3" >"$1/$2" 2>/dev/null
}

# set netdev-trigger mode bits; each attr store commits the whole bitmap
# to the PHY register, so order matters and transient asymmetric rx/tx
# states may error - they are tolerated and the end state is verified.
set_mode() { # <led> <link> <l10> <l100> <l1000> <rx> <tx>
	local led="$1" dl="$2" d10="$3" d100="$4" d1g="$5" drx="$6" dtx="$7" dev
	dev=$(led_netdev "$led")
	echo netdev >"$led/trigger"
	if [ -n "$dev" ]; then
		wattr "$led" device_name "$dev"
		grep -qx "$dev" "$led/device_name" 2>/dev/null || wattr "$led" device_name "$dev"
	fi
	# clear generic link first: link and link_XX are mutually exclusive
	wattr "$led" link 0
	wattr "$led" link_10 0
	wattr "$led" link_100 0
	wattr "$led" link_1000 0
	# activity bits (each write may hit asymmetric rx/tx state - fine)
	[ "$drx" = 0 ] && wattr "$led" rx 0; [ "$dtx" = 0 ] && wattr "$led" tx 0
	[ "$drx" = 1 ] && wattr "$led" rx 1; [ "$dtx" = 1 ] && wattr "$led" tx 1
	# link bits last so mutual exclusion never bites
	[ "$d1g" = 1 ]  && wattr "$led" link_1000 1
	[ "$d100" = 1 ] && wattr "$led" link_100 1
	[ "$d10" = 1 ]  && wattr "$led" link_10 1
	[ "$dl" = 1 ]   && wattr "$led" link 1
	# verify committed state (attrs reflect the trigger mode bitmap)
	local g_rx g_tx g_l g_10 g_100 g_1g g_dev
	g_rx=$(cat "$led/rx"); g_tx=$(cat "$led/tx"); g_l=$(cat "$led/link")
	g_10=$(cat "$led/link_10"); g_100=$(cat "$led/link_100"); g_1g=$(cat "$led/link_1000")
	g_dev=$(cat "$led/device_name")
	[ "$g_rx" = "$drx" ] && [ "$g_tx" = "$dtx" ] && [ "$g_l" = "$dl" ] && \
	[ "$g_10" = "$d10" ] && [ "$g_100" = "$d100" ] && [ "$g_1g" = "$d1g" ] && \
	{ [ -z "$dev" ] || [ "$g_dev" = "$dev" ]; }
}

apply() { # <led> <mode>
	local led="$1" mode="$2" n
	case "$mode" in
		off)       set_mode "$led" 0 0 0 0 0 0 ;;
		on|link)   set_mode "$led" 1 0 0 0 0 0 ;;
		linkact)   set_mode "$led" 1 0 0 0 1 1 ;;
		activity)  set_mode "$led" 0 0 0 0 1 1 ;;
		link10)    set_mode "$led" 0 1 0 0 0 0 ;;
		link100)   set_mode "$led" 0 0 1 0 0 0 ;;
		link1000)  set_mode "$led" 0 0 0 1 0 0 ;;
		default)
			n=$(basename "$led")
			case "$n" in
				*:green:*) set_mode "$led" 1 0 0 0 0 0 ;;
				*)         set_mode "$led" 0 0 0 0 1 1 ;;
			esac ;;
		*) return 1 ;;
	esac
}

cur_trigger() { tr -d '\n' <"$1/trigger" | sed 's/.*\[\(.*\)\].*/\1/'; }

mode_str() { # <led> -> e.g. "link+act" / "1000" / "off"
	local l t r l10 l100 l1g s=""
	l=$(cat "$1/link" 2>/dev/null) t=$(cat "$1/tx" 2>/dev/null) r=$(cat "$1/rx" 2>/dev/null)
	l10=$(cat "$1/link_10" 2>/dev/null) l100=$(cat "$1/link_100" 2>/dev/null) l1g=$(cat "$1/link_1000" 2>/dev/null)
	if [ "$l" = 1 ]; then
		s="link"
	else
		[ "$l10" = 1 ] && s="${s:+$s+}10M"
		[ "$l100" = 1 ] && s="${s:+$s+}100M"
		[ "$l1g" = 1 ] && s="${s:+$s+}1000M"
	fi
	[ "$r" = 1 ] || [ "$t" = 1 ] && s="${s:+$s+}act"
	[ -n "$s" ] || s="off"
	echo "$s"
}

status() {
	local d found=0
	printf '%-28s %-8s %-9s %-8s %s\n' LED TRIGGER OFFLOAD DEV MODE
	for d in "$LED_CLASS"/*:wan "$LED_CLASS"/*:lan; do
		[ -d "$d" ] || continue
		found=1
		printf '%-28s %-8s %-9s %-8s %s\n' \
			"$(basename "$d")" "$(cur_trigger "$d")" \
			"$(cat "$d/offloaded" 2>/dev/null || echo -)" \
			"$(led_netdev "$d")" \
			"$( [ "$(cur_trigger "$d")" = netdev ] && mode_str "$d" || echo -)"
	done
	[ "$found" -eq 1 ] || err "no port LEDs found under $LED_CLASS"
}

MODES=" off on link linkact activity link10 link100 link1000 default "
is_mode() { case "$MODES" in *" $1 "*) return 0 ;; *) return 1 ;; esac }

main() {
	[ $# -eq 0 ] && usage 1
	case "$1" in
		-h|--help|help) usage 0 ;;
		status) status; exit 0 ;;
	esac

	local port="$1" color mode d leds
	shift
	if [ $# -eq 1 ] && is_mode "$1"; then
		color=all; mode="$1"
	else
		color="$1"; mode="$2"; shift
	fi
	shift 2>/dev/null

	case "$port" in wan|lan|all) ;; *) err "bad port '$port' (wan|lan|all)" ;; esac
	case "$color" in green|amber|yellow|all) ;; *) err "bad color '$color'" ;; esac
	is_mode "$mode" || err "bad mode '$mode' (off|on|linkact|activity|link10|link100|link1000|default)"

	leds=$(leds_for "$port" "$color")
	[ -n "$leds" ] || err "no LEDs match port=$port color=$color"
	for d in $leds; do
		apply "$d" "$mode" || err "mode '$mode' could not be applied on $(basename "$d") (unsupported combination?)"
	done
}

main "$@"
