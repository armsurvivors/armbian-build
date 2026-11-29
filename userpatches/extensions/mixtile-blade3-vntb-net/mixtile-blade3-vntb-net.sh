#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#
# Mixtile Blade 3: Ethernet between two boards over the U.2 PCIe link (vNTB + ntb_netdev).
# Installs blade3-vntb-net.sh and an enabled systemd unit that finds the board's role (EP/RC) from the link.
# Needs the u2-pcie-ep overlay on both boards (added to the image's overlays here) and an edge kernel with the
# EP/NTB modules; /etc/default/blade3-vntb-net can set ROLE=ep|rc, IP=, MW=, CPU=.

function extension_prepare_config__mixtile_blade3_vntb_net() {
	[[ "${BOARD}" == "mixtile-blade3" ]] || exit_with_error "${EXTENSION} is only for BOARD=mixtile-blade3, not '${BOARD}'"
	[[ "${BRANCH}" == "edge" ]] || display_alert "${EXTENSION}" "tested with BRANCH=edge only, not '${BRANCH}'" "warn"
	DEFAULT_OVERLAYS="${DEFAULT_OVERLAYS:+${DEFAULT_OVERLAYS} }u2-pcie-ep"
	EXTRA_IMAGE_SUFFIXES+=("-vntb")
}

function post_family_tweaks__mixtile_blade3_vntb_net() {
	display_alert "${EXTENSION}" "installing blade3-vntb-net (script + systemd unit)" "info"
	run_host_command_logged install -D -m 0755 "${EXTENSION_DIR}/blade3-vntb-net.sh" "${SDCARD}/usr/sbin/blade3-vntb-net.sh"
	run_host_command_logged install -D -m 0644 "${EXTENSION_DIR}/blade3-vntb-net.service" "${SDCARD}/etc/systemd/system/blade3-vntb-net.service"
	chroot_sdcard systemctl --no-reload enable blade3-vntb-net.service
}
