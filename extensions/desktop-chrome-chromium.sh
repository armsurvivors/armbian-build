#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#

# @description Installs Google Chrome (with Google's apt repository) or Chromium. For desktop images; also used by kiosk-chrome. Hardware video decoding where the rockchip-vaapi extension supports the board.
#
# Variables, all optional:
# - DESKTOP_BROWSER: `google-chrome` (default) or `chromium` (Debian only: Ubuntu's is a snap).

enable_extension "rockchip-vaapi"

function extension_prepare_config__desktop_chrome_chromium() {
	declare -g DESKTOP_BROWSER="${DESKTOP_BROWSER:-"google-chrome"}"
	[[ "${ARCH}" =~ ^(arm64|amd64)$ ]] || exit_with_error "${EXTENSION} needs ARCH arm64 or amd64. ARCH: ${ARCH}"
	case "${DESKTOP_BROWSER}" in
		google-chrome) ;;
		chromium) [[ "${DISTRIBUTION}" == "Debian" ]] || exit_with_error "${EXTENSION}: DESKTOP_BROWSER=chromium needs Debian: Ubuntu's chromium is a snap. RELEASE: ${RELEASE}" ;;
		*) exit_with_error "${EXTENSION}: DESKTOP_BROWSER must be google-chrome or chromium. DESKTOP_BROWSER: ${DESKTOP_BROWSER}" ;;
	esac
	return 0
}

# Trixie's Mesa is too old for some GPUs (Mali-G310 needs >= 25.2): take Mesa from trixie-backports, also on upgrades, as
# kodi-gbm does. libdrm too, for when a backported Mesa needs a newer one. Before rockchip-vaapi and the browser.
function pre_customize_image__890_desktop_chrome_chromium_mesa_backports() {
	[[ "${RELEASE}" == "trixie" ]] || return 0
	display_alert "${EXTENSION}" "Mesa and libdrm from trixie-backports" "info"
	cat <<- MESA_BACKPORTS_PIN > "${SDCARD}/etc/apt/preferences.d/mesa-backports"
		Package: src:mesa
		Pin: release n=trixie-backports
		Pin-Priority: 990

		Package: src:libdrm
		Pin: release n=trixie-backports
		Pin-Priority: 990
	MESA_BACKPORTS_PIN
	chroot_sdcard_apt_get_install libgbm1 libegl-mesa0 libgles2 mesa-libgallium libgl1-mesa-dri mesa-vulkan-drivers
}

function pre_customize_image__910_desktop_chrome_chromium() {
	display_alert "${EXTENSION}" "Installing ${DESKTOP_BROWSER}" "info"
	if [[ "${DESKTOP_BROWSER}" == "chromium" ]]; then
		chroot_sdcard_apt_get_install chromium
	else
		# The package adds Google's apt repository and its key itself. Always the current version: not cached.
		declare deb_file="google-chrome-stable_current_${ARCH}.deb"
		do_with_retries 3 wget --progress=dot:mega --output-document="${SDCARD}/root/${deb_file}" "https://dl.google.com/linux/direct/${deb_file}"
		chroot_sdcard_apt_get_install "/root/${deb_file}"
		rm -v "${SDCARD}/root/${deb_file}"
		[[ -f "${SDCARD}/etc/apt/sources.list.d/google-chrome.sources" ]] || exit_with_error "${EXTENSION}: google-chrome-stable did not add its apt repository"
	fi
}

# All sound cards have the same priority, so an unconnected DisplayPort can become the default output.
function pre_customize_image__911_desktop_chrome_chromium_prefer_hdmi_sound() {
	mkdir -p "${SDCARD}/etc/wireplumber/wireplumber.conf.d"
	cat <<- 'WIREPLUMBER_PREFER_HDMI' > "${SDCARD}/etc/wireplumber/wireplumber.conf.d/50-prefer-hdmi.conf"
		# Prefer HDMI outputs by default. An output chosen by the user still wins.
		monitor.alsa.rules = [
		  {
		    matches = [ { node.name = "~alsa_output.*hdmi.*" } ]
		    actions = { update-props = { priority.session = 1100, priority.driver = 1100 } }
		  }
		]
	WIREPLUMBER_PREFER_HDMI
}
