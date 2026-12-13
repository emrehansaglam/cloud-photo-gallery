# One-shot setup: bootstrap (Terraform) + GitHub variables + push. Output is logged to kurulum-log.txt
$ErrorActionPreference = "Continue"
Set-Location (Split-Path -Parent $PSScriptRoot)
Start-Transcript -Path "kurulum-log.txt" -Force | Out-Null
try {
  Write-Host "[0] AWS kimlik bilgileri..." -ForegroundColor Cyan
  aws configure export-credentials --format powershell | Out-String | Invoke-Expression
  $Env:AWS_REGION = "eu-north-1"
  aws sts get-caller-identity 2>&1 | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "AWS girisi yok" }

  Write-Host "[1] Bootstrap (terraform apply)..." -ForegroundColor Cyan
  terraform "-chdir=infra/bootstrap" init -input=false -no-color 2>&1 | Out-Host
  terraform "-chdir=infra/bootstrap" apply -auto-approve -lock=false -input=false -no-color `
    -var "github_repo=emrehansaglam/cloud-photo-gallery" `
    -var "budget_email=emrehansaglam.tr@gmail.com" `
    -var "gcp_project_id=cloud-photo-gallery-e97cb" `
    -var "aws_region=eu-north-1" 2>&1 | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "terraform apply basarisiz" }

  & "$PSScriptRoot\push.ps1"
  Write-Host "`nHER SEY TAMAM" -ForegroundColor Green
} catch {
  Write-Host "`nHATA: $_" -ForegroundColor Red
} finally {
  Stop-Transcript | Out-Null
}
