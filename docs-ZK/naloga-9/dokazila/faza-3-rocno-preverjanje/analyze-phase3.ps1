param(
    [string]$OutputName = ('faza-3-' + (Get-Date -Format 'yyyyMMdd-HHmmss')),
    [string]$InputName = 'faza-2-20261209-195448'
)
$ErrorActionPreference = 'Stop'
$evidence = $PSScriptRoot
$repo = (Resolve-Path (Join-Path $evidence '../../..')).Path
$inputDir = Join-Path $evidence $InputName
$outputDir = Join-Path $evidence $OutputName
if (Test-Path -LiteralPath $outputDir) { throw 'Output already exists; choose a new name.' }
New-Item -ItemType Directory -Path $outputDir | Out-Null
function Save-Table([string]$Name, [object[]]$Rows) {
    $Rows | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $outputDir ($Name + '.csv'))
    ConvertTo-Json -InputObject @($Rows) -Depth 10 | Set-Content -Encoding UTF8 (Join-Path $outputDir ($Name + '.json'))
}
function Risk($Value) {
    if ($null -eq $Value -or [int]$Value -lt 1) { return 'N/A' }
    if ([int]$Value -le 10) { return 'nizko' }
    if ([int]$Value -le 20) { return 'zmerno' }
    if ([int]$Value -le 50) { return 'visoko' }
    return 'zelo visoko'
}
function Median([object[]]$Numbers) {
    $sorted = @($Numbers | ForEach-Object { [double]$_ } | Sort-Object)
    if ($sorted.Count -eq 0) { return $null }
    if ($sorted.Count % 2 -eq 1) { return $sorted[[int][Math]::Floor($sorted.Count / 2)] }
    return ($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2
}
# Freeze the supplied rules before deriving classifications; no new measurements run.
$rules = [ordered]@{
    schema_version = 1; date = '2026-12-09'; source_run = $InputName;
    quality_characteristic = 'Zanesljivost'; interpretation = 'Posredni kazalniki strukturnega tveganja za napake; ne obnovljivost M2';
    rules_source = 'Navodilo uporabnika za FAZO 3; profesorjev PDF ni dostopen in ni bil neodvisno preverjen';
    professor_pdf = '40_ZK_MetrikeGQM objava1.pdf'; pdf_available = $false;
    mcc = @(@{min = 1; max = 10; risk = 'nizko' }, @{min = 11; max = 20; risk = 'zmerno' }, @{min = 21; max = 50; risk = 'visoko' }, @{min = 51; max = $null; risk = 'zelo visoko' });
    mcc_applicability = 'Orientacijski prenos McCabejevih meja na detekt 1.23.8; samo status measured in has_body=true';
    ck_strict_upper_bounds = @{wmc = 15; cbo = 10; rfc = 10; dit = 5 };
    ck_application = 'Le primerjava z orientacijami iz uporabnikovega prepisa strani 60; brez štiristopenjske ravni tveganja in brez potrjene ekvivalence definicij';
    equality_rule = 'Vrednost enaka zgornji meji ne izpolnjuje priporočila s strogim operatorjem <; ni nujno večja od meje';
    lcom = 'Uporabnik navaja <3; ni vključena v ta GQM in ni na novo klasificirana';
    class_sloc = 'N/A: FAZA 2 vsebuje SLOC datoteke, ne razreda. file_sloc je samo kontekst in se ne sešteva po razredih.';
    class_mcc_sum = 'Vsota samo veljavnih MCC neposredno povezanih imenovanih funkcij; ni CKJM WMC in nima svoje lestvice tveganja';
    missing = 'JSON null / CSV prazno; prikaz N/A. Surove ničle in vrednosti deklaracij brez telesa se ne razvrščajo.';
    excluded = 'Testi, Flutter, zunanje knjižnice kot merilni cilji in 14 generiranih JVM-razredov';
    timing = 'Meje podane pred tem razvrščanjem obstoječih meritev; niso bile izbrane ali spremenjene po porazdelitvi.'
}
$rules | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 (Join-Path $outputDir 'rules.json')
$protectedFiles = @(Get-ChildItem $inputDir -File -Recurse)
$protectedFiles += Get-Item (Join-Path $evidence 'TEHNICNO-PREVERJANJE.txt')
$protectedFiles += Get-ChildItem (Join-Path $repo 'docs-ZK/naloga-7') -File -Recurse
$protectedFiles += Get-ChildItem (Join-Path $repo 'docs-ZK/naloga-8') -File -Recurse
$inputHashes = @($protectedFiles | ForEach-Object { [pscustomobject]@{file = $_.FullName.Substring($repo.Length + 1).Replace('\', '/'); sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
Save-Table 'protected-input-manifest' $inputHashes
$phase2Summary = Get-Content (Join-Path $inputDir 'compatibility-summary.json') -Raw | ConvertFrom-Json
if (!$phase2Summary.all_checks_passed) { throw 'Phase 2 was not validated.' }
$sourceManifest = @(Import-Csv (Join-Path $inputDir 'source-manifest.csv'))
foreach ($source in $sourceManifest) {
    if ((Get-FileHash (Join-Path $repo $source.file) -Algorithm SHA256).Hash -ne $source.sha256) { throw ('Production source differs from measured revision: ' + $source.file) }
}
$methods = @(Import-Csv (Join-Path $inputDir 'detekt-methods.csv') | ForEach-Object {
        $valid = $_.status -eq 'measured' -and $_.has_body -eq 'true' -and [int]$_.detekt_mcc -ge 1
        [pscustomobject]@{file = $_.file; package = $_.package; owner = $_.owner; name = $_.name; parameters = $_.parameters; line = [int]$_.line; end_line = [int]$_.end_line;
            has_body = ($_.has_body -eq 'true'); local = ($_.local -eq 'true'); raw_detekt_mcc = [int]$_.detekt_mcc;
            mcc = if ($valid) { [int]$_.detekt_mcc }else { $null }; risk = if ($valid) { Risk ([int]$_.detekt_mcc) }else { 'N/A' };
            status = $_.status; na_reason = if ($valid) { '' }elseif ($_.status -eq 'declaration_only') { 'Deklaracija brez telesa; MCC izvedbe N/A' }else { 'Detekt ne podpira MCC te metode v anonimnem objektu' }
        }
    })
$validMethods = @($methods | Where-Object status -eq 'measured')
Save-Table 'methods' ($methods | Sort-Object file, line)
Save-Table 'top-methods' ($validMethods | Sort-Object @{Expression = 'mcc'; Descending = $true }, file, line | Select-Object -First 15)
$riskRows = @(foreach ($risk in @('nizko', 'zmerno', 'visoko', 'zelo visoko')) {
        $count = @($validMethods | Where-Object risk -eq $risk).Count
        [pscustomobject]@{risk = $risk; count = $count; denominator = $validMethods.Count; percent = [Math]::Round(100 * $count / $validMethods.Count, 4) }
    })
Save-Table 'method-risk-distribution' $riskRows
$declarations = @(Import-Csv (Join-Path $inputDir 'source-declarations.csv'))
$incomplete = @($methods | Where-Object status -ne 'measured' | ForEach-Object {
        [pscustomobject]@{file = $_.file; owner = $_.owner; name = $_.name; line = $_.line; kind = 'named_function'; mcc = $null; risk = 'N/A'; reason = $_.na_reason }
    })
$incomplete += @($declarations | Where-Object kind -in @('accessor', 'constructor', 'initializer') | ForEach-Object {
        [pscustomobject]@{file = $_.file; owner = $_.owner; name = if ($_.kind -eq 'accessor') { 'isConfigured (getter)' }else { $_.name }; line = [int]$_.line; kind = $_.kind; mcc = $null; risk = 'N/A'; reason = 'Ni pokrito z izvozom MCC imenovanih funkcij; CKJM JVM-CC ni enakovreden nadomestek' }
    })
Save-Table 'incomplete-measurements' ($incomplete | Sort-Object file, line)
$fileRows = @(Import-Csv (Join-Path $inputDir 'detekt-files.csv') | ForEach-Object {
        $fileMethods = @($methods | Where-Object file -eq $_.file)
        [pscustomobject]@{file = $_.file; loc = [int]$_.loc; sloc = [int]$_.sloc; lloc = [int]$_.lloc; named_functions = $fileMethods.Count;
            valid_mcc = @($fileMethods | Where-Object status -eq 'measured').Count;
            na_named_functions = @($fileMethods | Where-Object status -ne 'measured').Count
        }
    })
Save-Table 'source-files' ($fileRows | Sort-Object file)
Save-Table 'top-source-files' ($fileRows | Sort-Object @{Expression = 'sloc'; Descending = $true }, file | Select-Object -First 10)
$byteClasses = @(Import-Csv (Join-Path $inputDir 'bytecode-classes.csv'))
$classes = @(Import-Csv (Join-Path $inputDir 'ckjm-own-classes.csv') | ForEach-Object {
        $ck = $_
        $byteClass = @($byteClasses | Where-Object class -eq $ck.class)[0]
        $file = @($fileRows | Where-Object { (Split-Path $_.file -Leaf) -eq $byteClass.source_file })
        if ($file.Count -ne 1) { throw ('Ambiguous source file for ' + $ck.class) }
        $classFunctions = @($methods | Where-Object {
                $id = if ($_.owner) { $_.package + '.' + $_.owner.Replace('.', '$') }else { $_.package + '.' + [System.IO.Path]::GetFileNameWithoutExtension($_.file) + 'Kt' }
                $id -ceq $ck.class
            })
        $classValid = @($classFunctions | Where-Object status -eq 'measured')
        $sourceOwner = ($ck.class -replace '^com\.healthwithme\.api\.[^.]+\.', '').Replace('$', '.')
        $decl = @($declarations | Where-Object {
                $id = if ($_.owner) { $_.owner + '.' + $_.name }else { $_.name }
                $_.file -eq $file[0].file -and $_.kind -eq 'class_or_object' -and $id -ceq $sourceOwner
            })
        $kind = if ($ck.class.EndsWith('Kt') -and $decl.Count -eq 0) { 'file_facade' } elseif ($ck.class -match '\$[^$]+\$\d+$') { 'anonymous_object' } else { 'class' }
        if ($decl.Count -eq 1) {
            $sourceLine = (Get-Content (Join-Path $repo ('apps/api/src/main/kotlin/' + $file[0].file)) -Encoding UTF8)[$decl[0].line - 1]
            if ($sourceLine -match '\bdata\s+class\b') { $kind = 'data_class' }
            elseif ($sourceLine -match '\benum\s+class\b') { $kind = 'enum' }
            elseif ($sourceLine -match '\binterface\b') { $kind = 'interface' }
            elseif ($sourceLine -match '\bcompanion\s+object\b') { $kind = 'companion_object' }
            elseif ($sourceLine -match '\bobject\b') { $kind = 'object' }
        }
        [pscustomobject]@{class = $ck.class; kind = $kind; package = ($ck.class -split '\.')[-2]; file = $file[0].file;
            file_sloc = $file[0].sloc; class_sloc = $null; class_sloc_status = 'N/A: izmerjen je le SLOC datoteke';
            wmc = [int]$ck.wmc; cbo = [int]$ck.cbo; dit = [int]$ck.dit; rfc = [int]$ck.rfc;
            wmc_below_15 = ([int]$ck.wmc -lt 15); cbo_below_10 = ([int]$ck.cbo -lt 10); dit_below_5 = ([int]$ck.dit -lt 5); rfc_below_10 = ([int]$ck.rfc -lt 10);
            ck_risk = 'N/A: štiristopenjska lestvica CK ni določena';
            directly_mapped_named_functions = $classFunctions.Count; valid_mcc_functions = $classValid.Count;
            sum_valid_mcc = if ($classValid.Count -gt 0) { [int]($classValid | Measure-Object mcc -Sum).Sum }else { $null };
            max_valid_mcc = if ($classValid.Count -gt 0) { [int]($classValid | Measure-Object mcc -Maximum).Maximum }else { $null };
            mcc_aggregation_scope = 'Samo neposredno preslikane imenovane funkcije s statusom measured; brez konstruktorjev, accessorjev in drugih razredov'
        }
    })
Save-Table 'classes' ($classes | Sort-Object class)
foreach ($metric in @('wmc', 'cbo', 'rfc', 'dit', 'sum_valid_mcc')) {
    Save-Table ('top-classes-' + $metric) ($classes | Where-Object { $null -ne $_.$metric } | Sort-Object @{Expression = { $_.$metric }; Descending = $true }, class | Select-Object -First 10)
}
$thresholds = @(foreach ($entry in @(@('wmc', 15), @('cbo', 10), @('rfc', 10), @('dit', 5))) {
        $metric = $entry[0]; $bound = [int]$entry[1]
        [pscustomobject]@{metric = $metric; recommendation = ('<' + $bound); total = $classes.Count;
            below = @($classes | Where-Object { [int]$_.$metric -lt $bound }).Count;
            equal = @($classes | Where-Object { [int]$_.$metric -eq $bound }).Count;
            above = @($classes | Where-Object { [int]$_.$metric -gt $bound }).Count;
            not_below = @($classes | Where-Object { [int]$_.$metric -ge $bound }).Count;
            risk_levels = 'N/A'; interpretation = 'Orientacijska primerjava definicijsko občutljivih JVM-metrik; ne ocena napake'
        }
    })
Save-Table 'ck-reference-comparison' $thresholds
$kindRows = @(foreach ($group in ($classes | Group-Object kind | Sort-Object Name)) {
        [pscustomobject]@{kind = $group.Name; classes = $group.Count; min_wmc = ($group.Group | Measure-Object wmc -Minimum).Minimum;
            max_wmc = ($group.Group | Measure-Object wmc -Maximum).Maximum; wmc_ge_15 = @($group.Group | Where-Object wmc -ge 15).Count;
            note = 'Opis skupine; ni samostojna raven tveganja'
        }
    })
Save-Table 'class-kinds' $kindRows
$comparison = @(
    [pscustomobject]@{status = 'ohranjena'; metrics = 'M2'; reason = 'Ločena neposredna meritev obnovljivosti iz Naloge 7/8; v FAZI 3 ni ponovno merjena in ne odgovarja na V1-V4' },
    [pscustomobject]@{status = 'dodane'; metrics = 'LOC, SLOC, LLOC, MCC_detekt, WMC_CKJM, CBO_CKJM, RFC_CKJM, DIT_CKJM'; reason = 'Obseg in notranje strukturne lastnosti; LLOC je dopolnilni podatek' },
    [pscustomobject]@{status = 'dodana agregacija'; metrics = 'sum_valid_mcc, max_valid_mcc'; reason = 'Agregacija razpoložljivih izvornih vrednosti; ni CKJM WMC in nima samostojnih pragov' },
    [pscustomobject]@{status = 'izločene iz tega GQM'; metrics = 'M1, M3, M4, M5'; reason = 'Ostanejo v prvotnem modelu; niso predmet tega GQM o strukturnem tveganju' }
)
Save-Table 'comparison-task7' $comparison
$gqm = [ordered]@{
    characteristic = 'Zanesljivost';
    goal           = @{namen = 'Oceniti strukturne dejavnike tveganja za napake'; tezava = 'Zahtevnost kode in tveganje napak ob spremembah'; predmet = 'Produkcijska Kotlin koda Spring Boot API-ja HealthTrackMe-ZK'; zorni_kot = 'Razvijalec in presojevalec kakovosti' };
    questions      = @(
        @{id = 'V1'; question = 'Katere metode imajo največjo ciklomatično kompleksnost?'; metrics = @('MCC_detekt'); validity = 'Da, za 196 veljavnih vrednosti imenovanih funkcij s telesom'; limitations = 'Anonimna metoda, accessor in konstruktorji niso v celoti pokriti; deklaracije brez telesa N/A' },
        @{id = 'V2'; question = 'Kateri razredi imajo največji obseg in največjo zahtevnost metod?'; metrics = @('file_SLOC', 'WMC_CKJM', 'sum_valid_mcc', 'max_valid_mcc'); validity = 'Delno: SLOC je na voljo po datotekah, WMC šteje JVM-metode, MCC agregacija pokriva le veljavne neposredno preslikane funkcije'; limitations = 'Natančen class_SLOC manjka; generirane metode povečajo WMC; vrstnih redov obsega in zahtevnosti ne enačimo' },
        @{id = 'V3'; question = 'Kateri razredi so najbolj sklopljeni z drugimi razredi?'; metrics = @('CBO_CKJM', 'RFC_CKJM'); validity = 'CBO neposredno opisuje izbrano različico sklopljenosti; RFC dopolni sliko z odzivnim naborom, ni čista metrika sklopljenosti'; limitations = 'JVM generiranje, knjižnične reference, izbrani vhodni obseg, neposredni klici brez tranzitivnosti' },
        @{id = 'V4'; question = 'Kateri razredi imajo najglobljo hierarhijo dedovanja?'; metrics = @('DIT_CKJM'); validity = 'Da, za JVM verigo nadrazredov z zunanjimi nadrazredi'; limitations = 'Ne meri globine hierarhije vmesnikov, proxyjev ali verjetnosti napak; enum ima privzeto verigo do Enum/Object' }
    );
    scope_note     = '112 aplikacijskih JVM-razredov ni število izvornih Kotlin razredov; podatkovni razredi se interpretirajo ločeno.'
}
$gqm | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 (Join-Path $outputDir 'gqm.json')
$summary = [ordered]@{
    source_run = Split-Path $inputDir -Leaf; source_revision = (Get-Content (Join-Path $inputDir 'revision.txt')).Trim();
    source_files = $fileRows.Count; loc = ($fileRows | Measure-Object loc -Sum).Sum; sloc = ($fileRows | Measure-Object sloc -Sum).Sum; lloc = ($fileRows | Measure-Object lloc -Sum).Sum;
    application_jvm_classes = $classes.Count; application_jvm_methods = @(Import-Csv (Join-Path $inputDir 'ckjm-own-methods.csv')).Count;
    source_named_functions = $methods.Count; valid_mcc = $validMethods.Count; mcc_sum = ($validMethods | Measure-Object mcc -Sum).Sum;
    mcc_min = ($validMethods | Measure-Object mcc -Minimum).Minimum; mcc_max = ($validMethods | Measure-Object mcc -Maximum).Maximum;
    mcc_mean = ($validMethods | Measure-Object mcc -Average).Average; mcc_median = Median @($validMethods | ForEach-Object mcc);
    method_risk_distribution = $riskRows; ck_reference_comparison = $thresholds; class_kinds = $kindRows;
    source_named_functions_without_valid_mcc = @($methods | Where-Object status -ne 'measured').Count;
    uncovered_accessors = @($declarations | Where-Object kind -eq 'accessor').Count;
    uncovered_constructor_declarations = @($declarations | Where-Object kind -eq 'constructor').Count;
    no_final_readme_created = $true; no_new_measurements_performed = $true
}
$summary | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 (Join-Path $outputDir 'summary.json')
# Validate boundaries, conservation of counts, joins and immutability.
$checks = New-Object System.Collections.Generic.List[object]
function Check([string]$Name, $Expected, $Actual) {
    $checks.Add([pscustomobject]@{test = $Name; expected = $Expected; actual = $Actual; passed = ([string]$Expected -ceq [string]$Actual) })
}
foreach ($boundary in @(@(0, 'N/A'), @(1, 'nizko'), @(10, 'nizko'), @(11, 'zmerno'), @(20, 'zmerno'), @(21, 'visoko'), @(50, 'visoko'), @(51, 'zelo visoko'))) {
    Check ('MCC boundary ' + $boundary[0]) $boundary[1] (Risk $boundary[0])
}
Check 'Missing MCC remains N/A' 'N/A' (Risk $null)
Check 'Named function inventory conserved' 238 $methods.Count
Check 'Valid MCC count conserved' 196 $validMethods.Count
Check 'Only valid MCC values classified' 0 @($methods | Where-Object { $_.status -ne 'measured' -and $_.risk -ne 'N/A' }).Count
Check 'All valid methods occur in risk distribution' 196 (($riskRows | Measure-Object count -Sum).Sum)
Check 'Source file count conserved' 71 $fileRows.Count
Check 'Source LOC conserved' 5982 $summary.loc
Check 'Source SLOC conserved' 4816 $summary.sloc
Check 'Source LLOC conserved' 3772 $summary.lloc
Check 'Application class count conserved' 112 $classes.Count
Check 'Class SLOC not fabricated' 0 @($classes | Where-Object { $null -ne $_.class_sloc }).Count
Check 'Every valid method maps to one JVM class' 196 (($classes | Measure-Object valid_mcc_functions -Sum).Sum)
Check 'MCC aggregation does not double-count' $summary.mcc_sum (($classes | Measure-Object sum_valid_mcc -Sum).Sum)
Check 'All inherited CK values unchanged' 0 @($classes | Where-Object {
        $row = $_; $original = @(Import-Csv (Join-Path $inputDir 'ckjm-own-classes.csv') | Where-Object class -eq $row.class)[0]
        $row.wmc -ne [int]$original.wmc -or $row.cbo -ne [int]$original.cbo -or $row.rfc -ne [int]$original.rfc -or $row.dit -ne [int]$original.dit
    }).Count
foreach ($threshold in $thresholds) { Check ('CK comparison conserves ' + $threshold.metric) 112 ($threshold.below + $threshold.equal + $threshold.above) }
Check 'Preserved evidence, task 7 and task 8 unchanged' 0 @($inputHashes | Where-Object { $_.sha256 -ne (Get-FileHash (Join-Path $repo $_.file) -Algorithm SHA256).Hash }).Count
Check 'Production source hashes unchanged' 0 @($sourceManifest | Where-Object { $_.sha256 -ne (Get-FileHash (Join-Path $repo $_.file) -Algorithm SHA256).Hash }).Count
$checks | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 (Join-Path $outputDir 'validation.json')
Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $outputDir 'analyze-phase3.ps1')
if (@($checks | Where-Object passed -eq $false).Count -gt 0) { throw ('Validation failed; see ' + $outputDir) }
Write-Output ($checks.Count.ToString() + ' checks passed; outputs: ' + $outputDir)
