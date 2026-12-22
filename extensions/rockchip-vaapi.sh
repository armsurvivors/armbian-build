#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#

# @description Hardware video decoding for browsers on RK3588 vendor kernels: installs rockchip-vaapi (VA-API over Rockchip MPP; MPP and librga are linked in) and switches the GPU to panthor (Mesa). Does nothing on other boards and kernels, so other extensions can always enable it.
#
# Variables, all optional:
# - ROCKCHIP_VAAPI: `auto` (default): only for BRANCH=vendor* on rk3588/rk3588s. `yes`: force it, eg. to try another Rockchip SoC
#   with an MPP kernel. `no`: never.
# - ROCKCHIP_VAAPI_REPO: GitHub repository whose releases have the rockchip-vaapi-bundled .debs. Default: a fork, until the
#   releases of defcom5-rockchip/rockchip-vaapi have them (https://github.com/defcom5-rockchip/rockchip-vaapi/pull/5);
#   same file names there, so only the default needs to change.
# - ROCKCHIP_VAAPI_RELEASE_TAG: release tag. Default: the latest release.
# - ROCKCHIP_VAAPI_PANTHOR_OVERLAY: `no` to not add the vendor panthor overlay on rk3588. Default `yes`.

function extension_prepare_config__rockchip_vaapi() {
	declare soc="${BOOT_SOC:-"$(basename "${BOOT_FDT_FILE:-none}" | cut -d- -f1)"}"
	declare -g ROCKCHIP_VAAPI="${ROCKCHIP_VAAPI:-"auto"}"
	declare -g ROCKCHIP_VAAPI_ACTIVE="no"
	case "${ROCKCHIP_VAAPI}" in
		auto) [[ "${BRANCH}" == vendor* && "${soc}" == rk3588* ]] && ROCKCHIP_VAAPI_ACTIVE="yes" ;;
		yes) ROCKCHIP_VAAPI_ACTIVE="yes" ;;
		no) ;;
		*) exit_with_error "${EXTENSION}: ROCKCHIP_VAAPI must be auto, yes or no. ROCKCHIP_VAAPI: ${ROCKCHIP_VAAPI}" ;;
	esac
	if [[ "${ROCKCHIP_VAAPI_ACTIVE}" != "yes" ]]; then
		display_alert "${EXTENSION}" "not for ${BOARD} ${BRANCH}: no rockchip-vaapi video decoding" "info"
		return 0
	fi

	if [[ ! "${RELEASE}" =~ ^(trixie|forky|resolute)$ ]]; then
		exit_with_error "${EXTENSION} needs RELEASE trixie, forky or resolute (rockchip-vaapi has packages for those). RELEASE: ${RELEASE}"
	fi
	declare -g ROCKCHIP_VAAPI_REPO="${ROCKCHIP_VAAPI_REPO:-"armsurvivors/rockchip-vaapi"}"
	declare -g ROCKCHIP_VAAPI_RELEASE_TAG="${ROCKCHIP_VAAPI_RELEASE_TAG:-"latest"}"

	# The rk3588 vendor kernel binds kbase to the GPU, which needs Mali blobs; the overlay switches it to panthor (Mesa).
	# See kodi-gbm for why only rk3588, and why the full overlay name.
	declare panthor_overlay="rockchip-rk3588-panthor-gpu"
	if [[ "${ROCKCHIP_VAAPI_PANTHOR_OVERLAY:-yes}" == "yes" && "${BRANCH}" == vendor* && "${soc}" == rk3588* ]]; then
		if [[ " ${DEFAULT_OVERLAYS//,/ } " != *" ${panthor_overlay} "* && " ${DEFAULT_OVERLAYS//,/ } " != *" panthor-gpu "* ]]; then
			display_alert "${EXTENSION}" "${soc} vendor: adding ${panthor_overlay} to DEFAULT_OVERLAYS" "info"
			declare -g DEFAULT_OVERLAYS="${DEFAULT_OVERLAYS:+"${DEFAULT_OVERLAYS} "}${panthor_overlay}"
		fi
	fi
	return 0
}

