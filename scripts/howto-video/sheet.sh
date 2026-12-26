#!/bin/zsh
# sheet.sh <lang> <Scene>: one frame just after each mark, tiled → raw/<..>.png
cd ~/dev/taos-howto/raw; f=$1-$2; T0=$(awk '$1=="video"{print $2}' $f.marks); D=$(mktemp -d); i=10
[ $f.cfr.mp4 -nt $f.mp4 ] || ffmpeg -nostdin -loglevel error -y -i $f.mp4 -vf fps=30 -c:v libx264 -preset veryfast -crf 16 -pix_fmt yuv420p -g 30 $f.cfr.mp4
awk '$1!="video"{print $1,$2}' $f.marks | while read n t; do s=$(python3 -c "print(max(0,$t-$T0+${3:-1.2}))"); ffmpeg -nostdin -loglevel error -y -ss $s -i $f.cfr.mp4 -frames:v 1 -vf scale=300:-1 $D/$i.png; i=$((i+1)); done
N=$(ls $D/*.png | wc -l | tr -d ' '); ffmpeg -nostdin -loglevel error -y -framerate 1 -pattern_type glob -i "$D/*.png" -vf "tile=7x$(( (N+6)/7 ))" -frames:v 1 $f.png; echo $f.png $N
