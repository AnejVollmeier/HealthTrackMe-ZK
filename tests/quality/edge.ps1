# Edge tooling only. No fallback to another browser or changes to OS security settings.
function Test-EdgeVersionCompatibility([string]$BrowserVersion,[string]$DriverVersion) {
    if ($BrowserVersion -notmatch '^\d+\.\d+\.\d+\.\d+$' -or $DriverVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') {return $false}
    return (($BrowserVersion.Split('.')[0..2] -join '.') -ceq ($DriverVersion.Split('.')[0..2] -join '.'))
}
function Test-EdgeWebDriver($Context,[string]$Edge,[string]$EdgeDriver) {
    if (Get-NetTCPConnection -LocalPort 4444 -State Listen -ErrorAction SilentlyContinue) {throw 'WebDriver port 4444 already occupied'}
    $driver=$null;$session=$null
    try {
        $driver=Start-Process -FilePath $EdgeDriver -ArgumentList '--port=4444','--allowed-ips=127.0.0.1,::1' -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $Context.private 'preflight-driver-out.log') -RedirectStandardError (Join-Path $Context.private 'preflight-driver-error.log')
        $ready=$false
        foreach ($attempt in 1..40) {
            if ($driver.HasExited) {throw 'EdgeDriver exited before preflight'}
            try {if ((Invoke-RestMethod 'http://127.0.0.1:4444/status' -TimeoutSec 2).value.ready) {$ready=$true;break}} catch {}
            Start-Sleep -Milliseconds 250
        }
        if (-not $ready) {throw 'EdgeDriver preflight readiness timeout'}
        # A temporary about:blank session verifies actual Edge launch before Docker/test setup.
        $body=@{capabilities=@{alwaysMatch=@{browserName='MicrosoftEdge';'ms:edgeOptions'=@{binary=$Edge}}}}|ConvertTo-Json -Depth 10
        $response=Invoke-RestMethod 'http://127.0.0.1:4444/session' -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 40
        $session=$response.value.sessionId
        $cap=$response.value.capabilities
        if (-not $session -or $cap.browserName -ine 'MicrosoftEdge' -or -not (Test-EdgeVersionCompatibility $Context.versions.edge $cap.browserVersion)) {throw 'Edge WebDriver session identity not confirmed'}
        Save-Json (Join-Path $Context.out 'edge-webdriver-preflight.json') @{status='PASS';browser_name=$cap.browserName;browser_version=$cap.browserVersion;expected_version=$Context.versions.edge;driver_version=$Context.versions.edgedriver;url='about:blank';actual_measurements_run=$false}
    } finally {
        if ($session) {try {[void](Invoke-RestMethod "http://127.0.0.1:4444/session/$session" -Method Delete -TimeoutSec 10)} catch {}}
        if ($driver -and -not $driver.HasExited) {& taskkill.exe /PID $driver.Id /T /F 2>&1|Out-Null}
        foreach ($name in @('preflight-driver-out.log','preflight-driver-error.log')) {
            $path=Join-Path $Context.private $name
            if (Test-Path -LiteralPath $path) {[IO.File]::WriteAllText((Join-Path $Context.out $name),(Protect-Text (Get-Content -Raw -Encoding UTF8 $path)),$script:Utf8);Remove-Item -LiteralPath $path}
        }
    }
}
