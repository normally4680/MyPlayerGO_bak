#!/bin/bash
# Makes the lab's media library (only what is missing). Arguments go to
# mkmedia: -only <part of a path>, -force, -list.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
LAB="${LAB:-$(dirname "$HERE")/build/lab}"
mkdir -p "$LAB/bin" "$LAB/media" "$LAB/cache"
(cd "$HERE" && go build -o "$LAB/bin/mkmedia" ./cmd/mkmedia)
# Long enough for a pass (观影票根 starts at ten minutes), and small.
LONG="$LAB/media/测试/格式/票根 11 分钟.mp4"
[ -f "$LONG" ] || ffmpeg -v error -f lavfi -i "color=c=0x24405a:s=640x360:r=10" -f lavfi -i "anullsrc=r=48000:cl=stereo" -t 660 -c:v libx264 -preset veryfast -g 20 -pix_fmt yuv420p -c:a aac -b:a 32k -movflags +faststart "$LONG"
# .strm files: only an address inside. The lab's films stand at /film/ of the IPTV server.
S="$LAB/media/测试/STRM"; F=http://127.0.0.1:18800/film; mkdir -p "$S"
printf '%s\n' "$F/H264 AAC 1080p24.mp4" > "$S/指路 (2019).strm"
printf '1\n00:00:00,000 --> 00:00:30,000\n指路旁的字幕\n' > "$S/指路 (2019).srt"
printf '\357\273\277#EXTVLCOPT:http-user-agent=LabPlayer/1.0\r\n#EXTVLCOPT:http-referrer=http://films.example/\r\n%s\r\n' "$F/VP9%20Opus%20720p30.webm?need=1" > "$S/带请求头.strm"
printf '%s' "$F/HEVC10 HDR10 EAC3 2160p24.mkv?need=1|User-Agent=LabPlayer%2F1.0&Referer=http%3A%2F%2Ffilms.example%2F" > "$S/竖线请求头.strm"
printf '%s\n' "http://127.0.0.1:18800/hls/lab1/index.m3u8" > "$S/HLS.strm"
printf '%s\n' "$F/none.mp4" > "$S/没有这部.strm"
printf '%s\n' "http://127.0.0.1:1/gone.mp4" > "$S/连不上.strm"
printf '%s\n' "rtsp://127.0.0.1:1/live" > "$S/RTSP.strm"
printf '%s\n' 'D:\films\a.mkv' > "$S/电脑上的路径.strm"
: > "$S/空的.strm"
# In the library they are films and episodes as any other.
printf '%s\n' "$F/H264 AAC 1080p24.mp4" > "$S/寄生虫 (2019).strm"
printf '%s\n' "$F/H264 AAC 1080p24.mp4" > "$S/Breaking Bad - S02E09 - 4 Days Out.strm"
printf '%s\n' "$F/VP9%20Opus%20720p30.webm" > "$S/Breaking Bad - S02E10 - Over.strm"
# A show with specials: by their code, and by their folder alone.
S="$LAB/media/测试/特别篇/实验剧 (2020)"; mkdir -p "$S/Season 01" "$S/Specials"
for e in "Season 01/实验剧.S01E01" "Season 01/实验剧.S01E02" "Specials/01" "Specials/实验剧.S00E02"; do printf '%s\n' "$F/H264 AAC 1080p24.mp4" > "$S/$e.strm"; done
exec nice -n 10 "$LAB/bin/mkmedia" -lab "$LAB" "$@"
