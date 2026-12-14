# @description Puts Rockchip USB flashing loaders and a flashing README next to the image in output/images, for `rkdeveloptool` (Linux) or RKDevTool (Windows). `<image>.vendor-loader.bin` is the family's `ROCKUSB_BLOB` from rkbin (Rockchip usbplug: `db`, then `wl 0 <image>`). `<image>.mainline-uboot-loader.bin` is the board's `RKUSBBOOT_LOADER_BLOB` from the u-boot package, if the board sets one (RAMBOOTs mainline U-Boot; then `rockusb`/`ums` from its console). `<image>.README.flashing.txt` explains both. Loaders get compressed and checksummed with the image; the README stays plain text (release steps upload it separately). Optional: `RKDVLPLOADER_BUILD_GIT_URL`/`RKDVLPLOADER_BUILD_GIT_BRANCH` (sources named in the README).

#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#

enable_extension "rkbin-tools" # ROCKUSB_BLOB lives in rkbin

# $MOUNT still has the u-boot package's files; ${DESTIMG}/${version}.* gets compressed (except .txt) and moved to output/images.
function pre_umount_final_image__rkdvlploader_export_loaders() {
	: "${version:?version is not set}" "${DESTIMG:?DESTIMG is not set}" "${MOUNT:?MOUNT is not set}"
	# Checked here, not at config time: board-less artifacts (firmware, armbian-zsh, ...) load the extension too,
	# without the board/family config that sets these.
	if [[ -z "${ROCKUSB_BLOB}" && -z "${RKUSBBOOT_LOADER_BLOB}" ]]; then
		exit_with_error "rkdvlploader: neither ROCKUSB_BLOB nor RKUSBBOOT_LOADER_BLOB is set for ${BOARD} (LINUXFAMILY ${LINUXFAMILY})"
	fi
	declare have_vendor_loader="no" have_mainline_loader="no"

	if [[ -n "${ROCKUSB_BLOB}" ]]; then
		declare vendor_loader="${SRC}/cache/sources/rkbin-tools/${ROCKUSB_BLOB}"
		# Image builds from pre-built artifacts (eg. DONT_BUILD_ARTIFACTS=any in CI) never build u-boot, so nothing
		# fetched rkbin: do it here, as rkdevflash does.
		if [[ ! -f "${vendor_loader}" ]]; then
			display_alert "rkdvlploader" "fetching rkbin for ${ROCKUSB_BLOB}" "info"
			fetch_sources_tools__rkbin_tools
		fi
		[[ -f "${vendor_loader}" ]] || exit_with_error "rkdvlploader: vendor loader not found: ${vendor_loader}"
		display_alert "rkdvlploader" "vendor loader: ${ROCKUSB_BLOB}" "info"
		run_host_command_logged cp -v "${vendor_loader}" "${DESTIMG}/${version}.vendor-loader.bin"
		have_vendor_loader="yes"
	fi

	if [[ -n "${RKUSBBOOT_LOADER_BLOB}" ]]; then
		declare mainline_loader="${MOUNT}/usr/lib/linux-u-boot-${BRANCH}-${BOARD}/${RKUSBBOOT_LOADER_BLOB}"
		[[ -f "${mainline_loader}" ]] || exit_with_error "rkdvlploader: mainline u-boot loader not found in the image: ${mainline_loader#"${MOUNT}"}"
		display_alert "rkdvlploader" "mainline u-boot loader: ${RKUSBBOOT_LOADER_BLOB}" "info"
		run_host_command_logged cp -v "${mainline_loader}" "${DESTIMG}/${version}.mainline-uboot-loader.bin"
		have_mainline_loader="yes"
	fi

	rkdvlploader_write_readme "${DESTIMG}/${version}.README.flashing.txt"
}

