param([switch]$Offline)
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $expected = [ordered]@{
        emit = '29fcc30e59449cdb4bda25758735b2c583721d68f327fad1317f5eee496f72ad'
        pack = '6bd7c918f16bcc8bc90c812b489978154aecc55cb53a726ec2a3bc61548732f0'
        frame = 'c5261bd75004c79f406347042bb11c3154c3500acc9b1004e6c58192df3a088e'
    }
    foreach ($mode in $expected.Keys) {
        $file = "build/relay.$mode"
        & ./build/luma.exe $mode examples/relay.luma $file
        if ($LASTEXITCODE -ne 0) { throw "$mode failed with exit $LASTEXITCODE" }
        $hash = (Get-FileHash $file -Algorithm SHA256).Hash
        if ($hash -ne $expected[$mode]) { throw "$mode hash mismatch $hash" }
        Write-Host "$mode SHA256 $hash"
    }

    # Relay outputs r0, so it cannot detect a missing STG source register patch.
    & ./build/luma.exe emit tests/edges.luma build/edges.emit
    if ($LASTEXITCODE -ne 0) { throw "Edge kernel failed with exit $LASTEXITCODE" }
    $hash = (Get-FileHash build/edges.emit -Algorithm SHA256).Hash
    if ($hash -ne 'c5c4543533db697fbcbc7ebd51aa6da4170f5cd071a4fd60843741631bb34d45') {
        throw "Edge kernel (out r6) hash mismatch $hash"
    }
    Write-Host "Edge kernel (out r6) SHA256 $hash"

    foreach ($kernel in 'examples/relay.luma', 'tests/edges.luma') {
        & ./build/luma.exe verify $kernel
        if ($LASTEXITCODE -ne 0) { throw "Target comparison failed for $kernel" }
    }
    foreach ($sm in 75, 120) {
        $binary = "build/relay.sm$sm.bin"
        & ./build/luma.exe emit "--target=sm$sm" examples/relay.luma $binary
        if ($LASTEXITCODE -ne 0) { throw "SM$sm emission failed" }
        & ./build/luma.exe simulate "--target=sm$sm" $binary build/simulated.ppm
        if ($LASTEXITCODE -ne 0) { throw "SM$sm simulation failed" }
        if ((Get-FileHash build/simulated.ppm -Algorithm SHA256).Hash -ne $expected.frame) {
            throw "SM$sm simulated frame mismatch"
        }
    }

    & ./build/luma.exe pack examples/relay.luma build/relay.dispatch '0x1234567800' '0x100001000000' '0x0123456789abcdef'
    if ($LASTEXITCODE -ne 0) { throw "Relocation failed with exit $LASTEXITCODE" }
    $hash = (Get-FileHash build/relay.dispatch -Algorithm SHA256).Hash
    if ($hash -ne 'e288575103c9589e5d913ade26abf11a788c431e8c5c9f1b42dc181eb4d11937') {
        throw "Relocated dispatch hash mismatch $hash"
    }
    Write-Host "Offline dispatch SHA256 $hash"

    if (Get-Command nvdisasm.exe -ErrorAction SilentlyContinue) {
        & nvdisasm.exe -b SM120 build/relay.emit > build/relay.sass
        if ($LASTEXITCODE -ne 0) { throw 'SM120 disassembly failed' }
        Write-Host 'Decoded SM120 instructions in build/relay.sass'
    } else {
        Write-Host 'Skipped optional disassembly (nvdisasm.exe unavailable)'
    }

    if (-not $Offline) {
        & ./build/luma.exe probe
        if ($LASTEXITCODE -ne 0) { throw "RTX 5080 desktop probe returned $LASTEXITCODE" }
    }
} finally {
    Pop-Location
}
