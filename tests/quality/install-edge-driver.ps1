param([string]$Edge='C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe')
$ErrorActionPreference='Stop'
$version=(Get-Item -LiteralPath $Edge).VersionInfo.ProductVersion
if ($version -notmatch '^\d+\.\d+\.\d+\.\d+$') {throw 'Cannot determine Microsoft Edge version'}
$folder=Join-Path $PSScriptRoot ".tools/edgedriver/$version"
$driver=Join-Path $folder 'msedgedriver.exe'
$url="https://msedgedriver.microsoft.com/$version/edgedriver_win64.zip"
if (-not (Test-Path -LiteralPath $driver)) {
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $archive=Join-Path $folder 'edgedriver_win64.zip'
    Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing
    Expand-Archive -LiteralPath $archive -DestinationPath $folder
}
$signature=Get-AuthenticodeSignature -LiteralPath $driver
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {throw 'EdgeDriver Microsoft Authenticode signature not verified; refusing execution'}
$driverVersion=(Get-Item -LiteralPath $driver).VersionInfo.ProductVersion
if (($driverVersion.Split('.')[0..2] -join '.') -ne ($version.Split('.')[0..2] -join '.')) {throw 'Downloaded EdgeDriver build is incompatible'}
$record=@{browser_version=$version;driver_version=$driverVersion;driver=$driver;source=$url;signature_status=[string]$signature.Status;signer=$signature.SignerCertificate.Subject;sha256=(Get-FileHash -LiteralPath $driver).Hash;existing_system_driver_replaced=$false}
$report=Join-Path $PSScriptRoot 'verification/edge-driver-install.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $report))|Out-Null
[IO.File]::WriteAllText($report,($record|ConvertTo-Json),(New-Object Text.UTF8Encoding($false)))
Write-Output $driver
