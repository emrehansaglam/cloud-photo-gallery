# Diagnostic: why GitHub OIDC cannot assume the AWS role
$ErrorActionPreference = "Continue"
Set-Location (Split-Path -Parent $PSScriptRoot)
"=== ROLE TRUST ===" 
aws iam get-role --role-name github-actions-photo-gallery --query "Role.AssumeRolePolicyDocument" --output json 2>&1
"=== OIDC PROVIDERS ==="
aws iam list-open-id-connect-providers --output json 2>&1
"=== CLOUDTRAIL (eu-north-1) ==="
aws cloudtrail lookup-events --region eu-north-1 --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRoleWithWebIdentity --max-results 2 --query "Events[].CloudTrailEvent" --output text 2>&1
"=== CLOUDTRAIL (us-east-1) ==="
aws cloudtrail lookup-events --region us-east-1 --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRoleWithWebIdentity --max-results 2 --query "Events[].CloudTrailEvent" --output text 2>&1
