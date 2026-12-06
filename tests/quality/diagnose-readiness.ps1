param([switch]$Run)
if (-not $Run) {Write-Output 'Diagnostic only; use -Run to create a NEW isolated environment. No M1-M5 cases are invoked.';return}
. (Join-Path $PSScriptRoot 'common.ps1')
$project='htmzk8-'+[guid]::NewGuid().ToString('N').Substring(0,12)
$out=Join-Path $PSScriptRoot "verification/readiness-diagnostic-$project"
[IO.Directory]::CreateDirectory($out)|Out-Null
$context=@{project=$project;network=($project+'_isolated');out=$out;env=@{};db=$null;api=$null;created=$false;verified=$false;images=@{};versions=@{}}
$mutex=New-Object Threading.Mutex($false,'Local\HealthTrackMeZKQualityMeasurements')
$owned=$false
try {
    $owned=$mutex.WaitOne(0)
    if (-not $owned) {throw 'Another measurement is active'}
    try {Start-QualityEnvironment $context}
    catch {Save-Json (Join-Path $out 'diagnostic-error.json') @{message=(Protect-Text $_.Exception.Message)}}
    if ($context.api -and $context.db) {
        Assert-Isolated $context
        $info=Read-Inspect container $context.api
        $gateway=Read-Inspect container $context.gateway
        Save-Json (Join-Path $out 'target.json') @{project=$project;api=$context.api;database=$context.db;running=$info.State.Running;api_ports=$info.NetworkSettings.Ports;gateway_ports=$gateway.NetworkSettings.Ports;networks=@($info.NetworkSettings.Networks.PSObject.Properties.Name);kind='DIAGNOSTIC_ONLY';measurements_started=$false}
        $probe="exec 3<>/dev/tcp/127.0.0.1/8080; printf 'GET /api/v1/users HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' >&3; cat <&3"
        [void](Invoke-Tool docker @('exec',$context.api,'bash','-c',$probe) -Timeout 10 -Log (Join-Path $out 'inside-api-http.log'))
        [void](Invoke-Tool docker @('exec',$context.api,'cat','/proc/net/tcp','/proc/net/tcp6') -Log (Join-Path $out 'container-listeners.log'))
    }
} finally {
    if ($owned) {
        try {Stop-QualityEnvironment $context}
        catch {Save-Json (Join-Path $out 'cleanup-error.json') @{reason=(Protect-Text $_.Exception.Message)}}
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
    Write-Output "Diagnostic evidence: $out"
}
