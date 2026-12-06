param([string]$InputDirectory='', [string[]]$RunDirectories=@(), [Parameter(Mandatory=$true)][string]$OutputFile)
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'metrics.ps1')
. (Join-Path $PSScriptRoot 'assessment.ps1')
$assessments=@{}
$sources=@{}
if ($InputDirectory) {$RunDirectories+= $InputDirectory}
if (-not $RunDirectories.Count) {throw 'Provide InputDirectory or explicit RunDirectories; no automatic selection of best/latest runs'}
$baseline=$null
foreach ($directory in $RunDirectories) {
    $hashPath=Join-Path $directory 'input-hashes.json'
    if (Test-Path -LiteralPath $hashPath) {
        $hashes=Get-Content -Raw -Encoding UTF8 $hashPath|ConvertFrom-Json
        $fingerprint=@($hashes|Sort-Object path|ForEach-Object {$_.path+'='+$_.sha256}) -join "`n"
        if ($null -eq $baseline) {$baseline=$fingerprint}
        elseif ($baseline -cne $fingerprint) {throw 'Input revisions differ across selected runs; do not aggregate incompatible measurements'}
    }
}
foreach ($metric in @('M1','M2','M3','M4','M5')) {
    $record=$null
    $paths=@($RunDirectories|ForEach-Object {Join-Path $_ ($metric.ToLower()+'.json')}|Where-Object {Test-Path -LiteralPath $_})
    if ($paths.Count -gt 1) {throw "More than one selected run for $metric; select exactly one explicitly"}
    if ($paths.Count -eq 1) {
        try {$record=Get-Content -Raw -Encoding UTF8 -LiteralPath $paths[0]|ConvertFrom-Json} catch {}
        if ($record.metric -cne $metric) {$record=$null}
        $sources[$metric]=$paths[0]
    }
    $assessments[$metric]=Get-MetricAssessment $record
}
$characteristics=@{
    'Funkcionalna primernost'=$assessments.M1.decision
    'Zanesljivost'=$assessments.M2.decision
    'Varnost'=(Join-QualityDecision @($assessments.M3.decision,$assessments.M4.decision))
    'Učinkovitost delovanja'=$assessments.M5.decision
}
Save-Json $OutputFile @{schema_version=1;metrics=$assessments;characteristics=$characteristics;sources=$sources;scope='Selected operations and isolated local environment only'}
