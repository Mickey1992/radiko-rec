#!/bin/bash

# Shared login and authentication functions for Radiko recording scripts.

radiko_load_config() {
	local config_file=${1}

	if [[ ! -f "${config_file}" ]]; then
		echo "config file not found: ${config_file}" >&2
		return 1
	fi

	# shellcheck source=/dev/null
	source "${config_file}"

	if [[ -z "${RADIKO_MAIL:-}" || -z "${RADIKO_PASS:-}" ]]; then
		echo "RADIKO_MAIL or RADIKO_PASS is not configured" >&2
		return 1
	fi
}

radiko_login() {
	rm -f "${RADIKO_COOKIE_FILE}"

	if ! wget -q \
		--save-cookie="${RADIKO_COOKIE_FILE}" \
		--keep-session-cookies \
		--post-data="mail=${RADIKO_MAIL}&pass=${RADIKO_PASS}" \
		--output-document=/dev/null \
		https://radiko.jp/v4/api/member/login; then
		echo "failed login" >&2
		return 1
	fi

	if [[ ! -s "${RADIKO_COOKIE_FILE}" ]]; then
		echo "failed login" >&2
		return 1
	fi
}

radiko_auth1() {
	rm -f "${RADIKO_AUTH1_FILE}"

	if ! wget -q \
		--header="pragma: no-cache" \
		--header="X-Radiko-App: pc_html5" \
		--header="X-Radiko-App-Version: 0.0.1" \
		--header="X-Radiko-User: dummy_user" \
		--header="X-Radiko-Device: pc" \
		--no-check-certificate \
		--load-cookies="${RADIKO_COOKIE_FILE}" \
		--save-headers \
		--output-document="${RADIKO_AUTH1_FILE}" \
		https://radiko.jp/v2/api/auth1; then
		echo "failed auth1 process" >&2
		return 1
	fi

	RADIKO_AUTH_TOKEN=$(perl -ne 'print $1 if(/x-radiko-authtoken: ([\w-]+)/i)' "${RADIKO_AUTH1_FILE}")
	RADIKO_KEY_OFFSET=$(perl -ne 'print $1 if(/x-radiko-keyoffset: (\d+)/i)' "${RADIKO_AUTH1_FILE}")
	RADIKO_KEY_LENGTH=$(perl -ne 'print $1 if(/x-radiko-keylength: (\d+)/i)' "${RADIKO_AUTH1_FILE}")

	if [[ -z "${RADIKO_AUTH_TOKEN}" || -z "${RADIKO_KEY_OFFSET}" || -z "${RADIKO_KEY_LENGTH}" ]]; then
		echo "invalid auth1 response" >&2
		return 1
	fi
}

radiko_build_partial_key() {
	local auth_key="bcd151073c03b352e1ef2fd66c32209da9ca0afa"
	local key_part

	key_part=${auth_key:${RADIKO_KEY_OFFSET}:${RADIKO_KEY_LENGTH}}
	RADIKO_PARTIAL_KEY=$(printf '%s' "${key_part}" | base64 | tr -d '\r\n')
}

radiko_auth2() {
	rm -f "${RADIKO_AUTH2_FILE}"

	if ! wget -q \
		--header="pragma: no-cache" \
		--header="X-Radiko-App: pc_html5" \
		--header="X-Radiko-App-Version: 0.0.1" \
		--header="X-Radiko-User: dummy_user" \
		--header="X-Radiko-Device: pc" \
		--header="X-Radiko-Authtoken: ${RADIKO_AUTH_TOKEN}" \
		--header="X-Radiko-Partialkey: ${RADIKO_PARTIAL_KEY}" \
		--load-cookies="${RADIKO_COOKIE_FILE}" \
		--no-check-certificate \
		--output-document="${RADIKO_AUTH2_FILE}" \
		https://radiko.jp/v2/api/auth2; then
		echo "failed auth2 process" >&2
		return 1
	fi

	if [[ ! -s "${RADIKO_AUTH2_FILE}" ]]; then
		echo "failed auth2 process" >&2
		return 1
	fi

	RADIKO_AREA_ID=$(perl -ne 'print $1 if(/^([^,]+),/i)' "${RADIKO_AUTH2_FILE}")
}

radiko_authenticate() {
	radiko_login &&
		radiko_auth1 &&
		radiko_build_partial_key &&
		radiko_auth2
}

radiko_get_stream_base_url() {
	local channel=${1}
	local areafree=${2}
	local timefree=${3}
	local station_xml
	local base_url

	if [[ ! "${channel}" =~ ^[A-Za-z0-9_-]+$ ]]; then
		echo "invalid channel: ${channel}" >&2
		return 1
	fi

	if [[ ! "${areafree}" =~ ^[01]$ || ! "${timefree}" =~ ^[01]$ ]]; then
		echo "areafree and timefree must be either 0 or 1" >&2
		return 1
	fi

	station_xml="${RADIKO_WORK_DIR}/${channel}.xml"
	rm -f "${station_xml}"

	if ! wget -q \
		--output-document="${station_xml}" \
		"https://radiko.jp/v3/station/stream/pc_html5/${channel}.xml"; then
		echo "failed to get stream information: ${channel}" >&2
		return 1
	fi

	base_url=$(xmllint \
		--xpath "string(/urls/url[@areafree=\"${areafree}\" and @timefree=\"${timefree}\"][1]/playlist_create_url)" \
		"${station_xml}" | tr -d '\r\n')

	if [[ -z "${base_url}" ]]; then
		echo "stream URL not found: channel=${channel}, areafree=${areafree}, timefree=${timefree}" >&2
		return 1
	fi

	printf '%s\n' "${base_url}"
}
