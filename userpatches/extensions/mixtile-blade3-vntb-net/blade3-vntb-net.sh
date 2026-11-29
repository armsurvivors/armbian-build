#!/bin/sh
# Point-to-point Ethernet over the Mixtile Blade 3 U.2 PCIe link (vNTB + ntb_netdev).
# Needs overlay u2-pcie-ep on both boards; the board whose breakout J2 holds the cable is the EP.
# Usage: blade3-vntb-net.sh auto|ep|rc   (auto: find the role from the link; once per boot, stop = reboot)
# Env:   IP=<addr/len> (default ep 10.99.0.1/24, rc 10.99.0.2/24)  MW=<bytes> (default 16 MiB)  CPU=<irq cpu> (default 4, an A76)
set -eu
ROLE=${1:-}; MW=${MW:-0x1000000}; CPU=${CPU:-4}
EPC=a40000000.pcie-ep; CFS=/sys/kernel/config/pci_ep; F=$CFS/functions/pci_epf_vntb/blade3net
die() { echo "$0: $*" >&2; exit 1; }

ep_start() { # bind pci-epf-vntb to the PCIe3_4L EPC and start the link (no NTB client yet)
	[ -e /sys/class/pci_epc/$EPC ] || die "no $EPC (overlay u2-pcie-ep loaded?)"
	# 64-bit prefetchable MW BAR: the RC's low 32-bit window drops write-combined writes (debug param, if present)
	if modinfo -p pci-epf-vntb 2>/dev/null | grep -q '^mw_64pref:'; then modprobe pci-epf-vntb mw_64pref=1
	else modprobe pci-epf-vntb; echo "$0: warning: no mw_64pref, MW BAR lands in the RC's 32-bit window" >&2; fi
	mountpoint -q /sys/kernel/config || mount -t configfs none /sys/kernel/config
	[ -d $F ] && die "already set up (reboot to restart)"
	mkdir $F
	echo 0x1912 > $F/vendorid; echo 0x0030 > $F/deviceid	# ntb_hw_epf's rcar map: DB in BAR4, MW1 in BAR2
	A=$F/pci_epf_vntb.0
	echo 0 > $A/ctrl_bar; echo 2 > $A/mw1_bar; echo 4 > $A/db_bar	# BAR4: embedded eDMA doorbell
	echo 4 > $A/db_count; echo 128 > $A/spad_count; echo 1 > $A/num_mws; echo "$MW" > $A/mw1
	echo 0x1957 > $A/vntb_vid; echo 0x080A > $A/vntb_pid; echo 0x10 > $A/vbus_number
	ln -s $CFS/controllers/$EPC $F/primary
	echo 1 > $CFS/controllers/$EPC/start
}
ep_stop() { # undo ep_start (only safe while the EP link never came up)
	echo 0 > $CFS/controllers/$EPC/start; rm $F/primary/$EPC; rmdir $F
}
rc_dev() { basename "$(ls -d /sys/bus/pci/drivers/ntb_hw_epf/0* 2>/dev/null | head -1)" 2>/dev/null || true; }
ep_events() { awk '/pcie-sys-ep/ { n = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) n += $i; print n }' /proc/interrupts; }
irq_cpu() { for i in $(grep -E "$1" /proc/interrupts | cut -d: -f1); do echo "$CPU" > /proc/irq/$i/smp_affinity_list 2>/dev/null || true; done; }

case "$ROLE" in
auto)	# start our EP, then wait for whichever comes first: our EP link (we are EP) or the peer's EP on our RC (we are RC)
	base=$(ep_events); ep_start; modprobe ntb_hw_epf
	while :; do
		[ "$(ep_events)" -gt "$base" ] && { ROLE=ep; break; }
		[ -n "$(rc_dev)" ] && { ROLE=rc; ep_stop; break; }
		echo 1 > /sys/bus/pci/rescan; sleep 2
	done ;;
ep)	ep_start ;;
rc)	modprobe ntb_hw_epf
	for _ in $(seq 60); do [ -n "$(rc_dev)" ] && break; echo 1 > /sys/bus/pci/rescan; sleep 1; done
	[ -n "$(rc_dev)" ] || die "no vNTB endpoint found (start 'ep' on the other board first)" ;;
*)	sed -n '2,5p' "$0" >&2; exit 2 ;;
esac

[ "$ROLE" = ep ] && IP=${IP:-10.99.0.1/24} || IP=${IP:-10.99.0.2/24}
mkdir -p /run/systemd/network	# systemd-networkd, runtime only: static address on the ntb_netdev interface
printf '[Match]\nDriver=ntb_netdev\n\n[Link]\nRequiredForOnline=no\n\n[Network]\nAddress=%s\nLinkLocalAddressing=no\n' "$IP" \
	> /run/systemd/network/05-ntb-netdev.network
networkctl reload
modprobe ntb_transport; modprobe ntb_netdev
[ "$ROLE" = ep ] && irq_cpu 'dw-edma-core' || irq_cpu "$(rc_dev)"
echo "$0: up as $ROLE, $IP"
