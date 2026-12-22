#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#

# @description Chrome kiosk on a CLI image: one web page, fullscreen, in the cage Wayland compositor. Starts when the first login is complete. The page is KIOSK_URL in /etc/default/kiosk-chrome; without it, a page shows the board's address and how to set it. Hardware video decoding where the rockchip-vaapi extension supports the board.
#
# Don't combine it with kodi-gbm: both take the screen.
#
# Variables, all optional:
# - KIOSK_CHROME_URL: the default page.
# - DESKTOP_BROWSER: see desktop-chrome-chromium.

enable_extension "desktop-chrome-chromium"

function extension_prepare_config__kiosk_chrome() {
	if [[ "${BUILD_DESKTOP}" == "yes" ]]; then
		exit_with_error "${EXTENSION} needs a CLI image: the kiosk takes the screen itself. Use BUILD_DESKTOP=no."
	fi
	declare -g BUILD_DESKTOP="no"
	declare -g BUILD_MINIMAL="no"
	EXTRA_IMAGE_SUFFIXES+=("-kiosk") # global array
	return 0
}

function pre_customize_image__920_kiosk_chrome() {
	display_alert "${EXTENSION}" "Installing the kiosk; page: ${KIOSK_CHROME_URL:-"none, shows how to set it"}" "info"
	chroot_sdcard_apt_get_install cage dbus-user-session libpam-systemd \
		pipewire-audio wireplumber rtkit \
		libegl-mesa0 libgles2 libgl1-mesa-dri mesa-vulkan-drivers \
		fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji

	chroot_sdcard useradd --system --create-home --home-dir /var/lib/kiosk --shell /usr/sbin/nologin \
		--groups video,render,audio,input kiosk

	cat <<- KIOSK_DEFAULTS > "${SDCARD}/etc/default/kiosk-chrome"
		# After a change: systemctl restart kiosk-chrome
		# The page to show. Empty: a page with this device's address and instructions.
		KIOSK_URL="${KIOSK_CHROME_URL:-}"
		# More browser flags, separated by spaces.
		KIOSK_FLAGS=""
	KIOSK_DEFAULTS

	mkdir -p "${SDCARD}/usr/libexec"
	cat <<- 'KIOSK_LAUNCHER' > "${SDCARD}/usr/libexec/kiosk-chrome"
		#!/bin/bash
		# Runs in cage as the kiosk user. Settings: /etc/default/kiosk-chrome
		# The profile (logins, cookies) is kept in /var/lib/kiosk/chrome.
		browser="$(command -v google-chrome-stable || command -v chromium)" || exit 1
		flags=(--kiosk --ozone-platform=wayland "--user-data-dir=${HOME}/chrome" --no-first-run --no-default-browser-check
			--password-store=basic --autoplay-policy=no-user-gesture-required --hide-crash-restore-bubble --enable-auto-reload
			--disable-features=Translate)
		read -r -a extra_flags <<< "${KIOSK_FLAGS:-}"
		url="${KIOSK_URL:-}"
		if [[ -z "${url}" ]]; then
			page="${XDG_RUNTIME_DIR}/kiosk-chrome.html"
			cat > "${page}" <<- PAGE
				<!doctype html><meta charset="utf-8"><title>kiosk-chrome</title>
				<body style="background:#111;color:#eee;font:3vh/1.6 sans-serif;padding:8vh">
				<h1>$(hostname)</h1>
				<p>Address: <b>$(hostname -I | tr ' ' '\n' | grep -v : | paste -sd ' ')</b></p>
				<p>No page configured. Set <code>KIOSK_URL</code> in <code>/etc/default/kiosk-chrome</code>, then run
				<code>systemctl restart kiosk-chrome</code>.</p>
			PAGE
			url="file://${page}"
		fi
		exec "${browser}" "${flags[@]}" "${extra_flags[@]}" "${url}"
	KIOSK_LAUNCHER
	chmod 755 "${SDCARD}/usr/libexec/kiosk-chrome"

	cat <<- 'KIOSK_SERVICE' > "${SDCARD}/etc/systemd/system/kiosk-chrome.service"
		[Unit]
		Description=Chrome kiosk (cage)
		Wants=network-online.target
		After=network-online.target systemd-user-sessions.service getty@tty1.service sound.target
		Conflicts=getty@tty1.service

		[Service]
		User=kiosk
		PAMName=login
		TTYPath=/dev/tty1
		TTYReset=yes
		TTYVHangup=yes
		TTYVTDisallocate=yes
		StandardInput=tty-fail
		StandardOutput=journal
		StandardError=journal
		UtmpIdentifier=tty1
		UtmpMode=user
		EnvironmentFile=-/etc/default/kiosk-chrome
		# -s: Ctrl+Alt+F2 etc. switch to a console
		ExecStart=/usr/bin/cage -d -s -- /usr/libexec/kiosk-chrome
		Restart=always
		RestartSec=2

		[Install]
		WantedBy=multi-user.target
	KIOSK_SERVICE

	mkdir -p "${SDCARD}/etc/wireplumber/wireplumber.conf.d"
	cat <<- 'KIOSK_VOLUME' > "${SDCARD}/etc/wireplumber/wireplumber.conf.d/50-kiosk-volume.conf"
		# Full volume by default (instead of 40%): the TV or amplifier sets the level.
		wireplumber.settings = {
		  device.routes.default-sink-volume = 1.0
		}
	KIOSK_VOLUME

	# Not before the first login is complete (armbian-firstlogin): it would take the screen from its setup on tty1.
	mkdir -p "${SDCARD}/etc/armbian/firstlogin/on-completed-start-units.d"
	echo "kiosk-chrome.service" > "${SDCARD}/etc/armbian/firstlogin/on-completed-start-units.d/kiosk-chrome"
}

# Plymouth hands the screen over to cage without console messages in between, as in kodi-gbm (see there for the details).
function pre_customize_image__925_kiosk_chrome_plymouth() {
	[[ "${PLYMOUTH}" == "yes" ]] || return 0
	display_alert "${EXTENSION}" "Plymouth: handover to the kiosk" "info"
	mkdir -p "${SDCARD}/etc/systemd/system/kiosk-chrome.service.d"
	cat <<- 'PLYMOUTH_HANDOVER' > "${SDCARD}/etc/systemd/system/kiosk-chrome.service.d/plymouth-handover.conf"
		[Unit]
		Conflicts=plymouth-quit.service
		After=plymouth-quit.service plymouth-start.service
		OnFailure=plymouth-quit.service

		[Service]
		# +: as root, not as the kiosk user
		ExecStartPre=-+/usr/bin/plymouth deactivate
		# Quit Plymouth once cage is DRM master (debugfs), at most after 20 s.
		ExecStartPost=-+/bin/sh -c "for i in $$(seq 100); do awk '$$1 == \"cage\" && $$4 == \"y\" {f=1} END {exit !f}' /sys/kernel/debug/dri/*/clients 2>/dev/null && break; sleep 0.2; done; exec /usr/bin/plymouth quit --retain-splash"
	PLYMOUTH_HANDOVER
}
