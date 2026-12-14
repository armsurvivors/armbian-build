#!/usr/bin/env bash
# GH Release helper for the armbian-release workflow (userpatches/gha/chunks): creates the release and uploads images with gh,
# retrying with exponential backoff. Installs gh (linux arm64/amd64, into /usr/local/bin with sudo) if the runner lacks it.
#
#   gh-release.sh create <tag> <target-sha> <title> <latest: true|false>
#   gh-release.sh upload <tag> <file>...
#
# Env: GH_TOKEN and GH_REPO (owner/repo), required.
#      GH_RELEASE_ATTEMPTS (6), GH_RELEASE_FIRST_WAIT (30 s, doubles after each failure: 30+60+120+240+480 s),
#      GH_RELEASE_ATTEMPT_TIMEOUT (900 s, kills a stalled attempt), GH_CLI_VERSION (default: gh's latest release),
#      GH_RELEASE_PROGRESS_EVERY (15 s between upload progress lines).
set -euo pipefail

log() { echo "$*" >&2; }

# retry <cmd...>: runs cmd (a program, not a shell function) until it succeeds, waiting longer after each failure.
retry() {
	local attempts="${GH_RELEASE_ATTEMPTS:-6}" wait="${GH_RELEASE_FIRST_WAIT:-30}" n=1
	while true; do
		if timeout "${GH_RELEASE_ATTEMPT_TIMEOUT:-900}" "$@"; then
			return 0
		fi
		if [[ ${n} -ge ${attempts} ]]; then
			log "::error::failed after ${n} attempts: $*"
			return 1
		fi
		log "::warning::attempt ${n}/${attempts} failed: $*; retrying in ${wait}s"
		sleep "${wait}"
		wait=$((wait * 2))
		n=$((n + 1))
	done
}

ensure_gh() {
	if command -v gh > /dev/null; then
		log "gh: $(gh --version | head -1)"
		return 0
	fi
	local arch version url tmp
	case "$(uname -s)-$(uname -m)" in
		Linux-aarch64 | Linux-arm64) arch="arm64" ;;
		Linux-x86_64 | Linux-amd64) arch="amd64" ;;
		*)
			log "::error::gh: no install for $(uname -s)-$(uname -m)"
			return 1
			;;
	esac
	tmp="$(mktemp -d)"
	version="${GH_CLI_VERSION:-}"
	if [[ -z "${version}" ]]; then # the releases/latest redirect, not the API (no token, no rate limit)
		retry curl -fsSL -o /dev/null -w '%{url_effective}' https://github.com/cli/cli/releases/latest > "${tmp}/latest-url"
		version="$(< "${tmp}/latest-url")"
		version="${version##*/v}"
	fi
	url="https://github.com/cli/cli/releases/download/v${version}"
	log "gh: installing ${version} linux_${arch}"
	retry curl -fsSL -o "${tmp}/gh.tar.gz" "${url}/gh_${version}_linux_${arch}.tar.gz"
	retry curl -fsSL -o "${tmp}/checksums.txt" "${url}/gh_${version}_checksums.txt"
	(cd "${tmp}" && grep " gh_${version}_linux_${arch}.tar.gz\$" checksums.txt | sed 's/ gh_.*/ gh.tar.gz/' | sha256sum -c -)
	tar -xzf "${tmp}/gh.tar.gz" -C "${tmp}"
	sudo install -m 0755 "${tmp}/gh_${version}_linux_${arch}/bin/gh" /usr/local/bin/gh
	rm -rf "${tmp:?}"
	log "gh: $(gh --version | head -1)"
}

# progress <file>: until killed, every GH_RELEASE_PROGRESS_EVERY seconds, a line with how far the upload of <file> got.
# gh prints nothing without a TTY; it streams the file as it uploads, so its read position (/proc/<pid>/fdinfo) is the progress.
progress() {
	local real total every="${GH_RELEASE_PROGRESS_EVERY:-15}" fd pos last=0 t=0
	real="$(readlink -f "$1")"
	total="$(stat -c %s "${real}")"
	[[ ${total} -gt 0 ]] || return 0
	while sleep "${every}"; do
		t=$((t + every))
		pos=""
		for fd in /proc/[0-9]*/fd/*; do
			[[ "$(readlink "${fd}" 2> /dev/null)" == "${real}" ]] || continue
			pos="$(awk '/^pos:/ {print $2}' "${fd%/fd/*}/fdinfo/${fd##*/}" 2> /dev/null)" || pos=""
			[[ -n "${pos}" ]] && break
		done
		if [[ -z "${pos}" ]]; then
			log "upload: ${t}s, file not open (connecting, or waiting to retry)"
			continue
		fi
		[[ ${pos} -lt ${last} ]] && last=0 # a retry starts over
		log "upload: $((pos / 1048576))/$((total / 1048576)) MiB ($((pos * 100 / total))%), $(((pos - last) / every / 1024)) KiB/s, ${t}s"
		last="${pos}"
	done
}

# One attempt each (retry runs this script again): a create that worked but timed out is not created twice.
create_once() {
	local tag="$1" sha="$2" title="$3" latest="$4"
	if gh release view "${tag}" > /dev/null 2>&1; then
		log "release ${tag} exists"
		return 0
	fi
	gh release create "${tag}" --target "${sha}" --title "${title}" --notes "" --latest="${latest}"
}

main() {
	: "${GH_TOKEN:?}" "${GH_REPO:?}"
	local cmd="${1:-}"
	shift || true
	case "${cmd}" in
		create)
			[[ $# -eq 4 ]] || { log "usage: $0 create <tag> <target-sha> <title> <latest>"; return 2; }
			ensure_gh
			retry bash "$0" _create_once "$@"
			;;
		upload)
			[[ $# -ge 2 ]] || { log "usage: $0 upload <tag> <file>..."; return 2; }
			local tag="$1" file start progress_pid rc
			shift
			ensure_gh
			for file in "$@"; do
				start="${SECONDS}"
				log "uploading ${file} ($(du -h "${file}" | cut -f1)) to ${tag}"
				progress "${file}" &
				progress_pid=$!
				rc=0
				retry gh release upload "${tag}" "${file}" --clobber || rc=$?
				kill "${progress_pid}" 2> /dev/null || true
				[[ ${rc} -eq 0 ]] || return "${rc}"
				log "uploaded ${file} in $((SECONDS - start))s"
			done
			;;
		_create_once) create_once "$@" ;;
		*)
			log "usage: $0 create|upload ..."
			return 2
			;;
	esac
}

main "$@"
