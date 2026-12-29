# Run from a Windows project checkout. Default transport is real ENet UDP.
param([switch]$LocalPackets, [ValidateRange(1024,65535)][int]$Port=39927)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$exe = Join-Path $project 'Godot_v4.7.2-stable_win64_console.exe'
$logs = (New-Item -ItemType Directory (Join-Path $env:TEMP ("BlockMove-net-"+[guid]::NewGuid()))).FullName
Write-Output "Logs in $logs"
$oldBus = $env:BM_TEST_BUS
$clients = @()
$server = $null
try {
    if ($LocalPackets) {
        Write-Output 'Testing Godot RPC over local files. This does not test ENet or UDP.'
        $env:BM_TEST_BUS = $logs
        $stage = (New-Item -ItemType Directory (Join-Path $logs 'project')).FullName
        foreach ($item in 'scripts','tests','playtest.bmsave','project.godot','main.tscn','icon.ico') {
            Copy-Item -LiteralPath (Join-Path $project $item) -Destination $stage -Recurse
        }
        foreach ($file in 'game','server') {
            $path = Join-Path $stage "scripts\$file.gd"
            $source = [IO.File]::ReadAllText($path)
            if (!$source.Contains('ENetMultiplayerPeer.new()')) { throw "Missing transport constructor in $file" }
            [IO.File]::WriteAllText($path,$source.Replace('ENetMultiplayerPeer.new()','preload("res://tests/local_test_peer.gd").new()'))
        }
        $project = $stage
    }
    foreach ($role in 'server','gm','blue','red') {
        $flags = if ($role -eq 'server') { '--server --scenario=res://playtest.bmsave --loopback-only --auto-resolve=false' }
                 else { "--join=127.0.0.1 --splinternet --side=$role --name=$role" }
        $log = Join-Path $logs "$role.log"
        $process = Start-Process -FilePath $exe -WindowStyle Hidden -WorkingDirectory $project -PassThru -ArgumentList "--headless --time-scale 3 --log-file ""$log"" -- --net-stats --port=$Port --quit-after=150 $flags"
        if ($role -eq 'server') {
            $server = $process
            for ($i=0; $i -lt 100; $i++) {
                if ($server.HasExited) {throw "Server exited. Check $log"}
                if ((Test-Path $log) -and (Select-String -Path $log -SimpleMatch 'dedicated server listening')) {break}
                Start-Sleep -Milliseconds 100
            }
            if ($i -eq 100) {throw "Server failed to start. Check $log"}
        } else { $clients += $process }
    }
    $clients | Wait-Process -Timeout 70
    $errorsFound = @()
    $hashes = @()
    foreach ($role in 'server','gm','blue','red') {
        $log = Join-Path $logs "$role.log"
        $errorsFound += Select-String -Path $log -Pattern 'SCRIPT ERROR|^FAIL |^ERROR: (?!Failed to read the root certificate store)'
        if ($role -ne 'server') {
            $pass = Select-String -Path $log -Pattern "^SPLINTERNET PASS $role positions=(-?[0-9]+)"
            if (!$pass) { $errorsFound += "No completion from $role" }
            else { $hashes += $pass.Matches[0].Groups[1].Value }
        }
    }
    if (($hashes | Sort-Object -Unique | Measure-Object).Count -gt 1) { throw "Reunited soldier offsets differ between clients" }
    if ($errorsFound.Count) { throw ($errorsFound -join [Environment]::NewLine) }
    Write-Output 'PASS GM, Blue and Red confirmed the split and reunion.'
} finally {
    $env:BM_TEST_BUS = $oldBus
    # The dedicated server exits on its own quit-after timer.
}
