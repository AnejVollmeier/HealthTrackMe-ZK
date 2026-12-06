param([switch]$Run,[string]$Edge='',[string]$EdgeDriver='')
# Edge-only entry point; no measurement without -Run.
& (Join-Path $PSScriptRoot 'run-quality.ps1') -Metric M1 -Run:$Run -Edge $Edge -EdgeDriver $EdgeDriver
