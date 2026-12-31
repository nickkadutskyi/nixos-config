#Requires -RunAsAdministrator

# Installs llama.cpp and its model as setup.json next to this file says, and
# starts the server with Windows. NixOS in WSL writes both files, so change them
# in nixos-config, not here. Running it again is safe: it downloads only what is
# missing or has changed.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$setup = Get-Content -Raw "$PSScriptRoot\setup.json" | ConvertFrom-Json
$bin = "$PSScriptRoot\bin\$($setup.bin)"

# Downloads a file unless it's there with the right checksum. The checksum is
# kept next to it, because reading a whole model on every run takes minutes.
function Get-Verified($url, $path, $sha256) {
  if (Test-Path $path) {
    if ((Test-Path "$path.sha256") -and (Get-Content "$path.sha256") -eq $sha256) { return }
    Write-Host "Checking $path"
    if ((Get-FileHash $path).Hash -eq $sha256) { Set-Content "$path.sha256" $sha256; return }
  }
  Write-Host "Downloading $url"
  New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
  curl.exe -fL --no-progress-meter -C - --retry 20 --retry-all-errors --retry-delay 5 -o "$path.part" $url
  if ($LASTEXITCODE) { throw "Couldn't download $url. Run this again to continue." }
  if ((Get-FileHash "$path.part").Hash -ne $sha256) {
    Remove-Item "$path.part"
    throw "$url has the wrong checksum, so it was deleted."
  }
  Move-Item -Force "$path.part" $path
  Set-Content "$path.sha256" $sha256
}

# A finished folder in bin is complete, because it's renamed at the end.
if (-not (Test-Path $bin)) {
  # Checked first, because these can't be downloaded.
  foreach ($file in $setup.patchedFiles) {
    $path = "$PSScriptRoot\patched\$($file.name)"
    if (-not (Test-Path $path)) { throw "$path is missing. It has to be built and copied there." }
    if ((Get-FileHash $path).Hash -ne $file.sha256) { throw "$path isn't the file that nixos-config expects." }
  }
  if (Test-Path "$bin.new") { Remove-Item -Recurse -Force "$bin.new" }
  New-Item -ItemType Directory -Force "$bin.new" | Out-Null
  foreach ($archive in $setup.archives) {
    $path = "$PSScriptRoot\download\$($archive.name)"
    Get-Verified $archive.url $path $archive.sha256
    tar.exe -xf $path -C "$bin.new"
    if ($LASTEXITCODE) { throw "Couldn't unpack $path." }
  }
  foreach ($file in $setup.patchedFiles) {
    Copy-Item -Force "$PSScriptRoot\patched\$($file.name)" "$bin.new"
  }
  Rename-Item "$bin.new" $setup.bin
  Remove-Item -Recurse -Force "$PSScriptRoot\download"
}

# Stopped first, because a model in use can't be replaced. Stopping the task
# returns before the server is gone, and the old one would answer below.
# Disabled, or its trigger would start the server again during the downloads.
Disable-ScheduledTask llama-cpp -ErrorAction SilentlyContinue | Out-Null
Stop-ScheduledTask llama-cpp -ErrorAction SilentlyContinue
$running = Get-Process llama-server -ErrorAction SilentlyContinue | Where-Object Path -Like "$PSScriptRoot\*"
if ($running) {
  $running | Stop-Process -Force -ErrorAction SilentlyContinue
  $running | Wait-Process -Timeout 60
}
foreach ($file in $setup.files) {
  Get-Verified $file.url "$PSScriptRoot\$($file.path)" $file.sha256
}

# S4U starts it at boot without a login or a stored password. Tasks run below
# normal priority by default, 4 is normal. Windows doesn't count a crash as a
# failure to restart after, so the second trigger tries every minute. While the
# server runs, that does nothing. To keep it stopped, disable the task.
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -StartWhenAvailable -ExecutionTimeLimit 0 -RestartCount 10 -RestartInterval 0:1 -Priority 4
Register-ScheduledTask llama-cpp -Force -Settings $settings `
  -Trigger (New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval 0:1) `
  -Action (New-ScheduledTaskAction "$bin\llama-server.exe" $setup.arguments) `
  -Principal (New-ScheduledTaskPrincipal "$env:COMPUTERNAME\$env:USERNAME" -LogonType S4U -RunLevel Limited) | Out-Null
Start-ScheduledTask llama-cpp

$tailscale = 'C:\Program Files\Tailscale\tailscale.exe'
if ($setup.shareOnTailnet) {
  & $tailscale serve --bg "--http=$($setup.port)" "http://127.0.0.1:$($setup.port)"
  if ($LASTEXITCODE) { throw "Tailscale couldn't share port $($setup.port)." }
} elseif (Test-Path $tailscale) {
  # Fails when it isn't shared, which is fine.
  & $tailscale serve "--http=$($setup.port)" off
}

Write-Host 'Waiting for the model to load'
$deadline = (Get-Date).AddMinutes(3)
while ($true) {
  try { if ((Invoke-RestMethod "http://127.0.0.1:$($setup.port)/health" -TimeoutSec 5).status -eq 'ok') { break } } catch { }
  if ((Get-Date) -gt $deadline) { throw "llama.cpp doesn't answer. See $PSScriptRoot\server.log" }
  Start-Sleep 2
}

# NixOS compares this with its config, to tell when to run this again.
Set-Content "$PSScriptRoot\setup-done.txt" $setup.id
Write-Host "Done. llama.cpp answers on port $($setup.port)."
