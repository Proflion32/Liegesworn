# Trains the bots on this Windows computer, in the background and without a window. See tools/TRAINING.md.
#   irm https://raw.githubusercontent.com/Proflion32/Liegesworn/main/tools/train_bots.ps1 | iex
# Set $hours first for another length than 10 hours.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (-not $hours) { $hours = 10 }
$version = '4.5.1-stable'
$folder = "$HOME/liegesworn-training" -replace '\\', '/'
$godot = "$folder/Godot_v${version}_win64.exe"
$game = "$folder/game"

if (Get-Process -Name "Godot_v${version}_win64" -ErrorAction SilentlyContinue) {
	Write-Host 'Already training.'
	Get-Content "$folder/progress.txt" -ErrorAction SilentlyContinue
	return
}
New-Item -ItemType Directory -Force $folder | Out-Null
if (-not (Test-Path $godot)) {
	Write-Host 'Fetching Godot...'
	Invoke-WebRequest "https://github.com/godotengine/godot/releases/download/$version/Godot_v${version}_win64.exe.zip" -OutFile "$folder/godot.zip"
	Expand-Archive "$folder/godot.zip" $folder -Force
	Remove-Item "$folder/godot.zip"
}

Write-Host 'Fetching the rules of the game...'
Invoke-WebRequest 'https://github.com/Proflion32/Liegesworn/archive/refs/heads/main.zip' -OutFile "$folder/main.zip"
Expand-Archive "$folder/main.zip" $folder -Force
Remove-Item "$folder/main.zip"
New-Item -ItemType Directory -Force "$game/tools" | Out-Null
Copy-Item "$folder/Liegesworn-main/scripts" $game -Recurse -Force
Copy-Item "$folder/Liegesworn-main/tools/*bot*.gd" "$game/tools" -Force
Set-Content "$game/project.godot" "config_version=5`n[application]`nconfig/name=`"train`"`nrun/flush_stdout_on_print=true`n[debug]`nfile_logging/enable_file_logging.pc=false"

Remove-Item "$folder/progress.txt" -ErrorAction SilentlyContinue

# Two threads are left free, and everything else that runs comes first.
$workers = [int]$env:NUMBER_OF_PROCESSORS - 2
if ($workers -lt 1) { $workers = 1 }
cmd /c start '""' /belownormal ($godot -replace '/', '\') --headless --path $game --log-file "$folder/train.log" -s tools/train_bots.gd '--' "--out=$folder/bots.json" "--hours=$hours" "--workers=$workers"
Start-Sleep 5
if (-not (Get-Process -Name "Godot_v${version}_win64" -ErrorAction SilentlyContinue)) {
	Write-Host "The training did not start. What Godot said is in $folder/train.log"
	return
}
Write-Host "Training on $workers threads for $hours hours."
Write-Host "Progress:  Get-Content $folder/progress.txt"
Write-Host "Stop:      Stop-Process -Name Godot_v${version}_win64"
Write-Host "Result:    $folder/bots.json"
