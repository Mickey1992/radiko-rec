#!/bin/bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Load functions shared with other Radiko recording scripts.
# shellcheck source=radiko_common.sh
source "${script_dir}/radiko_common.sh"

# Initialize logging before validating arguments so cron failures are recorded.
if ! radiko_init_logging "${script_dir}/logs"; then
	exit 1
fi

RADIKO_LOG_CONTEXT="LIVE|-|-"

if [[ $# -ne 3 ]]; then
	radiko_log "ERROR: Usage: ${0} channel_name duration [output_basename]"
	exit 1
fi

channel=${1}
duration_minutes=${2}
name=${3}
RADIKO_LOG_CONTEXT="LIVE|${channel}|${name}"

if [[ ! "${duration_minutes}" =~ ^[1-9][0-9]*$ ]]; then
	radiko_log "ERROR: duration must be a positive integer in minutes"
	exit 1
fi

duration=$((duration_minutes * 60))
recording_timestamp=$(date '+%Y%m%d_%H%M%S')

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

# Live playback uses area-free access without time-free playback.
if ! base_url=$(radiko_get_stream_base_url "${channel}" 1 0); then
	exit 1
fi

stream_url="${base_url}?station_id=${channel}&l=15&lsid=ca026006298b034c44710d98138d4027&type=b"
output_dir="${script_dir}/output/live/${name}"
mkdir -p "${output_dir}"

output_file="${output_dir}/${name}_${recording_timestamp}.aac"
radiko_log "recording started: channel=${channel}, duration=${duration_minutes} minutes, output=${output_file}"

# Copy the AAC stream without re-encoding it.
if ffmpeg_output=$(ffmpeg \
	-loglevel warning \
	-nostats \
	-headers "X-Radiko-AuthToken: ${RADIKO_AUTH_TOKEN}" \
	-http_seekable 0 \
	-seekable 0 \
	-i "${stream_url}" \
	-t "${duration}" \
	-c copy \
	"${output_file}" 2>&1); then
	radiko_log "recording completed: ${output_file}"
else
	while IFS= read -r line || [[ -n "${line}" ]]; do
		radiko_log "ffmpeg: ${line}"
	done <<<"${ffmpeg_output}"
	radiko_log "ERROR: recording failed: channel=${channel}"
	exit 1
fi
