#!/bin/bash

# Shared login and authentication functions for Radiko recording scripts.

# Create the daily log file used by both cron jobs and interactive runs.
radiko_init_logging() {
	local log_dir=${1}
	local log_date

	log_date=$(date '+%Y%m%d')
	RADIKO_LOG_FILE="${log_dir}/${log_date}.log"

	if ! mkdir -p "${log_dir}"; then
		echo "failed to create log directory: ${log_dir}" >&2
		return 1
	fi

	if ! touch "${RADIKO_LOG_FILE}"; then
		echo "failed to create log file: ${RADIKO_LOG_FILE}" >&2
		return 1
	fi
}

# Create an isolated workspace for authentication and station metadata.
radiko_init_temp_workspace() {
	RADIKO_TEMP_ROOT=${1}

	if ! mkdir -p "${RADIKO_TEMP_ROOT}"; then
		radiko_log "ERROR: failed to create temporary directory: ${RADIKO_TEMP_ROOT}"
		return 1
	fi

	RADIKO_TEMP_DIR=$(mktemp -d "${RADIKO_TEMP_ROOT}/radiko-rec.XXXXXX")

	if [[ -z "${RADIKO_TEMP_DIR}" || ! -d "${RADIKO_TEMP_DIR}" ]]; then
		radiko_log "ERROR: failed to create temporary workspace"
		return 1
	fi

	RADIKO_COOKIE_FILE="${RADIKO_TEMP_DIR}/cookie.txt"
	RADIKO_LOGIN_RESPONSE_FILE="${RADIKO_TEMP_DIR}/login.json"
	RADIKO_AUTH1_FILE="${RADIKO_TEMP_DIR}/auth1"
	RADIKO_AUTH2_FILE="${RADIKO_TEMP_DIR}/auth2"
	RADIKO_WORK_DIR="${RADIKO_TEMP_DIR}"

	radiko_log "temporary workspace created: ${RADIKO_TEMP_DIR}"
	trap 'radiko_cleanup_temp_workspace "${?}"' EXIT
}

# Remove a successful run's workspace, but preserve failed runs for debugging.
radiko_cleanup_temp_workspace() {
	local exit_code=${1}

	if [[ "${exit_code}" -ne 0 ]]; then
		radiko_log "temporary workspace preserved after failure: ${RADIKO_TEMP_DIR}"
		return
	fi

	if [[ -n "${RADIKO_TEMP_DIR:-}" && -d "${RADIKO_TEMP_DIR}" ]]; then
		rm -rf -- "${RADIKO_TEMP_DIR}"
	fi

	if [[ -n "${RADIKO_TEMP_ROOT:-}" && -d "${RADIKO_TEMP_ROOT}" ]]; then
		rmdir "${RADIKO_TEMP_ROOT}" 2>/dev/null || true
	fi
}

# Write the same timestamped message to the console and the daily log file.
radiko_log() {
	local timestamp
	local context

	timestamp=$(date '+%Y/%m/%d %H:%M:%S')
	context=${RADIKO_LOG_CONTEXT:-SYSTEM}
	printf '[%s] [%s] %s\n' "${timestamp}" "${context}" "${*}"
	printf '[%s] [%s] %s\n' "${timestamp}" "${context}" "${*}" >>"${RADIKO_LOG_FILE}"
}

# Load local credentials and verify the required variables.
radiko_load_config() {
	local config_file=${1}

	if [[ ! -f "${config_file}" ]]; then
		radiko_log "ERROR: config file not found: ${config_file}"
		return 1
	fi

	# shellcheck source=/dev/null
	source "${config_file}"

	if [[ -z "${RADIKO_MAIL:-}" || -z "${RADIKO_PASS:-}" ]]; then
		radiko_log "ERROR: RADIKO_MAIL or RADIKO_PASS is not configured"
		return 1
	fi
}

# Log in to Radiko Premium and store the session cookies.
radiko_login() {
	rm -f "${RADIKO_COOKIE_FILE}"
	rm -f "${RADIKO_LOGIN_RESPONSE_FILE}"

	if ! wget -q \
		--save-cookie="${RADIKO_COOKIE_FILE}" \
		--keep-session-cookies \
		--post-data="mail=${RADIKO_MAIL}&pass=${RADIKO_PASS}" \
		--output-document="${RADIKO_LOGIN_RESPONSE_FILE}" \
		https://radiko.jp/v4/api/member/login; then
		radiko_log "ERROR: failed login"
		return 1
	fi

	if [[ ! -s "${RADIKO_COOKIE_FILE}" ]]; then
		radiko_log "ERROR: failed login"
		return 1
	fi

	RADIKO_SESSION=$(perl -0777 -ne 'print $1 if(/"radiko_session"\s*:\s*"([^"]+)"/)' "${RADIKO_LOGIN_RESPONSE_FILE}")

	if [[ "${RADIKO_USE_SESSION_QUERY:-0}" == "1" && -z "${RADIKO_SESSION}" ]]; then
		radiko_log "ERROR: radiko_session not found in login response"
		return 1
	fi
}

