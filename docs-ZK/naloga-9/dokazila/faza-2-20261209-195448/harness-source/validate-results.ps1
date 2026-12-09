param([Parameter(Mandatory=$true)][string]$RunDirectory)
$ErrorActionPreference = 'Stop'
$checks = New-Object System.Collections.Generic.List[object]
function Check([string]$Name, $Expected, $Actual) {
    $passed = [string]$Expected -ceq [string]$Actual
    $checks.Add([pscustomobject]@{test=$Name;expected=$Expected;actual=$Actual;passed=$passed})
}
$classes = @(Import-Csv (Join-Path $RunDirectory 'ckjm-classes.csv'))
$methods = @(Import-Csv (Join-Path $RunDirectory 'ckjm-methods.csv'))
$metadata = @(Import-Csv (Join-Path $RunDirectory 'bytecode-classes.csv'))
$methodMetadata = @(Import-Csv (Join-Path $RunDirectory 'bytecode-methods.csv'))
$source = @(Import-Csv (Join-Path $RunDirectory 'source-manifest.csv'))
$functions = @(Import-Csv (Join-Path $RunDirectory 'detekt-methods.csv'))
$sizes = @(Import-Csv (Join-Path $RunDirectory 'detekt-files.csv'))
$fixtures = @(Import-Csv (Join-Path $RunDirectory 'fixture-ckjm-classes.csv'))
$fixtureFunctions = @(Import-Csv (Join-Path $RunDirectory 'detekt-fixture-methods.csv'))
$fixtureSizes = @(Import-Csv (Join-Path $RunDirectory 'detekt-fixture-files.csv'))
[xml]$stock = Get-Content (Join-Path $RunDirectory 'detekt-cli.xml') -Raw
[xml]$fixtureStock = Get-Content (Join-Path $RunDirectory 'detekt-fixture.xml') -Raw
$stockRows = @($stock.checkstyle.file.error | Where-Object source -eq 'detekt.CyclomaticComplexMethod')
$fixtureStockRows = @($fixtureStock.checkstyle.file.error | Where-Object source -eq 'detekt.CyclomaticComplexMethod')
Check 'All source files exported by detekt adapter' $source.Count $sizes.Count
Check 'All input JVM classes exported by CKJM' $metadata.Count $classes.Count
Check 'All input JVM methods exported by CKJM' $methodMetadata.Count $methods.Count
Check 'All bytecode class versions are JVM 23 (major 67)' 0 @($metadata | Where-Object major -ne '67').Count
Check 'All CKJM signatures map uniquely to JVM metadata' 0 @($methods | Where-Object mapping_matches -ne '1').Count
Check 'WMC equals the JVM declared-method count for every class' 0 @($classes | Where-Object { $row=$_; [int]$row.wmc -ne [int]($metadata | Where-Object class -eq $row.class).method_count }).Count
$scope = @(Import-Csv (Join-Path $RunDirectory 'class-input-scope.csv'))
$ownClasses = @(Import-Csv (Join-Path $RunDirectory 'ckjm-own-classes.csv'))
$ownScope = @($scope | Where-Object included -eq 'True')
$unknownSourceFiles = @($ownScope | Where-Object { $row=$_; @($source | Where-Object { (Split-Path $_.file -Leaf) -eq $row.source_file }).Count -ne 1 })
Check 'Every included application JVM class has a unique production source file' 0 $unknownSourceFiles.Count
Check 'Every raw class has an explicit scope decision' $metadata.Count $scope.Count
Check 'Application-only CKJM run contains exactly the selected classes' $ownScope.Count $ownClasses.Count
Check 'Application-only run excludes all generated-class targets' 0 @($ownClasses | Where-Object class -notin $ownScope.class).Count
$missingSourceFiles = @($source | Where-Object { (Split-Path $_.file -Leaf) -notin $metadata.source_file })
Check 'Every production Kotlin file is represented in JVM output' 0 $missingSourceFiles.Count
Check 'Every production Kotlin file is represented in application-only JVM targets' 0 @($source | Where-Object { (Split-Path $_.file -Leaf) -notin $ownScope.source_file }).Count
$html = Get-Content (Join-Path $RunDirectory 'detekt-cli.html') -Raw
foreach ($metric in @(@('loc','lines of code'),@('sloc','source lines of code'),@('lloc','logical lines of code'))) {
    $pattern = '<li>([\d,]+) ' + [regex]::Escape($metric[1]) + ' \(' + $metric[0] + '\)</li>'
    $match = [regex]::Match($html,$pattern)
    if (!$match.Success) { throw ('Cannot find HTML metric ' + $metric[0]) }
    $expected = [int]$match.Groups[1].Value.Replace(',','')
    Check ('Official ' + $metric[0] + ': adapter sum equals stock CLI total') $expected (($sizes | Measure-Object -Property $metric[0] -Sum).Sum)
}
$mismatch = 0
foreach ($file in $stock.checkstyle.file) {
    foreach ($error in @($file.error | Where-Object source -eq 'detekt.CyclomaticComplexMethod')) {
        $relative = ($file.name -split '/src/main/kotlin/')[1]
        $matches = @($functions | Where-Object { $_.file -eq $relative -and $_.line -eq $error.line })
        # Kotlin annotations may make Entity.atName's line differ from getTextOffset;
        # therefore match by method name and source file when necessary.
        $nameMatch = [regex]::Match($error.message, '^The function (.+?) appears')
        $value = [regex]::Match($error.message, '\(complexity: (\d+)\)').Groups[1].Value
        $matches = @($functions | Where-Object { $_.file -eq $relative -and $_.name -eq $nameMatch.Groups[1].Value -and $_.detekt_mcc -eq $value })
        if ($matches.Count -eq 0) { $mismatch++ }
    }
}
Check 'All stock CLI MCC findings have a matching official API value' 0 $mismatch
foreach ($expected in @(@('MedicineService','getMedicineById',1),@('ExportUtil','exportHealthEntriesToCsv',6),@('ExportUtil','exportSportActivitiesToCsv',7))) {
    $actual = @($functions | Where-Object { $_.owner -eq $expected[0] -and $_.name -eq $expected[1] })
    Check ('Manual source review: ' + $expected[0] + '.' + $expected[1]) $expected[2] $actual[0].detekt_mcc
}
foreach ($expected in @(
    @('metricsprobe.Base',2,1,1,3),
    @('metricsprobe.Worker',2,2,2,4),
    @('metricsprobe.Caller',2,2,1,5),
    @('metricsprobe.Payload',8,1,1,11)
)) {
    $actual = @($fixtures | Where-Object class -eq $expected[0])
    Check ($expected[0] + ': row count') 1 $actual.Count
    for ($i=0; $i -lt 4; $i++) {
        $metric = @('wmc','cbo','dit','rfc')[$i]
        Check ($expected[0] + ': ' + $metric) $expected[$i+1] $actual[0].$metric
    }
}
foreach ($expected in @(@('ping',1),@('choose',2),@('call',1),@('ext',2),@('scoped',3),@('nested',3),@('inner',2),@('branch',0),@('lambda',2),@('linear',1))) {
    $actual = @($fixtureFunctions | Where-Object name -eq $expected[0])
    Check ('Fixture detekt ' + $expected[0]) $expected[1] $actual[0].detekt_mcc
}
Check 'Fixture anonymous method flagged unsupported (raw zero is not valid CC)' 'anonymous_object_not_supported_by_detekt' ($fixtureFunctions | Where-Object name -eq 'branch').status
Check 'Stock rule omits the local inner function' 0 @($fixtureStockRows | Where-Object message -match '^The function inner appears').Count
Check 'Stock rule omits anonymous-object branch function' 0 @($fixtureStockRows | Where-Object message -match '^The function branch appears').Count
$small = @($fixtureSizes | Where-Object file -eq 'SizeProbe.kt')[0]
Check 'SizeProbe physical LOC includes final empty line' 5 $small.loc
Check 'SizeProbe SLOC excludes blank/comment lines, includes package' 2 $small.sloc
Check 'SizeProbe LLOC excludes package/comment' 1 $small.lloc
# Rehash inputs: neither compilation nor adapters may alter production sources.
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
Check 'Production source hashes unchanged during verification' 0 @($source | Where-Object { $_.sha256 -ne (Get-FileHash (Join-Path $repo $_.file) -Algorithm SHA256).Hash }).Count
$summary = [ordered]@{
    source_files=$source.Count; jvm_classes=$classes.Count; jvm_methods=$methods.Count;
    application_jvm_classes=$ownClasses.Count; excluded_generated_classes=$scope.Count-$ownScope.Count;
    named_source_functions=$functions.Count; stock_cli_function_rows=$stockRows.Count;
    implemented_named_functions=@($functions | Where-Object has_body -eq 'true').Count;
    valid_detekt_function_values=@($functions | Where-Object status -eq 'measured').Count;
    declaration_only=@($functions | Where-Object status -eq 'declaration_only').Count;
    unsupported_anonymous_methods=@($functions | Where-Object status -eq 'anonymous_object_not_supported_by_detekt').Count;
    source_accessor_declarations=@(Import-Csv (Join-Path $RunDirectory 'source-declarations.csv') | Where-Object kind -eq 'accessor').Count;
    synthetic_jvm_methods=@($methodMetadata | Where-Object synthetic -eq 'true').Count;
    loc=($sizes | Measure-Object loc -Sum).Sum;sloc=($sizes | Measure-Object sloc -Sum).Sum;lloc=($sizes | Measure-Object lloc -Sum).Sum;
    all_checks_passed=@($checks | Where-Object passed -eq $false).Count -eq 0;
    final_assessment_performed=$false
}
$checks | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $RunDirectory 'validation.json')
$summary | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $RunDirectory 'compatibility-summary.json')
$failed = @($checks | Where-Object passed -eq $false)
if ($failed.Count -gt 0) { $failed | Format-Table | Out-String | Write-Output; throw 'Verification checks failed; inspect validation.json' }
Write-Output ($checks.Count.ToString() + ' technical checks passed.')
