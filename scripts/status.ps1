# Writes the latest GitHub Actions run status (and failed-step logs) to ci-log.txt
Set-Location (Split-Path -Parent $PSScriptRoot)
$repo = "emrehansaglam/cloud-photo-gallery"
$out = "ci-log.txt"
"=== RUNS $(Get-Date) ===" | Out-File $out -Encoding utf8
gh run list --repo $repo --limit 5 2>&1 | Out-File $out -Append -Encoding utf8
$id = gh run list --repo $repo --limit 1 --json databaseId --jq ".[0].databaseId"
"=== RUN $id ===" | Out-File $out -Append -Encoding utf8
gh run view $id --repo $repo 2>&1 | Out-File $out -Append -Encoding utf8
"=== FAILED LOGS ===" | Out-File $out -Append -Encoding utf8
gh run view $id --repo $repo --log-failed 2>&1 | Select-Object -Last 150 | Out-File $out -Append -Encoding utf8
