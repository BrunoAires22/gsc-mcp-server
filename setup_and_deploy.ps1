# Enable UTF-8 encoding for output
$OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "=====================================================================" -ForegroundColor Cyan
Write-Host "  Google Search Console MCP Server - Windows Deployment Script       " -ForegroundColor Cyan
Write-Host "=====================================================================" -ForegroundColor Cyan

# ---------------------------------------------------------
# 1. Capture Project Configurations
# ---------------------------------------------------------
$ProjectId = Read-Host "Enter your GCP Project ID"
if ([string]::IsNullOrWhiteSpace($ProjectId)) {
    Write-Host "❌ Error: Project ID is required." -ForegroundColor Red
    exit 1
}

$Region = Read-Host "Enter your Cloud Run Region [us-central1]"
if ([string]::IsNullOrWhiteSpace($Region)) { $Region = "us-central1" }

$ServiceName = Read-Host "Enter your Cloud Run Service Name [gsc-mcp-server]"
if ([string]::IsNullOrWhiteSpace($ServiceName)) { $ServiceName = "gsc-mcp-server" }

Write-Host "`nConfiguration Summary:" -ForegroundColor Yellow
Write-Host "- Project ID:   $ProjectId"
Write-Host "- Region:       $Region"
Write-Host "- Service Name: $ServiceName"
Write-Host ""

# Set active project
Write-Host "Setting active gcloud project to $ProjectId..." -ForegroundColor Yellow
gcloud config set project $ProjectId
if ($LASTEXITCODE -ne 0) {
    Write-Host "❌ Failed to set project. Ensure gcloud is installed and authenticated." -ForegroundColor Red
    exit 1
}

# ---------------------------------------------------------
# 2. Enable Required APIs
# ---------------------------------------------------------
Write-Host "Enabling required Google Cloud APIs (this may take a minute)..." -ForegroundColor Yellow
gcloud services enable `
  secretmanager.googleapis.com `
  searchconsole.googleapis.com `
  run.googleapis.com `
  artifactregistry.googleapis.com `
  logging.googleapis.com

# ---------------------------------------------------------
# 3. Secret Creation Helpers
# ---------------------------------------------------------
function Prompt-And-Save-Secret($SecretName, $SecretDesc) {
    $PlainValue = ""
    while ([string]::IsNullOrWhiteSpace($PlainValue)) {
        # Use Read-Host -AsSecureString to mask the password input
        $SecureValue = Read-Host -AsSecureString "Enter value for $SecretDesc ($SecretName)"
        $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
        $PlainValue = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
    }

    # Ensure the secret container exists in Secret Manager
    gcloud secrets describe $SecretName --project=$ProjectId 2>$null
    if ($LASTEXITCODE -ne 0) {
        gcloud secrets create $SecretName --replication-policy="automatic" --project=$ProjectId
    }

    # Add version
    $PlainValue | gcloud secrets versions add $SecretName --data-file=- --project=$ProjectId
    Write-Host "✔ Saved secret '$SecretName' to Secret Manager." -ForegroundColor Green
}

function Check-And-Create-Secret($SecretName, $SecretDesc) {
    gcloud secrets describe $SecretName --project=$ProjectId 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "✔ Secret '$SecretName' already exists in Secret Manager." -ForegroundColor Green
        $UpdateSecret = Read-Host "Do you want to update it with a new version? (y/N)"
        if ($UpdateSecret -match "^[Yy]$") {
            Prompt-And-Save-Secret $SecretName $SecretDesc
        }
    } else {
        Write-Host "➕ Secret '$SecretName' does not exist." -ForegroundColor Yellow
        Prompt-And-Save-Secret $SecretName $SecretDesc
    }
}

function Prompt-And-Save-SA-Secret {
    $SecretName = "GCP_SERVICE_ACCOUNT_KEY_JSON"
    $FilePath = ""
    while ([string]::IsNullOrWhiteSpace($FilePath) -or !(Test-Path $FilePath)) {
        $FilePath = Read-Host "Enter local path to Service Account JSON key file"
        if (!(Test-Path $FilePath)) {
            Write-Host "❌ File not found at '$FilePath'. Please check the path." -ForegroundColor Red
        }
    }

    $SecretValue = Get-Content -Raw -Path $FilePath

    gcloud secrets describe $SecretName --project=$ProjectId 2>$null
    if ($LASTEXITCODE -ne 0) {
        gcloud secrets create $SecretName --replication-policy="automatic" --project=$ProjectId
    }

    $SecretValue | gcloud secrets versions add $SecretName --data-file=- --project=$ProjectId
    Write-Host "✔ Saved Service Account key to secret '$SecretName' in Secret Manager." -ForegroundColor Green
}

# ---------------------------------------------------------
# 4. Interactive Credentials Setup
# ---------------------------------------------------------
Write-Host "`n---------------------------------------------------------" -ForegroundColor Cyan
Write-Host "Select Google API Authentication Mode:" -ForegroundColor Cyan
Write-Host "1) OAuth2 Credentials (Client ID, Client Secret, Refresh Token) [RECOMMENDED]"
Write-Host "2) GCP Service Account JSON Key"
Write-Host "3) Re-use existing configured credentials in Secret Manager"
Write-Host "---------------------------------------------------------" -ForegroundColor Cyan
$AuthMode = Read-Host "Choose option (1/2/3) [1]"
if ([string]::IsNullOrWhiteSpace($AuthMode)) { $AuthMode = "1" }

