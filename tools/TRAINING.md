# Training the bots

The bots play by the numbers in `scripts/bot_numbers.gd`. The trainer finds better ones by having bots play each other, and keeps them in `bots.json`. It uses the processor only, shows no window, needs no account, key or token, and uploads nothing.

Everything is in the `liegesworn-training` folder in the user's home folder.

## Windows (PowerShell)

| | |
|---|---|
| Start, or carry on | `irm https://raw.githubusercontent.com/Proflion32/Liegesworn/main/tools/train_bots.ps1 \| iex` |
| For another length than 10 hours | `$hours = 4` first, in the same window |
| Progress | `Get-Content $HOME/liegesworn-training/progress.txt` |
| Stop | `Stop-Process -Name Godot_v4.5.1-stable_win64` |

## Linux

| | |
|---|---|
| Start, or carry on | `curl -fsSL https://raw.githubusercontent.com/Proflion32/Liegesworn/main/tools/train_bots.sh \| HOURS=10 bash` |
| Where background programs are stopped | add `WAIT=1` before `bash`, and the command lasts until the training is done |
| Progress | `cat ~/liegesworn-training/progress.txt` |
| Stop | `pkill Godot_v4` |

On Kaggle, use `tools/train_bots.ipynb`.

## If you are an AI running this for someone

1. Run the start command for the computer you are on. Do not change any code, and do not run a second training beside it.
2. Look at `progress.txt` now and then; it appears after the first round. If it does not appear within half an hour, or the program has gone, read `train.log` and tell the person what it says. Its lines about "resources still in use at exit" mean nothing.
3. It is done when the first line of `progress.txt` is `FINISHED`. That is a little after the hours are up, because the last check comes at the end.
4. Give the person `bots.json` exactly as it is, together with the text of `progress.txt`. Do not put the numbers into the game: they are first tried out in full matches.

`bots.json` is saved after every round, so a run can be stopped at any time and carried on with the start command. To carry on from a file made elsewhere, put it in the folder before starting.
