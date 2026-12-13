# Sets the GitHub Actions variables from the bootstrap outputs and pushes the code to GitHub.
# Run from the repository root:  powershell -ExecutionPolicy Bypass -File scripts\push.ps1
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)
$repo = "emrehansaglam/cloud-photo-gallery"
function Check($what) { if ($LASTEXITCODE -ne 0) { throw "HATA: $what basarisiz oldu (yukaridaki mesaja bak)" } }

Write-Host "`n[1/4] GitHub Actions degiskenleri ayarlaniyor..." -ForegroundColor Cyan
$json = terraform "-chdir=infra/bootstrap" output -json github_variables
Check "terraform output"
$vars = $json | ConvertFrom-Json
foreach ($p in $vars.PSObject.Properties) {
  gh variable set $p.Name --body "$($p.Value)" --repo $repo; Check "gh variable set $($p.Name)"
}
gh variable set ENTRA_CLIENT_ID --body "cadcb37a-6cb9-4044-af49-0dbbf291c5e3" --repo $repo; Check "ENTRA_CLIENT_ID"
gh variable set ENTRA_TENANT_ID --body "ceb13db2-b135-4fd3-b163-e1cddf6d2f2a" --repo $repo; Check "ENTRA_TENANT_ID"

Write-Host "`n[2/4] terraform fmt..." -ForegroundColor Cyan
terraform fmt -recursive infra
Check "terraform fmt"

Write-Host "`n[3/4] Git commit..." -ForegroundColor Cyan
git --version; Check "git (Git kurulu degil olabilir)"
if (-not (Test-Path .git)) { git init | Out-Null }
git config user.name "Emrehan Saglam"
git config user.email "emrehansaglam.tr@gmail.com"
git add -A; Check "git add"
git commit -m "Multi-cloud photo gallery: app, Terraform (AWS + Google Cloud), GitHub Actions" | Out-Null
git branch -M main
$remotes = git remote
if ($remotes -notcontains "origin") { git remote add origin "https://github.com/$repo.git" }

Write-Host "`n[4/4] GitHub'a push..." -ForegroundColor Cyan
git push -u origin main; Check "git push"

Write-Host "`nTAMAM! Deploy GitHub Actions'ta basladi: https://github.com/$repo/actions" -ForegroundColor Green
