#!/usr/bin/env bash
# Trains the bots on a Linux computer. See tools/TRAINING.md.
#   curl -fsSL https://raw.githubusercontent.com/Proflion32/Liegesworn/main/tools/train_bots.sh | HOURS=10 bash
# It goes on in the background; with WAIT=1 the command itself lasts until the training is done.
set -euo pipefail

hours=${HOURS:-10}
version=4.5.1-stable
folder=${FOLDER:-$HOME/liegesworn-training}
game=$folder/game
godot=$folder/Godot_v${version}_linux.x86_64

if pgrep Godot_v4 > /dev/null; then
	echo "Already training."
	cat "$folder/progress.txt" 2> /dev/null || true
	exit
fi
mkdir -p "$game/tools"
if [ ! -x "$godot" ]; then
	echo "Fetching Godot..."
	curl -fsSL "https://github.com/godotengine/godot/releases/download/$version/Godot_v${version}_linux.x86_64.zip" -o "$folder/godot.zip"
	python3 -m zipfile -e "$folder/godot.zip" "$folder"
	chmod +x "$godot"
	rm "$folder/godot.zip"
fi

echo "Fetching the rules of the game..."
curl -fsSL https://github.com/Proflion32/Liegesworn/archive/refs/heads/main.tar.gz | tar xz -C "$folder"
cp -r "$folder/Liegesworn-main/scripts" "$game/"
cp "$folder"/Liegesworn-main/tools/*bot*.gd "$game/tools/"
printf 'config_version=5\n[application]\nconfig/name="train"\nrun/flush_stdout_on_print=true\n[debug]\nfile_logging/enable_file_logging.pc=false\n' > "$game/project.godot"
rm -f "$folder/progress.txt"

nohup nice "$godot" --headless --path "$game" -s tools/train_bots.gd -- "--out=$folder/bots.json" "--hours=$hours" "--workers=$(nproc)" \
	> "$folder/train.log" 2>&1 < /dev/null &
echo "Training on $(nproc) threads for $hours hours."
echo "Progress:  cat $folder/progress.txt"
echo "Stop:      pkill Godot_v4"
echo "Result:    $folder/bots.json"
if [ "${WAIT:-}" = 1 ]; then
	wait $!
	cat "$folder/progress.txt"
fi
