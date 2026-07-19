#!/bin/bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Load functions shared with other Radiko recording scripts.
# shellcheck source=radiko_common.sh
source "${script_dir}/radiko_common.sh"

# Initialize logging before validating arguments so cron failures are recorded.
if ! radiko_init_logging "${script_dir}/logs"; then
	exit 1
fi

RADIKO_LOG_CONTEXT="FREE|-|-"

if [[ $# -ne 4 ]]; then
	radiko_log "ERROR: Usage: ${0} channel start_at end_at output_basename"
	radiko_log "ERROR: Time format: YYYYMMDDHHMMSS"
	exit 1
fi

channel=${1}
start_at=${2}
end_at=${3}
name=${4}
RADIKO_LOG_CONTEXT="FREE|${channel}|${name}"

if [[ ! "${start_at}" =~ ^[0-9]{14}$ || ! "${end_at}" =~ ^[0-9]{14}$ ]]; then
	radiko_log "ERROR: start_at and end_at must use YYYYMMDDHHMMSS format"
	exit 1
fi

if [[ "${end_at}" < "${start_at}" || "${end_at}" == "${start_at}" ]]; then
	radiko_log "ERROR: end_at must be later than start_at"
	exit 1
fi

start_date=${start_at:0:8}
start_time=${start_at:8:6}
execution_date=$(date '+%Y%m%d')

# Keep authentication artifacts next to the scripts.
RADIKO_COOKIE_FILE="${script_dir}/cookie.txt"
RADIKO_AUTH1_FILE="${script_dir}/auth1"
RADIKO_AUTH2_FILE="${script_dir}/auth2"
RADIKO_WORK_DIR="${script_dir}"

if ! radiko_load_config "${script_dir}/radiko.conf"; then
	exit 1
fi

if ! radiko_authenticate; then
	exit 1
fi

radiko_log "authentication successful: areaid=${RADIKO_AREA_ID}"

# Time Free playback uses both area-free and time-free access.
if ! base_url=$(radiko_get_stream_base_url "${channel}" 1 1); then
	exit 1
fi

# Start seeking at the requested program start to avoid skipping any audio.
seek=${start_at}
preroll=0
stream_url="${base_url}?station_id=${channel}&start_at=${start_at}&ft=${start_at}&end_at=${end_at}&to=${end_at}&seek=${seek}&preroll=${preroll}&l=15&lsid=ca026006298b034c44710d98138d4027&type=b"

output_dir="${script_dir}/output/${name}"
mkdir -p "${output_dir}"

output_file="${output_dir}/${name}_${start_date}_${start_time}_${execution_date}.aac"
radiko_log "Time Free recording started: channel=${channel}, start_at=${start_at}, end_at=${end_at}, output=${output_file}"

# The Time Free playlist is bounded by start_at and end_at.
if ffmpeg_output=$(ffmpeg \
	-loglevel warning \
	-nostats \
	-headers "X-Radiko-AuthToken: ${RADIKO_AUTH_TOKEN}" \
	-http_seekable 0 \
	-seekable 0 \
	-i "${stream_url}" \
	-c copy \
	"${output_file}" 2>&1); then
	radiko_log "Time Free recording completed: ${output_file}"
else
	while IFS= read -r line || [[ -n "${line}" ]]; do
		radiko_log "ffmpeg: ${line}"
	done <<<"${ffmpeg_output}"
	radiko_log "ERROR: Time Free recording failed: channel=${channel}"
	exit 1
fi
