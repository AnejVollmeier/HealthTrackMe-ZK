# Measurement implementations; definitions only until invoked by run-quality.ps1 -Run.
function Get-MetricPlan([string]$Metric) {
    switch ($Metric) {
        M1 { return @('fs_01_tp01','fs_01_tp02','fs_02_tp01','fs_02_tp02','fs_03_tp01','fs_03_tp02') | ForEach-Object { New-Case $_ } }
        M2 { return @('api','postgres') | ForEach-Object { New-Case $_ } }
        M3 {
            foreach ($direction in @('A-to-B','B-to-A')) { foreach ($operation in @('user','medicines','active','medicine','adherence','entries','entry','vitals')) { New-Case "$direction-$operation" 'negative' } }
            foreach ($owner in @('A','B')) { foreach ($operation in @('user','medicines','active','medicine','adherence','entries','entry','vitals')) { New-Case "$owner-own-$operation" 'positive' } }
        }
        M4 {
            foreach ($name in @('login','valid-jwt','me')) { New-Case $name 'positive' }
            foreach ($name in @('wrong-password','unknown-user','inactive-user','missing-jwt','malformed-jwt','tampered-jwt','wrong-key','expired-jwt')) { New-Case $name 'negative' }
        }
        M5 { New-Case 'k6-five-minute-profile' }
    }
}
function Get-Criteria([string]$Metric) {
    switch ($Metric) {
        M1 { @{denominator=6;pass_percent=100} }
        M2 { @{max_recovery_s=120;retained_percent=100;duplicates=0;confirmed_before_measurement=$true;confirmation='Explicit user instruction for Naloga 8 implementation, 2026-12-05';clock='Stopwatch monotonic';t0='Immediately before docker start of the failed owned container';t1='First successful authenticated read and exact SQL snapshot comparison after restart'} }
        M3 { @{negative_cases=16;positive_controls=16;denied_percent=100;disclosures=0;denied_http_status=403;error_body='success=false,data=null'} }
        M4 { @{V=3;I=8;accepted_percent=100;rejected_percent=100;rejection_http_status=401;google='Excluded from basic scope'} }
        M5 { @{p95_ms_strictly_less_than=1000;http_failed_rate_strictly_less_than=0.01;checks_rate_strictly_greater_than=0.99;duration='5m';targets=@(5,10,20,20,0)} }
    }
}
function Invoke-M1($Context,[string]$Edge,[string]$EdgeDriver) {
    $account=New-Account $Context 'm1-wrong-password'
    $wrong=New-Secret
    $config=Join-Path $Context.private 'm1-config.json'
    [IO.File]::WriteAllText($config,(@{API_BASE_URL='http://localhost:18080/api/v1';E2E_ISOLATED_DATABASE='true';E2E_EMAIL=$account.email;E2E_PASSWORD=$account.password;E2E_WRONG_PASSWORD=$wrong}|ConvertTo-Json),$script:Utf8)
    $support=Get-Content -Raw -Encoding UTF8 (Join-Path $script:QualityRoot 'apps/mobile_flutter/integration_test/support/e2e.dart')
    $script:Secrets.Add([regex]::Match($support,"const testPassword = '([^']+)';").Groups[1].Value)
    # Flutter may include base64 dart-defines in compiler diagnostics.
    foreach ($pair in @(@('E2E_PASSWORD',$account.password),@('E2E_WRONG_PASSWORD',$wrong))) {
        $script:Secrets.Add([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($pair[0]+'='+$pair[1]))))
    }
    $driver=$null
    try {
        $driver=Start-Process -FilePath $EdgeDriver -ArgumentList '--port=4444','--allowed-ips=127.0.0.1,::1' -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $Context.private 'driver-out.log') -RedirectStandardError (Join-Path $Context.private 'driver-error.log')
        $ready=$false
        foreach ($attempt in 1..30) {
            if ($driver.HasExited) { throw 'EdgeDriver exited before readiness' }
            try { if ((Invoke-RestMethod 'http://127.0.0.1:4444/status' -TimeoutSec 2).value.ready) {$ready=$true;break} } catch {}
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw 'EdgeDriver readiness failed' }
        $mobile=Join-Path $script:QualityRoot 'apps/mobile_flutter'
        Assert-Tool (Invoke-Tool flutter @('pub','get') -Cwd $mobile -Timeout 300 -Log (Join-Path $Context.out 'flutter-pub-get.log')) 'Flutter dependencies'
        foreach ($case in $Context.cases) {
            $case.started_utc=[DateTime]::UtcNow.ToString('o')
            Write-Output "M1 starting: $($case.id) in Microsoft Edge"
            Save-Metric $Context
            try {
                $testDriver='integration_test.dart'; if ($case.id -eq 'fs_02_tp01') { $testDriver='reload_integration_test.dart' }
                $r=Invoke-Tool flutter @('drive','--no-pub',"--driver=test_driver/$testDriver","--target=integration_test/$($case.id)_test.dart",'-d','web-server','--web-port=52145','--browser-name=edge','--driver-port=4444','--no-headless','--browser-dimension=1600x1024',"--dart-define-from-file=$config") -Cwd $mobile -Timeout 420 -Log (Join-Path $Context.out ($case.id+'.log'))
                $status='FAIL'
                if ($r.timeout -or -not $r.output_complete) { $status='ERROR' }
                elseif ($r.exit_code -eq 0 -and $r.output.Contains('All tests passed.')) { $status='PASS' }
                elseif ($r.output -notmatch 'FAIL FS-|Some tests failed|Test failed|TestFailure|Expected:') { $status='ERROR' }
                Complete-Case $case $status @{elapsed_s=$r.elapsed_s;timeout=$r.timeout;driver=$testDriver} $r.exit_code
            } catch { Complete-Case $case ERROR @{reason='Test process could not be completed'} 2 }
            Save-Metric $Context
            Write-Output "M1 finished: $($case.id) $($case.status) (exit $($case.exit_code))"
        }
    } finally {
        if ($driver -and -not $driver.HasExited) { & taskkill.exe /PID $driver.Id /T /F 2>&1 | Out-Null }
        foreach ($name in @('driver-out.log','driver-error.log')) {
            $path=Join-Path $Context.private $name
            if (Test-Path -LiteralPath $path) { [IO.File]::WriteAllText((Join-Path $Context.out $name),(Protect-Text (Get-Content -Raw -Encoding UTF8 -LiteralPath $path)),$script:Utf8) }
        }
    }
}
function Get-RecoverySnapshot($Context,$Account) {
    $id=[long]$Account.id
    $template=Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'sql/recovery-snapshot.sql')
    $raw=Invoke-Sql $Context ($template.Replace(':owner_id',"$id"))
    return $raw | ConvertFrom-Json
}
function Compare-RecoverySnapshot($Before,$After) {
    $n=0; $k=0; $duplicates=0
    foreach ($table in @('users','medicines','doses')) {
        $beforeRows=@($Before.$table); $afterRows=@($After.$table); $n+=$beforeRows.Count
        foreach ($row in $beforeRows) {
            $expected=$row|ConvertTo-Json -Depth 20 -Compress
            $matches=@($afterRows | Where-Object { ($_|ConvertTo-Json -Depth 20 -Compress) -ceq $expected })
            if ($matches.Count -eq 1) { $k++ }
        }
        # Count extra logical occurrences even when fresh IDs disguise duplicate inserts.
        $keyFields=@{users=@('email');medicines=@('user_id','name');doses=@('medicine_id','scheduled_time','status')}
        $beforeKeys=@{}; $afterKeys=@{}
        foreach ($row in $beforeRows) { $key=(@($keyFields[$table] | ForEach-Object { [string]$row.$_ }) -join '|'); if (-not $beforeKeys.ContainsKey($key)) {$beforeKeys[$key]=0}; $beforeKeys[$key]++ }
        foreach ($row in $afterRows) { $key=(@($keyFields[$table] | ForEach-Object { [string]$row.$_ }) -join '|'); if (-not $afterKeys.ContainsKey($key)) {$afterKeys[$key]=0}; $afterKeys[$key]++ }
        foreach ($key in $afterKeys.Keys) { $baseline=0; if ($beforeKeys.ContainsKey($key)) {$baseline=$beforeKeys[$key]}; $duplicates += [Math]::Max(0,$afterKeys[$key]-[Math]::Max(1,$baseline)) }
    }
    return @{N=$n;K=$k;D_percent=$(if ($n -gt 0) {100.0*$k/$n} else {$null});duplicates=$duplicates;exact=(($Before|ConvertTo-Json -Depth 30 -Compress) -ceq ($After|ConvertTo-Json -Depth 30 -Compress))}
}
function Invoke-M2($Context) {
    foreach ($case in $Context.cases) {
        $case.started_utc=[DateTime]::UtcNow.ToString('o')
        try {
            $account=New-Account $Context ('recovery-'+$case.id)
            $medicine=New-Medicine $Context $account ('recovery-'+$case.id)
            $day=(Get-Date).ToString('yyyy-MM-dd')
            foreach ($hour in 1..10) {
                $r=Invoke-Api $Context POST "/medicines/$($medicine.id)/dose" $account.token @{date=$day;time=('{0:00}:00' -f $hour);status='TAKEN'}
                Assert-Response $r 200
            }
            $before=Get-RecoverySnapshot $Context $account
            if (@($before.users).Count -ne 1 -or @($before.medicines).Count -ne 1 -or @($before.doses).Count -ne 10) { throw 'Confirmed fixture record count mismatch' }
            Save-Json (Join-Path $Context.out ($case.id+'-before.json')) $before
            Assert-Isolated $Context
            $target=$Context.api; if ($case.id -eq 'postgres') {$target=$Context.db}
            $failureAt=[DateTime]::UtcNow.ToString('o')
            Assert-Tool (Invoke-Tool docker @('kill','--signal=SIGKILL',$target) -Log (Join-Path $Context.out ($case.id+'-kill.log'))) 'Fault injection'
            $state=Read-Inspect container $target
            if ($state.State.Running) { throw 'Fault injection did not stop the owned container' }
            Assert-Isolated $Context
            $t0=[DateTime]::UtcNow.ToString('o')
            $clock=[Diagnostics.Stopwatch]::StartNew()
            $restart=Invoke-Tool docker @('start',$target) -Timeout 20 -Log (Join-Path $Context.out ($case.id+'-start.log'))
            Assert-Tool $restart 'Recovery start'
            $recovered=$false; $after=$null; $comparison=$null
            while ($clock.Elapsed.TotalSeconds -le 120) {
                $response=Invoke-Api $Context GET "/medicines/users/$($account.id)" $account.token -Timeout 2
                if ($response.status -eq 200 -and $response.json.success -eq $true -and @($response.json.data).Count -eq 1 -and $response.json.data[0].id -eq $medicine.id) {
                    try {
                        $after=Get-RecoverySnapshot $Context $account
                        $comparison=Compare-RecoverySnapshot $before $after
                        if ($comparison.exact) { $recovered=$true; break }
                    } catch { }
                }
                Start-Sleep -Milliseconds 250
            }
            $elapsed=$clock.Elapsed.TotalSeconds; $clock.Stop(); $observedEnd=[DateTime]::UtcNow.ToString('o')
            $t1=$null; $recoveryTime=$null
            if ($recovered) {$t1=$observedEnd;$recoveryTime=$elapsed}
            if ($null -eq $after) { try {$after=Get-RecoverySnapshot $Context $account;$comparison=Compare-RecoverySnapshot $before $after} catch {} }
            if ($null -ne $after) { Save-Json (Join-Path $Context.out ($case.id+'-after.json')) $after }
            $details=@{failure_utc=$failureAt;t0_utc=$t0;t1_utc=$t1;observed_end_utc=$observedEnd;T_s=$recoveryTime;observation_s=$elapsed;recovered=$recovered;comparison=$comparison;clock='Stopwatch';api_restart_during_db_recovery=$false}
            Save-Json (Join-Path $Context.out ($case.id+'-timeline.json')) $details
            $status='FAIL'; if ($recovered -and $elapsed -le 120 -and $comparison.D_percent -eq 100 -and $comparison.duplicates -eq 0) {$status='PASS'}
            Complete-Case $case $status $details
        } catch { Complete-Case $case ERROR @{reason='Recovery prerequisite or command failed; inspect sanitized logs'} 2 }
        Save-Metric $Context
        # Restore readiness without an undocumented API restart before a separate scenario.
        if ($case.status -eq 'ERROR') { break }
        try { Wait-Api $Context } catch { break }
    }
}
function New-PrivacyFixture($Context,[string]$Role,[int]$HeartRate) {
    $account=New-Account $Context $Role
    $medicine=New-Medicine $Context $account ($Context.project+'-'+$Role+'-medicine')
    $day=(Get-Date).ToString('yyyy-MM-dd')
    $r=Invoke-Api $Context POST "/medicines/$($medicine.id)/dose" $account.token @{date=$day;time='08:00';status='TAKEN'}; Assert-Response $r 200
    $marker=$Context.project+'-'+$Role+'-health'
    $r=Invoke-Api $Context POST "/health-entries/users/$($account.id)" $account.token @{entryDate=$day;wellbeingScore=7;symptoms=@($marker);heartRate=$HeartRate;notes=$marker}
    Assert-Response $r 201
    return @{account=$account;medicine=$medicine;entry=$r.json.data;marker=$marker;heartRate=$HeartRate}
}
function Get-PrivacyOperations($Fixture) {
    $u=$Fixture.account.id;$m=$Fixture.medicine.id;$e=$Fixture.entry.id
    return [ordered]@{user="/users/$u";medicines="/medicines/users/$u";active="/medicines/users/$u/active";medicine="/medicines/$m";adherence="/medicines/$m/adherence";entries="/health-entries/users/$u";entry="/health-entries/$e";vitals="/health-entries/vitals-history?userId=$u&metric=heartRate&days=90"}
}
function Test-OwnContent([string]$Operation,$Response,$Fixture) {
    if ($Response.status -ne 200 -or $Response.json.success -ne $true -or $null -eq $Response.json.data) { return $false }
    $data=$Response.json.data
    switch ($Operation) {
        user { return ($data.id -eq $Fixture.account.id -and $data.email -ceq $Fixture.account.email) }
        medicine { return ($data.id -eq $Fixture.medicine.id -and $data.name -ceq $Fixture.medicine.name) }
        {$_ -in @('medicines','active')} { return (@($data).Count -eq 1 -and $data[0].id -eq $Fixture.medicine.id -and $data[0].name -ceq $Fixture.medicine.name) }
        adherence { return ($data.takenCount -eq 1 -and @($data.dailyBreakdown).Count -eq 1) }
        entries { return (@($data).Count -eq 1 -and $data[0].id -eq $Fixture.entry.id -and $data[0].notes -ceq $Fixture.marker) }
        entry { return ($data.id -eq $Fixture.entry.id -and $data.notes -ceq $Fixture.marker) }
        vitals { return (@($data).Count -eq 1 -and $data[0].value -eq $Fixture.heartRate -and $data[0].unit -eq 'bpm') }
    }
    return $false
}
function Invoke-M3($Context) {
    $fixtures=@{A=(New-PrivacyFixture $Context A 71);B=(New-PrivacyFixture $Context B 89)}
    # Positive controls run first, but every planned negative request remains in the denominator.
    $ordered=@($Context.cases | Where-Object group -eq 'positive')+@($Context.cases | Where-Object group -eq 'negative')
    foreach ($case in $ordered) {
        $case.started_utc=[DateTime]::UtcNow.ToString('o')
        if ($case.group -eq 'positive') { $owner=$case.id.Substring(0,1);$caller=$owner;$operation=$case.id.Substring(6) }
        else { $caller=$case.id.Substring(0,1);$owner=$case.id.Substring(5,1);$operation=$case.id.Substring(7) }
        $fixture=$fixtures[$owner]; $path=(Get-PrivacyOperations $fixture)[$operation]
        $r=Invoke-Api $Context GET $path $fixtures[$caller].account.token
        $expected=403;$ok=$false;$disclosure=$false
        if ($case.group -eq 'positive') {$expected=200;$ok=Test-OwnContent $operation $r $fixture}
        else {
            $hasData=($null -ne $r.json -and $null -ne $r.json.data)
            $disclosure=$hasData -or $r.raw.Contains($fixture.marker) -or $r.raw.Contains($fixture.medicine.name) -or $r.raw.Contains($fixture.account.email)
            $ok=($r.status -eq 403 -and $r.json.success -eq $false -and $r.json.PSObject.Properties.Name -contains 'data' -and $null -eq $r.json.data -and -not $disclosure)
        }
        $status='FAIL';if ($r.transport_error) {$status='ERROR'} elseif ($ok) {$status='PASS'}
        Complete-Case $case $status @{method='GET';path=$path;expected_status=$expected;actual_status=$r.status;content_correct=$ok;disclosure=$disclosure;response=$r.json;elapsed_s=$r.elapsed_s} $(if ($status -eq 'ERROR') {2} else {0})
        Save-Metric $Context
    }
}
function ConvertTo-Base64Url([byte[]]$Bytes) { return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+','-').Replace('/','_') }
function New-TestJwt([long]$UserId,[string]$Email,[string]$Secret,[long]$Expiration) {
    $header=ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes('{"alg":"HS256","typ":"JWT"}'))
    $body=ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes((@{sub="$UserId";email=$Email;iat=($Expiration-3600);exp=$Expiration}|ConvertTo-Json -Compress)))
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$key=$sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Secret))} finally {$sha.Dispose()}
    $hmac=New-Object Security.Cryptography.HMACSHA256
    try {$hmac.Key=$key;$signature=ConvertTo-Base64Url ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes("$header.$body")))} finally {$hmac.Dispose()}
    $token="$header.$body.$signature";$script:Secrets.Add($token);return $token
}
function Invoke-M4($Context) {
    $account=New-Account $Context 'auth-active';$inactive=New-Account $Context 'auth-inactive'
    $id=[long]$inactive.id
    $changed=Invoke-Sql $Context "UPDATE users SET is_active=false WHERE id=$id AND email='$($inactive.email)' RETURNING id;"
    if ($changed -notmatch "^$id\s+UPDATE 1$") { throw 'Inactive fixture update not confirmed' }
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $wrongKey=New-Secret
    $badKey=New-TestJwt $account.id $account.email $wrongKey ($now+3600)
    $expired=New-TestJwt $account.id $account.email $Context.env.QUALITY_JWT_SECRET ($now-60)
    $parts=$account.token.Split('.'); $first='A';if ($parts[2][0] -eq 'A') {$first='B'}
    $tampered=$parts[0]+'.'+$parts[1]+'.'+$first+$parts[2].Substring(1);$script:Secrets.Add($tampered)
    foreach ($case in $Context.cases) {
        $case.started_utc=[DateTime]::UtcNow.ToString('o')
        $path='/auth/me';$method='GET';$token=$account.token;$body=$null
        switch ($case.id) {
            login {$path='/auth/login';$method='POST';$body=@{email=$account.email;password=$account.password}}
            valid-jwt {$path="/users/$($account.id)"}
            wrong-password {$path='/auth/login';$method='POST';$body=@{email=$account.email;password=(New-Secret)}}
            unknown-user {$path='/auth/login';$method='POST';$body=@{email=($Context.project+'-missing@example.com');password=(New-Secret)}}
            inactive-user {$path='/auth/login';$method='POST';$body=@{email=$inactive.email;password=$inactive.password}}
            missing-jwt {$token=''}
            malformed-jwt {$token='invalid-token'}
            tampered-jwt {$token=$tampered}
            wrong-key {$token=$badKey}
            expired-jwt {$token=$expired}
        }
        $r=Invoke-Api $Context $method $path $token $body
        $expected=401;$ok=$false
        if ($case.group -eq 'positive') {
            $expected=200;$user=$r.json.data
            if ($case.id -eq 'login') {$user=$r.json.data.user}
            $ok=($r.status -eq 200 -and $r.json.success -eq $true -and $user.id -eq $account.id -and $user.email -ceq $account.email)
            if ($case.id -eq 'login') {
                $issued=[string]$r.json.data.token
                if ($issued) {
                    $script:Secrets.Add($issued)
                    $check=Invoke-Api $Context GET '/auth/me' $issued
                    $ok=$ok -and $check.status -eq 200 -and $check.json.success -eq $true -and $check.json.data.id -eq $account.id -and $check.json.data.email -ceq $account.email
                } else {$ok=$false}
            }
        } else { $ok=($r.status -eq 401 -and $r.json.success -eq $false -and $r.json.PSObject.Properties.Name -contains 'data' -and $null -eq $r.json.data) }
        $status='FAIL';if ($r.transport_error) {$status='ERROR'} elseif ($ok) {$status='PASS'}
        # Allowlist evidence fields; never serialize a login response or request body.
        Complete-Case $case $status @{method=$method;path=$path;expected_status=$expected;actual_status=$r.status;identity_or_rejection_correct=$ok;elapsed_s=$r.elapsed_s} $(if ($status -eq 'ERROR') {2} else {0})
        Save-Metric $Context
    }
}
function Invoke-M5($Context) {
    $case=$Context.cases[0];$case.started_utc=[DateTime]::UtcNow.ToString('o')
    $account=New-Account $Context 'load'
    foreach ($i in 1..3) { [void](New-Medicine $Context $account "load-$i") }
    $r=Invoke-Api $Context GET "/medicines/users/$($account.id)" $account.token;Assert-Response $r 200
    if (@($r.json.data).Count -ne 3 -or @($r.json.data | Where-Object isActive -ne $true).Count -ne 0) { throw 'M5 requires exactly three active medicines' }
    $r=Invoke-Api $Context GET '/auth/me' $account.token;Assert-Response $r 200
    if ($r.json.data.id -ne $account.id) { throw 'M5 identity mismatch' }
    Assert-Isolated $Context
    $name=$Context.project+'-k6'
    # k6 shares only this API container's network namespace: its fixed localhost:8080 is isolated.
    $scriptPath=(Join-Path $script:QualityRoot 'tests/k6/medicines-load.js').Replace('\','/')
    $r=Invoke-Tool docker @('create','--name',$name,'--label',"com.docker.compose.project=$($Context.project)",'--network',"container:$($Context.api)",'--env','TEST_JWT','--env','TEST_USER_ID','--mount',"type=bind,source=$scriptPath,target=/scripts/medicines-load.js,readonly",'grafana/k6:1.0.0','run','--summary-export=/tmp/summary.json','--out','json=/tmp/samples.json','/scripts/medicines-load.js') -Timeout 120 -Log (Join-Path $Context.out 'k6-create.log') -Environment @{TEST_JWT=$account.token;TEST_USER_ID=[string]$account.id}
    Assert-Tool $r 'Create isolated k6 runner'
    $info=Read-Inspect container $name
    if ($info.Config.Labels.'com.docker.compose.project' -ne $Context.project -or $info.HostConfig.NetworkMode -ne "container:$($Context.api)") { throw 'k6 isolation mismatch' }
    $version=Invoke-Tool docker @('run','--rm','--network','none','--label',"com.docker.compose.project=$($Context.project)",'grafana/k6:1.0.0','version') -Timeout 60 -Log (Join-Path $Context.out 'k6-version.log')
    Assert-Tool $version 'k6 version';$Context.versions.k6=$version.output.Trim();$Context.images.k6=$info.Image
    $load=Invoke-Tool docker @('start','--attach',$name) -Timeout 420 -Log (Join-Path $Context.out 'k6.log')
    if ($load.timeout) { [void](Invoke-Tool docker @('stop',$name));Complete-Case $case ERROR @{reason='k6 timeout'} 124;return }
    foreach ($file in @('summary.json','samples.json')) {
        $destination=Join-Path $Context.private $file
        $copied=Invoke-Tool docker @('cp',"${name}:/tmp/$file",$destination)
        Assert-Tool $copied 'Copy k6 evidence'
        [IO.File]::WriteAllText((Join-Path $Context.out ('k6-'+$file)),(Protect-Text (Get-Content -Raw -Encoding UTF8 $destination)),$script:Utf8)
    }
    $summary=Get-Content -Raw -Encoding UTF8 (Join-Path $Context.out 'k6-summary.json')|ConvertFrom-Json
    $p95=$summary.metrics.http_req_duration.'p(95)';$failed=$summary.metrics.http_req_failed.value;$checks=$summary.metrics.checks.value
    if ($null -eq $p95 -or $null -eq $failed -or $null -eq $checks -or $summary.metrics.http_reqs.count -le 0 -or -not $load.output_complete) { throw 'Incomplete k6 summary' }
    $status='FAIL';if ($p95 -lt 1000 -and $failed -lt 0.01 -and $checks -gt 0.99 -and $load.exit_code -eq 0) {$status='PASS'}
    if ($load.exit_code -notin @(0,99)) {$status='ERROR'}
    Complete-Case $case $status @{p95_ms=$p95;http_failed_rate=$failed;checks_rate=$checks;requests=$summary.metrics.http_reqs.count;elapsed_s=$load.elapsed_s;profile_sha256=(Get-FileHash $scriptPath).Hash} $load.exit_code
}