$SecretsList = @()

switch ($AuthMode) {
    "1" {
        Write-Host "`nConfiguring OAuth2 Credentials..." -ForegroundColor Yellow
        Check-And-Create-Secret "GSC_CLIENT_ID" "GSC OAuth2 Client ID"
        Check-And-Create-Secret "GSC_CLIENT_SECRET" "GSC OAuth2 Client Secret"
        Check-And-Create-Secret "GSC_REFRESH_TOKEN" "GSC OAuth2 Refresh Token"
        $SecretsList += "GSC_CLIENT_ID"
        $SecretsList += "GSC_CLIENT_SECRET"
        $SecretsList += "GSC_REFRESH_TOKEN"
    }
    "2" {
        Write-Host "`nConfiguring Service Account..." -ForegroundColor Yellow
        gcloud secrets describe "GCP_SERVICE_ACCOUNT_KEY_JSON" --project=$ProjectId 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "✔ Secret 'GCP_SERVICE_ACCOUNT_KEY_JSON' already exists." -ForegroundColor Green
            $UpdateSA = Read-Host "Do you want to update it with a new key file? (y/N)"
            if ($UpdateSA -match "^[Yy]$") {
                Prompt-And-Save-SA-Secret
            }
        } else {
            Prompt-And-Save-SA-Secret
        }
        $SecretsList += "GCP_SERVICE_ACCOUNT_KEY_JSON"
    }
    "3" {
        Write-Host "`nRe-using existing credentials..." -ForegroundColor Yellow
        foreach ($Sec in @("GSC_CLIENT_ID", "GSC_CLIENT_SECRET", "GSC_REFRESH_TOKEN", "GCP_SERVICE_ACCOUNT_KEY_JSON")) {
            gcloud secrets describe $Sec --project=$ProjectId 2>$null
            if ($LASTEXITCODE -eq 0) {
                $SecretsList += $Sec
            }
        }
    }
}

# ---------------------------------------------------------
# 5. Security: MCP API Key Configuration
# ---------------------------------------------------------
Write-Host "`n---------------------------------------------------------" -ForegroundColor Cyan
Write-Host "Security Configuration (API Key for MCP /sse endpoint):" -ForegroundColor Cyan
Write-Host "1) Generate a secure random API Key and save to Secret Manager [RECOMMENDED]"
Write-Host "2) Manually input an API Key"
Write-Host "3) Open Access (No API Key authentication - NOT RECOMMENDED for production)"
Write-Host "---------------------------------------------------------" -ForegroundColor Cyan
$SecMode = Read-Host "Choose option (1/2/3) [1]"
if ([string]::IsNullOrWhiteSpace($SecMode)) { $SecMode = "1" }

