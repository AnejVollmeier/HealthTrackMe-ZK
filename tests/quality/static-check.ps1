# Offline implementation checks only. No application tests, HTTP, fault injection or container startup.
param([string]$ReportDirectory=(Join-Path $PSScriptRoot 'verification'))
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'metrics.ps1')
. (Join-Path $PSScriptRoot 'assessment.ps1')
. (Join-Path $PSScriptRoot 'edge.ps1')
function Check([bool]$Condition,[string]$Name) {if (-not $Condition) {throw "Static check failed: $Name"}}
$checks=New-Object 'Collections.Generic.List[string]'
foreach ($file in Get-ChildItem $PSScriptRoot -Filter '*.ps1') {
    $tokens=$null;$errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    Check ($errors.Count -eq 0) ('PowerShell syntax: '+$file.Name)
}
$checks.Add('All PowerShell files parse')
Check (-not (Test-EdgeVersionCompatibility '158.0.4370.61' '157.0.4341.60')) 'Edge 158 rejects EdgeDriver 157'
Check (Test-EdgeVersionCompatibility '158.0.4370.61' '158.0.4370.61') 'Exact EdgeDriver build accepted'
Check (Test-EdgeVersionCompatibility '158.0.4370.61' '158.0.4370.60') 'Microsoft first-three-components compatibility rule'
$m1Source=Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'metrics.ps1')
Check ($m1Source.Contains('--browser-name=edge') -and -not $m1Source.Contains('--browser-name=chrome') -and -not $m1Source.Contains('--chrome-binary=')) 'M1 uses Edge exclusively'
Check ($m1Source.Contains("'reload_integration_test.dart'")) 'Real browser reload driver retained'
$checks.Add('Edge-only Flutter invocation, official version compatibility and reload driver preserved')
$linuxScripts=@(git -C $script:QualityRoot ls-files -- '*.sh' '*.bash' '**/mvnw' '**/gradlew')
foreach ($relative in $linuxScripts) {
    $scriptPath=Join-Path $script:QualityRoot $relative
    $content=[IO.File]::ReadAllText($scriptPath)
    Check (-not $content.Contains("`r")) ('Linux script LF endings: '+$relative)
}
$attributes=Invoke-Tool git @('check-attr','eol','--','apps/api/mvnw')
Assert-Tool $attributes 'Maven Wrapper Git attributes'
Check ($attributes.output.Trim() -eq 'apps/api/mvnw: eol: lf') 'Maven Wrapper forced LF'
$checks.Add('Tracked Linux scripts use LF; Maven Wrapper eol=lf attribute enforced')
$originalTool=(Get-Item Function:Invoke-Tool).ScriptBlock
$originalSave=(Get-Item Function:Save-Json).ScriptBlock
$originalDiagnostics=(Get-Item Function:Save-ServiceDiagnostics).ScriptBlock
try {
    # Pure cleanup-control checks: Docker calls and evidence writes are replaced locally.
    $script:cleanupDiscovery='';$script:cleanupSaved=$null;$script:cleanupCalls=0
    function Invoke-Tool([string]$File,[string[]]$Arguments) {
        Check ($File -eq 'docker' -and ($Arguments -join ' ') -eq 'ps -aq --filter label=com.docker.compose.project=htmzk8-000000000000') 'Cleanup only discovers exact owned project'
        $script:cleanupCalls++
        return @{exit_code=0;output_complete=$true;output=$script:cleanupDiscovery}
    }
    function Save-Json([string]$Path,$Value) {$script:cleanupSaved=$Value}
    function Save-ServiceDiagnostics($Context) {}
    $fake=@{created=$true;project='htmzk8-000000000000';db=$null;api=$null;out=$ReportDirectory}
    Stop-QualityEnvironment $fake
    Check ($script:cleanupSaved.status -eq 'NO_CONTAINERS' -and $script:cleanupCalls -eq 1) 'No-resource cleanup completes without stopping/deleting'
    $script:cleanupDiscovery='synthetic-container-id';$refused=$false
    try {Stop-QualityEnvironment $fake} catch {$refused=$true}
    Check $refused 'Partial startup without ownership proof remains refused'
    $fake.project='unrelated-project';$refused=$false
    try {Stop-QualityEnvironment $fake} catch {$refused=$true}
    Check ($refused -and $script:cleanupCalls -eq 2) 'Foreign cleanup project rejected before Docker query'
} finally {
    Set-Item Function:Invoke-Tool -Value $originalTool
    Set-Item Function:Save-Json -Value $originalSave
    Set-Item Function:Save-ServiceDiagnostics -Value $originalDiagnostics
}
$checks.Add('Mocked cleanup: empty project safe, partial startup and foreign identity refused')
$originalApi=(Get-Item Function:Invoke-Api).ScriptBlock
try {
    function Invoke-Api($Context,[string]$Method,[string]$Path) {return $script:probeResponse}
    function Save-Json([string]$Path,$Value) {$script:lastReadiness=$Value}
    $script:probeResponse=[pscustomobject]@{status=401;json=[pscustomobject]@{success=$false;data=$null};transport_error=$false;started_utc='synthetic';elapsed_s=0}
    Wait-Api @{out=$ReportDirectory}
    Check ($script:lastReadiness.ready -eq $true) 'Readiness accepts expected 401 envelope'
    foreach ($status in @(200,403,404)) {
        $script:probeResponse.status=$status;$refused=$false
        try {Wait-Api @{out=$ReportDirectory}} catch {$refused=$true}
        Check ($refused -and -not $script:lastReadiness.ready -and $script:lastReadiness.samples[0].http_status -eq $status) ('Readiness identifies unexpected HTTP '+$status)
    }
    $script:probeResponse.status=401;$script:probeResponse.json=$null;$refused=$false
    try {Wait-Api @{out=$ReportDirectory}} catch {$refused=$true}
    Check ($refused -and $script:lastReadiness.samples[0].classification -eq 'INVALID_AUTH_RESPONSE') 'Readiness rejects invalid 401 content'
    $script:probeResponse=[pscustomobject]@{status=$null;json=$null;transport_error=$true;error_kind='timeout';started_utc='synthetic';elapsed_s=0}
    $refused=$false
    try {Wait-Api @{out=$ReportDirectory} -Seconds 1} catch {$refused=$true}
    Check ($refused -and $script:lastReadiness.samples[0].classification -eq 'TRANSPORT_ERROR') 'Readiness preserves transport errors separately from HTTP status'
} finally {
    Set-Item Function:Invoke-Api -Value $originalApi
    Set-Item Function:Save-Json -Value $originalSave
}
$checks.Add('Mocked readiness: valid 401 accepted; invalid 401, 200/403/404 and transport timeout distinguished')
function SyntheticRecord([string]$Metric) {
    $cases=@(Get-MetricPlan $Metric)
    foreach ($case in $cases) {$case.status='PASS';$case.exit_code=0}
    return @{schema_version=1;metric=$Metric;runtime_verified=$true;criteria=(Get-Criteria $Metric);cases=$cases}
}
$r=SyntheticRecord M1
$a=Get-MetricAssessment $r
Check ($a.values.M1_percent -eq 100 -and $a.decision -eq 'Ustrezno') 'M1 all pass'
$r.cases[0].status='FAIL';$a=Get-MetricAssessment $r
Check ([Math]::Abs($a.values.M1_percent-(500.0/6)) -lt 0.000001 -and $a.decision -eq 'Neustrezno') 'M1 fixed denominator'
$r.cases[0].status='NOT_RUN';$a=Get-MetricAssessment $r
Check ($null -eq $a.values.M1_percent -and $a.decision -eq 'Ni mogoče oceniti') 'M1 missing result'
$r.cases[0].status='ERROR';Check ((Get-MetricAssessment $r).decision -eq 'Ni mogoče oceniti') 'M1 error'
$r.cases[1].status='FAIL';Check ((Get-MetricAssessment $r).decision -eq 'Neustrezno') 'Known failure preserved with missing results'
$r=SyntheticRecord M1;$r.cases[0].id=$r.cases[1].id
Check ((Get-MetricAssessment $r).decision -eq 'Ni mogoče oceniti') 'Duplicate case rejected'
$checks.Add('M1 denominator, missing/error outcomes, duplicate protection')
$before=[pscustomobject]@{users=@([pscustomobject]@{id=1;email='synthetic@example.com'});medicines=@([pscustomobject]@{id=2;user_id=1;name='synthetic'});doses=@([pscustomobject]@{id=3;medicine_id=2;scheduled_time='2000-01-01T08:00:00';status='TAKEN'})}
$same=Compare-RecoverySnapshot $before $before
Check ($same.N -eq 3 -and $same.K -eq 3 -and $same.D_percent -eq 100 -and $same.duplicates -eq 0 -and $same.exact) 'M2 snapshot exactness'
$after=($before|ConvertTo-Json -Depth 20|ConvertFrom-Json)
$after.doses+= [pscustomobject]@{id=4;medicine_id=2;scheduled_time='2000-01-01T08:00:00';status='TAKEN'}
$different=Compare-RecoverySnapshot $before $after
Check ($different.duplicates -eq 1 -and -not $different.exact) 'M2 logical duplication'
$after=($before|ConvertTo-Json -Depth 20|ConvertFrom-Json);$after.doses[0].status='MISSED'
Check ((Compare-RecoverySnapshot $before $after).K -eq 2) 'M2 changed content is not retained'
$r=SyntheticRecord M2
foreach ($case in $r.cases) {$case.details=@{T_s=120;recovered=$true;comparison=@{D_percent=100;duplicates=0}}}
Check ((Get-MetricAssessment $r).decision -eq 'Ustrezno') 'M2 inclusive 120 second boundary'
$r.cases[0].details.T_s=120.001
Check ((Get-MetricAssessment $r).decision -eq 'Neustrezno') 'M2 above boundary'
$checks.Add('M2 retention, logical duplication, changed content and 120 s boundary')
$r=SyntheticRecord M3
foreach ($case in $r.cases) {$case.details=@{disclosure=$false}}
$a=Get-MetricAssessment $r
Check ($a.values.N -eq 16 -and $a.values.M3_percent -eq 100 -and $a.decision -eq 'Ustrezno') 'M3 denominator excludes positive controls'
$r.cases[0].details.disclosure=$true
Check ((Get-MetricAssessment $r).decision -eq 'Neustrezno') 'M3 disclosure overrides status'
$checks.Add('M3 16 denied requests and zero-disclosure criterion')
$r=SyntheticRecord M4;$a=Get-MetricAssessment $r
Check ($a.values.V -eq 3 -and $a.values.I -eq 8 -and $a.values.M4_percent -eq 100) 'M4 separate denominators'
$r.cases[3].status='FAIL';$a=Get-MetricAssessment $r
Check ($a.values.A_plus -eq 100 -and $a.values.A_minus -eq 87.5 -and $a.values.M4_percent -eq 87.5 -and $a.decision -eq 'Neustrezno') 'M4 minimum of groups'
$checks.Add('M4 A+, A- and minimum')
$r=SyntheticRecord M5;$r.cases[0].details=@{p95_ms=999;http_failed_rate=0.009;checks_rate=0.991;requests=100}
Check ((Get-MetricAssessment $r).decision -eq 'Ustrezno') 'M5 all three criteria'
foreach ($field in @('p95_ms','http_failed_rate','checks_rate')) {
    $original=$r.cases[0].details[$field]
    $r.cases[0].details[$field]=@{p95_ms=1000;http_failed_rate=0.01;checks_rate=0.99}[$field]
    Check ((Get-MetricAssessment $r).decision -eq 'Neustrezno') ('M5 strict boundary '+$field)
    $r.cases[0].details[$field]=$original
}
Check ((Join-QualityDecision @('Ustrezno','Ni mogoče oceniti')) -eq 'Ni mogoče oceniti') 'Security incomplete'
Check ((Join-QualityDecision @('Ustrezno','Neustrezno')) -eq 'Neustrezno') 'Security failure'
$checks.Add('M5 strict inequalities and characteristic aggregation')
$value=New-Secret
Check ((Protect-Text $value) -eq '[REDACTED]') 'Random secret redaction'
Check ((Protect-Text 'Bearer synthetic-value') -eq 'Bearer [REDACTED]') 'Authorization redaction'
Check ((Protect-Text 'eyJabc.abc.def') -eq '[REDACTED_JWT]') 'JWT redaction'
Check ((Protect-Text '(eyJabc.abc.def)') -eq '([REDACTED_JWT])') 'JWT redaction next to punctuation'
Check ((Protect-Text 'http://127.0.0.1:12345/synthetic_debug_token=/ws') -eq 'http://127.0.0.1:12345/[REDACTED_DEBUG_TOKEN]/ws') 'Flutter debugger URL authentication redacted'
$checks.Add('Secret and JWT redaction')
$literalIssues=@()
foreach ($file in Get-ChildItem $PSScriptRoot -Filter '*.ps1') {
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    $assignments=$ast.FindAll({param($node) $node -is [Management.Automation.Language.AssignmentStatementAst]},$true)
    foreach ($assignment in $assignments) {
        if ($assignment.Left.Extent.Text -match '(?i)\$(?:env:)?(?:password|secret|token|jwt_secret|quality_db_password|quality_jwt_secret)$') {
            $literal=$assignment.Right.Find({param($node) $node -is [Management.Automation.Language.StringConstantExpressionAst]},$true)
            $rightText=$assignment.Right.Extent.Text.Trim()
            $startsWithQuote=$rightText.StartsWith([string][char]39) -or $rightText.StartsWith([string][char]34)
            if ($literal -and $startsWithQuote -and $literal.Value -notin @('','invalid-token')) {$literalIssues+= $file.Name}
        }
    }
}
Check ($literalIssues.Count -eq 0) 'No hardcoded credential assignments in runner scripts'
$checks.Add('Credential assignment scan: generated secrets only; malformed-token fixture allowed')
$schema=Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'init-schema.sql')
$schema=[regex]::Replace($schema,'(?m)--[^\r\n]*','')
Check ($schema -notmatch '(?i)(?:^|;)\s*(TRUNCATE|DELETE|INSERT|UPDATE|DROP)\b|\bDROP\s+(TABLE|DATABASE|SCHEMA)\b') 'Schema excludes destructive operations and seeds'
$compose=Invoke-Tool docker @('compose','--project-name','htmzk8-static-check','--file',(Join-Path $PSScriptRoot 'compose.yml'),'config','--quiet') -Environment @{QUALITY_DB_PASSWORD='static-placeholder';QUALITY_JWT_SECRET='static-placeholder';QUALITY_SCHEMA=(Join-Path $PSScriptRoot 'init-schema.sql').Replace('\','/')}
Assert-Tool $compose 'Compose static config'
$checks.Add('Docker Compose config --quiet, no startup')
$protected=@((Join-Path $script:QualityRoot 'docs-ZK/naloga-7/README.md'),(Join-Path $script:QualityRoot 'tests/k6/medicines-load.js'))
$protected+=@(Get-ChildItem (Join-Path $script:QualityRoot 'apps/mobile_flutter/integration_test') -File -Recurse|Select-Object -ExpandProperty FullName)
$protected+=@(Get-ChildItem (Join-Path $script:QualityRoot 'apps/mobile_flutter/test_driver') -File -Recurse|Select-Object -ExpandProperty FullName)
$diff=Invoke-Tool git @('diff','--exit-code','--','apps/api','apps/mobile_flutter','tests/k6','.github')
Assert-Tool $diff 'Protected application/tests diff'
$checks.Add('Application, Flutter tests, k6 and CI unchanged in git diff')
[IO.Directory]::CreateDirectory($ReportDirectory)|Out-Null
Save-Json (Join-Path $ReportDirectory 'static-check.json') @{kind='STATIC_CHECK_ONLY';synthetic_calculations=$true;actual_measurements_run=$false;containers_started=$false;checks=@($checks);utc=[DateTime]::UtcNow.ToString('o');protected_hashes=@($protected|ForEach-Object {@{path=$_.Substring($script:QualityRoot.Length+1);sha256=(Get-FileHash -LiteralPath $_).Hash}})}
Write-Output 'Static checks passed. Synthetic arithmetic only; no actual M1-M5 measurements.'
