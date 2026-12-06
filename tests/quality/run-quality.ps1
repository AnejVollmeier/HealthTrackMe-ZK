param(
    [Parameter(Mandatory=$true)][ValidateSet('M1','M2','M3','M4','M5')][string]$Metric,
    [switch]$Run,
    [string]$Edge='',
    [string]$EdgeDriver=''
)
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'metrics.ps1')
. (Join-Path $PSScriptRoot 'edge.ps1')
if (-not $Run) {
    # Safe default: no processes, HTTP, Docker or evidence directories are created.
    @{metric=$Metric;status='NOT_RUN';criteria=(Get-Criteria $Metric);cases=@(Get-MetricPlan $Metric)} | ConvertTo-Json -Depth 15
    return
}
$project='htmzk8-'+[guid]::NewGuid().ToString('N').Substring(0,12)
$out=Join-Path $script:QualityRoot "docs-ZK/naloga-8/dokazila/$project"
[IO.Directory]::CreateDirectory($out)|Out-Null
$context=@{project=$project;network=($project+'_isolated');metric=$Metric;out=$out;private=$null;env=@{};db=$null;api=$null;created=$false;verified=$false;images=@{};versions=@{};started=[DateTime]::UtcNow.ToString('o');criteria=(Get-Criteria $Metric);cases=@(Get-MetricPlan $Metric)}
$mutex=New-Object Threading.Mutex($false,'Local\HealthTrackMeZKQualityMeasurements')
$ownsLock=$false;$errorOccurred=$false
try {
    try { $ownsLock=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsLock=$true }
    if (-not $ownsLock) { throw 'Another quality measurement is running; M5 requires exclusive execution' }
    Save-Metric $context
    $revision=Invoke-Tool git @('rev-parse','HEAD');Assert-Tool $revision 'Git revision'
    $status=Invoke-Tool git @('status','--short');Assert-Tool $status 'Git status'
    Save-Json (Join-Path $out 'source.json') @{revision=$revision.output.Trim();working_tree=$status.output;timezone='Europe/Ljubljana';powershell=$PSVersionTable.PSVersion.ToString();os=[Environment]::OSVersion.VersionString;logical_processors=[Environment]::ProcessorCount;started_utc=$context.started}
    $files=@((Join-Path $PSScriptRoot 'compose.yml'),(Join-Path $PSScriptRoot 'init-schema.sql'),(Join-Path $PSScriptRoot 'metrics.ps1'),(Join-Path $PSScriptRoot 'common.ps1'),(Join-Path $script:QualityRoot 'docs-ZK/naloga-7/README.md'),(Join-Path $script:QualityRoot 'tests/k6/medicines-load.js'))
    $files+=(Join-Path $PSScriptRoot 'gateway.conf')
    $files+=(Join-Path $PSScriptRoot 'edge.ps1')
    $files+=@(Get-ChildItem (Join-Path $script:QualityRoot 'apps/mobile_flutter/integration_test') -File -Recurse | Select-Object -ExpandProperty FullName)
    $files+=@(Get-ChildItem (Join-Path $script:QualityRoot 'apps/mobile_flutter/test_driver') -File -Recurse | Select-Object -ExpandProperty FullName)
    $files+=@(Get-ChildItem (Join-Path $script:QualityRoot 'apps/api/src/main') -File -Recurse | Select-Object -ExpandProperty FullName)
    $files+=@((Join-Path $script:QualityRoot 'apps/api/pom.xml'),(Join-Path $script:QualityRoot 'apps/api/Dockerfile'))
    Save-Json (Join-Path $out 'input-hashes.json') @($files|ForEach-Object {@{path=$_.Substring($script:QualityRoot.Length+1);sha256=(Get-FileHash -LiteralPath $_).Hash}})
    if ($Metric -eq 'M1') {
        if (-not $Edge) {
            $Edge=@('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe','C:/Program Files/Microsoft/Edge/Application/msedge.exe')|Where-Object {Test-Path -LiteralPath $_}|Select-Object -First 1
        }
        if (-not $Edge) {throw 'M1 requires Microsoft Edge'}
        $browserVersion=(Get-Item -LiteralPath $Edge).VersionInfo.ProductVersion
        if (-not $EdgeDriver) {$EdgeDriver=Join-Path $PSScriptRoot ".tools/edgedriver/$browserVersion/msedgedriver.exe"}
        if ([IO.Path]::GetFileName($Edge) -ine 'msedge.exe' -or [IO.Path]::GetFileName($EdgeDriver) -ine 'msedgedriver.exe') {throw 'M1 accepts only Microsoft Edge and EdgeDriver executables'}
        $signature=Get-AuthenticodeSignature -LiteralPath $EdgeDriver
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {throw 'EdgeDriver Microsoft signature not verified'}
        $driverVersion=Invoke-Tool $EdgeDriver @('--version') -Log (Join-Path $out 'edgedriver-version.log');Assert-Tool $driverVersion 'EdgeDriver version'
        $parsed=[regex]::Match($driverVersion.output,'\d+\.\d+\.\d+\.\d+').Value
        if (-not (Test-EdgeVersionCompatibility $browserVersion $parsed)) {throw 'Microsoft Edge and EdgeDriver first three version components must match'}
        $flutter=Invoke-Tool flutter @('--version') -Log (Join-Path $out 'flutter-version.log');Assert-Tool $flutter 'Flutter version'
        if ($flutter.output -notmatch 'Flutter 3\.41\.9 ') {throw 'Flutter 3.41.9 required'}
        $context.versions.edge=$browserVersion;$context.versions.edgedriver=$parsed;$context.versions.flutter=$flutter.output.Trim()
        Save-Json (Join-Path $out 'edge-tooling.json') @{browser=$Edge;driver=$EdgeDriver;browser_version=$browserVersion;driver_version=$parsed;driver_signature=[string]$signature.Status;driver_sha256=(Get-FileHash $EdgeDriver).Hash}
    }
    $context.private=Join-Path ([IO.Path]::GetTempPath()) $project
    [IO.Directory]::CreateDirectory($context.private)|Out-Null
    $acl=Get-Acl -LiteralPath $context.private
    $acl.SetAccessRuleProtection($false,$false)
    $rule=New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().Name,'FullControl','ContainerInherit,ObjectInherit','None','Allow')
    $acl.SetAccessRule($rule);Set-Acl -LiteralPath $context.private -AclObject $acl
    if ($Metric -eq 'M1') {Test-EdgeWebDriver $context $Edge $EdgeDriver}
    Start-QualityEnvironment $context
    Save-Json (Join-Path $out 'environment.json') @{versions=$context.versions;images=$context.images}
    switch ($Metric) {
        M1 { Invoke-M1 $context $Edge $EdgeDriver }
        M2 { Invoke-M2 $context }
        M3 { Invoke-M3 $context }
        M4 { Invoke-M4 $context }
        M5 { Invoke-M5 $context }
    }
} catch {
    $errorOccurred=$true
    foreach ($case in $context.cases) {if ($case.started_utc -and $case.status -eq 'NOT_RUN') {Complete-Case $case ERROR @{reason='Measurement interrupted; see error.json'} 2}}
    # Never serialize ErrorRecord, request bodies, headers, stack locals or command environments.
    Save-Json (Join-Path $out 'error.json') @{type=$_.Exception.GetType().Name;reason=(Protect-Text $_.Exception.Message);utc=[DateTime]::UtcNow.ToString('o')}
} finally {
    try { Stop-QualityEnvironment $context } catch {$errorOccurred=$true;Save-Json (Join-Path $out 'cleanup-error.json') @{reason=(Protect-Text $_.Exception.Message);action='Could not safely verify and stop owned services; resources and volumes preserved'}}
    if ($context.private) {
        foreach ($file in @('m1-config.json','summary.json','samples.json','driver-out.log','driver-error.log')) {
            $target=Join-Path $context.private $file
            if (Test-Path -LiteralPath $target) {Remove-Item -LiteralPath $target}
        }
    }
    Save-Json (Join-Path $out 'environment.json') @{versions=$context.versions;images=$context.images}
    Save-Metric $context
    if ($ownsLock) {$mutex.ReleaseMutex()};$mutex.Dispose()
    Write-Output "Evidence: $out"
}
& (Join-Path $PSScriptRoot 'evaluate.ps1') -InputDirectory $out -OutputFile (Join-Path $out 'assessment.json')
if ($errorOccurred -or @($context.cases|Where-Object status -eq 'ERROR').Count) {exit 2}
if (@($context.cases|Where-Object status -eq 'FAIL').Count) {exit 1}
if (@($context.cases|Where-Object status -eq 'NOT_RUN').Count) {exit 2}
