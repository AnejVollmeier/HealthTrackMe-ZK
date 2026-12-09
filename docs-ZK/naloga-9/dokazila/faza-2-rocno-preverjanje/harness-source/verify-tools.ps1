param([string]$RunName = ('faza-2-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$evidence = $PSScriptRoot
$repo = (Resolve-Path (Join-Path $evidence '../../..')).Path
$api = Join-Path $repo 'apps/api'
$cache = Join-Path $evidence '_tools'
$run = Join-Path $evidence $RunName
if (Test-Path -LiteralPath $run) { throw "Run already exists: $run" }
New-Item -ItemType Directory -Force $cache | Out-Null
New-Item -ItemType Directory $run | Out-Null
Set-Content -LiteralPath (Join-Path $cache '.gitignore') -Value "*`n!.gitignore"
Set-Content -LiteralPath (Join-Path $evidence 'current-run.txt') -Value $RunName
$commands = New-Object System.Collections.Generic.List[object]
function Invoke-Recorded {
    param([string]$Name, [string]$Program, [string[]]$Arguments, [string[]]$InputLines = @(), [int[]]$Allowed = @(0))
    $stdout = Join-Path $run ($Name + '.txt')
    $stderr = Join-Path $run ($Name + '-stderr.txt')
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue' # Windows PowerShell wraps native stderr as ErrorRecord.
    if ($InputLines.Count -gt 0) { $InputLines | & $Program @Arguments > $stdout 2> $stderr }
    else { & $Program @Arguments > $stdout 2> $stderr }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $previous
    $commands.Add([pscustomobject]@{name=$Name;program=$Program;arguments=$Arguments;cwd=(Get-Location).Path;exit=$code;stdinLines=$InputLines.Count})
    $commands | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 (Join-Path $run 'commands.json')
    if ($code -notin $Allowed) { throw "$Name failed (exit $code); see $stdout and $stderr" }
}
function Export-Ckjm {
    param([string]$XmlName, [string]$Prefix, [string]$InventoryName)
    [xml]$xml = Get-Content -LiteralPath (Join-Path $run $XmlName) -Raw
    $inventory = @(Import-Csv (Join-Path $run $InventoryName))
    $methodIndex = @{}
    foreach ($row in $inventory) {
        $key = $row.class + [char]0 + $row.ckjm_signature
        if (!$methodIndex.ContainsKey($key)) { $methodIndex[$key] = New-Object System.Collections.Generic.List[object] }
        $methodIndex[$key].Add($row)
    }
    $classRows = @($xml.ckjm.class | Sort-Object name | ForEach-Object {
        [pscustomobject]@{class=$_.name;wmc=[int]$_.wmc;cbo=[int]$_.cbo;dit=[int]$_.dit;rfc=[int]$_.rfc;noc=[int]$_.noc;ckjm_bytecode_loc=[int]$_.loc}
    })
    $methodRows = @($xml.ckjm.class | Sort-Object name | ForEach-Object {
        $className = $_.name
        foreach ($method in $_.cc.method) {
            $key = $className + [char]0 + $method.name
            $matches = @()
            if ($methodIndex.ContainsKey($key)) { $matches = @($methodIndex[$key].ToArray()) }
            [pscustomobject]@{class=$className;signature=$method.name;cc=[int]$method.InnerText;
                source_file=if($matches.Count -eq 1){$matches[0].source_file}else{''};
                descriptor=if($matches.Count -eq 1){$matches[0].descriptor}else{''};
                synthetic=if($matches.Count -eq 1){$matches[0].synthetic}else{''};
                bridge=if($matches.Count -eq 1){$matches[0].bridge}else{''};
                first_line=if($matches.Count -eq 1){$matches[0].first_line}else{''};
                last_line=if($matches.Count -eq 1){$matches[0].last_line}else{''};mapping_matches=$matches.Count}
        }
    })
    $classRows | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $run ($Prefix + '-classes.csv'))
    $classRows | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $run ($Prefix + '-classes.json'))
    $methodRows | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $run ($Prefix + '-methods.csv'))
    $methodRows | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $run ($Prefix + '-methods.json'))
}
Push-Location $repo
$oldMavenHome = $env:MAVEN_USER_HOME
$oldJavaOptions = $env:JAVA_TOOL_OPTIONS
try {
    $snapshot = Join-Path $run 'harness-source'
    New-Item -ItemType Directory $snapshot | Out-Null
    Get-ChildItem $evidence -File | Where-Object Extension -in @('.ps1','.java','.yml') | Copy-Item -Destination $snapshot
    Copy-Item (Join-Path $evidence 'fixtures') $snapshot -Recurse
    git rev-parse HEAD | Set-Content (Join-Path $run 'revision.txt')
    git status --porcelain | Set-Content (Join-Path $run 'git-status-before.txt')
    $sourceFiles = @(Get-ChildItem (Join-Path $api 'src/main/kotlin') -Recurse -Filter '*.kt' | Sort-Object FullName)
    $sourceFiles | ForEach-Object { [pscustomobject]@{file=$_.FullName.Substring($repo.Length+1).Replace('\','/');sha256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash} } |
        Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $run 'source-manifest.csv')
    Copy-Item (Join-Path $api 'pom.xml') (Join-Path $run 'api-pom.xml')
    Copy-Item (Join-Path $api '.mvn/wrapper/maven-wrapper.properties') (Join-Path $run 'maven-wrapper.properties')
    Copy-Item (Join-Path $evidence 'detekt-export.yml') $run
    Invoke-Recorded 'java-version' 'java' @('-version')
    $downloads = @(
        @('ckjm_ext-2.11.jar','gr/spinellis/ckjm/ckjm_ext/2.11/ckjm_ext-2.11.jar'),
        @('ckjm_ext-2.11-sources.jar','gr/spinellis/ckjm/ckjm_ext/2.11/ckjm_ext-2.11-sources.jar'),
        @('bcel-6.14.1.jar','org/apache/bcel/bcel/6.14.1/bcel-6.14.1.jar'),
        @('commons-lang3-3.20.0.jar','org/apache/commons/commons-lang3/3.20.0/commons-lang3-3.20.0.jar'),
        @('commons-io-2.21.0.jar','commons-io/commons-io/2.21.0/commons-io-2.21.0.jar'),
        @('commons-math3-3.6.1.jar','org/apache/commons/commons-math3/3.6.1/commons-math3-3.6.1.jar'),
        @('detekt-cli-1.23.8-all.jar','io/gitlab/arturbosch/detekt/detekt-cli/1.23.8/detekt-cli-1.23.8-all.jar'),
        @('detekt-metrics-1.23.8-sources.jar','io/gitlab/arturbosch/detekt/detekt-metrics/1.23.8/detekt-metrics-1.23.8-sources.jar')
    )
    $downloads | ForEach-Object {
        $file = Join-Path $cache $_[0]
        $url = 'https://repo.maven.apache.org/maven2/' + $_[1]
        if (!(Test-Path -LiteralPath $file) -or (Get-Item -LiteralPath $file).Length -eq 0) {
            Invoke-WebRequest $url -UseBasicParsing -OutFile $file
        }
        [pscustomobject]@{file=$_[0];url=$url;bytes=(Get-Item -LiteralPath $file).Length;sha256=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash}
    } | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $run 'tools-manifest.csv')
    # Save the published POM: unlike repository HEAD, this artifact omits runtime deps.
    Invoke-WebRequest 'https://repo.maven.apache.org/maven2/gr/spinellis/ckjm/ckjm_ext/2.11/ckjm_ext-2.11.pom' -UseBasicParsing -OutFile (Join-Path $run 'ckjm_ext-2.11.pom')
    $env:MAVEN_USER_HOME = Join-Path $cache 'maven-home'
    $env:JAVA_TOOL_OPTIONS = '-Dmaven.user.home=' + $env:MAVEN_USER_HOME
    $mavenArgs = @('-B','-ntp',('-Dmaven.repo.local=' + (Join-Path $cache 'm2-repository')))
    # Preserve prior build artifacts instead of deleting evidence or accepting stale classes.
    $target = [System.IO.Path]::GetFullPath((Join-Path $api 'target'))
    $backup = [System.IO.Path]::GetFullPath((Join-Path $cache ('previous-api-targets/' + $RunName)))
    if (!$target.StartsWith($repo + [System.IO.Path]::DirectorySeparatorChar) -or
        !$backup.StartsWith($cache + [System.IO.Path]::DirectorySeparatorChar)) { throw 'Target preservation path outside workspace/cache.' }
    if (Test-Path -LiteralPath $target) {
        if ((Get-Item -LiteralPath $target).Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw 'Refusing to move a linked build directory.' }
        if (Test-Path -LiteralPath $backup) { throw 'Build backup already exists.' }
        New-Item -ItemType Directory -Force (Split-Path $backup -Parent) | Out-Null
        Move-Item -LiteralPath $target -Destination $backup
    }
    [pscustomobject]@{target=$target;preserved_previous_target=$backup;fresh_build=$true} |
        ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $run 'build-isolation.json')
    Push-Location $api
    try {
        Invoke-Recorded 'maven-version' '.\mvnw.cmd' ($mavenArgs + @('--version'))
        Invoke-Recorded 'maven-compile' '.\mvnw.cmd' ($mavenArgs + @('-DskipTests','compile'))
        Invoke-Recorded 'maven-classpath' '.\mvnw.cmd' ($mavenArgs + @('dependency:build-classpath','-Dmdep.includeScope=compile',('-Dmdep.outputFile=' + (Join-Path $run 'api-classpath.txt'))))
    } finally { Pop-Location }
    $env:JAVA_TOOL_OPTIONS = $oldJavaOptions
    $detekt = Join-Path $cache 'detekt-cli-1.23.8-all.jar'
    $ckJars = ($downloads | Where-Object { $_[0] -notlike '*sources*' -and $_[0] -notlike 'detekt*' } | ForEach-Object { Join-Path $cache $_[0] }) -join ';'
    $classesRoot = Join-Path $api 'target/classes'
    $classFiles = @(Get-ChildItem (Join-Path $classesRoot 'com/healthwithme/api') -Recurse -Filter '*.class' | Sort-Object FullName | ForEach-Object FullName)
    $classFiles | Set-Content (Join-Path $run 'ckjm-input-classes.txt')
    $apiCp = (Get-Content (Join-Path $run 'api-classpath.txt') -Raw).Trim()
    $ckCp = $ckJars + ';' + $classesRoot + ';' + $apiCp
    Invoke-Recorded 'ckjm-classes' 'java' @('-cp',$ckCp,'gr.spinellis.ckjm.MetricsFilter','-x') $classFiles
    Copy-Item (Join-Path $run 'ckjm-classes.txt') (Join-Path $run 'ckjm-classes.xml')
    Invoke-Recorded 'detekt-version' 'java' @('-jar',$detekt,'--version')
    Invoke-Recorded 'detekt-help' 'java' @('-jar',$detekt,'--help')
    $sourceRoot = Join-Path $api 'src/main/kotlin'
    $config = Join-Path $evidence 'detekt-export.yml'
    Invoke-Recorded 'detekt-cli' 'java' @('-jar',$detekt,'--input',$sourceRoot,'--config',$config,'--language-version','2.1','--report',('xml:'+(Join-Path $run 'detekt-cli.xml')),'--report',('html:'+(Join-Path $run 'detekt-cli.html')))
    $adapterDir = Join-Path $cache 'adapters'
    New-Item -ItemType Directory -Force $adapterDir | Out-Null
    Invoke-Recorded 'compile-detekt-adapter' 'javac' @('-cp',$detekt,'-d',$adapterDir,(Join-Path $evidence 'DetektExport.java'))
    Invoke-Recorded 'compile-bytecode-adapter' 'javac' @('-cp',(Join-Path $cache 'bcel-6.14.1.jar'),'-d',$adapterDir,(Join-Path $evidence 'BytecodeInventory.java'))
    Invoke-Recorded 'detekt-export' 'java' @('-cp',($adapterDir+';'+$detekt),'DetektExport',$sourceRoot,(Join-Path $run 'detekt-methods.csv'),(Join-Path $run 'source-declarations.csv'),(Join-Path $run 'detekt-files.csv'))
    Invoke-Recorded 'bytecode-export' 'java' @('-cp',($adapterDir+';'+$ckJars),'BytecodeInventory',(Join-Path $classesRoot 'com/healthwithme/api'),(Join-Path $run 'bytecode-classes.csv'),(Join-Path $run 'bytecode-methods.csv'))
    Export-Ckjm 'ckjm-classes.xml' 'ckjm' 'bytecode-methods.csv'
    # Raw output above is diagnostic. Exclude compiler helper classes and copied inline
    # library implementations from the separate application-target run, without altering methods.
    $productionNames = @($sourceFiles | ForEach-Object Name)
    $scope = @(Import-Csv (Join-Path $run 'bytecode-classes.csv') | ForEach-Object {
        $reason = if ($_.synthetic -eq 'true') {'compiler_synthetic_class'} elseif ($_.source_file -notin $productionNames) {'nonproduction_sourcefile_inline_copy'} else {'application_source_class'}
        [pscustomobject]@{class=$_.class;source_file=$_.source_file;included=($reason -eq 'application_source_class');reason=$reason}
    })
    $scope | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $run 'class-input-scope.csv')
    $ownInputs = @($scope | Where-Object included -eq $true | ForEach-Object { Join-Path $classesRoot ($_.class.Replace('.','/') + '.class') })
    $ownInputs | Set-Content (Join-Path $run 'ckjm-own-input-classes.txt')
    Invoke-Recorded 'ckjm-own-classes' 'java' @('-cp',$ckCp,'gr.spinellis.ckjm.MetricsFilter','-x') $ownInputs
    Copy-Item (Join-Path $run 'ckjm-own-classes.txt') (Join-Path $run 'ckjm-own-classes.xml')
    Export-Ckjm 'ckjm-own-classes.xml' 'ckjm-own' 'bytecode-methods.csv'
    Import-Csv (Join-Path $run 'detekt-methods.csv') | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $run 'detekt-methods.json')
    Import-Csv (Join-Path $run 'detekt-files.csv') | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $run 'detekt-files.json')
    $compilerJars = @(Get-ChildItem (Join-Path $cache 'm2-repository') -Recurse -Filter '*.jar' | Where-Object {
        $_.Name -match '^(kotlin-compiler-2.1.21|kotlin-stdlib-2.1.21|kotlin-reflect-|kotlin-script-runtime-|trove4j-|kotlinx-coroutines-core-jvm-|annotations-)'
    } | ForEach-Object FullName)
    $compilerJars | Set-Content (Join-Path $run 'fixture-compiler-classpath.txt')
    $fixtureRoot = Join-Path $evidence 'fixtures'
    $fixtureClasses = Join-Path $run 'fixture-classes' # Never mixed with API inputs.
    $compilerCp = $compilerJars -join ';'
    Invoke-Recorded 'fixture-compile' 'java' (@('-cp',$compilerCp,'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler','-no-stdlib','-no-reflect','-classpath',$compilerCp,'-language-version','2.1','-jvm-target','23','-d',$fixtureClasses) + @(Get-ChildItem $fixtureRoot -Filter '*.kt' | ForEach-Object FullName))
    $fixtureInputs = @(Get-ChildItem $fixtureClasses -Recurse -Filter '*.class' | Sort-Object FullName | ForEach-Object FullName)
    Invoke-Recorded 'ckjm-fixture' 'java' @('-cp',($ckJars+';'+$fixtureClasses+';'+$compilerCp),'gr.spinellis.ckjm.MetricsFilter','-x') $fixtureInputs
    Copy-Item (Join-Path $run 'ckjm-fixture.txt') (Join-Path $run 'ckjm-fixture.xml')
    Invoke-Recorded 'fixture-bytecode-export' 'java' @('-cp',($adapterDir+';'+$ckJars),'BytecodeInventory',$fixtureClasses,(Join-Path $run 'fixture-bytecode-classes.csv'),(Join-Path $run 'fixture-bytecode-methods.csv'))
    Export-Ckjm 'ckjm-fixture.xml' 'fixture-ckjm' 'fixture-bytecode-methods.csv'
    Invoke-Recorded 'detekt-fixture-cli' 'java' @('-jar',$detekt,'--input',$fixtureRoot,'--config',$config,'--report',('xml:'+(Join-Path $run 'detekt-fixture.xml')))
    Invoke-Recorded 'detekt-fixture-export' 'java' @('-cp',($adapterDir+';'+$detekt),'DetektExport',$fixtureRoot,(Join-Path $run 'detekt-fixture-methods.csv'),(Join-Path $run 'fixture-declarations.csv'),(Join-Path $run 'detekt-fixture-files.csv'))
    Invoke-Recorded 'fixture-javap' 'javap' @('-p','-c','-l','-classpath',$fixtureClasses,'metricsprobe.Base','metricsprobe.Worker','metricsprobe.Caller','metricsprobe.Payload','metricsprobe.MetricProbeKt')
    & (Join-Path $evidence 'validate-results.ps1') -RunDirectory $run
    git diff --exit-code -- apps/api/src docs-ZK/naloga-7 docs-ZK/naloga-8 > (Join-Path $run 'protected-files-diff.txt')
    if ($LASTEXITCODE -ne 0) { throw 'Protected tracked files differ from HEAD; review before claiming unchanged.' }
    git status --porcelain | Set-Content (Join-Path $run 'git-status-after.txt')
    Write-Output "Completed technical verification: $run"
} finally {
    $env:MAVEN_USER_HOME = $oldMavenHome
    $env:JAVA_TOOL_OPTIONS = $oldJavaOptions
    Pop-Location
}