function pre_customize_image__900_rockchip_vaapi() {
	[[ "${ROCKCHIP_VAAPI_ACTIVE}" == "yes" ]] || return 0
	declare deb_file="rockchip-vaapi-bundled_${RELEASE}_${ARCH}.deb"
	declare down_url="https://github.com/${ROCKCHIP_VAAPI_REPO}/releases/download/${ROCKCHIP_VAAPI_RELEASE_TAG}"
	if [[ "${ROCKCHIP_VAAPI_RELEASE_TAG}" == "latest" ]]; then
		down_url="https://github.com/${ROCKCHIP_VAAPI_REPO}/releases/latest/download" # a redirect: no API call, no rate limit
	fi

	# A release's files can be rebuilt under the same tag: its checksum list decides if the cached .deb is still right.
	declare sums deb_sha256
	sums="$(curl --silent --show-error --fail --location --retry 3 "${down_url}/SHA256SUMS-bundled")" ||
		exit_with_error "${EXTENSION}: no SHA256SUMS-bundled in release '${ROCKCHIP_VAAPI_RELEASE_TAG}' of ${ROCKCHIP_VAAPI_REPO}" "${down_url}"
	deb_sha256="$(awk -v file="${deb_file}" '$2 == file { print $1 }' <<< "${sums}")"
	[[ "${deb_sha256}" =~ ^[0-9a-f]{64}$ ]] || exit_with_error "${EXTENSION}: ${deb_file} is not in SHA256SUMS-bundled" "${down_url}"

	declare down_dir="${SRC}/cache/rockchip-vaapi"
	declare full_deb_path="${down_dir}/${deb_sha256:0:16}_${deb_file}"
	display_alert "${EXTENSION}" "Adding ${deb_file} from ${ROCKCHIP_VAAPI_REPO}, release ${ROCKCHIP_VAAPI_RELEASE_TAG}" "info"

	mkdir -p "${down_dir}"
	if ! sha256sum --check --status <<< "${deb_sha256}  ${full_deb_path}" 2> /dev/null; then
		display_alert "${EXTENSION}" "Downloading ${down_url}/${deb_file}" "info"
		do_with_retries 3 wget --progress=dot:mega --local-encoding=UTF-8 --output-document="${full_deb_path}.tmp" "${down_url}/${deb_file}"
		sha256sum --check --status <<< "${deb_sha256}  ${full_deb_path}.tmp" || exit_with_error "${EXTENSION}: wrong checksum" "${down_url}/${deb_file}"
		mv -v "${full_deb_path}.tmp" "${full_deb_path}"
	fi

	# No system-wide environment variables: libva finds the driver by itself with panthor, and the package's variables
	# would turn off the sandbox of Firefox's media process.
	cp -v "${full_deb_path}" "${SDCARD}/root/${deb_file}"
	echo "rockchip-vaapi-bundled rockchip-vaapi/configure-environment boolean false" > "${SDCARD}/root/rockchip-vaapi.debconf"
	chroot_sdcard debconf-set-selections /root/rockchip-vaapi.debconf
	# libva-drm2: Chrome opens it by itself (dlopen), its package doesn't depend on it; without it, no hardware decoding.
	chroot_sdcard_apt_get_install "/root/${deb_file}" libva-drm2 libegl-mesa0 libgles2 libgl1-mesa-dri
	rm -v "${SDCARD}/root/${deb_file}" "${SDCARD}/root/rockchip-vaapi.debconf"

	# The decoder's device nodes are root-only by default. The rk3588 family's BSP has a rule for them (60-media.rules),
	# others, eg. rk35xx, don't.
	if ! grep -rqs mpp_service "${SDCARD}/etc/udev/rules.d" "${SDCARD}/usr/lib/udev/rules.d"; then
		display_alert "${EXTENSION}" "adding a udev rule: video group access to the decoder" "info"
		mkdir -p "${SDCARD}/etc/udev/rules.d"
		cat <<- 'ROCKCHIP_VAAPI_UDEV' > "${SDCARD}/etc/udev/rules.d/60-rockchip-vaapi.rules"
			KERNEL=="mpp_service", MODE="0660", GROUP="video"
			KERNEL=="rga", MODE="0660", GROUP="video"
			SUBSYSTEM=="dma_heap", MODE="0660", GROUP="video"
		ROCKCHIP_VAAPI_UDEV
	fi

	# AV1 in Chrome/Chromium: the driver fences its pictures with vgem, else bands of old frames can show. It must be
	# loaded before the browser starts.
	if [[ -n "$(find "${SDCARD}/usr/lib/modules" -name 'vgem.ko*' -print -quit)" ]]; then
		mkdir -p "${SDCARD}/etc/modules-load.d"
		echo "vgem" > "${SDCARD}/etc/modules-load.d/rockchip-vaapi.conf"
	else
		display_alert "${EXTENSION}" "this kernel has no vgem module: AV1 can flicker in Chrome/Chromium" "wrn"
	fi
	return 0
}
