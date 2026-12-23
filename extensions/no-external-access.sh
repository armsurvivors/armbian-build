# @description Turns off the requests that Armbian's own scripts make to external servers without being asked: the WAN address in the login message, the daily download of the featured feed, and the location lookup and public address check of `armbian-firstlogin`. Writes `EXTERNAL_ACCESS=no` to `/etc/default/armbian-external-access`; edit that file on the device to turn them on again. `FIRSTRUN_GEOLOCATION` defaults to `no`. Not affected: APT, NTP, the connectivity check of NetworkManager, and everything the user starts.

function extension_prepare_config__no_external_access() {
	# For the armbian-firstrun-gui extension. FIRSTRUN_GEOLOCATION=yes keeps the lookup of the wizard.
	declare -g FIRSTRUN_GEOLOCATION="${FIRSTRUN_GEOLOCATION:-no}"
}

# In the image, not in the BSP package: the setting is not part of the BSP version, so a cached package could have another one.
function post_family_tweaks__no_external_access() {
	display_alert "Extension: ${EXTENSION}" "EXTERNAL_ACCESS=no" "info"
	cat <<- 'EOD' > "${SDCARD}"/etc/default/armbian-external-access
		# no: Armbian scripts send no request to external servers on their own.
		# This turns off the WAN address in the login message, the featured feed, and the
		# location lookup and public address check at the first login. Default: yes.
		EXTERNAL_ACCESS=no
	EOD
}
