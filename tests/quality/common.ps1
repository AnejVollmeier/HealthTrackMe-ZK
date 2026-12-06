# Shared runtime. Dot-sourcing this file never starts services or sends HTTP requests.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
$script:QualityRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$script:Utf8 = New-Object Text.UTF8Encoding($false)
$script:Secrets = New-Object 'Collections.Generic.List[string]'

function Protect-Text([string]$Text) {
    foreach ($value in ($script:Secrets | Sort-Object Length -Descending -Unique)) {
        if ($value) { $Text = $Text.Replace($value, '[REDACTED]') }
    }
    $Text = [regex]::Replace($Text, 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+', '[REDACTED_JWT]')
    # Flutter prints temporary authenticated debugger URLs; these are not report data.
    $Text = [regex]::Replace($Text, '((?:https?|ws)://(?:localhost|127\.0\.0\.1):\d+/)[A-Za-z0-9_-]+=(?=[/\s]|$)', '$1[REDACTED_DEBUG_TOKEN]')
    $Text = [regex]::Replace($Text, '(ws://(?:localhost|127\.0\.0\.1):\d+/devtools/browser/)[A-Za-z0-9_-]+', '$1[REDACTED_DEBUG_TOKEN]')
    return [regex]::Replace($Text, '(?i)(Bearer\s+)[^\s"'']+', '$1[REDACTED]')
}
function Save-Json([string]$Path, $Value) {
    $Path=[IO.Path]::GetFullPath($Path)
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, (Protect-Text ($Value | ConvertTo-Json -Depth 40)), $script:Utf8)
}
function New-Secret {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $value = [Convert]::ToBase64String($bytes)
    $script:Secrets.Add($value)
    return $value
}
function Invoke-Tool {
    param([string]$File, [string[]]$Arguments, [string]$Cwd=$script:QualityRoot,
          [int]$Timeout=60, [string]$Log='', [hashtable]$Environment=@{})
    $start = [DateTime]::UtcNow.ToString('o')
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $resolved = (Get-Command $File -ErrorAction Stop).Source
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.WorkingDirectory=$Cwd; $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
    # All arguments are literal, quoted. Reject cmd expansion/metacharacters for batch launchers.
    $quoted = @($Arguments | ForEach-Object {
        if ($_ -match '["\r\n]') { throw 'Unsupported command argument' }
        '"' + $_ + '"'
    }) -join ' '
    if ($resolved -match '\.(cmd|bat)$') {
        if (($resolved + $quoted) -match '[%!?&|<>^]') { throw 'Unsafe batch command argument' }
        $info.FileName=$env:ComSpec
        $info.Arguments='/d /s /c ""' + $resolved + '" ' + $quoted + '"'
    } else { $info.FileName=$resolved; $info.Arguments=$quoted }
    foreach ($key in $Environment.Keys) { $info.EnvironmentVariables[$key]=[string]$Environment[$key] }
    $p = New-Object Diagnostics.Process
    $p.StartInfo=$info
    try {
        [void]$p.Start()
        $stdout=$p.StandardOutput.ReadToEndAsync(); $stderr=$p.StandardError.ReadToEndAsync()
        $expired=-not $p.WaitForExit($Timeout*1000)
        if ($expired) {
            & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null
            [void]$p.WaitForExit(5000)
        }
        $complete=$stdout.Wait(2000) -and $stderr.Wait(2000)
        $code=124
        if (-not $expired -and $p.HasExited) { $code=$p.ExitCode }
        $output='Output capture incomplete'
        if ($complete) { $output=Protect-Text ($stdout.Result + "`n" + $stderr.Result) }
        $result=[pscustomobject]@{exit_code=$code; output=$output; timeout=$expired; output_complete=$complete; started_utc=$start; ended_utc=[DateTime]::UtcNow.ToString('o'); elapsed_s=$timer.Elapsed.TotalSeconds}
        if ($Log) {
            [IO.File]::WriteAllText($Log,$output,$script:Utf8)
            Save-Json "$Log.json" $result
        }
        return $result
    } finally { $p.Dispose() }
}
function Assert-Tool($Result, [string]$Label) {
    if ($Result.exit_code -ne 0 -or -not $Result.output_complete) { throw "$Label failed; see sanitized command log" }
}
function Invoke-Compose($Context, [string[]]$Arguments, [int]$Timeout=60, [string]$Log='') {
    Invoke-Tool docker (@('compose','--project-name',$Context.project,'--file',(Join-Path $PSScriptRoot 'compose.yml'))+$Arguments) -Timeout $Timeout -Log $Log -Environment $Context.env
}
function Read-Inspect([string]$Kind,[string]$Id) {
    $r=Invoke-Tool docker @($Kind,'inspect',$Id)
    Assert-Tool $r 'Docker inspect'
    return @($r.output | ConvertFrom-Json)[0]
}
function Assert-Isolated($Context) {
    if (-not $Context.db -or -not $Context.api -or $Context.project -notmatch '^htmzk8-[a-f0-9]{12}$') { throw 'Missing runtime ownership proof' }
    $db=Read-Inspect container $Context.db; $api=Read-Inspect container $Context.api
    foreach ($item in @($db,$api)) {
        if ($item.Config.Labels.'com.docker.compose.project' -ne $Context.project) { throw 'Container project mismatch' }
        if (@($item.NetworkSettings.Networks.PSObject.Properties).Count -ne 1 -or
            -not $item.NetworkSettings.Networks.PSObject.Properties[$Context.network]) { throw 'Unexpected container network' }
    }
    $volume=@($db.Mounts | Where-Object Type -eq 'volume')
    if ($volume.Count -ne 1 -or $volume[0].Name -ne ($Context.project+'_pg_data') -or $volume[0].Destination -ne '/var/lib/postgresql/data') { throw 'Unexpected database volume' }
    if (@($api.Mounts).Count -ne 0 -or @($db.Mounts).Count -ne 2) {throw 'Unexpected application/database mounts'}
    $initializer=@($db.Mounts|Where-Object {$_.Type -eq 'bind' -and $_.Destination -eq '/docker-entrypoint-initdb.d/001-schema.sql' -and -not $_.RW})
    if ($initializer.Count -ne 1 -or @($db.HostConfig.PortBindings.PSObject.Properties).Count -ne 0) {throw 'Unexpected database exposure/initializer'}
    if ($db.Config.Env -notcontains 'POSTGRES_DB=healthtrackme_e2e' -or $db.Config.Env -notcontains 'POSTGRES_USER=healthtrackme_e2e') {throw 'Unexpected database configuration'}
    $v=Read-Inspect volume ($Context.project+'_pg_data')
    $n=Read-Inspect network $Context.network
    if ($v.Labels.'com.docker.compose.project' -ne $Context.project -or $n.Labels.'com.docker.compose.project' -ne $Context.project -or -not $n.Internal) { throw 'Volume/network ownership mismatch' }
    if (@($api.HostConfig.PortBindings.PSObject.Properties).Count -ne 0) {throw 'API must remain unpublished on its internal network'}
    if (-not $Context.gateway) {throw 'Missing gateway ownership proof'}
    $gateway=Read-Inspect container $Context.gateway
    if ($gateway.Config.Labels.'com.docker.compose.project' -ne $Context.project -or $gateway.Config.Labels.'com.docker.compose.service' -ne 'gateway') {throw 'Gateway project mismatch'}
    $accessNetwork=$Context.project+'_host_access'
    if (@($gateway.NetworkSettings.Networks.PSObject.Properties).Count -ne 2 -or -not $gateway.NetworkSettings.Networks.PSObject.Properties[$Context.network] -or -not $gateway.NetworkSettings.Networks.PSObject.Properties[$accessNetwork]) {throw 'Unexpected gateway networks'}
    $access=Read-Inspect network $accessNetwork
    if ($access.Labels.'com.docker.compose.project' -ne $Context.project -or $access.Internal) {throw 'Gateway access network mismatch'}
    $bindings=@($gateway.HostConfig.PortBindings.'8080/tcp')
    if ($bindings.Count -ne 1 -or $bindings[0].HostIp -ne '127.0.0.1' -or $bindings[0].HostPort -ne '18080') { throw 'Unexpected API binding' }
    if ($gateway.State.Running) {
        $effective=@($gateway.NetworkSettings.Ports.'8080/tcp')
        if ($effective.Count -ne 1 -or $effective[0].HostIp -ne '127.0.0.1' -or $effective[0].HostPort -ne '18080') {throw 'Gateway port configured but not effectively published'}
    }
    foreach ($setting in @('AUTH_ENABLED=true','SPRING_FLYWAY_ENABLED=false','SPRING_JPA_HIBERNATE_DDL_AUTO=validate','DATABASE_URL=jdbc:postgresql://postgres:5432/healthtrackme_e2e')) {
        if ($api.Config.Env -notcontains $setting) { throw 'Unexpected API configuration' }
    }
}
function Invoke-Sql($Context,[string]$Sql) {
    Assert-Isolated $Context
    $Sql=[regex]::Replace($Sql,'(?m)--[^\r\n]*','')
    $Sql=[regex]::Replace($Sql,'\s+',' ').Trim()
    $r=Invoke-Tool docker @('exec',$Context.db,'psql','-X','-v','ON_ERROR_STOP=1','-U','healthtrackme_e2e','-d','healthtrackme_e2e','-Atc',$Sql) -Timeout 5
    Assert-Tool $r 'Isolated SQL'
    return $r.output.Trim()
}
function Invoke-Api($Context,[string]$Method,[string]$Path,[string]$Token='', $Body=$null,[int]$Timeout=5) {
    if (-not $Context.verified -or $Path -notmatch '^/[a-zA-Z0-9/?=&_.:%-]*$') { throw 'Unverified HTTP target' }
    $handler=New-Object Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect=$false; $handler.UseProxy=$false
    $client=New-Object Net.Http.HttpClient($handler)
    $client.Timeout=[TimeSpan]::FromSeconds($Timeout)
    $req=New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::new($Method),('http://127.0.0.1:18080/api/v1'+$Path))
    $start=[DateTime]::UtcNow.ToString('o')
    $clock=[Diagnostics.Stopwatch]::StartNew()
    try {
        if ($Token) { [void]$req.Headers.TryAddWithoutValidation('Authorization',"Bearer $Token") }
        if ($null -ne $Body) { $req.Content=New-Object Net.Http.StringContent(($Body|ConvertTo-Json -Depth 20),[Text.Encoding]::UTF8,'application/json') }
        $response=$client.SendAsync($req).GetAwaiter().GetResult()
        try {
            $raw=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $data=$null; try { $data=$raw|ConvertFrom-Json } catch {}
            return [pscustomobject]@{status=[int]$response.StatusCode; json=$data; raw=$raw; started_utc=$start; elapsed_s=$clock.Elapsed.TotalSeconds; transport_error=$false}
        } finally { $response.Dispose() }
    } catch {
        $cause=$_.Exception.GetBaseException()
        $kind='http_client_error'
        if ($cause -is [Threading.Tasks.TaskCanceledException] -or $cause -is [OperationCanceledException]) {$kind='timeout'}
        elseif ($cause -is [Net.Sockets.SocketException]) {$kind='socket_'+$cause.SocketErrorCode.ToString()}
        return [pscustomobject]@{status=$null; json=$null; raw=''; started_utc=$start; elapsed_s=$clock.Elapsed.TotalSeconds; transport_error=$true;error_kind=$kind;error_type=$cause.GetType().FullName;error_message=(Protect-Text $cause.Message)}
    } finally { $req.Dispose(); $client.Dispose(); $handler.Dispose() }
}
function Assert-Response($Response,[int]$Status) {
    if ($Response.transport_error -or $Response.status -ne $Status -or $Response.json.success -ne $true) { throw "Fixture/readiness HTTP prerequisite failed (expected $Status)" }
}
function New-Account($Context,[string]$Role) {
    $email=$Context.project+'-'+$Role+'@example.com'; $password=New-Secret
    $body=@{email=$email;password=$password;firstName='Synthetic';lastName=$Role;dateOfBirth='2000-05-15';userType='PATIENT';medicalConditions=$null;allergies=$null}
    $r=Invoke-Api $Context POST '/users' -Body $body; Assert-Response $r 201
    $id=[long]$r.json.data.id
    if ($id -le 0) { throw 'Missing synthetic user ID' }
    $r=Invoke-Api $Context POST '/auth/login' -Body @{email=$email;password=$password}; Assert-Response $r 200
    $token=[string]$r.json.data.token
    if (-not $token -or $r.json.data.user.id -ne $id) { throw 'Invalid fixture login identity' }
    $script:Secrets.Add($token)
    return [pscustomobject]@{id=$id;email=$email;password=$password;token=$token}
}
function New-Medicine($Context,$Account,[string]$Name) {
    $body=@{name=$Name;dosage='synthetic dose';frequency='Once daily';reason=$Name;startDate=$null;endDate=$null;sideEffects=$null;reminderTimes='08:00'}
    $r=Invoke-Api $Context POST "/medicines/users/$($Account.id)" $Account.token $body
    Assert-Response $r 201
    if ([long]$r.json.data.id -le 0) { throw 'Missing medicine ID' }
    return $r.json.data
}
function Wait-Api($Context,[int]$Seconds=120) {
    $samples=New-Object 'Collections.Generic.List[object]'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
        $r=Invoke-Api $Context GET '/users'
        $classification='UNEXPECTED_HTTP_STATUS'
        if ($r.transport_error) {$classification='TRANSPORT_ERROR'}
        elseif ($r.status -eq 401) {
            $classification='INVALID_AUTH_RESPONSE'
            if ($r.json.success -eq $false -and $r.json.PSObject.Properties.Name -contains 'data' -and $null -eq $r.json.data) {$classification='READY'}
        }
        elseif ($r.status -eq 200) {$classification='AUTH_NOT_ENFORCED'}
        elseif ($r.status -ge 500) {$classification='HTTP_SERVER_ERROR'}
        $samples.Add(@{utc=$r.started_utc;elapsed_s=$r.elapsed_s;http_status=$r.status;classification=$classification;error_kind=$r.error_kind;error_type=$r.error_type;error_message=$r.error_message})
        Save-Json (Join-Path $Context.out 'readiness.json') @{url='http://127.0.0.1:18080/api/v1/users';method='GET';expected_status=401;elapsed_s=$clock.Elapsed.TotalSeconds;ready=($classification -eq 'READY');samples=$samples.ToArray()}
        if ($classification -eq 'READY') {return}
        if ($classification -in @('AUTH_NOT_ENFORCED','INVALID_AUTH_RESPONSE','UNEXPECTED_HTTP_STATUS')) {throw "API readiness failed: $classification (HTTP $($r.status)); see readiness.json"}
        Start-Sleep -Milliseconds 500
    }
    $last=$samples[$samples.Count-1]
    throw "API readiness timeout: $($last.classification), HTTP $($last.http_status), $($last.error_kind); see readiness.json"
}
function Start-QualityEnvironment($Context) {
    foreach ($port in @(18080,4444,52145)) {
        if (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) { throw "Required port $port occupied" }
    }
    $dockerVersion=Invoke-Tool docker @('version') -Log (Join-Path $Context.out 'docker-version.log')
    Assert-Tool $dockerVersion 'Docker Engine';$Context.versions.docker=$dockerVersion.output.Trim()
    $composeVersion=Invoke-Tool docker @('compose','version') -Log (Join-Path $Context.out 'compose-version.log')
    Assert-Tool $composeVersion 'Docker Compose';$Context.versions.compose=$composeVersion.output.Trim()
    $resources=Invoke-Tool docker @('info','--format','{{.NCPU}}|{{.MemTotal}}|{{.ServerVersion}}')
    Assert-Tool $resources 'Docker resources';$Context.versions.docker_resources=$resources.output.Trim()
    foreach ($argsList in @(@('ps','-aq','--filter',"label=com.docker.compose.project=$($Context.project)"),@('volume','ls','-q','--filter',"name=$($Context.project)"),@('network','ls','-q','--filter',"name=$($Context.project)"))) {
        $r=Invoke-Tool docker $argsList; Assert-Tool $r 'Resource collision check'
        if ($r.output.Trim()) { throw 'Refusing to reuse existing Docker resources' }
    }
    $schema=Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'init-schema.sql')
    $withoutComments=[regex]::Replace($schema,'(?m)--[^\r\n]*','')
    if ($withoutComments -match '(?i)(?:^|;)\s*(TRUNCATE|DELETE|INSERT|UPDATE|DROP)\b|\bDROP\s+(TABLE|DATABASE|SCHEMA)\b') { throw 'Unsafe schema initializer' }
    $Context.env=@{QUALITY_DB_PASSWORD=(New-Secret);QUALITY_JWT_SECRET=(New-Secret);QUALITY_SCHEMA=(Join-Path $PSScriptRoot 'init-schema.sql').Replace('\','/')}
    $Context.created=$true
    Assert-Tool (Invoke-Compose $Context @('up','-d','--build') 900 (Join-Path $Context.out 'compose-start.log')) 'Compose startup'
    $r=Invoke-Compose $Context @('ps','-q','postgres'); Assert-Tool $r 'Database container ID'; $Context.db=$r.output.Trim()
    $r=Invoke-Compose $Context @('ps','-q','api'); Assert-Tool $r 'API container ID'; $Context.api=$r.output.Trim()
    $r=Invoke-Compose $Context @('ps','-q','gateway'); Assert-Tool $r 'Gateway container ID'; $Context.gateway=$r.output.Trim()
    Assert-Isolated $Context
    $identity=Invoke-Sql $Context "SELECT current_database(), current_setting('server_version_num'), (SELECT count(*) FROM users), (SELECT count(*) FROM medicines), (SELECT count(*) FROM dose_logs);"
    if ($identity -notmatch '^healthtrackme_e2e\|16\d+\|0\|0\|0$') { throw 'Database must be new, PostgreSQL 16, and empty' }
    $Context.verified=$true
    Wait-Api $Context
    Save-Json (Join-Path $Context.out 'isolation.json') @{verified=$true;project=$Context.project;network=$Context.network;volume=($Context.project+'_pg_data');database=$identity;schema_sha256=(Get-FileHash (Join-Path $PSScriptRoot 'init-schema.sql')).Hash;flyway=$false;auth=$true}
    foreach ($item in @(@('postgres',$Context.db),@('api',$Context.api),@('gateway',$Context.gateway))) {
        $image=Read-Inspect container $item[1]
        $Context.images[$item[0]]=$image.Image
    }
    $r=Invoke-Tool docker @('exec',$Context.db,'postgres','--version'); Assert-Tool $r 'PostgreSQL version'; $Context.versions.postgres=$r.output.Trim()
    $r=Invoke-Tool docker @('exec',$Context.api,'java','-version'); Assert-Tool $r 'API Java version'; $Context.versions.api_java=$r.output.Trim()
}
function Save-ServiceDiagnostics($Context) {
    if ($Context.project -notmatch '^htmzk8-[a-f0-9]{12}$') {throw 'Invalid diagnostics project identity'}
    $found=Invoke-Tool docker @('ps','-aq','--filter',"label=com.docker.compose.project=$($Context.project)")
    Assert-Tool $found 'Diagnostics container discovery'
    $states=@();$failures=@()
    foreach ($id in @($found.output.Trim() -split '\s+' | Where-Object {$_})) {
        try {
            $container=Read-Inspect container $id
            $service=$container.Config.Labels.'com.docker.compose.service'
            if ($container.Config.Labels.'com.docker.compose.project' -ne $Context.project -or $service -notin @('api','postgres','gateway')) {throw 'Unexpected diagnostics container ownership'}
            $states+=@{id=$id;service=$service;running=$container.State.Running;exit_code=$container.State.ExitCode;ports=$container.NetworkSettings.Ports}
            Assert-Tool (Invoke-Tool docker @('logs','--timestamps',$id) -Timeout 30 -Log (Join-Path $Context.out ($service+'.log'))) 'Service log capture'
        } catch {$failures+=@{container_id=$id;reason=(Protect-Text $_.Exception.Message)}}
    }
    Save-Json (Join-Path $Context.out 'service-diagnostics.json') @{project=$Context.project;utc=[DateTime]::UtcNow.ToString('o');phase='BEFORE_STOP';states=$states;capture_errors=$failures}
}
function Stop-QualityEnvironment($Context) {
    if (-not $Context.created) { return }
    if ($Context.project -notmatch '^htmzk8-[a-f0-9]{12}$') {throw 'Invalid cleanup project identity'}
    # Read-only, label-verified capture even if startup never assigned container IDs.
    try {Save-ServiceDiagnostics $Context} catch {Save-Json (Join-Path $Context.out 'diagnostics-error.json') @{reason=(Protect-Text $_.Exception.Message)}}
    if (-not $Context.db -or -not $Context.api) {
        # A failed image build can precede container creation and ID discovery.
        # Check the exact project label; never assume missing IDs mean no resources.
        $existing=Invoke-Tool docker @('ps','-aq','--filter',"label=com.docker.compose.project=$($Context.project)")
        Assert-Tool $existing 'Cleanup container discovery'
        if (-not $existing.output.Trim()) {
            Save-Json (Join-Path $Context.out 'cleanup.json') @{project=$Context.project;status='NO_CONTAINERS';volumes_preserved=$true;action='No stop or delete commands needed'}
            return
        }
        throw 'Partial startup: project containers exist but full ownership proof is unavailable; resources preserved'
    }
    # IDs and compose labels must still match before cleanup. No volume removal exists here.
    Assert-Isolated $Context
    try { Assert-Tool (Invoke-Compose $Context @('logs','--no-color') 30 (Join-Path $Context.out 'services.log')) 'Collect logs' }
    finally { Assert-Tool (Invoke-Compose $Context @('stop') 60 (Join-Path $Context.out 'compose-stop.log')) 'Stop owned project' }
}
function New-Case([string]$Id,[string]$Group='') {
    return [pscustomobject]@{id=$Id;group=$Group;status='NOT_RUN';exit_code=$null;started_utc=$null;ended_utc=$null;details=$null}
}
function Complete-Case($Case,[string]$Status,$Details,[int]$ExitCode=0) {
    $Case.status=$Status; $Case.details=$Details; $Case.exit_code=$ExitCode; $Case.ended_utc=[DateTime]::UtcNow.ToString('o')
}
function Save-Metric($Context) {
    Save-Json (Join-Path $Context.out ($Context.metric.ToLower()+'.json')) @{schema_version=1;metric=$Context.metric;run_id=$Context.project;started_utc=$Context.started;ended_utc=[DateTime]::UtcNow.ToString('o');cases=@($Context.cases);criteria=$Context.criteria;runtime_verified=$Context.verified}
}
