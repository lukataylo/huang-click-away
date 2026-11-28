#!/bin/zsh
# Builds video/click-away-demo.mp4 from work/raw.mp4 (made by record_demo.py): GSAP title cards rendered
# frame by frame in headless Chrome, the screen recording cut and sped up with captions, joined with ffmpeg.
set -eu
cd "$(dirname "$0")"
C="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
FPS=12
mkdir -p work/frames work/prof
[ -f work/gsap.min.js ] || curl -sL -o work/gsap.min.js https://cdnjs.cloudflare.com/ajax/libs/gsap/3.12.5/gsap.min.js

frame() {  # scene, frame number, parallel slot
  local t=$(printf '%.4f' $(( $2 / ${FPS}.0 )))
  "$C" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$PWD/work/prof/$3" --window-size=1920,1080 \
    --screenshot="$PWD/work/frames/$1-$(printf '%04d' $2).png" "file://$PWD/titles.html?scene=$1&t=$t" >/dev/null 2>&1
}
render() {  # scene, seconds
  local total=$(( $2 * FPS ))
  for slot in 0 1 2 3 4 5 6 7; do
    ( for (( i = slot; i < total; i += 8 )); do frame $1 $i $slot; done ) &
  done
  wait
  ffmpeg -hide_banner -loglevel error -y -framerate $FPS -i "work/frames/$1-%04d.png" -vf "fps=30,format=yuv420p" -c:v libx264 -crf 18 -preset veryfast "work/$1.mp4"
}
# Title cards take a few minutes; delete work/intro.mp4 and work/outro.mp4 to render them again.
[ -f work/intro.mp4 ] || render intro 10
[ -f work/outro.mp4 ] || render outro 9
[ -f work/shelf.mp4 ] || render shelf 7
[ -f work/stats.mp4 ] || render stats 10

caption() {  # number, html text, side note
  "$C" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$PWD/work/prof/0" --window-size=1920,150 \
    --screenshot="$PWD/work/cap$1.png" "file://$PWD/caption.html?n=$1&t=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$2")&s=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$3")" >/dev/null 2>&1
}
caption 1 "Email in. <em>2003 finance app in a VM</em> out. Dave types." "2.2× speed"
caption 2 "Second invoice. <em>Click Away noticed.</em> It offers to take over." "real time"
caption 3 "Holo writes a <em>skill</em>. A new robot joins the shelf." "2× speed"
caption 4 "<em>H computer use</em> finishes the batch in the VM. No API." "10× speed"
caption 5 "4 posted. Inbox zero. <em>Dave typed 2.</em>" "real time"

segment() {  # name, start, end, speed, caption number
  ffmpeg -hide_banner -loglevel error -y -ss $2 -to $3 -i work/raw.mp4 -i work/cap$5.png -filter_complex \
    "[0:v]setpts=PTS/$4,fps=30,scale=-2:1080,pad=1920:1080:(ow-iw)/2:0:color=0x0d0f1f[v];[v][1:v]overlay=0:930,crop=1920:1080:0:0,setsar=1,format=yuv420p" \
    -an -c:v libx264 -crf 19 -preset veryfast "work/seg-$1.mp4"
}
segment a 1.0 30.0 2.2 1
segment b 30.0 38.5 1 2
segment c 38.5 47.0 2 3
# Raw 71-111 s is skipped: Mission Control opened by accident there.
segment d1 47.0 70.5 6 4
segment d2 112.0 262.0 9.33 4
segment e 264.0 270.0 1 5

: > work/list.txt
for part in intro seg-a seg-b seg-c seg-d1 seg-d2 seg-e shelf outro; do echo "file '$part.mp4'" >> work/list.txt; done
ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i work/list.txt -c:v libx264 -crf 20 -preset medium -pix_fmt yuv420p -movflags +faststart click-away-demo.mp4
ffprobe -v error -show_entries format=duration,size -of csv=p=0 click-away-demo.mp4
