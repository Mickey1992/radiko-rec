#!/bin/bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# shellcheck source=radiko_common.sh
source "${script_dir}/radiko_common.sh"

if [[ $# -ne 3 ]]; then
	echo "Usage: ${0} channel_name duration [output_basename]"
	exit 1
fi

channel=${1}
duration_minutes=${2}
name=${3}

if [[ ! "${duration_minutes}" =~ ^[1-9][0-9]*$ ]]; then
	echo "duration must be a positive integer in minutes" >&2
	exit 1
fi

duration=$((duration_minutes * 60))
date=$(date '+%Y%m%d')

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

echo "authentication success"
echo "areaid: ${RADIKO_AREA_ID}"

if ! base_url=$(radiko_get_stream_base_url "${channel}" 1 0); then
	exit 1
fi

stream_url="${base_url}?station_id=${channel}&l=15&lsid=ca026006298b034c44710d98138d4027&type=b"
output_dir="${script_dir}/${name}"
mkdir -p "${output_dir}"

ffmpeg -headers "X-Radiko-AuthToken: ${RADIKO_AUTH_TOKEN}" \
	-http_seekable 0 \
	-seekable 0 \
	-i "${stream_url}" \
	-t "${duration}" \
	-c copy \
	"${output_dir}/${name}_${date}.aac"