# Start Radiko authentication and extract the token and key range.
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
		radiko_log "ERROR: failed auth1 process"
		return 1
	fi

	RADIKO_AUTH_TOKEN=$(perl -ne 'print $1 if(/x-radiko-authtoken: ([\w-]+)/i)' "${RADIKO_AUTH1_FILE}")
	RADIKO_KEY_OFFSET=$(perl -ne 'print $1 if(/x-radiko-keyoffset: (\d+)/i)' "${RADIKO_AUTH1_FILE}")
	RADIKO_KEY_LENGTH=$(perl -ne 'print $1 if(/x-radiko-keylength: (\d+)/i)' "${RADIKO_AUTH1_FILE}")

	if [[ -z "${RADIKO_AUTH_TOKEN}" || -z "${RADIKO_KEY_OFFSET}" || -z "${RADIKO_KEY_LENGTH}" ]]; then
		radiko_log "ERROR: invalid auth1 response"
		return 1
	fi
}

# Build the Base64 partial key requested by the auth1 response.
radiko_build_partial_key() {
	local auth_key="bcd151073c03b352e1ef2fd66c32209da9ca0afa"
	local key_part

	key_part=${auth_key:${RADIKO_KEY_OFFSET}:${RADIKO_KEY_LENGTH}}
	RADIKO_PARTIAL_KEY=$(printf '%s' "${key_part}" | base64 | tr -d '\r\n')
}

# Complete authentication and obtain the listener's area ID.
radiko_auth2() {
	local auth2_url="https://radiko.jp/v2/api/auth2"

	if [[ "${RADIKO_USE_SESSION_QUERY:-0}" == "1" ]]; then
		if [[ ! "${RADIKO_SESSION}" =~ ^[A-Za-z0-9]+$ ]]; then
			radiko_log "ERROR: invalid radiko_session"
			return 1
		fi

		auth2_url="${auth2_url}?radiko_session=${RADIKO_SESSION}"
	fi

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
		"${auth2_url}"; then
		radiko_log "ERROR: failed auth2 process"
		return 1
	fi

	if [[ ! -s "${RADIKO_AUTH2_FILE}" ]]; then
		radiko_log "ERROR: failed auth2 process"
		return 1
	fi

	RADIKO_AREA_ID=$(perl -ne 'print $1 if(/^([^,]+),/i)' "${RADIKO_AUTH2_FILE}")
}

# Run the complete Premium login and authentication sequence.
radiko_authenticate() {
	radiko_login &&
		radiko_auth1 &&
		radiko_build_partial_key &&
		radiko_auth2
}

# Download station metadata and return the URL matching the access modes.
# Arguments: channel, areafree (0 or 1), timefree (0 or 1).
radiko_get_stream_base_url() {
	local channel=${1}
	local areafree=${2}
	local timefree=${3}
	local station_xml
	local base_url

	if [[ ! "${channel}" =~ ^[A-Za-z0-9_-]+$ ]]; then
		radiko_log "ERROR: invalid channel: ${channel}"
		return 1
	fi

	if [[ ! "${areafree}" =~ ^[01]$ || ! "${timefree}" =~ ^[01]$ ]]; then
		radiko_log "ERROR: areafree and timefree must be either 0 or 1"
		return 1
	fi

	station_xml="${RADIKO_WORK_DIR}/${channel}.xml"
	rm -f "${station_xml}"

	if ! wget -q \
		--output-document="${station_xml}" \
		"https://radiko.jp/v3/station/stream/pc_html5/${channel}.xml"; then
		radiko_log "ERROR: failed to get stream information: ${channel}"
		return 1
	fi

	base_url=$(xmllint \
		--xpath "string(/urls/url[@areafree=\"${areafree}\" and @timefree=\"${timefree}\"][1]/playlist_create_url)" \
		"${station_xml}" 2>/dev/null | tr -d '\r\n')

	if [[ -z "${base_url}" ]]; then
		radiko_log "ERROR: stream URL not found: channel=${channel}, areafree=${areafree}, timefree=${timefree}"
		return 1
	fi

	printf '%s\n' "${base_url}"
}
