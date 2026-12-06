# Pure evaluation functions: no Docker/HTTP/file mutations.
function Get-StatusDecision($Cases) {
    if (@($Cases|Where-Object status -eq 'FAIL').Count) {return 'Neustrezno'}
    if (@($Cases).Count -eq 0 -or @($Cases|Where-Object status -ne 'PASS').Count) {return 'Ni mogoče oceniti'}
    return 'Ustrezno'
}
function Get-MetricAssessment($Record) {
    $unknown=@{decision='Ni mogoče oceniti';values=$null}
    if ($null -eq $Record -or $Record.schema_version -ne 1 -or -not $Record.runtime_verified) {return $unknown}
    $expected=@{M1=6;M2=2;M3=32;M4=11;M5=1}
    if (-not $expected.ContainsKey([string]$Record.metric) -or @($Record.cases).Count -ne $expected[$Record.metric]) {return $unknown}
    $cases=@($Record.cases)
    if (@($cases|Where-Object {$_.status -notin @('PASS','FAIL','ERROR','NOT_RUN')}).Count) {return $unknown}
    $plan=@(Get-MetricPlan $Record.metric)
    foreach ($planned in $plan) {
        $found=@($cases|Where-Object id -eq $planned.id)
        if ($found.Count -ne 1 -or $found[0].group -cne $planned.group) {return $unknown}
    }
    $values=@{};$decision=Get-StatusDecision $cases
    $complete=(@($cases|Where-Object {$_.status -in @('ERROR','NOT_RUN')}).Count -eq 0)
    switch ($Record.metric) {
        M1 {
            $p=@($cases|Where-Object status -eq 'PASS').Count
            $values=@{P=$p;denominator=6;M1_percent=$(if ($complete) {100.0*$p/6} else {$null})}
            if ($complete -and $p -ne 6) {$decision='Neustrezno'}
        }
        M2 {
            $values=@{scenarios=@($cases|ForEach-Object {$_.details});confirmed_limit_s=120}
            if ($Record.criteria.confirmed_before_measurement -ne $true -or $Record.criteria.max_recovery_s -ne 120) {return $unknown}
            foreach ($case in $cases) {
                if ($case.status -eq 'PASS' -and ($null -eq $case.details.T_s -or $null -eq $case.details.comparison -or -not $case.details.recovered)) {return $unknown}
                if ($case.status -in @('PASS','FAIL') -and ($case.details.T_s -gt 120 -or -not $case.details.recovered -or $case.details.comparison.D_percent -ne 100 -or $case.details.comparison.duplicates -ne 0)) {$decision='Neustrezno'}
            }
        }
        M3 {
            $negative=@($cases|Where-Object group -eq 'negative');$positive=@($cases|Where-Object group -eq 'positive')
            if ($negative.Count -ne 16 -or $positive.Count -ne 16) {return $unknown}
            $z=@($negative|Where-Object status -eq 'PASS').Count
            $disclosures=@($negative|Where-Object {$_.details.disclosure -eq $true}).Count
            $values=@{Z=$z;N=16;M3_percent=$(if ($complete) {100.0*$z/16} else {$null});disclosures=$disclosures}
            if (@($positive|Where-Object status -ne 'PASS').Count -and -not @($negative|Where-Object status -eq 'FAIL').Count) {$decision='Ni mogoče oceniti'}
            if ($disclosures -gt 0) {$decision='Neustrezno'}
        }
        M4 {
            $positive=@($cases|Where-Object group -eq 'positive');$negative=@($cases|Where-Object group -eq 'negative')
            if ($positive.Count -ne 3 -or $negative.Count -ne 8) {return $unknown}
            $s=@($positive|Where-Object status -eq 'PASS').Count;$r=@($negative|Where-Object status -eq 'PASS').Count
            $values=@{S=$s;V=3;R=$r;I=8;A_plus=$(if ($complete) {100.0*$s/3} else {$null});A_minus=$(if ($complete) {100.0*$r/8} else {$null});M4_percent=$(if ($complete) {[Math]::Min(100.0*$s/3,100.0*$r/8)} else {$null})}
        }
        M5 {
            $values=$cases[0].details
            if ($complete) {
                if ($null -eq $values.p95_ms -or $null -eq $values.http_failed_rate -or $null -eq $values.checks_rate -or $values.requests -le 0) {return $unknown}
                if ($values.p95_ms -ge 1000 -or $values.http_failed_rate -ge 0.01 -or $values.checks_rate -le 0.99) {$decision='Neustrezno'}
            }
        }
    }
    return @{decision=$decision;values=$values}
}
function Join-QualityDecision([string[]]$Decisions) {
    if ($Decisions -contains 'Neustrezno') {return 'Neustrezno'}
    if ($Decisions.Count -eq 0 -or @($Decisions|Where-Object {$_ -ne 'Ustrezno'}).Count) {return 'Ni mogoče oceniti'}
    return 'Ustrezno'
}