switch ($SecMode) {
    "1" {
        # Generate 32-char hex key (16 bytes)
        $Bytes = New-Object Byte[] 16
        (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($Bytes)
        $ApiKeyVal = [System.BitConverter]::ToString($Bytes) -replace "-"
        
        Write-Host "Generated API Key: $ApiKeyVal" -ForegroundColor Green
        
        gcloud secrets describe "MCP_API_KEY" --project=$ProjectId 2>$null
        if ($LASTEXITCODE -ne 0) {
            gcloud secrets create "MCP_API_KEY" --replication-policy="automatic" --project=$ProjectId
        }
        $ApiKeyVal | gcloud secrets versions add "MCP_API_KEY" --data-file=- --project=$ProjectId
        Write-Host "✔ Saved generated key to secret 'MCP_API_KEY' in Secret Manager." -ForegroundColor Green
        $SecretsList += "MCP_API_KEY"
    }
    "2" {
        Check-And-Create-Secret "MCP_API_KEY" "MCP Server Endpoint API Key"
        $SecretsList += "MCP_API_KEY"
    }
    "3" {
        Write-Host "⚠️ Warning: Server endpoint will be open to the public." -ForegroundColor Warning
    }
}

# ---------------------------------------------------------
# 6. IAM Configuration
# ---------------------------------------------------------
Write-Host "`nRetrieving project number..." -ForegroundColor Yellow
$ProjectNumber = gcloud projects describe $ProjectId --format="value(projectNumber)"
$ServiceAccount = "${ProjectNumber}-compute@developer.gserviceaccount.com"
Write-Host "Cloud Run Default Service Account: $ServiceAccount"

Write-Host "Granting Secret Accessor permissions on configured secrets..." -ForegroundColor Yellow
foreach ($Secret in $SecretsList) {
    Write-Host "Binding roles/secretmanager.secretAccessor on '$Secret' for $ServiceAccount..." -ForegroundColor DarkGray
    gcloud secrets add-iam-policy-binding $Secret `
      --member="serviceAccount:${ServiceAccount}" `
      --role="roles/secretmanager.secretAccessor" `
      --project=$ProjectId > $null
}

# ---------------------------------------------------------
# 7. Build Deploy Secret Binding String
# ---------------------------------------------------------
$SecretsBindingArray = @()
foreach ($Secret in $SecretsList) {
    $SecretsBindingArray += "${Secret}=${Secret}:latest"
}
$SecretsBinding = $SecretsBindingArray -join ","

# ---------------------------------------------------------
# 8. Deploy to Cloud Run
# ---------------------------------------------------------
Write-Host "`nDeploying service '$ServiceName' to Cloud Run in region '$Region'..." -ForegroundColor Yellow
Write-Host "Command to execute:" -ForegroundColor DarkGray
Write-Host "gcloud run deploy `"$ServiceName`" --source . --region `"$Region`" --project `"$ProjectId`" --set-secrets=`"$SecretsBinding`" --allow-unauthenticated" -ForegroundColor DarkGray
Write-Host ""

gcloud run deploy $ServiceName `
  --source . `
  --region $Region `
  --project $ProjectId `
  --set-secrets=$SecretsBinding `
  --allow-unauthenticated

# ---------------------------------------------------------
# 9. Output Integration Details
# ---------------------------------------------------------
if ($LASTEXITCODE -eq 0) {
    $ServiceUrl = gcloud run services describe $ServiceName --region $Region --project $ProjectId --format="value(status.url)"
    
    Write-Host "`n=====================================================================" -ForegroundColor Green
    Write-Host "🎉 Deployment Completed Successfully!" -ForegroundColor Green
    Write-Host "=====================================================================" -ForegroundColor Green
    Write-Host "Cloud Run Service URL: $ServiceUrl"
    Write-Host "`nTo connect your MCP client (like Claude Desktop or Antigravity):"
    Write-Host "Add the following config to your mcp_config.json:`n"
    
    if ($SecretsList -contains "MCP_API_KEY") {
        $RetrievedKey = gcloud secrets versions payload latest --secret="MCP_API_KEY" --project=$ProjectId 2>$null
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($RetrievedKey)) {
            $RetrievedKey = "[YOUR_MCP_API_KEY]"
        }
        Write-Host "{"
        Write-Host "  `"mcpServers`": {"
        Write-Host "    `"gsc-cloud-run`": {"
        Write-Host "      `"url`": `"$ServiceUrl/sse?apiKey=$RetrievedKey`""
        Write-Host "    }"
        Write-Host "  }"
        Write-Host "}"
    } else {
        Write-Host "{"
        Write-Host "  `"mcpServers`": {"
        Write-Host "    `"gsc-cloud-run`": {"
        Write-Host "      `"url`": `"$ServiceUrl/sse`""
        Write-Host "    }"
        Write-Host "  }"
        Write-Host "}"
    }
    Write-Host "=====================================================================" -ForegroundColor Green
} else {
    Write-Host "❌ Deployment failed. Check the error log above." -ForegroundColor Red
}
