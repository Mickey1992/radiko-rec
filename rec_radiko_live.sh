#!/bin/bash

config_file="./radiko.conf"
if [[ ! -f "$config_file" ]]; then
  echo "配置文件不存在: $config_file" >&2
  exit 1
fi
source "$config_file"

date=`date '+%Y%m%d'`
cookiefile=./cookie.txt

if [ $# -eq 3 ]; then
	channel=$1
	duration=`expr $2 \* 60`
	name=$3
else
	echo "Usage: $0 channel_name duration [output_basename]"
	exit 1
fi

if [ -f auth1 ]; then
	rm -f auth1
fi

if [ -f auth2 ]; then
	rm -f auth2
fi

###
# radiko premium
###
#		 https://radiko.jp/ap/member/login/login
wget -q --save-cookie=$cookiefile \
		--keep-session-cookies \
		--post-data="mail=${RADIKO_MAIL}&pass=${RADIKO_PASS}" \
		https://radiko.jp/v4/api/member/login

if [ ! -f $cookiefile ]; then
	echo "failed login"
	exit 1
fi

#
# access auth1
#
wget -q \
     --header="pragma: no-cache" \
     --header="X-Radiko-App: pc_html5" \
     --header="X-Radiko-App-Version: 0.0.1" \
     --header="X-Radiko-User: dummy_user" \
     --header="X-Radiko-Device: pc" \
     --no-check-certificate \
     --load-cookies ${cookiefile} \
     --save-headers \
     https://radiko.jp/v2/api/auth1

if [ $? -ne 0 ]; then
	echo "failed auth1 process"
	exit 1
fi

#
# get partial key
#
authtoken=`perl -ne 'print $1 if(/x-radiko-authtoken: ([\w-]+)/i)' auth1`
offset=`perl -ne 'print $1 if(/x-radiko-keyoffset: (\d+)/i)' auth1`
length=`perl -ne 'print $1 if(/x-radiko-keylength: (\d+)/i)' auth1`

key="bcd151073c03b352e1ef2fd66c32209da9ca0afa"
partialkey=$(echo $key | awk -v keylength=$length -v keyoffset=$offset '{print substr($1, keyoffset+1, keylength)}')
partialkey=$(/bin/echo -n $partialkey | base64)
echo "authtoken: ${authtoken} \noffset: ${offset} length: ${length} \npartialkey: $partialkey"


#
# access auth2
#
wget -q \
     --header="pragma: no-cache" \
     --header="X-Radiko-App: pc_html5" \
     --header="X-Radiko-App-Version: 0.0.1" \
     --header="X-Radiko-User: dummy_user" \
     --header="X-Radiko-Device: pc" \
     --header="X-Radiko-Authtoken: ${authtoken}" \
     --header="X-Radiko-Partialkey: ${partialkey}" \
     --load-cookies $cookiefile \
     --no-check-certificate \
     https://radiko.jp/v2/api/auth2

if [ $? -ne 0 -o ! -f auth2 ]; then
	echo "failed auth2 process"
	exit 1
fi

echo "authentication success"

areaid=`perl -ne 'print $1 if(/^([^,]+),/i)' auth2`
echo "areaid: $areaid"

#
# get stream-url
#
if [ -f ${channel}.xml ]; then
	rm -f ${channel}.xml
fi

wget -q "https://radiko.jp/v3/station/stream/pc_html5/${channel}.xml"

base_url=$(
  xmllint \
    --xpath 'string(/urls/url[@areafree="1" and @timefree="0"][1]/playlist_create_url)' \
    ${channel}.xml |
  tr -d '\r\n'
)

## live
stream_url="${base_url}?station_id=${channel}&l=15&lsid=ca026006298b034c44710d98138d4027&type=b"
mkdir -p ${name}

ffmpeg -headers "X-Radiko-AuthToken: ${authtoken}" \
	-http_seekable 0 \
	-seekable 0 \
	-i "${stream_url}" \
	-t "${duration}" \
	-c copy \
	"${name}/${name}_${date}.aac"