function rkdvlploader_write_readme() {
	declare readme="${1}"
	declare zext="" unpack_hint="The files are not compressed."
	case "${COMPRESS_OUTPUTIMAGE}" in
		*zst*)
			zext=".zst"
			unpack_hint="The image and loaders are zstd-compressed: unpack with 'zstd -d <file>' (Linux), or zstd.exe / 7-Zip-zstd / PeaZip (Windows)."
			;;
		*xz*)
			zext=".xz"
			unpack_hint="The image and loaders are xz-compressed: unpack with 'xz -d <file>' (Linux) or 7-Zip (Windows)."
			;;
	esac
	declare img="${version}.img" vloader="${version}.vendor-loader.bin" mloader="${version}.mainline-uboot-loader.bin"
	declare serial_dev="${SERIALCON%%,*}" serial_baud="1500000"
	serial_dev="${serial_dev%%:*}"
	[[ "${SERIALCON}" == *:* ]] && serial_baud="${SERIALCON#*:}" && serial_baud="${serial_baud%%,*}"
	declare git_url="${RKDVLPLOADER_BUILD_GIT_URL:-https://github.com/armbian/build}"
	declare git_branch="${RKDVLPLOADER_BUILD_GIT_BRANCH:-main}"
	declare -a build_params=("BOARD=${BOARD}" "BRANCH=${BRANCH}" "RELEASE=${RELEASE}")
	[[ -n "${ENABLE_EXTENSIONS}" ]] && build_params+=("ENABLE_EXTENSIONS=${ENABLE_EXTENSIONS}")
	[[ "${BUILD_DESKTOP}" == "yes" && -n "${DESKTOP_ENVIRONMENT}" ]] && build_params+=("BUILD_DESKTOP=yes" "DESKTOP_ENVIRONMENT=${DESKTOP_ENVIRONMENT}")

	display_alert "rkdvlploader" "flashing README: ${readme##*/}" "info"
	{
		cat <<- README_HEAD
			Flashing ${version}
			$(printf '=%.0s' $(seq 1 $((9 + ${#version}))))

			Board: ${BOARD_VENDOR:+${BOARD_VENDOR} }${BOARD_NAME:-${BOARD}} (${BOARD}), Armbian ${RELEASE}, kernel branch ${BRANCH}.

			These instructions are for Rockchip devices only (MaskROM / Loader mode, Rockchip loaders and tools). They
			are generic: check your board's documentation (manual, wiki, vendor web page) for the details that differ
			between boards.

			Files
			-----

			- ${img}${zext}: the image, a raw full-disk image for the board's eMMC, bootloader included
		README_HEAD
		[[ "${have_vendor_loader}" == "yes" ]] && cat <<- README_VLOADER
			- ${vloader}${zext}: Rockchip's USB flashing loader (${ROCKUSB_BLOB##*/}), use this one
		README_VLOADER
		[[ "${have_mainline_loader}" == "yes" ]] && cat <<- README_MLOADER
			- ${mloader}${zext}: alternative, starts mainline U-Boot in RAM over USB (see "Alternative" below)
		README_MLOADER
		cat <<- README_BODY

			${unpack_hint}

			Writing the image replaces everything on the eMMC: any existing OS (eg. Android) and the existing bootloader
			included. Back up whatever you need first.


			1. Download mode
			----------------

			Connect the board's OTG / flashing USB port to the computer, then put the board in MaskROM or Loader mode.

			Check the board's documentation for which port and cable to use, and how the board must be powered while flashing.
			USB A-A cables, or a USB-C port that also powers the board (or back-powers the computer), can damage the board
			or the computer if used the wrong way.

			Common ways into MaskROM / Loader mode, depending on the board and on what is on it now:
			  - Boards with a MaskROM / BOOT button (eg. Radxa ROCK 5B, FriendlyElec NanoPC-T6): hold it while powering on,
			    release after a couple of seconds.
			  - Android TV boxes: a recovery button, often hidden inside the AV jack; hold it with a toothpick while powering
			    on (usually Loader mode, through the vendor U-Boot). From a running Android: "adb reboot loader".
			  - A vendor U-Boot with a serial console: interrupt autoboot, then "rbrom" (MaskROM).
			  - No bootable storage (blank eMMC, no microSD): the BootROM falls back to MaskROM by itself.
			  - Last resort: short the eMMC clock (or the board's MaskROM test point) to GND while powering on.
			    Check the board's schematic or documentation for where it is.
		README_BODY
		cat <<- README_FLASH

			The computer then sees a Rockchip USB device (vendor ID 2207).


			2. Flashing
			-----------

			Windows, RKDevTool (with Rockchip's DriverAssistant USB driver installed):
			  - "Download Image" tab, two rows:
			    Loader  address 0x00000000  ${vloader}
			    Image   address 0x00000000  ${img}
			  - tick "Write by Address", then "Run". In Loader mode the loader row is not needed.

			Linux, rkdeveloptool (https://github.com/radxa/rkdeveloptool):

			  rkdeveloptool ld                       # lists the device: "Maskrom" or "Loader"
			  rkdeveloptool db ${vloader}    # only in Maskrom mode
			  rkdeveloptool wl 0 ${img}
			  rkdeveloptool rd                       # reset: boots the new image
		README_FLASH
		[[ "${have_mainline_loader}" == "yes" ]] && cat <<- README_ALT

			Alternative: the mainline U-Boot loader, ${mloader}.
			It doesn't flash anything by itself: it starts mainline U-Boot in RAM over USB. Use it where the vendor loader goes ("db" / the Loader row),
			then at the U-Boot serial console (${serial_dev}, ${serial_baud} 8N1):
			  - "rockusb 0 mmc 0": the board reappears as a Rockchip USB device; then "rkdeveloptool wl 0 <image>" or
			    RKDevTool's Image row as above
			  - "ums 0 mmc 0": the eMMC shows up as a USB disk; write the image onto it with Armbian Imager
			    (https://imager.armbian.com/) or dd
			Useful when the vendor loader doesn't work, or to test U-Boot without touching the eMMC.
		README_ALT
		cat <<- README_AFTER


			3. After flashing
			-----------------

			- Unplug the flashing cable: under Armbian the OTG port may work as a USB host port.
			- First boot: the usual Armbian first-login setup (root password, user, locale). Do it on the HDMI console with a
			  USB keyboard, on the serial console (${serial_dev}, ${serial_baud}), or over SSH as root, password 1234
			  (Ethernet, DHCP).
			- The first-login setup only offers WiFi setup when there is no internet connection (eg. no Ethernet).
			- MAC addresses may differ from the ones the factory OS used.
			- The root filesystem is mounted by UUID, which is fixed per image build. If the same image is also on a microSD
			  card or USB stick that the bootloader tries first, both carry the same UUID, and which root gets mounted is a
			  race. Don't keep the same image on two boot media of the same board.


			4. Building it yourself
			-----------------------

			  git clone --branch ${git_branch} --single-branch ${git_url}.git armbian-build
			  cd armbian-build
			  ./compile.sh build ${build_params[*]}
			  git pull --ff-only     # later, to update

			Build-time extensions for the USB side (rkdevflash and rkusbboot need a native Linux build host,
			PREFER_DOCKER=no, to reach the board over USB):
			  - EXT=rkdevflash: after the image is built, waits for a board in MaskROM, loads the Rockchip loader, writes the
			    image with rkdeveloptool and resets the board: build-and-flash in one command.
			  - EXT=rkusbboot: builds U-Boot and boots it from RAM over USB (MaskROM), without writing anything. For U-Boot
			    development and recovery.
			  - EXT=rkdvlploader: produced these loader files and this README.
		README_AFTER
	} > "${readme}"
}
